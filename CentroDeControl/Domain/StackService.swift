import Foundation

/// What a service of the full-stack launcher does. The app decides by role; names, ports and contexts come from
/// the launcher's `json`.
nonisolated enum StackServiceRole: String, CaseIterable, Hashable, Sendable {
    case backend, notifications, frontend, jobs, mobile

    /// Service key the launcher contract gives this role.
    var contractKey: String {
        switch self {
        case .backend: "rest"
        case .notifications: "notif"
        case .frontend: "web"
        case .jobs: "tareas"
        case .mobile: "movil"
        }
    }

    var group: StackGroup { self == .mobile ? .movil : .main }

    /// The role the snapshot declares, else the one of its contract key; nil for a service the app knows nothing about.
    static func of(key: String, declared: String? = nil) -> StackServiceRole? {
        declared.flatMap(Self.init(rawValue:)) ?? allCases.first { $0.contractKey == key }
    }
}

/// A launcher service as the pure rules need it: its key, its name (also the Maven module folder of its war) and its role.
nonisolated struct StackServiceIdentity: Hashable, Sendable {
    let key: String
    let name: String
    let role: StackServiceRole?

    init(key: String, name: String, role: String? = nil) {
        self.key = key
        self.name = name
        self.role = StackServiceRole.of(key: key, declared: role)
    }

    /// A service without a role the app knows runs with the main stack.
    var group: StackGroup { role?.group ?? .main }
}

/// The services of the last snapshot; empty until the launcher answers, when only the contract keys are known.
nonisolated extension Array where Element == StackServiceIdentity {
    func role(of key: String) -> StackServiceRole? { (first { $0.key == key }).map(\.role) ?? StackServiceRole.of(key: key) }

    /// nil for a key neither the snapshot nor the contract knows.
    func group(of key: String) -> StackGroup? { first { $0.key == key }?.group ?? StackServiceRole.of(key: key)?.group }

    /// Whether a war's module folder is the scheduled-jobs service; before the first snapshot, by the contract key in its name.
    func isJobs(module: String) -> Bool {
        if isEmpty { return module.split { !$0.isLetter && !$0.isNumber }.contains { $0 == StackServiceRole.jobs.contractKey } }
        return contains { $0.name == module && $0.role == .jobs }
    }
}
