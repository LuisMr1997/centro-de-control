import Foundation

nonisolated enum RunState: Equatable, Sendable {
    case stopped
    /// Launched from the app: log available.
    case managed(pid: Int32, pids: [Int32], ports: [Int])
    /// Running, but started outside the app (terminal, IDE): no log.
    case external(pids: [Int32], ports: [Int])

    var isRunning: Bool { self != .stopped }
    var ports: [Int] {
        switch self {
        case .stopped: []
        case .managed(_, _, let p), .external(_, let p): p
        }
    }
}
