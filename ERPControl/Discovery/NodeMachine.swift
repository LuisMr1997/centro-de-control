import Foundation

/// Node installs on this Mac (S47 A2): nvm, Volta, fnm, mise, asdf by folder (version = folder name, as nvm always was),
/// and loose binaries on PATH/Homebrew, which must answer `node -v` (a broken Homebrew node does not count).
nonisolated struct NodeMachine: Sendable {
    struct Install: Sendable, Equatable {
        let version: String
        let bin: String
        /// "nvm", "volta", "fnm", "mise", "asdf" or "path".
        var manager = "nvm"
        var major: Int? { Int(version.split(separator: ".").first ?? "") }
    }

    var installs: [Install]
    var hasNvm: Bool

    func majors(manager: String? = nil) -> [Int] {
        installs.filter { manager == nil || $0.manager == manager }.compactMap(\.major)
    }

    /// Highest install that satisfies `wanted` ("22", "16.16", "default"…).
    func best(_ wanted: String, manager: String? = nil) -> Install? {
        installs.filter { (manager == nil || $0.manager == manager) && SetupPlanner.matches($0.version, wanted) }
            .max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
    }

    static func scan(home: String, pathDirs: [String]) -> NodeMachine {
        let fm = FileManager.default
        var out: [Install] = []
        var seen = Set<String>()
        func real(_ bin: String) -> String { URL(fileURLWithPath: bin + "/node").resolvingSymlinksInPath().path }
        func versions(_ dir: String, _ bin: String, _ manager: String) {
            for v in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted()
            where v.first.map({ $0.isNumber || $0 == "v" }) == true && v.contains(".") {
                let b = dir + "/" + v + bin
                guard seen.insert(real(b)).inserted else { continue }
                out.append(Install(version: v.hasPrefix("v") ? String(v.dropFirst()) : v, bin: b, manager: manager))
            }
        }
        versions(home + "/.nvm/versions/node", "/bin", "nvm")
        versions(home + "/.volta/tools/image/node", "/bin", "volta")
        for d in [home + "/.local/share/fnm", home + "/Library/Application Support/fnm", home + "/.fnm"] {
            versions(d + "/node-versions", "/installation/bin", "fnm")
        }
        versions(home + "/.local/share/mise/installs/node", "/bin", "mise")
        versions(home + "/.asdf/installs/nodejs", "/bin", "asdf")
        for dir in pathDirs where fm.isExecutableFile(atPath: dir + "/node") {
            guard !seen.contains(real(dir)), let v = version(of: dir + "/node") else { continue }
            seen.insert(real(dir))
            out.append(Install(version: v, bin: dir, manager: "path"))
        }
        return NodeMachine(installs: out, hasNvm: fm.fileExists(atPath: home + "/.nvm/nvm.sh"))
    }

    /// This Mac: the user's home, PATH of the launched processes and the Homebrew places (cached 60 s).
    static var current: NodeMachine {
        cache.value {
            let path = (Shell.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            var dirs: [String] = []
            for d in path + ["/opt/homebrew/bin", "/usr/local/bin"] where !dirs.contains(d) { dirs.append(d) }
            return scan(home: NSHomeDirectory(), pathDirs: dirs)
        }
    }

    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: (machine: NodeMachine, at: Date)?
        func value(_ make: () -> NodeMachine) -> NodeMachine {
            lock.lock(); defer { lock.unlock() }
            if let s = stored, Date().timeIntervalSince(s.at) < 60 { return s.machine }
            let m = make()
            stored = (m, Date())
            return m
        }
    }

    /// `node -v` of a loose binary ("v24.1.0" -> "24.1.0"); nil when it does not run (missing dylib, wrong arch…).
    private static func version(of node: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: node)
        p.arguments = ["-v"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let deadline = Date().addingTimeInterval(3)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if p.isRunning { p.terminate(); return nil }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.terminationStatus == 0, out.range(of: #"^v\d+\.\d+\.\d+$"#, options: .regularExpression) != nil else { return nil }
        return String(out.dropFirst())
    }
}
