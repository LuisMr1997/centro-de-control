import Foundation

/// Android apps on the selected device, and the repo launchers (run.sh, run-emulator.sh) that drive them.
extension Workspace {
    func logcat(for r: Runnable) -> LogcatSession? {
        r.androidPackage.flatMap(devices.logcat(package:))
    }

    /// S31: [destination] = build with that destination's -P flags (as «Compilar para…»); nil = as the code is.
    func buildAndInstall(_ r: Runnable, thenOpen: Bool = false, destination: Destination? = nil) {
        guard case .android(_, _, let legacy) = r.kind, let cmd = installCommand(r, thenOpen: thenOpen, destination: destination) else { return }
        let target = devices.selected?.model ?? String(localized: "dispositivo")
        let title: String
        if let destination {
            title = String(localized: "Compilar e instalar \(r.name) para \(destination.name) en \(target)")
            rememberInstallDestination(r, destination)
        } else {
            title = thenOpen ? String(localized: "Ejecutar \(r.name) en \(target)") : String(localized: "Compilar e instalar \(r.name) en \(target)")
        }
        runJob(r, title: title, command: cmd, env: Adb.gradleEnv(serial: devices.selectedSerial, legacy: legacy))
    }

    /// S31: destinations «Compilar e instalar» offers for this app (empty = setup not confirmed).
    func installChoices(_ r: Runnable) -> [Destination] {
        guard let project = androidProject(r), let p = destinations.profile(project.path), case .gradle = p.mode else { return [] }
        return AndroidDestinationBuild.installChoices(p.destinations, store: p.store, configMatch: p.configMatch?.id)
    }

    /// S31: what the code points to now, for the dialog («como está el código»).
    func codeDestination(_ r: Runnable) -> Destination? {
        androidProject(r).flatMap { destinations.profile($0.path)?.configMatch }
    }

    private func androidProject(_ r: Runnable) -> Project? {
        projects.first { $0.runnables.contains { $0.id == r.id } }
    }

    private func rememberInstallDestination(_ r: Runnable, _ d: Destination) {
        guard let project = androidProject(r), let p = destinations.profile(project.path), p.isConfirmed else { return }
        var store = p.store
        store.lastUsed = d.id
        destinations.save(store, bindings: p.bindings)
    }

    private func installCommand(_ r: Runnable, thenOpen: Bool, destination: Destination?) -> String? {
        guard case .android(_, _, let legacy) = r.kind else { return nil }
        var flags: [String] = []
        if let destination, let project = androidProject(r), let p = destinations.profile(project.path) {
            let secrets = DestinationSecrets.secrets(project: project.path, destination: destination.id)
            flags = AndroidDestinationBuild.flags(ConfigWriter.plan(p.writableBindings, destination: destination, secrets: secrets))
        }
        var cmd = AndroidDestinationBuild.installCommand(root: r.path, legacy: legacy, flags: flags)
        if thenOpen, let pkg = r.androidPackage, let serial = devices.selectedSerial {
            cmd += " && " + Adb.openCommand(pkg, serial: serial)
        }
        return cmd
    }

    /// The last install failed because the device holds the app signed with another key (built on another machine).
    func hasSignatureConflict(_ r: Runnable) -> Bool {
        guard let j = jobs[r.id], !j.running, !j.succeeded else { return false }
        return j.buffer.lines.contains { $0.contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE") }
    }

    /// Where the app data of a device is saved before an uninstall.
    static var deviceBackupDir: String {
        NSHomeDirectory() + "/Library/Application Support/ERPControl/device-backups"
    }

    /// Backs up the app data (debuggable builds), uninstalls the foreign-signed app, installs this build and opens it.
    func reinstallReplacingForeignApp(_ r: Runnable) {
        guard case .android(_, _, let legacy) = r.kind, let pkg = r.androidPackage, let serial = devices.selectedSerial,
              let install = installCommand(r, thenOpen: true, destination: nil) else { return }
        let target = devices.selected?.model ?? String(localized: "dispositivo")
        Task {
            let debuggable = await Task.detached { Adb.isDebuggable(pkg, serial: serial) }.value
            let uninstall = Self.uninstallCommand(pkg, serial: serial, backupDir: debuggable ? Self.deviceBackupDir : nil)
            runJob(r, title: String(localized: "Reinstalar \(r.name) en \(target)"), command: uninstall + " && " + install,
                   env: Adb.gradleEnv(serial: serial, legacy: legacy))
        }
    }

    /// Uninstalls the app after saving its data into `backupDir` (nil = its data cannot be read).
    nonisolated static func uninstallCommand(_ pkg: String, serial: String, backupDir: String?, adb path: String = Adb.path) -> String {
        let q = ProcessManager.q
        let adb = q(path) + " -s " + q(serial)
        var steps: [String] = []
        if let backupDir {
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            let file = "\(backupDir)/\(pkg)-\(serial)-\(f.string(from: Date())).tar"
            steps.append("mkdir -p \(q(backupDir))")
            // quoted twice: exec-out hands the line to the device's shell
            steps.append("echo 'Respaldando datos de la app…' && \(adb) exec-out run-as \(q(q(pkg))) tar cf - . > \(q(file))")
            // an empty or tiny file means run-as failed: never uninstall without the backup
            steps.append("test $(wc -c < \(q(file))) -gt 1024 && echo 'Copia:' \(q(file))")
        } else {
            steps.append("echo 'La app instalada no es debuggable: no se puede respaldar su contenido'")
        }
        steps.append("\(adb) uninstall \(q(pkg))")
        return steps.joined(separator: " && ")
    }

    /// S35: asks the selected device whether it reaches each destination «Compilar e instalar» offers.
    func refreshDeviceReach(_ r: Runnable) async {
        await devices.refreshReach(installChoices(r).compactMap { $0.value(.devServer) })
    }

    /// Packages of every native Android app found (the installed apk of each is read from the devices, S32).
    var androidPackages: Set<String> {
        Set(projects.flatMap(\.runnables).compactMap { r -> String? in
            if case .android(let id, _, _) = r.kind { id } else { nil }
        })
    }

    /// S46: «Ejecutar» = open the installed app when it already points to the destination picked in «Apunta a»;
    /// otherwise build for that destination, install and open (`confirmSwitch` asks first when another one is installed; nil = open what is installed).
    func runAndroid(_ r: Runnable, confirmSwitch: ((Destination) -> Void)? = nil) {
        guard let pkg = r.androidPackage, let serial = devices.selectedSerial else { return }
        Task {
            let installed = await Task.detached { Adb.run(Adb.shellArgs(serial, ["pm", "path", pkg])).contains("package:") }.value
            switch AndroidDestinationBuild.runAction(run: runDestination(r), installed: installed, installedFor: installedDestination(r, serial: serial)) {
            case .open: openApp(r)
            case .install(let d): buildAndInstall(r, thenOpen: true, destination: d)
            case .switchTo(let d): if let confirmSwitch { confirmSwitch(d) } else { openApp(r) }
            }
        }
    }

    /// S46: destination picked in «Apunta a» for this app (nil = as the code is).
    func runDestination(_ r: Runnable) -> Destination? {
        guard let project = androidProject(r), let p = destinations.profile(project.path), case .gradle = p.mode else { return nil }
        return AndroidDestinationBuild.runDestination(p.destinations, store: p.store)
    }

    /// S46: destination the apk installed on that device points to (nil = unknown or values of its own).
    func installedDestination(_ r: Runnable, serial: String) -> Destination? {
        guard let project = androidProject(r), let p = destinations.profile(project.path),
              let app = devices.installedApps(of: project).first(where: { $0.serial == serial }) else { return nil }
        return DestinationScan.installedTarget(app.inspection, profile: p).destination
    }

    /// S46: «Apunta a» of a device app picks where «Ejecutar» and «Compilar e instalar» point; the code is untouched.
    func setRunDestination(_ project: Project, _ d: Destination) {
        guard let p = destinations.profile(project.path), p.isConfirmed else { return }
        var store = p.store
        store.lastUsed = d.id
        destinations.save(store, bindings: p.bindings)
    }

    func runLauncher(_ r: Runnable, script: String, args: [String] = [], env: [String: String] = [:]) {
        let cmd = "bash " + ([script] + args).map(ProcessManager.q).joined(separator: " ")
        runJob(r, title: "\((script as NSString).lastPathComponent) \(args.joined(separator: " "))", command: cmd, env: env)
    }

    func openApp(_ r: Runnable) {
        guard let pkg = r.androidPackage, let serial = devices.selectedSerial else { return }
        touch(r)
        Task.detached { _ = Adb.run(Adb.openArgs(pkg, serial: serial)) }
    }

    func stopApp(_ r: Runnable) {
        guard let pkg = r.androidPackage, let serial = devices.selectedSerial else { return }
        devices.clearLogcat(serial: serial, package: pkg)   // a closed app leaves no logcat behind
        Task.detached { _ = Adb.run(Adb.shellArgs(serial, ["am", "force-stop", pkg])) }
    }
}
