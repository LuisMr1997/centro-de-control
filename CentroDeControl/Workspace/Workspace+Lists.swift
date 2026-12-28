import Foundation

/// Read-only views of the workspace: lists for the sidebar, per-environment counts and usage.
extension Workspace {
    var allRunnables: [Runnable] { projects.flatMap(\.runnables) }

    func project(_ id: String?) -> Project? { projects.first { $0.id == id } }

    func owner(_ r: Runnable) -> Project? { projects.first { $0.runnables.contains(r) } }

    /// Last git activity or last launch from the app, whichever is newer.
    func activity(_ p: Project) -> Date {
        max(p.lastActivity ?? .distantPast, lastUsed[p.id] ?? .distantPast)
    }

    func isRunning(_ p: Project) -> Bool {
        p.runnables.contains { r in
            if case .stack(_, let g) = r.kind { return stack.isRunning(g) }
            if case .compose(let f) = r.kind { return composeRunning?.contains(f) == true }
            return states[r.id]?.isRunning == true || devices.appPids[r.id] != nil
        }
    }

    var running: [Project] { filtered.filter(isRunning) }
    var pinnedProjects: [Project] { filtered.filter { pinned.contains($0.id) && !isRunning($0) } }
    var recent: [Project] {
        Array(filtered.filter { !isRunning($0) && !pinned.contains($0.id) }
            .sorted { activity($0) > activity($1) }.prefix(search.isEmpty ? 8 : 50))
    }
    /// S40: every project once: the environment sections list only what running / pinned / recent did not show.
    var groups: [(String, [Project])] {
        let above = Set((running + pinnedProjects + recent).map(\.id))
        return Dictionary(grouping: filtered.filter { !above.contains($0.id) }, by: { (selectedEnv == nil ? ($0.env as NSString).lastPathComponent : $0.group).uppercased() }).map { ($0.key, $0.value.sorted { $0.name.lowercased() < $1.name.lowercased() }) }
            .sorted { $0.0.lowercased() < $1.0.lowercased() }
    }

    var currentEnv: DevEnvironment? { environments.first { $0.path == selectedEnv } }

    /// Projects of the selected environment (all of them when none is selected).
    var envProjects: [Project] {
        guard let e = selectedEnv else { return projects }
        return projects.filter { $0.env == e }
    }

    private var filtered: [Project] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return envProjects }
        return envProjects.filter { $0.name.lowercased().contains(q) || $0.group.lowercased().contains(q) }
    }

    func projectCount(_ env: DevEnvironment) -> Int { projects.filter { $0.env == env.path }.count }
    func runningCount(_ env: DevEnvironment) -> Int { projects.filter { $0.env == env.path && isRunning($0) }.count }

    /// Unread notifications of an environment (nil = every environment).
    func noticeCount(_ env: String?) -> Int {
        notices.items.filter { n in
            guard !n.read else { return false }
            guard let env else { return true }
            return project(n.projectID)?.env == env
        }.count
    }
    func noticeHasErrors(_ env: String?) -> Bool {
        notices.items.contains { !$0.read && $0.severity == .error && (env == nil || project($0.projectID)?.env == env) }
    }

    var envLabel: String { (currentEnv?.name ?? String(localized: "todos los ambientes")).uppercased() }
    var envUsage: Usage { envProjects.reduce(Usage()) { $0 + (usage[$1.id] ?? Usage()) } }
    var freeMemoryText: String { ByteCountFormatter.string(fromByteCount: Int64(freeMemory), countStyle: .memory) }

    /// Root pids of what each running project has on this Mac (ERP services, launched or external processes).
    func usageRoots() -> [String: [Int32]] {
        var out: [String: [Int32]] = [:]
        for p in projects {
            var roots: [Int32] = []
            for r in p.runnables {
                if case .stack(_, let g) = r.kind { roots += stack.services(of: g).compactMap(\.pid); continue }
                switch states[r.id] ?? .stopped {
                case .managed(let pid, let pids, _): roots += [pid] + pids
                case .external(let pids, _): roots += pids
                case .stopped: break
                }
            }
            if !roots.isEmpty { out[p.id] = Array(Set(roots)) }
        }
        return out
    }
}
