import Foundation

nonisolated enum Compose {
    static var docker: String {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "docker"
    }

    /// Config files of every compose project that is up; nil when the Docker daemon is not running.
    static func running() -> Set<String>? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: docker)
        p.arguments = ["compose", "ls", "--format", "json"]
        p.environment = Shell.environment
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var files = Set<String>()
        for item in list where (item["Status"] as? String)?.contains("running") == true {
            for f in ((item["ConfigFiles"] as? String) ?? "").split(separator: ",") { files.insert(String(f)) }
        }
        return files
    }

    static func command(_ file: String, _ args: String) -> String {
        "\(ProcessManager.q(docker)) compose -f \(ProcessManager.q(file)) \(args)"
    }

    /// Follows the stack's logs into the app's log file (restarted after each `up`).
    static func followLogs(_ r: Runnable) {
        guard case .compose(let file) = r.kind else { return }
        let id = r.id + "#logs"
        if ProcessManager.pid(for: id) != nil { return }
        _ = try? ProcessManager.launch(id: id, command: "exec " + command(file, "logs -f --no-color --timestamps --tail 300"), cwd: r.path)
    }

    static func logPath(_ r: Runnable) -> String { ProcessManager.logPath(for: r.id + "#logs") }
}
