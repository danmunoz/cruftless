import CruftlessCore
import Foundation
import Testing

@Suite("Agent staging gates")
struct AgentStagingPolicyTests {
    private typealias Fixture = StagingSnapshotFixture

    private static let derivedData = LocationCatalog.derivedData
    private static let kept = EligibilityFixture.child("Kept-abc", workspace: .live("/Projects/Kept.xcodeproj"))
    private static let orphan = EligibilityFixture.child("Gone-def", workspace: .orphaned("/gone/Gone.xcodeproj"))
    private static let flagged = EligibilityFixture.child("Flagged-ghi", tier: .irreversible)
    private static let listing = DrillDownContent.children([kept, orphan, flagged])

    private func ready() -> Fixture {
        Fixture.ready(Self.derivedData, listing: Self.listing)
    }

    private func items(_ ids: Set<String>, in location: TrackedLocation = derivedData) -> AgentStagingRequest {
        AgentStagingRequest(locationId: location.id, scope: .items(ids))
    }

    private func refusal(_ request: AgentStagingRequest, _ snapshot: Fixture) -> DeletionPlanningError? {
        snapshot.refusal(for: request)
    }

    // MARK: - Busy and app state

    @Test("The welcome being unfinished refuses staging")
    func setupPending() {
        var snapshot = ready()
        snapshot.isSetupPending = true
        #expect(refusal(items([Self.kept.id]), snapshot) == .setupPending)
    }

    @Test("An uninstall in progress refuses staging")
    func uninstalling() {
        var snapshot = ready()
        snapshot.isUninstallInProgress = true
        #expect(refusal(items([Self.kept.id]), snapshot) == .uninstallInProgress)
    }

    @Test("A running cleanup refuses staging as busy")
    func deleting() {
        var snapshot = ready()
        snapshot.isDeleting = true
        let error = refusal(items([Self.kept.id]), snapshot)
        #expect(error == .deletionInProgress)
        #expect(error?.isBusy == true)
    }

    @Test("An open request refuses another as busy")
    func requestOpen() {
        var snapshot = ready()
        snapshot.openAgentRequestWait = .expiresInMinutes(12)
        let error = refusal(items([Self.kept.id]), snapshot)
        #expect(error == .agentRequestOpen(.expiresInMinutes(12)))
        #expect(error?.isBusy == true)
    }

    @Test("An open or preserved selection or Review refuses staging as busy")
    func flowOpen() {
        var snapshot = ready()
        snapshot.hasOpenCleanupFlow = true
        let error = refusal(items([Self.kept.id]), snapshot)
        #expect(error == .cleanupFlowOpen)
        #expect(error?.isBusy == true)
    }

    // MARK: - Location and row

    @Test("An id that names no tracked location is refused without echoing it in the copy")
    func unknownLocation() {
        let request = AgentStagingRequest(locationId: "../Documents", scope: .all)
        let error = refusal(request, ready())
        #expect(error == .unknownLocation(id: "../Documents"))
        #expect(error?.localizedDescription.contains("Documents") == false)
        #expect(error?.isBusy == false)
    }

    @Test("A location outside the active platforms is refused")
    func inactiveLocation() {
        var snapshot = ready()
        snapshot.activeLocations = LocationCatalog.all.filter { $0.platform == .android }
        #expect(refusal(items([Self.kept.id]), snapshot) == .locationNotActive(title: Self.derivedData.title))
    }

    @Test("No inventory, or no row for the location, is refused as not scanned")
    func noInventory() {
        var snapshot = ready()
        snapshot.inventory = nil
        #expect(refusal(items([Self.kept.id]), snapshot) == .notScanned(title: Self.derivedData.title))

        snapshot.inventory = Inventory(entries: [Fixture.entry(LocationCatalog.previewsCache)], capacity: Fixture.capacity)
        #expect(refusal(items([Self.kept.id]), snapshot) == .notScanned(title: Self.derivedData.title))
    }

    @Test("A row restored from the last session is refused")
    func restoredRow() {
        var snapshot = ready()
        snapshot.measured = []
        #expect(refusal(items([Self.kept.id]), snapshot) == .measuredLastSession(title: Self.derivedData.title))
    }

    @Test("A restored row a running scan is measuring is retry-later, not refused")
    func restoredRowWhileScanning() {
        var snapshot = ready()
        snapshot.measured = []
        snapshot.pendingScans = [Self.derivedData.id]
        #expect(refusal(items([Self.kept.id]), snapshot) == .scanPending(title: Self.derivedData.title))
    }

    @Test("A row that needs access is refused with its need")
    func accessNeed() {
        let entry = Fixture.entry(Self.derivedData, accessNeed: Fixture.accessNeed)
        let snapshot = Fixture.ready(Self.derivedData, listing: Self.listing, entry: entry)
        #expect(refusal(items([Self.kept.id]), snapshot)
            == .needsAccess(title: Self.derivedData.title, need: Fixture.accessNeed))
    }

    @Test("An unavailable row is refused with its reason")
    func unavailableRow() {
        let entry = InventoryEntry.unavailable(location: Self.derivedData, reason: "Permission denied")
        let snapshot = Fixture.ready(Self.derivedData, listing: Self.listing, entry: entry)
        #expect(refusal(items([Self.kept.id]), snapshot)
            == .unavailable(title: Self.derivedData.title, reason: "Permission denied"))
    }

    @Test("A scan failure for the location is refused with its reason")
    func scanFailure() {
        var snapshot = ready()
        snapshot.scanFailures[Self.derivedData.id] = "A subfolder could not be read."
        #expect(refusal(items([Self.kept.id]), snapshot)
            == .unavailable(title: Self.derivedData.title, reason: "A subfolder could not be read."))
    }

    @Test("A scan covering the location is refused until it lands, and so is its listing while still missing")
    func scanPending() {
        var snapshot = ready()
        snapshot.pendingScans = [Self.derivedData.id]
        #expect(refusal(items([Self.kept.id]), snapshot) == .scanPending(title: Self.derivedData.title))

        snapshot.listings = [:]
        #expect(throws: DeletionPlanningError.scanPending(title: Self.derivedData.title)) {
            try AgentStagingPolicy.currentListing(for: Self.derivedData, in: snapshot)
        }
    }

    @Test("A missing or failed listing is refused")
    func noListing() {
        var snapshot = ready()
        snapshot.listings = [:]
        #expect(refusal(items([Self.kept.id]), snapshot) == .noListing(title: Self.derivedData.title))
        #expect(refusal(AgentStagingRequest(locationId: Self.derivedData.id, scope: .all), snapshot)
            == .noListing(title: Self.derivedData.title))

        snapshot.listings[Self.derivedData.id] = .unavailable("Listing failed.")
        #expect(refusal(items([Self.kept.id]), snapshot)
            == .unavailable(title: Self.derivedData.title, reason: "Listing failed."))
    }

    // MARK: - Requestability and resolution

    @Test("A location that does not take the requested form is refused with requestability's copy")
    func requestability() {
        let archives = LocationCatalog.archives
        let archiveSnapshot = Fixture.ready(archives, listing: .children([]))
        #expect(refusal(AgentStagingRequest(locationId: archives.id, scope: .all), archiveSnapshot)
            == .flaggedLocation(title: archives.title))
        #expect(refusal(items(["x"], in: archives), archiveSnapshot) == .flaggedLocation(title: archives.title))

        let devices = LocationCatalog.simulatorDevices
        let deviceSnapshot = Fixture.ready(devices, listing: .devices([], sizes: [:]))
        #expect(refusal(AgentStagingRequest(locationId: devices.id, scope: .all), deviceSnapshot)
            == .simulatorLocation(title: devices.title))

        let previews = LocationCatalog.previewsCache
        let previewSnapshot = Fixture.ready(previews, listing: nil)
        #expect(refusal(items(["x"], in: previews), previewSnapshot) == .wholeLocationOnly(title: previews.title))
    }

    @Test("A selector that matches nothing is refused as nothing to plan")
    func selectorMatchesNothing() {
        let request = AgentStagingRequest(locationId: Self.derivedData.id, scope: .selector(.unavailable))
        #expect(refusal(request, ready()) == .nothingToPlan(title: Self.derivedData.title))
    }

    @Test("Item ids that do not resolve exactly are refused by exact match")
    func exactMatchRefusals() {
        let flaggedName = CleanupEligibility.rows(
            for: Self.derivedData,
            contents: Self.listing,
            protectedPaths: .default
        ).first { $0.id == Self.flagged.id }?.name
        #expect(refusal(items(["derivedData-/nowhere"]), ready())
            == .unknownItem(id: "derivedData-/nowhere", locationTitle: Self.derivedData.title))
        #expect(refusal(items([Self.kept.id, Self.flagged.id]), ready())
            == .itemNotSelectable(
                id: Self.flagged.id,
                name: flaggedName ?? "",
                reason: "Flagged items can only be reviewed individually."
            ))
        #expect(refusal(items([]), ready()) == .nothingToPlan(title: Self.derivedData.title))
    }

    @Test("A whole-location request on a row with nothing allocated is refused")
    func emptyWholeLocation() {
        let snapshot = Fixture.ready(Self.derivedData, listing: Self.listing, entry: Fixture.entry(Self.derivedData, bytes: 0))
        #expect(refusal(AgentStagingRequest(locationId: Self.derivedData.id, scope: .all), snapshot)
            == .nothingToPlan(title: Self.derivedData.title))
    }

    // MARK: - Resolved requests

    @Test("Item and selector requests resolve to the matched ids in listing order, with their freeable bytes")
    func resolvesItems() throws {
        let byIDs = try AgentStagingPolicy.evaluate(items([Self.orphan.id, Self.kept.id]), in: ready())
        #expect(byIDs.itemIDs == [Self.kept.id, Self.orphan.id])
        #expect(byIDs.freeableBytes == 2000)
        #expect(byIDs.location.id == Self.derivedData.id)

        let bySelector = try AgentStagingPolicy.evaluate(
            AgentStagingRequest(locationId: Self.derivedData.id, scope: .selector(.orphaned)),
            in: ready()
        )
        #expect(bySelector.itemIDs == [Self.orphan.id])
        #expect(bySelector.freeableBytes == 1000)
    }

    @Test("The unavailable selector resolves simulators whose runtime is missing")
    func resolvesUnavailableDevices() throws {
        let devices = LocationCatalog.simulatorDevices
        let missing = EligibilityFixture.device("A0000000-0000-0000-0000-000000000001", availability: .missing)
        let working = EligibilityFixture.device("A0000000-0000-0000-0000-000000000002")
        let snapshot = Fixture.ready(devices, listing: .devices([missing, working], sizes: [:]))
        let staged = try AgentStagingPolicy.evaluate(
            AgentStagingRequest(locationId: devices.id, scope: .selector(.unavailable)),
            in: snapshot
        )
        #expect(staged.itemIDs == [missing.id])
    }

    @Test("A whole-location request resolves to the live row with its freeable bytes")
    func resolvesWholeLocation() throws {
        let staged = try AgentStagingPolicy.evaluate(
            AgentStagingRequest(locationId: Self.derivedData.id, scope: .all),
            in: ready()
        )
        #expect(staged.itemIDs == nil)
        #expect(staged.freeableBytes == 5000)
        #expect(staged.planTarget == .wholeLocation(Fixture.entry(Self.derivedData), children: []))
    }

    @Test("A whole-location request counts what the planner counts: the eligible freeable bytes")
    func wholeLocationEligibleBytes() throws {
        let entry = InventoryEntry.sized(
            location: Self.derivedData,
            reclaimableBytes: 5000,
            staleness: StalenessInfo(lastUsedDate: nil),
            roots: [],
            eligibleCleanupBytes: 4000,
            freeableBytes: 3000
        )
        let snapshot = Fixture.ready(Self.derivedData, listing: Self.listing, entry: entry)
        let staged = try AgentStagingPolicy.evaluate(AgentStagingRequest(locationId: Self.derivedData.id, scope: .all), in: snapshot)
        #expect(staged.freeableBytes == entry.eligibleFreeableBytes)
        #expect(staged.freeableBytes == 2000)
    }

    @Test("A whole-location request on a custom root plans from the scan's listing")
    func wholeLocationCustomRoot() throws {
        let custom = URL(fileURLWithPath: "/private/tmp/CustomDerivedData", isDirectory: true)
        let entry = InventoryEntry.sized(
            location: Self.derivedData,
            reclaimableBytes: 5000,
            staleness: StalenessInfo(lastUsedDate: nil),
            roots: [RootSize(url: custom, allocatedBytes: 5000)]
        )
        #expect(DeletionPlanner.wholeLocationUsesListing(entry))
        let snapshot = Fixture.ready(Self.derivedData, listing: Self.listing, entry: entry)
        let staged = try AgentStagingPolicy.evaluate(AgentStagingRequest(locationId: Self.derivedData.id, scope: .all), in: snapshot)
        #expect(staged.planTarget == .wholeLocation(entry, children: [Self.kept, Self.orphan, Self.flagged]))
    }

    @Test("Staged freeable bytes count clones shared among the selected items once, from the listing's table")
    func cloneSharedBytes() throws {
        var snapshot = ready()
        let keys = [Self.kept, Self.orphan].map { CloneSharing.key(for: $0.url) }
        snapshot.sharing[Self.derivedData.id] = CloneSharing(
            families: [(items: keys, sharedBytes: 500)],
            freeableBytesByItem: Dictionary(uniqueKeysWithValues: keys.map { ($0, 1000) })
        )
        let both = try AgentStagingPolicy.evaluate(items([Self.kept.id, Self.orphan.id]), in: snapshot)
        #expect(both.freeableBytes == 2500)
        let one = try AgentStagingPolicy.evaluate(items([Self.kept.id]), in: snapshot)
        #expect(one.freeableBytes == 1000)
    }
}
