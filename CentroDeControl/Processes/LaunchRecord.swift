import Foundation
import Darwin

/// What the app knows about a process it launched: the pid file and the exit file the launch wrapper leaves in the
/// run's log folder (S47 b).
nonisolated struct LaunchRecord: Equatable, Sendable {
    let pid: Int32
    /// Exit status written by the launch wrapper when the command ended.
    var exitCode: Int32?
    /// The pid answers and is still the process the app launched (not a pid the system gave to another one).
    var alive: Bool
    /// Launched as a one-shot command (exit 0 = finished normally).
    var oneShot = false

    var isRunning: Bool { alive && exitCode == nil }

    /// nil when the app has no pid file there (never launched, or stopped from the app).
    /// pid file: `<pid>\n<start time>\n`; pid files written before S47 have only the pid.
    static func read(dir: String) -> LaunchRecord? {
        guard let s = try? String(contentsOfFile: dir + "/pid", encoding: .utf8) else { return nil }
        let lines = s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let pid = lines.first.flatMap({ Int32($0) }), pid > 0 else { return nil }
        let started = lines.dropFirst().first.flatMap { Int($0) }
        let code = (try? String(contentsOfFile: dir + "/exit", encoding: .utf8))
            .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        // a dead pid can be given to another process: the start time tells them apart; a zombie is not running either
        let alive = kill(pid, 0) == 0 && !isZombie(pid) && (started == nil || ProcessManager.startTime(pid) == started)
        return LaunchRecord(pid: pid, exitCode: code, alive: alive, oneShot: FileManager.default.fileExists(atPath: dir + "/oneshot"))
    }

    private static func isZombie(_ pid: Int32) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return info.pbi_status == UInt32(SZOMB)
    }
}
