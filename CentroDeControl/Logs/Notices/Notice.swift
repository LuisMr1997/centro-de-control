import Foundation

nonisolated enum NoticeSeverity: Int, Sendable { case info, warning, error }

struct Notice: Identifiable {
    let id = UUID()
    let key: String
    let projectID: String?
    let projectName: String
    var title: String
    var detail: String
    let severity: NoticeSeverity
    var date: Date
    var count = 1
    var read = false
    /// S47 b: something the project needs is missing: opening the notice opens its setup modal.
    var opensSetup = false
}
