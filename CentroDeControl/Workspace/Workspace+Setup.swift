import Foundation

/// The setup modal queue (S17): new projects found by the scan, or opened by hand.
extension Workspace {
    /// A repo that was not there before (cloned or copied in) goes to the setup modal. A clone still in progress
    /// (no .git/index yet) waits for the next scan; the first scan ever only records what exists.
    func detectNew(_ found: [Project]) {
        let ready = found.filter { FileManager.default.fileExists(atPath: $0.path + "/.git/index") }
        if !knownProjects.isEmpty {
            for p in ready where !knownProjects.contains(p.id) && !p.runnables.isEmpty && !setupQueue.contains(p.id) {
                setupQueue.append(p.id)
            }
        }
        let before = knownProjects.count
        knownProjects.formUnion(ready.map(\.id))
        if knownProjects.count != before { UserDefaults.standard.set(Array(knownProjects), forKey: "knownProjects") }
    }

    /// Opens the setup modal for a project by hand.
    func prepare(_ p: Project) {
        setupQueue.removeAll { $0 == p.id }
        setupQueue.insert(p.id, at: 0)
    }

    /// The project's usual start action (last step of the setup modal).
    func launchDefault(_ p: Project) {
        guard let r = p.runnables.first else { return }
        switch r.kind {
        case .stack(_, let g): stack.start(stack.services(of: g).map(\.key), build: true)
        case .web(_, let scripts): launch(r, script: scripts.first ?? "dev")
        case .script(let path):
            if launchers[r.id] != nil { startServices(r, serviceSelection(r)) }
            else { launchDetached(r, command: "exec bash " + ProcessManager.q(path)) }
        case .recipe(let id):
            if let recipe = RecipeCatalog.shared.recipe(id), let cmd = RecipeEngine.launchCommand(recipe, r.path) { launchDetached(r, command: cmd) }
        case .mobileJS(_, _, let launcher?):
            // S50 m1: same free-emulator check as the panel; DEVICE is read after it
            withFreeDevice(r) { [self] in
                runLauncher(r, script: launcher, env: devices.selectedSerial.map { ["NO_LOG_WINDOW": "1", "DEVICE": $0] } ?? ["NO_LOG_WINDOW": "1"])
            }
        case .mobileJS: if let cmd = WebCommand.metro(for: r) { launchDetached(r, command: cmd); withFreeDevice(r) {} }
        case .android: withFreeDevice(r) { [self] in runAndroid(r) }
        case .compose(let f): runJob(r, title: "docker compose up -d", command: Compose.command(f, "up -d"))
        }
        reveal(project: p.id)
    }
}
