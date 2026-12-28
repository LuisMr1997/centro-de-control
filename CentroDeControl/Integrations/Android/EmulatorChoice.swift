import Foundation

/// S50: what an emulator is doing right now, as read from adb (read-only).
nonisolated struct EmulatorProbe: Equatable, Sendable {
    let serial: String
    let online: Bool
    let isEmulator: Bool
    /// AVD it runs (nil = unknown or a real device).
    let avd: String?
    /// Package of the activity in front (topResumedActivity); nil = unknown.
    let foreground: String?
    /// adb model, used when the AVD name is unknown.
    var model: String = ""
    /// Package of the device's HOME activity (its launcher); nil = unknown.
    var home: String? = nil

    var label: String { (avd ?? (model.isEmpty ? serial : model)).replacingOccurrences(of: "_", with: " ") }
}

/// S50 a: which device a project's app goes to when the selected emulator is busy with another project's app.
/// A real device is never busy (it was plugged in on purpose); an emulator is busy when the app in front belongs
/// neither to the project nor to the system (launcher, systemui, settings).
nonisolated enum EmulatorChoice: Equatable, Sendable {
    /// The selected device is fine (free emulator, a real device, or nothing to decide).
    case keep
    /// Another online emulator is free.
    case switchTo(serial: String, label: String, busy: Busy)
    /// No free online emulator: boot an AVD that is not running on its own port.
    case boot(avd: String, port: Int, busy: Busy)
    /// Nothing free: stay on the busy one and say why.
    case noneFree(busy: Busy, reason: Reason)

    struct Busy: Equatable, Sendable {
        let serial: String
        let label: String
        let package: String
    }

    enum Reason: Equatable, Sendable { case noAVD, noPort }

    static let ports = stride(from: 5554, through: 5584, by: 2)

    static func decide(selected: String?, devices: [EmulatorProbe], own: Set<String>, avds: [String],
                       runningAVDs: Set<String>, usedPorts: Set<Int>) -> EmulatorChoice {
        guard let current = devices.first(where: { $0.serial == selected }), current.online, isBusy(current, own: own),
              let pkg = current.foreground else { return .keep }
        let busy = Busy(serial: current.serial, label: current.label, package: pkg)
        if let free = devices.first(where: { $0.serial != current.serial && $0.online && $0.isEmulator && !isBusy($0, own: own) }) {
            return .switchTo(serial: free.serial, label: free.label, busy: busy)
        }
        let running = runningAVDs.union(devices.compactMap(\.avd))
        guard let avd = avds.first(where: { !running.contains($0) }) else { return .noneFree(busy: busy, reason: .noAVD) }
        let used = usedPorts.union(devices.compactMap { d in d.isEmulator ? Int(d.serial.dropFirst("emulator-".count)) : nil })
        guard let port = freePort(used: used) else { return .noneFree(busy: busy, reason: .noPort) }
        return .boot(avd: avd, port: port, busy: busy)
    }

    static func isBusy(_ d: EmulatorProbe, own: Set<String>) -> Bool {
        guard d.isEmulator, let pkg = d.foreground else { return false }
        // m7: an applicationIdSuffix build (`com.crt_app.debug`) is the project's own app too
        let mine = own.contains { pkg == $0 || pkg.hasPrefix($0 + ".") }
        return !mine && !DeviceBusy.isSystem(pkg, home: d.home)
    }

    /// First even console port 5554-5584 whose pair (port, port+1) nobody uses.
    static func freePort(used: Set<Int>) -> Int? {
        ports.first { !used.contains($0) && !used.contains($0 + 1) }
    }

    // MARK: Booting an AVD (B1, m3)

    /// How the boot Job ended, read from its [JobEnd].
    enum BootOutcome: Equatable, Sendable { case ready, timeout, exit(Int32), cancelled, notStarted }

    /// Exit code of [bootCommand] when the AVD did not finish booting in time (as `timeout(1)`).
    static let bootTimeoutCode: Int32 = 124

    static func bootOutcome(_ end: JobEnd) -> BootOutcome {
        guard let code = end.code else { return .notStarted }
        if end.cancelled { return .cancelled }
        switch code {
        case 0: return .ready
        case bootTimeoutCode: return .timeout
        default: return .exit(code)
        }
    }

    /// Note of the panel and whether the bell rings once the boot ended. On failure the app stays on the busy
    /// emulator, so the bell explains it and the note never says the AVD started.
    static func afterBoot(_ outcome: BootOutcome, avd: String, busy b: Busy) -> (note: String?, bell: Bool) {
        let name = avd.replacingOccurrences(of: "_", with: " ")
        let cause: String
        switch outcome {
        case .ready:
            return (String(localized: "\(b.label) estaba ocupado por \(b.package): se arrancó \(name)"), false)
        case .timeout: cause = String(localized: "no terminó de arrancar en 180 s")
        case .exit(let code): cause = String(localized: "el arranque terminó con código \(Int(code))")
        case .cancelled: cause = String(localized: "se canceló el arranque")
        case .notStarted: cause = String(localized: "otra acción del proyecto estaba en curso")
        }
        return (String(localized: "\(name) no arrancó (\(cause)): se usó \(b.label), ocupado por \(b.package)"), true)
    }

    /// Script of the boot Job: the emulator detached (nohup, stdin from /dev/null) and a wait for
    /// `sys.boot_completed` of up to 180 s. Every value that comes from outside is single-quoted ([ProcessManager.q]).
    static func bootCommand(emulator: String, adb: String, avd: String, port: Int, logDir: String) -> String {
        let q = ProcessManager.q
        let serial = "emulator-\(port)"
        let log = logDir + "/\(avd)-\(port).log"
        let adbCmd = q(adb) + " -s " + serial
        return """
        echo '== Arrancando' \(q(avd)) 'en \(serial)'
        mkdir -p \(q(logDir)) || exit 1
        nohup \(q(emulator)) -avd \(q(avd)) -port \(port) >> \(q(log)) 2>&1 < /dev/null &
        echo "pid $!" '· log' \(q(log))
        for i in $(seq 1 90); do
          if [ "$(\(adbCmd) shell getprop sys.boot_completed 2>/dev/null | tr -d '\\r')" = 1 ]; then echo '== Listo: \(serial)'; exit 0; fi
          sleep 2
        done
        echo '== No terminó de arrancar en 180 s:' \(q(avd)) '· log' \(q(log))
        exit \(bootTimeoutCode)
        """
    }

    /// S50 e: the line the panel shows (nil = nothing to explain).
    var note: String? {
        switch self {
        case .keep:
            return nil
        case .switchTo(_, let label, let b):
            return String(localized: "\(b.label) estaba ocupado por \(b.package): se usó \(label)")
        case .boot(let avd, _, let b):
            return String(localized: "\(b.label) estaba ocupado por \(b.package): arrancando \(avd.replacingOccurrences(of: "_", with: " "))…")
        case .noneFree(let b, let reason):
            let why = reason == .noAVD ? String(localized: "todos los AVD ya están corriendo")
                                       : String(localized: "no queda un puerto libre entre 5554 y 5584")
            return String(localized: "\(b.label) está ocupado por \(b.package) y no hay otro emulador libre (\(why)): se usó igual")
        }
    }
}

/// S50: pure readings of adb / ps output and the busy rule's inputs.
nonisolated enum DeviceBusy {
    static let expoGo = "host.exp.exponent"

    /// System UI that can sit over (or instead of) any app: launchers by exact id, system UI, settings, permission
    /// and install dialogs, the resolver. Anything else counts as an app, whatever its name says.
    static let systemPackages: Set<String> = [
        "android", "com.android.systemui", "com.android.settings",
        "com.google.android.permissioncontroller", "com.android.permissioncontroller",
        "com.google.android.packageinstaller", "com.android.packageinstaller",
        "com.google.android.apps.nexuslauncher", "com.android.launcher3", "com.android.launcher",
        "com.google.android.apps.pixel.launcher", "com.sec.android.app.launcher", "com.miui.home",
        "com.huawei.android.launcher", "com.zebra.mxlauncher",
    ]

    /// [home] = the device's HOME package (any vendor launcher), read with [homePackage].
    static func isSystem(_ package: String, home: String? = nil) -> Bool {
        systemPackages.contains(package) || package == home
    }

    /// Package of the HOME activity from `cmd package resolve-activity --brief -a MAIN -c HOME` (last `pkg/Activity` line).
    static func homePackage(resolve: String) -> String? {
        resolve.split(whereSeparator: \.isNewline).last { $0.contains("/") && !$0.contains(" ") }
            .map { String($0.split(separator: "/")[0]) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Package of `topResumedActivity=ActivityRecord{… u0 pkg/.Activity t12}` (or the older `mResumedActivity`).
    static func foregroundPackage(dumpsys: String) -> String? {
        let lines = dumpsys.split(whereSeparator: \.isNewline)
        let line = lines.first { $0.contains("topResumedActivity") } ?? lines.first { $0.contains("mResumedActivity") }
        guard let line else { return nil }
        return line.split(separator: " ").first { $0.contains("/") }
            .map { String($0.split(separator: "/")[0]) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Console port -> AVD of every running emulator, from `ps -axo command=` (`-avd X` / `@X`, `-port N`, default 5554).
    static func runningEmulators(ps: String) -> [Int: String] {
        var out: [Int: String] = [:]
        for line in ps.split(whereSeparator: \.isNewline) {
            let args = line.split(separator: " ").map(String.init)
            guard let exe = args.first, exe.hasSuffix("/emulator") || exe.contains("qemu-system") || exe == "emulator" else { continue }
            var avd: String?
            var port = 5554
            for (i, a) in args.enumerated() {
                if a == "-avd", i + 1 < args.count { avd = args[i + 1] }
                if a.hasPrefix("@"), a.count > 1 { avd = String(a.dropFirst()) }
                if a == "-port", i + 1 < args.count, let p = Int(args[i + 1]) { port = p }
            }
            // the `emulator` wrapper and its qemu child carry the same arguments
            if let avd { out[port] = avd }
        }
        return out
    }

    /// Listening TCP ports from `lsof -nP -iTCP:<range> -sTCP:LISTEN -Fn` (IPv4 and IPv6 lines alike).
    static func listeningPorts(lsof: String) -> Set<Int> {
        Set(lsof.split(whereSeparator: \.isNewline).compactMap { line in
            line.hasPrefix("n") ? line.split(separator: ":").last.flatMap { Int($0) } : nil
        })
    }

    /// Packages that count as the project's own app (Expo Go only for an Expo Go based project).
    static func ownPackages(package: String?, expoGo: Bool) -> Set<String> {
        var out = Set([package].compactMap { $0 })
        if expoGo { out.insert(Self.expoGo) }
        return out
    }

    /// An Expo project runs in Expo Go when it has no native android/ folder and no expo-dev-client.
    static func usesExpoGo(framework: String, dependencies: Set<String>, hasAndroidFolder: Bool) -> Bool {
        framework == "expo" && !hasAndroidFolder && !dependencies.contains("expo-dev-client")
    }
}

/// S50 b: the device each project used last, kept apart from the global selection.
nonisolated enum ProjectDeviceMemory {
    static let key = "projectDevices"

    /// The remembered serial of this project when it is online now.
    static func restore(remembered: [String: String], project: String, online: [String]) -> String? {
        remembered[project].flatMap { online.contains($0) ? $0 : nil }
    }

    static func remember(_ serial: String, project: String, in map: [String: String]) -> [String: String] {
        var out = map
        out[project] = serial
        return out
    }
}

/// S50: the inputs of [EmulatorChoice.decide] read from this Mac (adb + ps, read-only). Call off the main actor.
nonisolated struct EmulatorSnapshot: Sendable {
    let devices: [EmulatorProbe]
    let avds: [String]
    let runningAVDs: Set<String>
    let usedPorts: Set<Int>

    static func read(_ list: [AndroidDevice]) -> EmulatorSnapshot {
        let running = DeviceBusy.runningEmulators(ps: MachinePaths.run("/bin/ps", ["-axo", "command="]) ?? "")
        let probes = list.map { d -> EmulatorProbe in
            let online = d.state == "device"
            let port = Int(d.serial.dropFirst("emulator-".count))
            // only an online emulator is asked what it shows (and its HOME): a real device is never busy
            let ask = online && d.isEmulator
            return EmulatorProbe(serial: d.serial, online: online, isEmulator: d.isEmulator,
                                 avd: port.flatMap { running[$0] }, foreground: ask ? Adb.foreground(serial: d.serial) : nil,
                                 model: d.model, home: ask ? Adb.home(serial: d.serial) : nil)
        }
        var used = Set<Int>()
        for port in Array(running.keys) + list.compactMap({ $0.isEmulator ? Int($0.serial.dropFirst("emulator-".count)) : nil }) {
            used.insert(port)
            used.insert(port + 1)
        }
        // a console port taken by anything else (either IP stack) cannot host a new emulator
        used.formUnion(DeviceBusy.listeningPorts(lsof: MachinePaths.run("/usr/sbin/lsof", ["-nP", "-iTCP:5554-5585", "-sTCP:LISTEN", "-Fn"]) ?? ""))
        return EmulatorSnapshot(devices: probes, avds: Adb.avds(), runningAVDs: Set(running.values), usedPorts: used)
    }
}
