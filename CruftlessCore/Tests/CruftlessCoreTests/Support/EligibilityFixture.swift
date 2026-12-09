import CruftlessCore
import Foundation

/// Listing entries for cleanup eligibility tests; devices take their runtime availability the way the scan reconciles it.
enum EligibilityFixture {
    static let runtime = "com.apple.CoreSimulator.SimRuntime.iOS-18-0"

    static var derivedDataRoot: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
    }

    static func child(
        _ name: String,
        in location: TrackedLocation = LocationCatalog.derivedData,
        root: URL = derivedDataRoot,
        tier: Tier? = nil,
        workspace: DerivedDataWorkspace? = nil,
        bytes: Int64 = 1000
    ) -> ChildEntry {
        let url = root.appendingPathComponent(name, isDirectory: true)
        return ChildEntry(
            id: "\(location.id)-\(ProtectedPaths.normalize(url))",
            name: name,
            url: url,
            reclaimableBytes: bytes,
            staleness: StalenessInfo(lastUsedDate: nil),
            tier: tier ?? location.tier,
            consequence: "",
            workspace: workspace
        )
    }

    static func device(
        _ udid: String,
        availability: SimRuntimeAvailability = .available,
        state: SimDeviceState = .shutdown,
        mutationIssue: String? = nil,
        toolchainGeneration: UUID? = nil,
        deviceSet: SimulatorDeviceSet = .ordinary()
    ) -> SimDevice {
        SimDevice(
            udid: udid,
            name: "iPhone \(udid.prefix(4))",
            runtime: runtime,
            state: state,
            lastUsedAt: nil,
            deviceDirectory: deviceSet.root.appendingPathComponent(udid, isDirectory: true),
            toolchainGeneration: toolchainGeneration,
            mutationIssue: mutationIssue,
            deviceSet: deviceSet
        ).markingRuntimeAvailability(availability)
    }

    static func runtime(
        build: String,
        sizeBytes: Int64 = 8_000_000_000,
        isDeletable: Bool = true,
        state: SimRuntimeState = .ready,
        capability: SimRuntimeMutationCapability = .available
    ) -> SimRuntime {
        SimRuntime(
            identifier: UUID().uuidString,
            runtimeIdentifier: runtime,
            name: "iOS 18.0",
            build: build,
            sizeBytes: sizeBytes,
            isDeletable: isDeletable,
            state: state,
            mutationCapability: capability
        )
    }

    /// The eligibility facts a selection row carries, in one comparable value.
    struct Facts: Equatable, CustomStringConvertible {
        let id: String
        let isSelectable: Bool
        let reason: String?
        let groupID: String?
        let verb: CleanupEligibility.Verb

        init(_ id: String, _ isSelectable: Bool, _ reason: String?, group groupID: String?, _ verb: CleanupEligibility.Verb) {
            self.id = id
            self.isSelectable = isSelectable
            self.reason = reason
            self.groupID = groupID
            self.verb = verb
        }

        init(_ row: CleanupEligibility.Row) {
            self.init(row.id, row.item.isSelectable, row.item.disabledReason, group: row.item.groupID, row.verb)
        }

        var description: String {
            "\(id) selectable=\(isSelectable) reason=\(reason ?? "nil") group=\(groupID ?? "nil") \(verb)"
        }
    }
}
