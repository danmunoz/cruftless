import CruftlessCore
import CruftlessFixtures
import Foundation
import Testing

@Suite("Cleanup eligibility requests")
struct CleanupEligibilityRequestTests {
    private typealias Requestability = CleanupEligibility.Requestability

    // MARK: - Requestability

    @Test("Every catalog location has a decided request form, in step with its batch and whole-location support")
    func requestabilityCoversCatalog() {
        let expected: [String: (items: Bool, all: Bool)] = [
            "deviceSupport": (true, true),
            "simulatorDevices": (true, false),
            "xctestDevices": (true, false),
            "simulatorRuntimes": (true, false),
            "derivedData": (true, true),
            "previewsCache": (false, true),
            "toolchains": (true, true),
            "swiftPMCache": (false, true),
            "ibSupport": (false, true),
            "archives": (false, false),
            "productsLogsDocCache": (false, true),
            "xcodeInstalls": (false, false),
            "simulatorDyldCache": (false, false),
            "androidStudioSystem": (false, false),
            "gradleCaches": (false, false),
            "gradleDownloads": (false, false),
            "androidSDK": (false, false),
            "androidAVDs": (false, false),
            "projectBuildFolders": (false, false),
            "mavenRepository": (false, false),
            "flutterPubCache": (false, false),
            "kotlinNative": (false, false)
        ]
        #expect(Set(LocationCatalog.all.map(\.id)) == Set(expected.keys))

        for location in LocationCatalog.all {
            let requestability = CleanupEligibility.requestability(of: location)
            let forms = expected[location.id]
            #expect(requestability.allowsItems == forms?.items, "\(location.id) items")
            #expect(requestability.allowsAll == forms?.all, "\(location.id) all")
            #expect(!requestability.allowsItems || location.supportsBatchSelection, "\(location.id)")
            #expect(requestability.allowsAll == location.supportsWholeLocationClear, "\(location.id)")
            #expect((requestability.refusal(for: .items) == nil) == requestability.allowsItems, "\(location.id)")
            #expect((requestability.refusal(for: .all) == nil) == requestability.allowsAll, "\(location.id)")
        }
    }

    @Test("Refusals name why a location takes no request, or not the requested form")
    func requestabilityRefusals() {
        func refusal(_ location: TrackedLocation, _ form: CleanupEligibility.RequestForm) -> DeletionPlanningError? {
            CleanupEligibility.requestability(of: location).refusal(for: form)
        }

        #expect(refusal(LocationCatalog.archives, .items) == .flaggedLocation(title: "Archives"))
        #expect(refusal(LocationCatalog.archives, .all) == .flaggedLocation(title: "Archives"))
        #expect(refusal(LocationCatalog.gradleCaches, .items) == .separateCleanupRoute(title: LocationCatalog.gradleCaches.title))
        #expect(refusal(LocationCatalog.androidAVDs, .all) == .separateCleanupRoute(title: LocationCatalog.androidAVDs.title))
        #expect(refusal(LocationCatalog.simulatorDyldCache, .items)
            == .readOnlyLocation(title: LocationCatalog.simulatorDyldCache.title))
        #expect(refusal(LocationCatalog.mavenRepository, .all) == .readOnlyLocation(title: LocationCatalog.mavenRepository.title))
        #expect(refusal(LocationCatalog.xcodeInstalls, .items) == .notDeletable(title: LocationCatalog.xcodeInstalls.title))
        #expect(refusal(LocationCatalog.simulatorDevices, .all)
            == .simulatorLocation(title: LocationCatalog.simulatorDevices.title))
        #expect(refusal(LocationCatalog.previewsCache, .items) == .wholeLocationOnly(title: LocationCatalog.previewsCache.title))
        let listlessSimctl = TrackedLocation(
            id: "listlessSimctl", title: "Listless", icon: .symbol("iphone"), tier: .judgment, hasDrillDown: false,
            stalenessSource: .topLevelMtime, mutationPolicy: .simctl, resolveRoots: { [] }
        )
        #expect(refusal(listlessSimctl, .items) == .simulatorLocation(title: "Listless"))
        #expect(refusal(listlessSimctl, .all) == .simulatorLocation(title: "Listless"))
        #expect(refusal(LocationCatalog.derivedData, .items) == nil)
        #expect(refusal(LocationCatalog.derivedData, .all) == nil)
    }

    // MARK: - Selectors

    @Test("orphaned matches selectable orphaned Derived Data folders only")
    func orphanedSelector() {
        let root = EligibilityFixture.derivedDataRoot
        let children = PreviewFixtures.derivedDataChildren + [
            EligibilityFixture.child("Flagged-orphan", tier: .irreversible, workspace: .orphaned("/gone/A.xcodeproj")),
            EligibilityFixture.child("Protected-orphan", workspace: .orphaned("/gone/B.xcodeproj"))
        ]
        let protectedPaths = ProtectedPaths(customProtectedPaths: [root.appendingPathComponent("Protected-orphan")])
        let rows = CleanupEligibility.rows(
            for: LocationCatalog.derivedData, contents: .children(children), protectedPaths: protectedPaths
        )

        let expected = PreviewFixtures.derivedDataChildren.filter { child in
            if case .orphaned = child.workspace { true } else { false }
        }.map(\.id)

        let matched = CleanupEligibility.resolve(.orphaned, rows: rows)

        #expect(!expected.isEmpty)
        #expect(matched.map(\.id) == expected)
        #expect(matched.map(\.item.isSelectable) == Array(repeating: true, count: expected.count))
        #expect(CleanupEligibility.resolve(.unavailable, rows: rows).isEmpty)
    }

    @Test("unavailable matches confirmed-missing devices the planner can delete now, never installed-but-unavailable ones")
    func unavailableSelector() {
        let devices = [
            EligibilityFixture.device("CCCCCCCC-0000-0000-0000-000000000001"),
            EligibilityFixture.device("CCCCCCCC-0000-0000-0000-000000000002", availability: .missing),
            EligibilityFixture.device("CCCCCCCC-0000-0000-0000-000000000003",
                                      availability: .installedUnavailable("Needs a newer Xcode.")),
            EligibilityFixture.device("CCCCCCCC-0000-0000-0000-000000000004", availability: .unknown("No answer.")),
            EligibilityFixture.device("CCCCCCCC-0000-0000-0000-000000000005", availability: .missing,
                                      mutationIssue: "Device is changing state."),
            EligibilityFixture.device("CCCCCCCC-0000-0000-0000-000000000006", availability: .missing, state: .booted),
            EligibilityFixture.device("EEEEEEEE-0000-0000-0000-000000000001", availability: .missing, deviceSet: .xctest()),
            EligibilityFixture.device("EEEEEEEE-0000-0000-0000-000000000002", availability: .missing, state: .booted,
                                      deviceSet: .xctest()),
            EligibilityFixture.device("EEEEEEEE-0000-0000-0000-000000000003", deviceSet: .xctest())
        ]
        let rows = CleanupEligibility.rows(
            for: LocationCatalog.simulatorDevices, contents: .devices(devices, sizes: [:]), protectedPaths: .default
        )

        let matched = CleanupEligibility.resolve(.unavailable, rows: rows)

        #expect(matched.map(\.id) == [
            "ordinary:CCCCCCCC-0000-0000-0000-000000000002",
            "ordinary:CCCCCCCC-0000-0000-0000-000000000006",
            "xctest:EEEEEEEE-0000-0000-0000-000000000001"
        ])
        #expect(rows.first { $0.id == "xctest:EEEEEEEE-0000-0000-0000-000000000002" }?.item.isSelectable == true)
        #expect(matched.allSatisfy { $0.verb == .delete })
        #expect(CleanupEligibility.resolve(.orphaned, rows: rows).isEmpty)
    }

    @Test("A selector never returns a row whose id is listed twice")
    func selectorSkipsDuplicateIDs() {
        let device = EligibilityFixture.device("DDDDDDDD-0000-0000-0000-000000000001", availability: .missing)
        let rows = CleanupEligibility.rows(
            for: LocationCatalog.simulatorDevices, contents: .devices([device, device], sizes: [:]), protectedPaths: .default
        )

        #expect(CleanupEligibility.resolve(.unavailable, rows: rows).isEmpty)
    }

    // MARK: - Exact match

    private var derivedDataRows: [CleanupEligibility.Row] {
        let children = [
            EligibilityFixture.child("A-one"),
            EligibilityFixture.child("B-two"),
            EligibilityFixture.child("Archived-zhsdkaaauramvgnxaqhyoprhlhvh", tier: .irreversible),
            EligibilityFixture.child("D-three")
        ]
        return CleanupEligibility.rows(for: LocationCatalog.derivedData, contents: .children(children), protectedPaths: .default)
    }

    @Test("A full valid set resolves to exactly those rows, in listing order")
    func exactMatchValid() throws {
        let rows = derivedDataRows
        let requested: Set = [rows[3].id, rows[0].id, rows[1].id]

        let matched = try CleanupEligibility.exactMatch(requested: requested, rows: rows, in: LocationCatalog.derivedData)

        #expect(matched.map(\.id) == [rows[0].id, rows[1].id, rows[3].id])
    }

    @Test("An empty request is refused as nothing to plan")
    func exactMatchEmpty() {
        #expect(throws: DeletionPlanningError.nothingToPlan(title: "Derived Data")) {
            try CleanupEligibility.exactMatch(requested: [], rows: derivedDataRows, in: LocationCatalog.derivedData)
        }
    }

    @Test("A vanished id refuses the whole request, naming the first unresolved id in sorted order without printing it")
    func exactMatchVanished() {
        let rows = derivedDataRows
        let vanishedLate = "derivedData-/zzz/Gone"
        let vanishedEarly = "derivedData-/aaa/Gone"
        let error = DeletionPlanningError.unknownItem(id: vanishedEarly, locationTitle: "Derived Data")

        #expect(throws: error) {
            try CleanupEligibility.exactMatch(
                requested: [rows[0].id, vanishedLate, vanishedEarly], rows: rows, in: LocationCatalog.derivedData
            )
        }
        #expect(error.errorDescription
            == "One requested item is not in the latest scan of Derived Data. Rescan and choose from the current list.")
    }

    @Test("An unselectable id refuses the whole request by name, with that row's reason")
    func exactMatchUnselectable() {
        let rows = derivedDataRows
        let flagged = rows[2]
        let error = DeletionPlanningError.itemNotSelectable(
            id: flagged.id, name: "Archived", reason: "Flagged items can only be reviewed individually."
        )

        #expect(throws: error) {
            try CleanupEligibility.exactMatch(requested: [rows[0].id, flagged.id], rows: rows, in: LocationCatalog.derivedData)
        }
        #expect(error.errorDescription == "Archived can't be selected. Flagged items can only be reviewed individually.")
    }

    @Test("With an unknown and an unselectable id, the one first in sorted order is refused")
    func exactMatchMixedRefusals() {
        let rows = derivedDataRows
        let flagged = rows[2]
        let unselectable = DeletionPlanningError.itemNotSelectable(
            id: flagged.id, name: "Archived", reason: "Flagged items can only be reviewed individually."
        )

        #expect(flagged.id > "derivedData-/AAA/Gone" && flagged.id < "derivedData-~zzz/Gone")
        #expect(throws: unselectable) {
            try CleanupEligibility.exactMatch(
                requested: [flagged.id, "derivedData-~zzz/Gone"], rows: rows, in: LocationCatalog.derivedData
            )
        }
        #expect(throws: DeletionPlanningError.unknownItem(id: "derivedData-/AAA/Gone", locationTitle: "Derived Data")) {
            try CleanupEligibility.exactMatch(
                requested: [flagged.id, "derivedData-/AAA/Gone"], rows: rows, in: LocationCatalog.derivedData
            )
        }
    }

    @Test("An id listed twice is refused by name rather than planned once")
    func exactMatchDuplicate() {
        let rows = derivedDataRows
        let error = DeletionPlanningError.duplicateItem(id: rows[0].id, name: "A-one")
        #expect(throws: error) {
            try CleanupEligibility.exactMatch(requested: [rows[0].id], rows: rows + [rows[0]], in: LocationCatalog.derivedData)
        }
        #expect(error.errorDescription == "A-one is listed twice in this clear. Rescan and try again.")
    }
}
