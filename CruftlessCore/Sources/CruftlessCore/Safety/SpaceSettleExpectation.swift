import Foundation

/// How much free space a plan's `simctl` targets can be counted on to return, used only to time the settle wait.
public struct SpaceSettleExpectation: Sendable, Hashable {
    /// The scan's measurement of the one location every device target belongs to.
    public struct LocationFootprint: Sendable, Hashable {
        public let allocatedBytes: Int64
        public let freeableBytes: Int64

        public init(allocatedBytes: Int64, freeableBytes: Int64) {
            self.allocatedBytes = max(0, allocatedBytes)
            self.freeableBytes = min(max(0, freeableBytes), self.allocatedBytes)
        }
    }

    /// What a set of device targets frees together, with the clones shared among them counted once.
    public struct ExactSelection: Sendable, Hashable {
        public let targetIDs: Set<String>
        public let freeableBytes: Int64

        public init(targetIDs: Set<String>, freeableBytes: Int64) {
            self.targetIDs = targetIDs
            self.freeableBytes = max(0, freeableBytes)
        }
    }

    /// Bytes each device target frees on its own, keyed by target id.
    public let exclusiveBytesByTargetID: [String: Int64]
    public let location: LocationFootprint?
    /// The plan's exact figure for its devices, which counts only when every one of them succeeded.
    public let exactSelection: ExactSelection?

    /// Knows nothing about device targets: only a runtime's reported size counts.
    public static let unmeasured = SpaceSettleExpectation()

    public init(
        exclusiveBytesByTargetID: [String: Int64] = [:],
        location: LocationFootprint? = nil,
        exactSelection: ExactSelection? = nil
    ) {
        self.exclusiveBytesByTargetID = exclusiveBytesByTargetID
        self.location = location
        self.exactSelection = exactSelection
    }

    /// A floor of what the succeeded targets return, never more than they hold.
    public func expectedBytes(for succeeded: [DeletionTarget]) -> Int64 {
        var runtimeBytes: Int64 = 0
        var deviceFloor: Int64 = 0
        var deviceAllocated: Int64 = 0
        var eraseResidue: Int64 = 0
        var held: Int64 = 0

        for target in succeeded where target.settlesFreeSpace {
            let allocated = max(0, target.reclaimableBytes)
            held += allocated
            let exclusive = min(max(0, exclusiveBytesByTargetID[target.id] ?? 0), allocated)
            switch target {
            case .runtimeDelete:
                runtimeBytes += allocated
            case .simulatorErase:
                deviceAllocated += allocated
                eraseResidue += DeletionExecutor.eraseConfirmationThresholdBytes
                deviceFloor += max(0, exclusive - DeletionExecutor.eraseConfirmationThresholdBytes)
            default:
                deviceAllocated += allocated
                deviceFloor += exclusive
            }
        }

        // Whatever the location frees beyond the deleted devices is at most the allocated bytes left behind.
        if let location, deviceAllocated > 0 {
            let leftBehind = max(0, location.allocatedBytes - deviceAllocated)
            deviceFloor = max(deviceFloor, location.freeableBytes - leftBehind - eraseResidue)
        }
        let succeededIDs = Set(succeeded.filter { $0.simulatorUDID != nil }.map(\.id))
        if let exactSelection, !exactSelection.targetIDs.isEmpty, exactSelection.targetIDs == succeededIDs {
            deviceFloor = max(deviceFloor, exactSelection.freeableBytes - eraseResidue)
        }
        return min(max(0, runtimeBytes + deviceFloor), held)
    }
}

public extension DeletionTarget {
    /// A `simctl` mutation whose free space arrives after the command returns.
    var settlesFreeSpace: Bool {
        switch self {
        case .simulatorErase, .simulatorDelete, .xctestSimulatorDelete, .runtimeDelete: true
        case .path, .androidAVDDelete, .androidSDKPackageDelete: false
        }
    }

    /// The device directory name a scan sizes this target under.
    var simulatorUDID: String? {
        switch self {
        case let .simulatorErase(udid, _, _, _, _), let .simulatorDelete(udid, _, _, _, _),
             let .xctestSimulatorDelete(_, udid, _, _, _, _, _, _):
            udid
        default:
            nil
        }
    }
}
