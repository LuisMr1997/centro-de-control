import Foundation

/// `--selftest [project-name | /absolute/repo]`: scan, environments, running state and devices; with a target,
/// launches its web or recipe runnable, waits for the port, does an HTTP GET, tails the log and stops it.
/// Refuses a user recipe that was not reviewed in the app (S13).
nonisolated enum SelfTest {
    /// What a target launches: its first web or recipe runnable with a command.
    private static func pick(_ p: Project?) -> (runnable: Runnable, command: String, recipe: Recipe?)? {
        for r in p?.runnables ?? [] {
            switch r.kind {
            case .web(_, let scripts):
                if let c = WebCommand.command(for: r, script: scripts[0]) { return (r, c, nil) }
            case .recipe(let id):
                if let recipe = RecipeCatalog.shared.recipe(id), let c = RecipeEngine.launchCommand(recipe, r.path) { return (r, c, recipe) }
            default: break
            }
        }
        return nil
    }

    static func run(_ args: [String]) -> Int32 {
        func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
        // target = project name, or an absolute repo path (scratch projects outside the environments)
        let target = args.first ?? ""
        let given = target.hasPrefix("/") ? ProjectScanner.project(at: target, env: (target as NSString).deletingLastPathComponent, group: "-") : nil
        if let recipe = pick(given)?.recipe, !recipe.isTrusted { return SetupRun.refuse([recipe]) }
        let t0 = Date()
        let envs = ProjectScanner.environments(
            home: UserDefaults.standard.string(forKey: "envHome") ?? ProjectScanner.defaultHome,
            extras: UserDefaults.standard.stringArray(forKey: "extraEnvs") ?? ProjectScanner.defaultExtras)
        say("AMBIENTES \(envs.map(\.name).joined(separator: ", "))")
        let projects = ProjectScanner.scan(envs: envs)
        say("SCAN \(projects.count) proyectos en \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
        for p in projects {
            let kinds = p.runnables.map { "\($0.name)=\($0.kindLabel)\($0.androidPackage.map { "(\($0))" } ?? "")" }
            say("  [\((p.env as NSString).lastPathComponent)/\(p.group)] \(p.name) · \(p.branch ?? "-") · <\(p.tech?.name ?? "-")> · \(kinds.isEmpty ? "sin runnables" : kinds.joined(separator: ", "))")
        }
        let agents = DevTools.findAgents()
        let live = StateResolver.resolve(projects.flatMap(\.runnables), SystemProbe.snapshot())
        for r in projects.flatMap(\.runnables) where live[r.id]?.isRunning == true {
            say("CORRE \(r.name) (\(r.kindLabel)): \(live[r.id]!)")
        }
        say("AGENTES \(agents.map { "\($0.name)=\($0.path)" }.joined(separator: "; "))")
        say("SHELL \(DevTools.userShell)")
        let devices = Adb.devices()
        say("ADB \(devices.count) dispositivos: \(devices.map(\.label).joined(separator: "; "))")

        guard let (r, command, recipe) = pick(given ?? projects.first { $0.name == target }) else {
            say("(sin proyecto web o de receta para levantar)")
            return 0
        }
        if let recipe, !recipe.isTrusted { return SetupRun.refuse([recipe]) }
        say("RUNNABLE \(r.name) · \(r.kindLabel)")
        let before = StateResolver.resolve([r], SystemProbe.snapshot())[r.id] ?? .stopped
        say("STATE antes: \(before)")
        guard before == .stopped else { say("ya corre: no lo toco"); return 0 }
        do {
            let pid = try ProcessManager.launch(id: r.id, command: command, cwd: r.path)
            say("LAUNCH pid \(pid): \(command.components(separatedBy: "\n").last ?? "")")
        } catch {
            say("LAUNCH falló: \(error)")
            return 1
        }
        var state = RunState.stopped
        // S49 c: a server that says in its log when it serves (Mule DEPLOYED) is waited for by that rule
        let ready = recipe?.ready
        let t1 = Date()
        for _ in 0..<(ready == nil ? 60 : 600) {
            Thread.sleep(forTimeInterval: 1)
            state = StateResolver.resolve([r], SystemProbe.snapshot())[r.id] ?? .stopped
            if state == .stopped { break }
            if let ready {
                let phase = LaunchReadiness.evaluate(RunEnd.tail(of: ProcessManager.logPath(for: r.id), bytes: 1_000_000), rule: ready, ports: [])
                if phase != .starting {
                    say("READY \(phase) en \(Int(Date().timeIntervalSince(t1)))s")
                    Thread.sleep(forTimeInterval: 1)
                    state = StateResolver.resolve([r], SystemProbe.snapshot())[r.id] ?? .stopped
                    break
                }
            } else if !state.ports.isEmpty { break }
        }
        say("STATE: \(state)")
        if let port = state.ports.first, let url = URL(string: "http://localhost:\(port)/") {
            let sem = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var code = 0
            URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 90)) { _, resp, _ in
                code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                sem.signal()
            }.resume()
            _ = sem.wait(timeout: .now() + 90)   // CRA / Next compile the first page on the first request
            say("HTTP GET \(url) -> \(code)")
        }
        let log = (try? String(contentsOfFile: ProcessManager.logPath(for: r.id), encoding: .utf8)) ?? ""
        say("LOG (\(log.split(separator: "\n").count) líneas):")
        log.split(separator: "\n").suffix(12).forEach { say("  | " + stripANSI(String($0))) }
        if case .managed(let pid, let tree, _) = state {
            ProcessManager.stop(id: r.id, pid: pid, state: SystemProbe.snapshot(), grace: 3)   // as «Detener» does
            Thread.sleep(forTimeInterval: 5)
            let after = StateResolver.resolve([r], SystemProbe.snapshot())[r.id] ?? .stopped
            let alive = tree.filter { kill($0, 0) == 0 }
            let size = (try? FileManager.default.attributesOfItem(atPath: ProcessManager.logPath(for: r.id))[.size] as? Int) ?? 0
            say("STOP -> \(after) · procesos del árbol vivos: \(alive) · log \(size) bytes")
        }
        return 0
    }
}
