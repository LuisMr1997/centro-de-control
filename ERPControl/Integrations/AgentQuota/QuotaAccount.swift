import Foundation

/// One provider account behind the detected agents (e.g. Claude default, Claude · trabajo, Copilot).
nonisolated struct QuotaAccount: Identifiable, Hashable, Sendable {
    let id: String
    /// CodexBar provider id: claude, codex, copilot, gemini…
    let provider: String
    let name: String
    /// Agent entries that run on this account.
    var usedBy: [String]
    var env: [String: String] = [:]
    var email: String?
    var plan: String?
    var windows: [QuotaWindow] = []
    var updated: Date?
    var error: String?
    var notConnected = false
    /// The windows come from the last good answer, not from this refresh.
    var stale = false

    /// The window that runs out first (switcher bar, header).
    var tightest: QuotaWindow? { windows.max { $0.used < $1.used } }
}
