import Foundation

nonisolated struct TerminalApp: Identifiable, Hashable, Sendable {
    let bundleID: String
    let name: String
    let url: URL
    var id: String { bundleID }

    /// Whether we can start a command (an agent) in it, not only open a folder.
    var runsCommands: Bool { !["co.zeit.hyper", "org.tabby"].contains(bundleID) }
}
