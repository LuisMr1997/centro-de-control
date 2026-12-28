import Foundation

nonisolated struct Project: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    /// Path of the environment this project belongs to.
    let env: String
    let group: String
    let branch: String?
    let lastActivity: Date?
    let runnables: [Runnable]
    var tech: TechBadge? = nil

    var id: String { path }
    var icon: String { runnables.first?.icon ?? "folder" }
}
