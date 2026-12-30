import Foundation

/// Shared by capture, inference and main-thread delivery for a single session.
/// The stream stays warm, but no sample captured before the current hold is valid.
public final class FrameGate: @unchecked Sendable {
    private let lock = NSLock()
    private var idle = false
    private var validFrom = -Double.infinity
    private var generation: UInt = 0

    public init() {}

    public var isIdle: Bool { lock.withLock { idle } }

    /// Returns true only on a transition. Updating other settings while already
    /// active must not flush a frame in flight.
    @discardableResult
    public func setIdle(_ value: Bool) -> Bool {
        lock.withLock {
            guard idle != value else { return false }
            idle = value
            generation &+= 1
            if !idle { validFrom = ProcessInfo.processInfo.systemUptime }
            return true
        }
    }

    /// Includes a generation so even an unusual future-dated sample queued in a
    /// previous hold cannot be published on a quick release and re-press.
    public func ticket(for time: Double) -> UInt? {
        lock.withLock { !idle && time.isFinite && time >= validFrom ? generation : nil }
    }
}
