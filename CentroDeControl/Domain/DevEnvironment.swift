import Foundation

/// A work environment: a folder that holds related projects (~/Developer/Work, ~/Developer/Personal...).
/// Not named `Environment`: that would shadow SwiftUI's `@Environment`.
nonisolated struct DevEnvironment: Identifiable, Hashable, Sendable {
    let name: String
    let path: String
    var id: String { path }
}
