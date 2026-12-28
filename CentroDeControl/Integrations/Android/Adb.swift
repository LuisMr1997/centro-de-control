import Foundation

nonisolated enum Adb {
    /// Detected SDK; when there is none, the place Android Studio would install it.
    static let sdk = MachinePaths.androidSDK ?? NSHomeDirectory() + "/Library/Android/sdk"
    static let path: String = {
        let candidates = [sdk + "/platform-tools/adb", NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb", "/opt/homebrew/bin/adb"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "adb"
    }()
    static var javaHome17: String { MachinePaths.jdk(17) ?? MachinePaths.jdk(21) ?? "" }
    static var javaHome11: String { MachinePaths.jdk(11) ?? MachinePaths.jdk(17) ?? "" }

    /// Synchronous adb call (use off the main actor).
    static func run(_ args: [String], timeout: Double = 5) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    /// Arguments of `adb -s <serial> shell <words>`. adb joins the words with spaces and the device's shell parses them
    /// again, so each one is quoted for that shell (an application id comes from the repository, S15).
    static func shellArgs(_ serial: String, _ words: [String]) -> [String] {
        ["-s", serial, "shell"] + words.map(ProcessManager.q)
    }

    /// Opens an app as its icon in the device's launcher does.
    static func openArgs(_ pkg: String, serial: String) -> [String] {
        shellArgs(serial, ["monkey", "-p", pkg, "-c", "android.intent.category.LAUNCHER", "1"])
    }

    /// The same as one command of this Mac's shell.
    static func openCommand(_ pkg: String, serial: String, adb: String = path) -> String {
        ([adb] + openArgs(pkg, serial: serial)).map(ProcessManager.q).joined(separator: " ") + " >/dev/null && echo 'App abierta'"
    }

    /// S37: `adb reverse --list` -> device port -> this Mac's port.
    static func reverseMap(_ output: String) -> [Int: Int] {
        var out: [Int: Int] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let tcp = line.split(separator: " ").filter { $0.hasPrefix("tcp:") }.compactMap { Int($0.dropFirst(4)) }
            if tcp.count == 2 { out[tcp[0]] = tcp[1] }
        }
        return out
    }

    static func devices() -> [AndroidDevice] {
        run(["devices", "-l"]).split(separator: "\n").dropFirst().compactMap { line in
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2 else { return nil }
            let model = parts.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) } ?? String(parts[0])
            return AndroidDevice(serial: String(parts[0]), state: String(parts[1]), model: model)
        }
    }

    /// S50: the SDK's emulator binary (nil = the SDK has no emulator package).
    static var emulatorPath: String? {
        let p = sdk + "/emulator/emulator"
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    /// S50: AVDs of this Mac (`emulator -list-avds`), in its order.
    static func avds() -> [String] {
        guard let emu = emulatorPath, let out = MachinePaths.run(emu, ["-list-avds"]) else { return [] }
        // the binary also prints INFO/WARNING lines on some versions
        return out.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains(" ") && !$0.hasPrefix("INFO") }
    }

    /// S50: package of the activity in front (read-only dumpsys).
    static func foreground(serial: String) -> String? {
        DeviceBusy.foregroundPackage(dumpsys: run(["-s", serial, "shell", "dumpsys activity activities | grep -E 'topResumedActivity|mResumedActivity'"]))
    }

    /// S50: package of the HOME activity (the launcher of this device, read-only).
    static func home(serial: String) -> String? {
        DeviceBusy.homePackage(resolve: run(["-s", serial, "shell", "cmd", "package", "resolve-activity", "--brief",
                                             "-a", "android.intent.action.MAIN", "-c", "android.intent.category.HOME"]))
    }

    static func pidof(_ pkg: String, serial: String) -> Int? {
        Int(run(shellArgs(serial, ["pidof", pkg])).split(separator: " ").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }

    /// True when the device already forwards its `device` port to the Mac's `host` port.
    static func hasReverse(serial: String, device: Int, host: Int) -> Bool {
        run(["-s", serial, "reverse", "--list"]).contains("tcp:\(device) tcp:\(host)")
    }

    /// Only debuggable builds let `run-as` read their data (needed for a backup before uninstalling).
    static func isDebuggable(_ pkg: String, serial: String) -> Bool {
        run(shellArgs(serial, ["dumpsys", "package", pkg])).contains("DEBUGGABLE")
    }

    /// Environment Gradle needs on this Mac (the repos are configured on Windows).
    static func gradleEnv(serial: String?, legacy: Bool) -> [String: String] {
        var env = ["ANDROID_HOME": sdk, "ANDROID_SDK_ROOT": sdk]
        let java = legacy ? javaHome11 : javaHome17
        if !java.isEmpty { env["JAVA_HOME"] = java }
        if let serial { env["ANDROID_SERIAL"] = serial }
        return env
    }
}
