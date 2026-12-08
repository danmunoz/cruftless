import Darwin
import Foundation

/// The figure Result leads with: free space that actually came back, or the plan's estimate when that cannot be measured.
public struct FreedSpaceReport: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        /// The change in the startup volume's free space across the run.
        case measured
        /// The plan's freeable estimate for what succeeded.
        case estimated
    }

    public let bytes: Int64
    public let source: Source

    /// Measured when both readings exist and every target lives in the startup volume's container.
    ///
    /// A measured figure is capped at the allocated bytes that came off disk, so space something else freed is never claimed.
    public init(result: DeletionResult, freeBytesBefore: Int64?, freeBytesAfter: Int64?, isMeasurable: Bool) {
        if isMeasurable, let before = freeBytesBefore, let after = freeBytesAfter, before > 0, after > 0 {
            bytes = min(max(0, after - before), max(0, result.totalFreedBytes))
            source = .measured
        } else {
            bytes = max(0, result.estimatedFreeableBytes)
            source = .estimated
        }
    }

    /// Whether the startup volume's free space can see every target of `plan` come off disk.
    public static func isMeasurable(_ plan: DeletionPlan) -> Bool {
        plan.items.allSatisfy { target in
            guard let url = target.volumeProbeURL else { return true }
            return sharesStartupContainer(url)
        }
    }

    /// True when `url` is on a volume mounted at `/` or under `/System/Volumes`, which share the startup container's free space.
    static func sharesStartupContainer(_ url: URL) -> Bool {
        var probe = PathNormalizer.normalize(url.path(percentEncoded: false))
        while true {
            var info = statfs()
            if statfs(probe, &info) == 0 {
                let mountPoint = withUnsafeBytes(of: info.f_mntonname) { buffer in
                    buffer.baseAddress.map { String(cString: $0.assumingMemoryBound(to: CChar.self)) } ?? ""
                }
                return mountPoint == "/" || mountPoint.hasPrefix("/System/Volumes/")
            }
            let parent = (probe as NSString).deletingLastPathComponent
            guard parent != probe, !parent.isEmpty else { return true }
            probe = parent
        }
    }
}

private extension DeletionTarget {
    /// A path whose volume decides where this target's space returns; nil for targets that always live in the home container.
    var volumeProbeURL: URL? {
        switch self {
        case let .path(_, _, validatedPath, _, _, _, _, _): validatedPath.url
        case let .xctestSimulatorDelete(_, _, directory, _, _, _, _, _): directory
        case let .androidAVDDelete(request): request.identity.directory
        case let .androidSDKPackageDelete(request): request.identity.directory
        case .simulatorErase, .simulatorDelete, .runtimeDelete: nil
        }
    }
}
