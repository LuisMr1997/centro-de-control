import Foundation

/// One usage window of an agent account (5-hour session, week, week of one model…).
nonisolated struct QuotaWindow: Hashable, Sendable, Codable {
    let title: String
    /// Percent used, 0…100.
    let used: Double
    let resetsAt: Date?
    /// Length of the window (5 h, 7 d…), to know how much of it already passed.
    var duration: TimeInterval? = nil
    var remaining: Double { max(0, 100 - used) }
}
