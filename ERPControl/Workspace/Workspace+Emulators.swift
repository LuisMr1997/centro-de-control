import Foundation

/// S50: a device app goes to a free emulator. When the selected emulator shows another project's app, the action
/// runs on another free online emulator, or on an AVD booted for it; when nothing is free it stays and the bell says why.
extension Workspace {
    /// Packages that count as this runnable's own app on a device (Expo Go only for an Expo Go based project).
    func ownPackages(_ r: Runnable) -> Set<String> {
        guard case .mobileJS(let fw, let pkg, _) = r.kind else { return Set([r.androidPackage].compactMap { $0 }) }
        return DeviceBusy.ownPackages(package: pkg, expoGo: usesExpoGo(r, framework: fw))
    }

    func usesExpoGo(_ r: Runnable, framework: String) -> Bool {
        let json = (try? Data(contentsOf: URL(fileURLWithPath: r.path + "/package.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let deps = Set((json["dependencies"] as? [String: Any] ?? [:]).keys).union((json["devDependencies"] as? [String: Any] ?? [:]).keys)
        return DeviceBusy.usesExpoGo(framework: framework, dependencies: deps,
                                     hasAndroidFolder: FileManager.default.fileExists(atPath: r.path + "/android"))
    }

    /// Picks a free device for [r] (S50 a), remembers it for the project (S50 b), explains a change (S50 e), then
    /// runs [action]. Booting an AVD is a Job shown in «Actividad»; the action follows once it is up (or failed).
    func withFreeDevice(_ r: Runnable, then action: @escaping () -> Void) {
        guard let project = owner(r), jobs[r.id]?.running != true else { action(); return }
        let own = ownPackages(r)
        let list = devices.all
        Task {
            let snap = await Task.detached { EmulatorSnapshot.read(list) }.value
            let choice = EmulatorChoice.decide(selected: devices.selectedSerial, devices: snap.devices, own: own, avds: snap.avds,
                                               runningAVDs: snap.runningAVDs, usedPorts: snap.usedPorts)
            devices.setChoiceNote(choice.note, project: project.path)
            switch choice {
            case .keep:
                devices.select(devices.selectedSerial, project: project.path)
                action()
            case .switchTo(let serial, _, _):
                devices.select(serial, project: project.path)
                action()
            case .boot(let avd, let port, let busy):
                bootEmulator(r, avd: avd, port: port) { [self] end in
                    // B1: on any failure (timeout, exit, cancelled, not started) the busy emulator stays, and the
                    // note and the bell say what happened; m2: the action always runs, never silently dropped
                    let outcome = EmulatorChoice.bootOutcome(end)
                    let after = EmulatorChoice.afterBoot(outcome, avd: avd, busy: busy)
                    devices.setChoiceNote(after.note, project: project.path)
                    if after.bell {
                        notices.post(key: "emulator|\(project.path)", project: project,
                                     title: String(localized: "No arrancó el emulador para \(project.name)"),
                                     detail: after.note ?? "", severity: .warning)
                    }
                    Task {
                        await devices.refresh()
                        devices.select(outcome == .ready ? "emulator-\(port)" : busy.serial, project: project.path)
                        action()
                    }
                }
            case .noneFree:
                // blocking-ish: the app shares the emulator with another project's app
                notices.post(key: "emulator|\(project.path)", project: project, title: String(localized: "No hay emulador libre para \(project.name)"),
                             detail: choice.note ?? "", severity: .warning)
                action()
            }
        }
    }

    /// Boots [avd] detached on its own console port and waits up to 180 s for `sys.boot_completed`
    /// ([EmulatorChoice.bootCommand]). [done] always runs, also when the Job could not start.
    private func bootEmulator(_ r: Runnable, avd: String, port: Int, done: @escaping (JobEnd) -> Void) {
        guard let emulator = Adb.emulatorPath else { done(JobEnd(code: nil, cancelled: false)); return }
        let cmd = EmulatorChoice.bootCommand(emulator: emulator, adb: Adb.path, avd: avd, port: port,
                                             logDir: NSHomeDirectory() + "/Library/Logs/ERPControl/emulators")
        let serial = "emulator-\(port)"
        runJob(r, title: String(localized: "Arrancar emulador \(avd) en \(serial)"), command: cmd,
               env: ["ANDROID_HOME": Adb.sdk, "ANDROID_SDK_ROOT": Adb.sdk], onFinish: done)
    }

    /// S50 c: React Native / Expo without the repo launcher: `adb reverse tcp:8081`, install with Gradle when the
    /// package is missing on that device, then open the app (Expo Go based projects open Metro's URL in Expo Go).
    func openMobileApp(_ r: Runnable) {
        guard case .mobileJS(let fw, let pkg, _) = r.kind else { openApp(r); return }
        withFreeDevice(r) { [self] in
            guard let serial = devices.selectedSerial else { return }
            let expoGo = usesExpoGo(r, framework: fw)
            let gradlew = FileManager.default.fileExists(atPath: r.path + "/android/gradlew")
            Task {
                let (installed, abi) = await Task.detached { () -> (Bool, String) in
                    _ = Adb.run(["-s", serial, "reverse", "tcp:8081", "tcp:8081"])
                    let installed = pkg.map { Adb.run(Adb.shellArgs(serial, ["pm", "path", $0])).contains("package:") } ?? false
                    let abi = Adb.run(["-s", serial, "shell", "getprop", "ro.product.cpu.abi"]).trimmingCharacters(in: .whitespacesAndNewlines)
                    return (installed, abi)
                }.value
                if expoGo {
                    touch(r)
                    Task.detached {
                        _ = Adb.run(["-s", serial, "shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", "exp://127.0.0.1:8081", DeviceBusy.expoGo])
                    }
                } else if installed || !gradlew || pkg == nil {
                    openApp(r)
                } else {
                    installMobileApp(r, serial: serial, package: pkg ?? "", abi: abi)
                }
            }
        }
    }

    /// Gradle `:app:installDebug` of the RN/Expo native project on [serial] (only the device's ABI), then open.
    private func installMobileApp(_ r: Runnable, serial: String, package pkg: String, abi: String) {
        let flags = abi.isEmpty || abi.contains(" ") ? [] : ["-PreactNativeArchitectures=\(abi)"]
        let cmd = ProcessManager.nodePrelude(dir: r.path) + "cd android && "
            + AndroidDestinationBuild.installCommand(root: r.path + "/android", legacy: false, flags: flags)
            + " && " + Adb.openCommand(pkg, serial: serial)
        let target = devices.selected?.model ?? serial
        runJob(r, title: String(localized: "Compilar e instalar \(r.name) en \(target)"), command: cmd,
               env: Adb.gradleEnv(serial: serial, legacy: false))
    }
}
