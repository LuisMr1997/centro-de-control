import Foundation

/// Main technology of a project with its brand colour (#RRGGBB), shown as a badge in the project list.
nonisolated struct TechBadge: Hashable, Sendable {
    let name: String
    let hex: String
}
