import Foundation
import Network

/// Process helpers. Everything here runs off the main actor.
enum Shell {
    /// GUI apps get a minimal PATH; the ERP script needs Homebrew tools (mvn, mailpit).
    nonisolated static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let preferred = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin",
                         "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        let current = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        env["PATH"] = (preferred + current).filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
        env["TERM"] = "dumb"
        return env
    }

    nonisolated static func capture(script: String, args: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/bash")
                p.arguments = [script] + args
                p.environment = environment
                p.standardInput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                let pipe = Pipe()
                p.standardOutput = pipe
                do { try p.run() } catch { cont.resume(throwing: error); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus != 0 && data.isEmpty {
                    cont.resume(throwing: ShellError.exit(p.terminationStatus))
                } else {
                    cont.resume(returning: data)
                }
            }
        }
    }

    /// Runs the script to completion; stdout and stderr together, for actions whose message matters on failure.
    nonisolated static func run(script: String, args: [String]) async -> (status: Int32, output: String) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/bash")
                p.arguments = [script] + args
                p.currentDirectoryURL = URL(fileURLWithPath: script).deletingLastPathComponent()
                p.environment = environment
                p.standardInput = FileHandle.nullDevice
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                do { try p.run() } catch { cont.resume(returning: (-1, error.localizedDescription)); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: (p.terminationStatus, stripANSI(String(decoding: data, as: UTF8.self))))
            }
        }
    }

    nonisolated static func probe(host: String, port: Int, timeout: Double = 1.5) async -> Bool {
        guard !host.isEmpty, let p = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0 else { return false }
        return await withCheckedContinuation { cont in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: p, using: .tcp)
            let once = OnceFlag()
            let finish: @Sendable (Bool) -> Void = { ok in
                guard once.claim() else { return }
                conn.cancel()
                cont.resume(returning: ok)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            conn.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }
}

nonisolated enum ShellError: LocalizedError {
    case exit(Int32)
    var errorDescription: String? {
        switch self { case .exit(let code): String(localized: "el script terminó con código \(code)") }
    }
}

/// Resumes a continuation once, whichever of the connection state or the timeout comes first.
nonisolated private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
