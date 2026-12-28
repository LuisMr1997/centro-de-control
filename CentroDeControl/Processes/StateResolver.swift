import Foundation

/// Decides what is running: app-launched pid tree first, then runtime processes whose cwd is inside
/// the runnable (each process goes to the most specific runnable folder).
nonisolated enum StateResolver {
    static func resolve(_ runnables: [Runnable], _ s: SystemState,
                        launched: (String) -> LaunchRecord? = ProcessManager.record) -> [String: RunState] {
        let candidates = runnables.filter { if case .stack = $0.kind { false } else { true } }
        let byLength = candidates.sorted { $0.path.count > $1.path.count }
        var owned: [String: [Int32]] = [:]
        for proc in s.procs.values where SystemProbe.isRuntime(proc.name) && !proc.cwd.isEmpty && !isTool(proc.args) {
            if let r = byLength.first(where: { proc.cwd == $0.path || proc.cwd.hasPrefix($0.path + "/") }) {
                owned[r.id, default: []].append(proc.pid)
            }
        }
        var out: [String: RunState] = [:]
        for r in candidates {
            if let rec = launched(r.id), rec.isRunning {
                let pid = rec.pid
                let tree = [pid] + s.descendants(of: pid)
                out[r.id] = .managed(pid: pid, pids: tree, ports: s.ports(of: tree))
            } else if let pids = owned[r.id] {
                let tree = Array(Set(pids + pids.flatMap { s.descendants(of: $0) }))
                let ports = s.ports(of: tree)
                // started outside the app: it only counts as "running" when it serves something (a dev server,
                // Metro). Agents, kernels and editor helpers also sit in the repo folder but listen on nothing.
                out[r.id] = ports.isEmpty ? .stopped : .external(pids: tree, ports: ports)
            } else {
                out[r.id] = .stopped
            }
        }
        return out
    }

    /// Build daemons, language servers and agent kernels: they live in the repo folder (some even listen on a
    /// local port) but are not the project running.
    static func isTool(_ args: String) -> Bool {
        let a = args.lowercased()
        return toolMarkers.contains { a.contains($0) }
    }

    private static let toolMarkers = ["gradledaemon", "gradleworkermain", "gradlewrappermain", "kotlincompiledaemon",
                                      "kotlin-daemon", "tsserver", "typescript-language-server", "eslintserver",
                                      "eslint_d", "language-server", "languageserver", "jdt.ls", "lombok.jar",
                                      "ipykernel", "jupyter", "/.hermes/", "mcp-server", "mcp_server", "copilot-language",
                                      "/.vscode/", "/.cursor/", "code helper", "prettierd", "sourcekit"]
}
