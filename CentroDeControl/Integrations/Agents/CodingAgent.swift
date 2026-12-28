import Foundation

/// A coding agent CLI found in the user's shell PATH, or a shell alias that wraps one (a profile).
nonisolated struct CodingAgent: Identifiable, Hashable, Sendable {
    let command: String
    let name: String
    let path: String
    /// Config homes the launcher sets (e.g. CLAUDE_CONFIG_DIR of claude-trabajo); empty = the agent's default.
    var env: [String: String] = [:]
    var id: String { command }
}
