import Foundation

/// S48: multi-service start scripts (run-services.sh…): which services to start, start/stop through the script, logs.
extension Workspace {
    private static let selectionKey = "serviceLauncherSelection"

    func launcherCatalog(_ r: Runnable) -> LauncherCatalog? { launchers[r.id] }

    /// The services «Levantar» starts: last choice for this script, else the script's suggestion.
    func serviceSelection(_ r: Runnable) -> [String] {
        guard case .script(let script) = r.kind, let c = launchers[r.id] else { return [] }
        let saved = (UserDefaults.standard.dictionary(forKey: Self.selectionKey) as? [String: [String]])?[script]
        return ServiceLauncher.selection(saved: saved, c)
    }

    func setServiceSelection(_ r: Runnable, _ names: [String]) {
        guard case .script(let script) = r.kind, let c = launchers[r.id] else { return }
        var all = (UserDefaults.standard.dictionary(forKey: Self.selectionKey) as? [String: [String]]) ?? [:]
        all[script] = ServiceLauncher.ordered(names, c)
        UserDefaults.standard.set(all, forKey: Self.selectionKey)
    }

    /// `bash <script> <names>` headless (NO_LOG_WINDOW=1): the script starts each one in order and waits for it.
    func startServices(_ r: Runnable, _ names: [String]) {
        guard case .script(let script) = r.kind, let c = launchers[r.id] else { return }
        setServiceSelection(r, names)
        if ended[r.id] != nil { ended[r.id] = nil }
        runLauncher(r, script: script, args: ServiceLauncher.startArgs(c, names), env: ServiceLauncher.startEnv(c))
        Task { try? await Task.sleep(for: .seconds(1)); await refreshStates() }
    }

    /// Stops the given services (nil = every one that runs or is starting) through the script, then empties their logs.
    /// A start sequence still running is cut first (it would launch the next ones), and a service still compiling
    /// (no service process yet, so the script cannot see it) has its process tree stopped here.
    func stopServices(_ r: Runnable, _ names: [String]? = nil) {
        guard case .script(let script) = r.kind, let c = launchers[r.id] else { return }
        let st = serviceStates[r.id] ?? [:]
        let targets = names ?? c.services.map(\.name).filter { st[$0]?.isActive == true }
        guard !targets.isEmpty else { return }
        for n in targets { if case .starting(let pids)? = st[n] { pids.forEach { SystemProbe.killTree($0, state: system) } } }
        let command = ServiceLauncher.stopCommand(script: script, c, targets)
        let title = "\((script as NSString).lastPathComponent) \(ServiceLauncher.stopArgs(c, targets).joined(separator: " "))"
        Task {
            if let j = jobs[r.id], j.running {
                j.cancel()
                for _ in 0..<30 where jobs[r.id]?.running == true { try? await Task.sleep(for: .milliseconds(100)) }
            }
            runJob(r, title: title, command: command)
            try? await Task.sleep(for: .seconds(2))
            await refreshStates()
        }
    }
}
