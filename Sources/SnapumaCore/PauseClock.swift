import CoreMedia

/// Turns capture times into movie times, leaving out the paused parts.
public struct PauseClock {
    private var origin: CMTime?
    private var skipped = CMTime.zero
    private var pausedAt: CMTime?
    public init() {}

    public var isPaused: Bool { pausedAt != nil }

    public mutating func start(at t: CMTime) { if origin == nil { origin = t } }
    public mutating func pause(at t: CMTime) { if pausedAt == nil { pausedAt = t } }
    public mutating func resume(at t: CMTime) {
        guard let p = pausedAt else { return }
        // A pause before the first frame removes nothing.
        if let o = origin, t > p { skipped = skipped + (t - max(p, o)) }
        pausedAt = nil
    }

    /// The movie time for something captured at `t`, or nil when it falls into a pause or before the start.
    public func movieTime(for t: CMTime) -> CMTime? {
        guard let o = origin, t >= o else { return nil }
        if let p = pausedAt, t >= p { return nil }
        let m = t - o - skipped
        return m >= .zero ? m : nil
    }

    /// Length of the movie so far.
    public func elapsed(at t: CMTime) -> CMTime {
        guard let o = origin else { return .zero }
        return max(.zero, min(t, pausedAt ?? t) - o - skipped)
    }
}
