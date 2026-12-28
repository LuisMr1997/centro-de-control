import Foundation
import Darwin

/// Processes launched by the app: detached (they survive the app), output to a log file, pid on disk.
nonisolated enum ProcessManager {
    static let baseDir = NSString(string: "~/Library/Logs/ERPControl").expandingTildeInPath

    static func dir(for id: String) -> String {
        let slug = id.replacingOccurrences(of: NSHomeDirectory(), with: "")
            .map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "_" }.joined()
        return baseDir + "/" + slug.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }

    static func logPath(for id: String) -> String { dir(for: id) + "/output.log" }
    static func prevLogPath(for id: String) -> String { dir(for: id) + "/output.prev.log" }
    /// S44: outgoing calls of that process (Node hook), shown in its «Salientes» tab.
    static func outboundLogPath(for id: String) -> String { dir(for: id) + "/salientes.jsonl" }

    static func pid(for id: String) -> Int32? {
        guard let r = record(for: id), r.isRunning else { return nil }
        return r.pid
    }

    /// The pid and exit files of the last launch of `id` (nil = nothing launched from the app, or stopped from it).
    static func record(for id: String) -> LaunchRecord? { LaunchRecord.read(dir: dir(for: id)) }

    /// When the process started (seconds since 1970): with the pid it identifies the launched process.
    static func startTime(_ pid: Int32) -> Int? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int(info.pbi_start_tvsec)
    }

    /// Starts `command` with bash in `cwd`; returns its pid. The previous log is kept as output.prev.log.
    static func launch(id: String, command: String, cwd: String, dir runDir: String? = nil, longLived: Bool = true) throws -> Int32 {
        let d = runDir ?? dir(for: id)
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        // a new run cancels the delayed log clear of the previous stop (its token no longer matches)
        try? FileManager.default.removeItem(atPath: d + "/stopped")
        // S44: every launch path (panel, setup, self-test) puts the Node hook in place before using it
        if command.contains(OutboundHook.path) { OutboundHook.install() }
        let log = d + "/output.log"
        if FileManager.default.fileExists(atPath: log) {
            try? FileManager.default.removeItem(atPath: d + "/output.prev.log")
            try? FileManager.default.moveItem(atPath: log, toPath: d + "/output.prev.log")
        }
        // the nvm prelude is noise in the log: show only the real command
        let shown = (command.components(separatedBy: "\n").last ?? command).components(separatedBy: "exec ").last ?? command
        let header = "── \(Date().formatted(date: .numeric, time: .standard)) · \(cwd)\n$ \(shown)\n"
        FileManager.default.createFile(atPath: log, contents: Data(header.utf8))
        // `|| exit 1;` and not `&&`: with `&&` the `$!` would be the pid of a dying subshell.
        // S47 b: the detached shell waits for the command and writes its exit status, so an end is never missed
        // (a pid alone cannot tell «still running» from «ended, pid reused»).
        let exitFile = d + "/exit"
        try? FileManager.default.removeItem(atPath: exitFile)
        // S47 B1: a one-shot command (exit 0 = finished normally) is marked next to the pid file
        if longLived { try? FileManager.default.removeItem(atPath: d + "/oneshot") } else { try? Data().write(to: URL(fileURLWithPath: d + "/oneshot")) }
        let waiter = "/bin/bash -c \(q(command)); echo $? > \(q(exitFile))"
        let wrapper = "cd \(q(cwd)) || exit 1; nohup /bin/bash -c \(q(waiter)) >> \(q(log)) 2>&1 < /dev/null & echo $!"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", wrapper]
        p.environment = Shell.environment
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let pid = Int32(String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw ShellError.exit(p.terminationStatus)
        }
        try "\(pid)\n\(startTime(pid).map(String.init) ?? "")\n".write(toFile: d + "/pid", atomically: true, encoding: .utf8)
        return pid
    }

    /// The app launched it, nobody stopped it from here, and the process is gone.
    static func diedUnexpectedly(_ id: String) -> Bool {
        record(for: id).map { !$0.isRunning } ?? false
    }

    static func clearPid(for id: String) {
        try? FileManager.default.removeItem(atPath: dir(for: id) + "/pid")
        try? FileManager.default.removeItem(atPath: dir(for: id) + "/exit")
        try? FileManager.default.removeItem(atPath: dir(for: id) + "/oneshot")
    }

    /// Stops a run launched by the app (S10/S49 d): its whole tree, its pid, and its log. A server that logs while it
    /// shuts down (Mule's shutdown hook, Spring) writes after the first clear, so the log is emptied again once the
    /// tree is gone, unless the run was launched again meanwhile (Reiniciar): a stop token is written here and every
    /// launch deletes it, so the delayed clear only runs while that same stop is the last thing that happened (a pid
    /// file is not enough: a relaunch writes it late, and a one-shot relaunch that ended OK has it removed).
    static func stop(id: String, pid: Int32, state: SystemState, grace: Double = 4) {
        let tokenFile = dir(for: id) + "/stopped", token = UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir(for: id), withIntermediateDirectories: true)
        try? token.write(toFile: tokenFile, atomically: true, encoding: .utf8)
        SystemProbe.killTree(pid, state: state, grace: grace)
        clearPid(for: id)
        clearLog(for: id)
        DispatchQueue.global().asyncAfter(deadline: .now() + grace + 0.5) {
            guard (try? String(contentsOfFile: tokenFile, encoding: .utf8)) == token else { return }
            clearLog(for: id)
            try? FileManager.default.removeItem(atPath: tokenFile)
        }
    }

    /// S49: a run that ended with an error keeps its whole output as output.prev.log (readable from its panel).
    static func keepFailedLog(for id: String) {
        let log = logPath(for: id), prev = prevLogPath(for: id)
        guard FileManager.default.fileExists(atPath: log) else { return }
        try? FileManager.default.removeItem(atPath: prev)
        try? FileManager.default.copyItem(atPath: log, toPath: prev)
        try? Data().write(to: URL(fileURLWithPath: log))   // truncate in place: open tailers reset
    }

    /// A finished run leaves no log behind: empties output.log (open tailers reset) and drops the previous one.
    static func clearLog(for id: String) {
        let d = dir(for: id)
        if FileManager.default.fileExists(atPath: d + "/output.log") {
            try? Data().write(to: URL(fileURLWithPath: d + "/output.log"))
        }
        try? FileManager.default.removeItem(atPath: d + "/output.prev.log")
        if FileManager.default.fileExists(atPath: d + "/salientes.jsonl") {
            try? Data().write(to: URL(fileURLWithPath: d + "/salientes.jsonl"))
        }
    }

    /// Single-quotes for bash. Every value the app did not write itself (read from a repository, a folder name, a
    /// launcher's output) goes through here before it joins a command, and never inside double quotes (S15).
    static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Loads nvm and switches to the project's Node for this process only (installs it if missing).
    static func nodePrelude(dir: String, machine: NodeMachine = .current) -> String {
        let node = NodeVersion.detect(dir: dir)
        let v = q(node.version)
        // S47 A2: no nvm Node fits (or no nvm at all) but another install of this Mac does: put it first on PATH
        if !(machine.hasNvm && machine.best(node.version, manager: "nvm") != nil),
           let other = machine.best(node.version) ?? (machine.hasNvm ? nil : machine.best("default")) {
            return "export PATH=\(q(other.bin)):\"$PATH\"; echo \"node $(node -v 2>/dev/null) · elegido por: \"\(q(node.reason))\n"
        }
        return """
        export NVM_DIR="$HOME/.nvm"; . "$NVM_DIR/nvm.sh" >/dev/null 2>&1; \
        if ! nvm use --silent \(v) >/dev/null 2>&1; then echo "Instalando Node "\(v)" con nvm…"; nvm install \(v) && nvm use --silent \(v) >/dev/null; fi; \
        echo "node $(node -v 2>/dev/null) · elegido por: "\(q(node.reason))
        
        """
    }
}
