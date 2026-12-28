import Foundation

/// How usage compares with the time already elapsed in the window.
nonisolated struct QuotaPace: Equatable, Sendable {
    enum Status: Equatable, Sendable { case idle, relaxed, onTrack, fast, exhausted }
    /// 0…1 of the window already passed.
    let elapsed: Double?
    let status: Status
    /// Only when, at this pace, it runs out before the reset.
    let runsOutAt: Date?
    /// Used minus what an even pace would have used by now, in points (+ = ahead of the clock).
    var delta: Double? = nil

    static func of(_ w: QuotaWindow, now: Date = Date()) -> QuotaPace {
        if w.used >= 100 { return QuotaPace(elapsed: nil, status: .exhausted, runsOutAt: nil) }
        guard let reset = w.resetsAt, let d = w.duration, d > 0 else { return QuotaPace(elapsed: nil, status: .idle, runsOutAt: nil) }
        let elapsed = min(1, max(0, 1 - reset.timeIntervalSince(now) / d))
        let delta = w.used - elapsed * 100
        guard elapsed > 0.02, w.used > 0 else { return QuotaPace(elapsed: elapsed, status: .relaxed, runsOutAt: nil, delta: delta) }
        let ratio = (w.used / 100) / elapsed               // > 1 = spending faster than time passes
        let perSecond = w.used / (elapsed * d)
        let out = now.addingTimeInterval(w.remaining / perSecond)
        let status: Status = ratio > 1.15 ? .fast : ratio < 0.85 ? .relaxed : .onTrack
        return QuotaPace(elapsed: elapsed, status: status, runsOutAt: out < reset ? out : nil, delta: delta)
    }
}
