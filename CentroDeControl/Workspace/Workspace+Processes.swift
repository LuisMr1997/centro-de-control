import Foundation

/// Processes and actions on this Mac: launch, stop, one-off jobs, and the environment-wide stop.
extension Workspace {
    func launch(_ r: Runnable, script: String) {
        guard let command = WebCommand.command(for: r, script: script) else { return }
        launchDetached(r, command: command, longLived: RunEnd.longLived(r, label: script))
    }

    func launchDetached(_ r: Runnable, command: String, longLived: Bool? = nil) {
        if ended[r.id] != nil { ended[r.id] = nil }
        do {
            _ = try ProcessManager.launch(id: r.id, command: command, cwd: r.path, longLived: longLived ?? RunEnd.longLived(r, label: nil))
            touch(r)
        } catch {
            let j = Job(title: String(localized: "No se pudo levantar \(r.name)"), executable: "/bin/echo",
                        args: [error.localizedDescription], directory: nil)
            jobs[r.id] = j
            j.start()
        }
        Task { try? await Task.sleep(for: .milliseconds(800)); await refreshStates() }
    }

    func stop(_ r: Runnable) {
        if ended[r.id] != nil { ended[r.id] = nil }
        // S48: a multi-service script stops its services itself (never a kill of the processes it left)
        if launchers[r.id] != nil { stopServices(r); return }
        switch states[r.id] ?? .stopped {
        case .managed(let pid, _, _):
            ProcessManager.stop(id: r.id, pid: pid, state: system)
            finished(r)
        case .external(let pids, _):
            let set = Set(pids)
            for root in pids where !set.contains(system.procs[root]?.ppid ?? -1) {
                SystemProbe.killTree(root, state: system)
            }
        case .stopped:
            break
        }
        Task { try? await Task.sleep(for: .seconds(1)); await refreshStates() }
    }

    func logPath(_ r: Runnable) -> String { ProcessManager.logPath(for: r.id) }

    /// S49 c: a managed server whose recipe says when it serves (Mule: DEPLOYED) is «arrancando» until then; a failed
    /// deployment keeps the process alive, so it is read from the log too (the bell gets it through BlockingRule).
    func refreshLaunchPhases() {
        var next: [String: LaunchPhase] = [:]
        for r in allRunnables {
            guard case .recipe(let id) = r.kind, let rule = RecipeCatalog.shared.recipe(id)?.ready,
                  case .managed(let pid, _, let ports) = states[r.id] ?? .stopped else { continue }
            if settledPhase[r.id] == pid, let known = launchPhases[r.id] { next[r.id] = known; continue }
            let phase = LaunchReadiness.evaluate(RunEnd.tail(of: logPath(r), bytes: 1_000_000), rule: rule, ports: ports)
            if phase != .starting { settledPhase[r.id] = pid }
            next[r.id] = phase
        }
        settledPhase = settledPhase.filter { next[$0.key] != nil }
        if next != launchPhases { launchPhases = next }
    }

    /// A run that ended leaves no log behind (S10): its log file and the output of its finished action go.
    func finished(_ r: Runnable, keepFailure: Bool = false) {
        if !keepFailure { ProcessManager.clearLog(for: r.id) }
        if jobs[r.id]?.running == false { jobs[r.id] = nil }
    }

    func tailer(for path: String) -> LogTailer { stack.tailer(for: path) }

    /// [onFinish] always runs: with code nil when another job of [r] is running and this one cannot start (S50 m2).
    func runJob(_ r: Runnable, title: String, command: String, env: [String: String] = [:], onFinish: ((JobEnd) -> Void)? = nil) {
        guard jobs[r.id]?.running != true else { onFinish?(JobEnd(code: nil, cancelled: false)); return }
        let j = Job(title: title, executable: "/bin/bash", args: ["-c", command], directory: r.path, env: env)
        j.onFinish = onFinish
        jobs[r.id] = j
        j.start()
        touch(r)
    }

    /// Stops everything the given projects have running: ERP via its script, compose stacks, Android apps, processes.
    func stopEverything(in list: [Project]) {
        // the main stack and the mobile backend are separate projects: stop only the selected ones, in a single script call
        var stackGroups: [StackGroup] = []
        defer { if !stackGroups.isEmpty { stack.stopAll(stackGroups) } }
        for p in list {
            for r in p.runnables {
                switch r.kind {
                case .stack(_, let g):
                    if stack.isRunning(g) && !stackGroups.contains(g) { stackGroups.append(g) }
                case .compose(let f):
                    // `stop`, not `down`: the containers stay
                    if composeRunning?.contains(f) == true { runJob(r, title: "docker compose stop", command: Compose.command(f, "stop")) }
                default:
                    if devices.appPids[r.id] != nil { stopApp(r) }
                    if states[r.id]?.isRunning == true { stop(r) }
                }
            }
        }
    }
}
