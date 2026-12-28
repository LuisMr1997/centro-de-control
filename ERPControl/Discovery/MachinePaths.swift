import Foundation

/// Where this Mac keeps the tools the app needs; nothing hard-coded to one machine (S19).
nonisolated enum MachinePaths {
    /// Android SDK: the env vars of the user's shell, then the usual install places (Android Studio, Homebrew).
    static let androidSDK: String? = {
        let h = NSHomeDirectory()
        let env = ProcessInfo.processInfo.environment
        let usual = [env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"], h + "/Library/Android/sdk", "/opt/homebrew/share/android-commandlinetools",
                     "/usr/local/share/android-commandlinetools", "/opt/homebrew/share/android-sdk", "/usr/local/share/android-sdk"]
        func ok(_ p: String?) -> Bool { p.map { FileManager.default.isExecutableFile(atPath: $0 + "/platform-tools/adb") } ?? false }
        // the shell's ANDROID_HOME (a custom place) costs a login shell: only when the usual places are empty
        return usual.first(where: ok) ?? [DevTools.loginEnv("ANDROID_HOME"), DevTools.loginEnv("ANDROID_SDK_ROOT")].first(where: ok) ?? nil
    }()

    /// JAVA_HOME of a JDK with that major version: /usr/libexec/java_home, Homebrew, SDKMAN, mise,
    /// ~/Library/Java and Android Studio's bundled runtime.
    static func jdk(_ major: Int) -> String? {
        if let cached = jdkCache.value(major) { return cached.isEmpty ? nil : cached }
        let found = findJDK(major)
        jdkCache.set(major, found ?? "")
        return found
    }

    private static let jdkCache = Cache()

    private static func findJDK(_ major: Int) -> String? {
        let fm = FileManager.default
        let h = NSHomeDirectory()
        func homes(in dir: String, suffix: String = "") -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted(by: >).map { dir + "/" + $0 + suffix }
        }
        var candidates: [String] = []
        if let out = run("/usr/libexec/java_home", ["-v", String(major)]) { candidates.append(out) }
        for prefix in ["/opt/homebrew", "/usr/local"] {
            candidates.append("\(prefix)/opt/openjdk@\(major)/libexec/openjdk.jdk/Contents/Home")
            candidates.append("\(prefix)/opt/openjdk/libexec/openjdk.jdk/Contents/Home")
        }
        candidates += homes(in: h + "/.sdkman/candidates/java")
        candidates += homes(in: h + "/.local/share/mise/installs/java")
        candidates += homes(in: h + "/Library/Java/JavaVirtualMachines", suffix: "/Contents/Home")
        candidates += homes(in: "/Library/Java/JavaVirtualMachines", suffix: "/Contents/Home")
        candidates += ["/Applications/Android Studio.app/Contents/jbr/Contents/Home"]
        return candidates.first { majorVersion(of: $0) == major }
    }

    /// Major version from <home>/release (JAVA_VERSION="17.0.12" or "1.8.0_402").
    static func majorVersion(of home: String) -> Int? {
        guard let text = try? String(contentsOfFile: home + "/release", encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("JAVA_VERSION=") }) else { return nil }
        let v = line.dropFirst("JAVA_VERSION=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        let parts = v.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let first = parts.first else { return nil }
        return first == 1 ? parts.dropFirst().first : first
    }

    /// Folder that holds the user's projects: the usual names, picking the one with the most git repos; ~/Developer
    /// (the macOS convention) when none has any.
    static func detectProjectsHome(userHome h: String = NSHomeDirectory()) -> String {
        let names = ["Documents/DEV", "Developer", "dev", "Dev", "Projects", "projects", "Code", "code", "src", "workspace",
                     "Workspace", "repos", "Repos", "git", "GitHub", "Documents/GitHub", "Documents/Projects", "Documents/Code", "Sites"]
        let scored = names.map { h + "/" + $0 }.filter { isDir($0) }.map { ($0, gitRepos(in: $0, depth: 3)) }
        return scored.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0 ?? h + "/Developer"
    }

    private static func gitRepos(in dir: String, depth: Int) -> Int {
        guard depth > 0, let children = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return 0 }
        var n = 0
        for c in children where !c.hasPrefix(".") && c != "node_modules" && c != "Library" {
            let p = dir + "/" + c
            guard isDir(p) else { continue }
            n += isDir(p + "/.git") ? 1 : gitRepos(in: p, depth: depth - 1)
        }
        return n
    }

    private static func isDir(_ p: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }

    /// Trimmed stdout of a successful run; nil on failure or empty output.
    static func run(_ exe: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 && !s.isEmpty ? s : nil
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var map: [Int: String] = [:]
        func value(_ k: Int) -> String? { lock.lock(); defer { lock.unlock() }; return map[k] }
        func set(_ k: Int, _ v: String) { lock.lock(); map[k] = v; lock.unlock() }
    }
}
