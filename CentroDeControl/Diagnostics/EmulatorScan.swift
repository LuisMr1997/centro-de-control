import Foundation

/// `--emulator-scan <repo> [serial]` (S50): what «Ejecutar» of a device app would do with the emulators of this Mac
/// right now — app in front of each device, busy or free for this project, AVDs and ports — read-only (adb dumpsys,
/// ps, `emulator -list-avds`): nothing is booted, installed or selected.
nonisolated enum EmulatorScan {
    static func run(_ args: [String]) -> Int32 {
        guard let path = args.first else { print("uso: --emulator-scan <repo> [serial]"); return 2 }
        let repo = (path as NSString).standardizingPath
        let p = ProjectScanner.project(at: repo, env: (repo as NSString).deletingLastPathComponent, group: "-")
        guard let r = p.runnables.first(where: { r in
            if case .mobileJS = r.kind { return true }
            return r.androidPackage != nil
        }) else {
            print("EMULADOR \(p.name): sin app de dispositivo"); return 1
        }
        var own = Set([r.androidPackage].compactMap { $0 })
        if case .mobileJS(let fw, let pkg, _) = r.kind {
            let json = (try? Data(contentsOf: URL(fileURLWithPath: r.path + "/package.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let deps = Set((json["dependencies"] as? [String: Any] ?? [:]).keys).union((json["devDependencies"] as? [String: Any] ?? [:]).keys)
            let expoGo = DeviceBusy.usesExpoGo(framework: fw, dependencies: deps, hasAndroidFolder: FileManager.default.fileExists(atPath: r.path + "/android"))
            own = DeviceBusy.ownPackages(package: pkg, expoGo: expoGo)
        }
        let snap = EmulatorSnapshot.read(Adb.devices())
        let selected = args.dropFirst().first ?? UserDefaults.standard.string(forKey: "deviceSerial")
        print("PROYECTO \(p.name) · \(r.kindLabel) · propios \(own.sorted())")
        for d in snap.devices {
            let state = !d.isEmulator ? "físico (nunca ocupado)" : EmulatorChoice.isBusy(d, own: own) ? "OCUPADO" : "libre"
            print("DISPOSITIVO \(d.serial) · \(d.label) · \(d.online ? "en línea" : "fuera de línea") · frente \(d.foreground ?? "-") · \(state)")
        }
        print("AVD \(snap.avds) · corriendo \(snap.runningAVDs.sorted()) · puertos usados \(snap.usedPorts.sorted())")
        let choice = EmulatorChoice.decide(selected: selected, devices: snap.devices, own: own, avds: snap.avds,
                                           runningAVDs: snap.runningAVDs, usedPorts: snap.usedPorts)
        print("ELEGIDO \(selected ?? "-") -> \(choice)")
        print("NOTA \(choice.note ?? "-")")
        return 0
    }
}
