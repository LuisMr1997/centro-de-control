import Foundation

/// Sidebar selection of the ERP panel.
enum Selection: Hashable {
    case service(String)
    case file(title: String, path: String)
    case activity
    /// Scheduled tasks of the jobs service (only in the ERP group).
    case tasks
}

/// Overall status shown in the menu bar.
enum Summary {
    case allUp, someError, starting, partial, allStopped, unknown
}
