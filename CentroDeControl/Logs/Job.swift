import Foundation
import Observation

/// How a [Job] ended, for chained actions: code nil = it never started (another job of the runnable was running).
nonisolated struct JobEnd: Equatable, Sendable {
    let code: Int32?
    let cancelled: Bool
}

/// One run of a command whose output is shown live (levantar, stop, gradle...).
@Observable
final class Job: Identifiable {
    let id = UUID()
    let title: String
    let executable: String
    let args: [String]
    let directory: String?
    let extraEnv: [String: String]
    /// Shown as the first line instead of the raw command (long preludes are noise).
    var displayCommand: String?
    let started = Date()
    let buffer = LineBuffer()
    private(set) var running = true
    private(set) var exitCode: Int32?
    /// [cancel] was called (the exit code is then the signal's).
    @ObservationIgnored private(set) var cancelled = false

    /// Called once on the main actor when the command ends, e.g. to continue a chained action.
    @ObservationIgnored var onFinish: ((JobEnd) -> Void)?
    @ObservationIgnored private var partial = Data()
    @ObservationIgnored private var process: Process?

    /// Runs `bash <script> <args>` (the ERP launcher).
    convenience init(title: String, args: [String], script: String) {
        self.init(title: title, executable: "/bin/bash", args: [script] + args,
                  directory: URL(fileURLWithPath: script).deletingLastPathComponent().path)
    }

    init(title: String, executable: String, args: [String], directory: String?, env: [String: String] = [:]) {
        self.title = title
        self.executable = executable
        self.args = args
        self.directory = directory
        self.extraEnv = env
    }

    var succeeded: Bool { exitCode == 0 }

    /// Ends the command (SIGTERM); processes it left detached (nohup) keep running.
    func cancel() {
        if running && process != nil { cancelled = true }
        process?.terminate()
    }

    func start() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        if let directory { p.currentDirectoryURL = URL(fileURLWithPath: directory) }
        p.environment = Shell.environment.merging(extraEnv) { $1 }
        p.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ingest(data) } }
        }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(code) } }
        }
        buffer.append(["$ " + (displayCommand ?? ([executable] + args).map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")), ""])
        do {
            try p.run()
            process = p
        } catch {
            buffer.append(["No se pudo ejecutar el script: \(error.localizedDescription)"])
            finish(-1)
        }
    }

    private func ingest(_ data: Data) {
        partial.append(data)
        var lines: [String] = []
        var start = partial.startIndex
        while let nl = partial[start...].firstIndex(of: 0x0A) {
            lines.append(LogTailer.decode(partial[start..<nl]))
            start = partial.index(after: nl)
        }
        partial = Data(partial[start...])
        buffer.append(lines)
    }

    private func finish(_ code: Int32) {
        guard running else { return }
        if !partial.isEmpty {
            buffer.append([LogTailer.decode(partial)])
            partial = Data()
        }
        running = false
        exitCode = code
        buffer.append(["", code == 0 ? "✔ Terminado" : "✘ Terminó con código \(code)"])
        process = nil
        let next = onFinish
        onFinish = nil
        next?(JobEnd(code: code, cancelled: cancelled))
    }
}
