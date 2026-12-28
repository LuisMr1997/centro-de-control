import Foundation

/// Destinations (S28): context for the detector, «Compilar para…» per stack and the check of what it produced.
extension Workspace {
    /// Launcher ports, local values and artifacts already read, for one project.
    func destinationContext(_ project: Project) -> DestinationContext {
        var c = DestinationContext()
        c.ctx = artifactContext
        c.lanAddresses = HostNetwork.lanIPv4()
        for s in stack.services { c.hints.servicePorts[s.port] = s.identity }
        for r in project.runnables {
            if case .stack(let script, let g) = r.kind { c.stackScript = script; c.group = g }
        }
        c.services = stack.identities
        c.dbProfilesDir = stack.snapshot?.dbProfilesDir
        if c.group != nil {
            c.db = stack.snapshot?.db
            var local: [String: String] = [:]
            if let rest = stack.service(role: .backend) { local[DestinationRole.backend.rawValue] = "http://localhost:\(rest.port)/\(rest.context)" }
            if let notif = stack.service(role: .notifications) { local[DestinationRole.notifications.rawValue] = "http://localhost:\(notif.port)/\(notif.context)" }
            if !local.isEmpty {
                local[DestinationRole.production.rawValue] = "false"
                if let db = stack.snapshot?.db { local[DestinationRole.database.rawValue] = db }
            }
            c.local = local
            c.artifacts = stackRoots.values.flatMap { artifacts.artifacts($0) }
        } else {
            c.artifacts = artifacts.artifacts(project.path)
        }
        for id in recipeIDs(project) {
            guard let d = RecipeCatalog.shared.recipe(id)?.destinations else { continue }
            c.recipeFiles += d.files ?? []
            for (k, v) in d.keys ?? [:] { if let role = DestinationRole(rawValue: v) { c.recipeKeys[k] = role } }
        }
        return c
    }

    /// The repo of one ERP group (main / mobile).
    func stackProject(for group: StackGroup) -> Project? {
        projects.first { $0.runnables.contains { if case .stack(_, let g) = $0.kind { g == group } else { false } } }
    }

    /// S36: a new network (Wi-Fi joined, cable plugged) changes «Esta Mac <IP>»: reload the device apps' destinations
    /// already shown, and forget what devices answered (the routes changed too).
    func refreshOnNetworkChange() async {
        guard devices.lanChanged() else { return }
        for p in projects where destinations.profile(p.path).map({ if case .gradle = $0.mode { true } else { false } }) == true {
            await refreshDestinations(p)
        }
    }

    func refreshDestinations(_ project: Project) async {
        if isStackRepo(project) { await refreshStackArtifacts() } else { await refreshArtifacts(project) }
        var c = destinationContext(project)
        if project.runnables.contains(where: { if case .android = $0.kind { true } else { false } }) {
            let serials = devices.online.map(\.serial)
            c.lanPortMap = await Task.detached { HostNetwork.lanPortMap(serials: serials) }.value
        }
        if let script = c.stackScript, StackDestinationLauncher.supports(script: script) {
            async let cfg = try? Shell.capture(script: script, args: ["config-json"])
            async let built = try? Shell.capture(script: script, args: ["compilados-json"])
            let (cfgData, builtData) = await (cfg, built)
            c.configJSON = cfgData.flatMap(StackDestinationLauncher.config)
            c.compiledJSON = builtData.flatMap(StackDestinationLauncher.compiled)
        }
        await destinations.refresh(root: project.path, context: c)
    }

    /// The runnable that builds this project (Android app, web app), for its job pane.
    func buildRunnable(_ project: Project) -> Runnable? {
        project.runnables.first { if case .android = $0.kind { true } else { false } }
            ?? project.runnables.first { if case .web = $0.kind { true } else { false } }
            ?? project.runnables.first
    }

    /// package.json `build` script and its package manager, when the project has one.
    nonisolated static func webBuild(_ root: String) -> String? {
        guard let data = FileManager.default.contents(atPath: root + "/package.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: Any], scripts["build"] != nil else { return nil }
        let fm = FileManager.default
        let manager = fm.fileExists(atPath: root + "/pnpm-lock.yaml") ? "pnpm" : fm.fileExists(atPath: root + "/yarn.lock") ? "yarn"
            : fm.fileExists(atPath: root + "/bun.lockb") ? "bun" : "npm"
        return manager
    }

    // MARK: Compilar para…

    struct CompileRequest {
        var destination: Destination
        /// ERP service keys, as the launcher names them.
        var services: [String] = []
        var variant = AndroidDestinationBuild.Variant.debug
        /// Files mode: files to write and whether to run the build script after.
        var files: Set<String> = []
        var build = true
    }

    func compile(_ project: Project, _ req: CompileRequest) {
        // S29b: a guessed setup is never written or built for; «Configurar destinos» confirms it first
        guard let p = destinations.profile(project.path), p.isConfirmed, req.destination.isConfirmed,
              destinations.run(project.path)?.isRunning != true else { return }
        var store = p.store
        store.lastUsed = req.destination.id
        destinations.save(store, bindings: p.bindings)
        let secrets = DestinationSecrets.secrets(project: project.path, destination: req.destination.id)
        switch p.mode {
        case .stackLauncher:
            guard let args = StackDestinationLauncher.arguments(destination: req.destination, services: req.services),
                  let job = stack.compileFor(title: String(localized: "Compilar \(p.group?.title ?? "ERP") para \(req.destination.name)"), args: args) else { return }
            let run = DestinationRun(destination: req.destination, job: job)
            destinations.start(run, root: project.path)
            Task { await finishStack(project, run) }
        case .gradle:
            guard let r = buildRunnable(project), case .android(_, _, let legacy) = r.kind else { return }
            let changes = ConfigWriter.plan(p.writableBindings, destination: req.destination, secrets: secrets)
            let cmd = AndroidDestinationBuild.command(root: project.path, legacy: legacy, flags: AndroidDestinationBuild.flags(changes), variant: req.variant)
            runJob(r, title: String(localized: "Compilar \(r.name) para \(req.destination.name)"), command: cmd,
                   env: Adb.gradleEnv(serial: nil, legacy: legacy))
            let run = DestinationRun(destination: req.destination, job: jobs[r.id])
            destinations.start(run, root: project.path)
            Task { await finishAndroid(project, run, variant: req.variant) }
        case .files:
            let changes = ConfigWriter.plan(p.writableBindings, destination: req.destination, secrets: secrets, files: req.files)
            let run = DestinationRun(destination: req.destination)
            destinations.start(run, root: project.path)
            do {
                let result = try ConfigWriter.apply(root: project.path, changes: changes)
                guard req.build, let manager = Self.webBuild(project.path), let r = buildRunnable(project) else {
                    run.state = .written(result.written)
                    Task { await refreshDestinations(project) }
                    return
                }
                let cmd = ProcessManager.nodePrelude(dir: project.path) + WebCommand.ensure(manager) + "\(manager) run build"
                runJob(r, title: String(localized: "Compilar \(project.name) para \(req.destination.name)"), command: cmd)
                run.job = jobs[r.id]
                Task { await finishFiles(project, run) }
            } catch {
                run.state = .failed(error.localizedDescription)
            }
        }
    }

    private func wait(_ job: Job?) async {
        while job?.running == true { try? await Task.sleep(for: .milliseconds(500)) }
    }

    private func finishStack(_ project: Project, _ run: DestinationRun) async {
        await wait(run.job)
        guard let job = run.job else { return }
        let code = job.exitCode ?? -1
        guard code == 0 else {
            run.state = .failed(StackDestinationLauncher.exitMessage(code))
            notifyIfBlocking(project, run, code: code)
            return
        }
        run.state = .verifying
        await refreshDestinations(project)
        let group = destinations.profile(project.path)?.compiled.first { $0.id == run.destination.id }
        run.state = .done(merged(group?.items.map(\.verification) ?? []))
    }

    private func finishAndroid(_ project: Project, _ run: DestinationRun, variant: AndroidDestinationBuild.Variant) async {
        await wait(run.job)
        guard run.job?.succeeded == true else {
            run.state = .failed(String(localized: "Gradle terminó con código \(String(run.job?.exitCode ?? -1))"))
            return
        }
        run.state = .verifying
        let root = project.path, dest = run.destination, folder = DestinationStore.buildsFolder(project.path)
        let copied = await Task.detached { (try? AndroidDestinationBuild.collect(root: root, variant: variant, destination: dest, into: folder)) ?? [] }.value
        guard !copied.isEmpty else { run.state = .failed(String(localized: "no encontré el apk en app/build/outputs/apk/\(variant.rawValue)")); return }
        run.apks = copied
        await refreshDestinations(project)
        let group = destinations.profile(project.path)?.compiled.first { $0.id == dest.id }
        run.state = .done(merged(group?.items.map(\.verification) ?? []))
    }

    private func finishFiles(_ project: Project, _ run: DestinationRun) async {
        await wait(run.job)
        guard run.job?.succeeded == true else {
            run.state = .failed(String(localized: "la compilación terminó con código \(String(run.job?.exitCode ?? -1))"))
            return
        }
        run.state = .verifying
        await refreshDestinations(project)
        guard let p = destinations.profile(project.path),
              let newest = DestinationScan.latestArtifacts(root: project.path, mode: .files, group: nil, artifacts: artifacts.artifacts(project.path)).first else {
            run.state = .done(DestinationVerification())
            return
        }
        run.state = .done(DestinationVerifier.check(newest.inspection, destination: run.destination, bindings: p.bindings, hints: p.hints))
    }

    private func merged(_ list: [DestinationVerification]) -> DestinationVerification {
        DestinationVerification(checked: list.map(\.checked).reduce(0, +), mismatches: list.flatMap(\.mismatches))
    }

    /// A build that did not compile blocks work: bell. A mismatch is shown in place only.
    private func notifyIfBlocking(_ project: Project, _ run: DestinationRun, code: Int32) {
        guard code == 3 || code == 5 else { return }
        notices.post(key: project.id + "|destino", project: project,
                     title: String(localized: "\(project.name): no compiló para \(run.destination.name)"),
                     detail: StackDestinationLauncher.exitMessage(code), severity: .error)
    }

    /// «Apunta a» in files mode: writes the destination into its files, no build.
    func point(_ project: Project, to d: Destination) {
        guard let p = destinations.profile(project.path), p.isConfirmed else { return }
        compile(project, CompileRequest(destination: d, files: p.devFiles, build: false))
    }

    /// «Instalar en las pocket conectadas»: `adb install -r` of the apk on every online device (never uninstalls).
    func installOnDevices(_ project: Project, apk: String) {
        guard let r = buildRunnable(project) else { return }
        let online = devices.online.map(\.serial)
        guard !online.isEmpty else { return }
        let cmd = online.map { s in
            "echo \(ProcessManager.q("→ \(s)")) && " + [Adb.path, "-s", s, "install", "-r", apk].map(ProcessManager.q).joined(separator: " ")
        }.joined(separator: " && ")
        runJob(r, title: String(localized: "Instalar \((apk as NSString).lastPathComponent) en los dispositivos conectados"), command: cmd)
    }
}
