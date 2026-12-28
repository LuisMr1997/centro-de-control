import Foundation
import Observation

/// Follows the logcat of one app on one device into a file (the LogTailer shows it). When the app
/// restarts it follows the new pid and leaves a marker line, so crashes and restarts stay visible.
@Observable
final class LogcatSession {
    let serial: String
    let package: String
    let logPath: String
    private(set) var appPid: Int?

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var checking = false

    init(serial: String, package: String) {
        self.serial = serial
        self.package = package
        let dir = ProcessManager.baseDir + "/logcat"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        logPath = dir + "/\(serial)-\(package).log"
        if !FileManager.default.fileExists(atPath: logPath) { FileManager.default.createFile(atPath: logPath, contents: nil) }
    }

    func start() {
        guard timer == nil else { return }
        note("── siguiendo \(package) en \(serial)")
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    func clear() {
        try? Data().write(to: URL(fileURLWithPath: logPath))
    }

    private func check() {
        guard !checking else { return }
        checking = true
        let serial = serial, package = package
        Task {
            let pid = await Task.detached { Adb.pidof(package, serial: serial) }.value
            checking = false
            guard pid != appPid || (pid != nil && process?.isRunning != true) else { return }
            let samePid = pid == appPid
            process?.terminate()
            process = nil
            appPid = pid
            if let pid {
                if !samePid { note("── app en ejecución (pid \(pid))") }
                follow(pid, backlog: samePid ? 1 : 300)
            } else {
                note("── la app no está corriendo en el dispositivo")
            }
        }
    }

    private func follow(_ pid: Int, backlog: Int) {
        rotateIfHuge()
        guard let out = FileHandle(forWritingAtPath: logPath) else { return }
        out.seekToEndOfFile()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Adb.path)
        p.arguments = ["-s", serial, "logcat", "-v", "time", "-T", "\(backlog)", "--pid=\(pid)"]
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        if (try? p.run()) != nil { process = p }
    }

    private func note(_ text: String) {
        let line = "\(Date().formatted(date: .omitted, time: .standard)) \(text)\n"
        if let h = FileHandle(forWritingAtPath: logPath) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        }
    }

    private func rotateIfHuge() {
        let size = (try? FileManager.default.attributesOfItem(atPath: logPath))?[.size] as? NSNumber
        if (size?.intValue ?? 0) > 30_000_000 { clear() }
    }
}
