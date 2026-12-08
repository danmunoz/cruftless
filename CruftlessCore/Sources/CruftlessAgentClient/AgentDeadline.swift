import Dispatch

/// A point on the monotonic clock.
public struct AgentDeadline: Sendable {
    private let end: UInt64

    public init(seconds: Double) {
        let nanoseconds = min(max(seconds, 0), 1_000_000) * 1_000_000_000
        end = DispatchTime.now().uptimeNanoseconds + UInt64(nanoseconds)
    }

    /// Milliseconds left, rounded up, for `poll`.
    public var remainingMilliseconds: Int32 {
        let now = DispatchTime.now().uptimeNanoseconds
        guard end > now else { return 0 }
        return Int32(min((end - now + 999_999) / 1_000_000, UInt64(Int32.max)))
    }
}
