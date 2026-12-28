import Foundation
import Observation

/// Follows a log file like `tail -F`: starts with its last MBs, survives truncation (each start
/// empties catalina.out) and files that do not exist yet.
@Observable
final class LogTailer {
    let path: String
    let buffer = LineBuffer()
    /// Keeps only matching lines (the log of one scheduled task inside its service log).
    @ObservationIgnored private let include: ((String) -> Bool)?
    /// Rewrites lines as they arrive (S44: the outgoing calls of a log, one normalized line per call).
    @ObservationIgnored private let transform: ((String) -> [String])?
    private(set) var missing = false

    @ObservationIgnored private var offset: UInt64 = 0
    @ObservationIgnored private var partial = Data()
    @ObservationIgnored private var skipFirstLine = false
    @ObservationIgnored private var timer: Timer?

    private let initialWindow: UInt64 = 2 * 1024 * 1024
    private let maxChunk: UInt64 = 4 * 1024 * 1024

    init(path: String, include: ((String) -> Bool)? = nil, transform: ((String) -> [String])? = nil) {
        self.path = path
        self.include = include
        self.transform = transform
    }

    func start() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Clears the view only; new lines keep arriving.
    func clearView() {
        buffer.reset()
    }

    private func poll() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value else {
            if !missing { missing = true }
            return
        }
        if missing { missing = false }
        if size < offset {                       // truncated: service restarted
            offset = 0
            partial = Data()
            buffer.reset()
        }
        guard size > offset else { return }
        if offset == 0, size > initialWindow, buffer.endAbsolute == 0 {
            offset = size - initialWindow
            skipFirstLine = true
        }
        guard let fh = FileHandle(forReadingAtPath: path) else { return }
        defer { try? fh.close() }
        do { try fh.seek(toOffset: offset) } catch { return }
        let count = Int(min(size - offset, maxChunk))
        guard let data = try? fh.read(upToCount: count), !data.isEmpty else { return }
        offset += UInt64(data.count)

        var chunk = partial
        chunk.append(data)
        if skipFirstLine, let nl = chunk.firstIndex(of: 0x0A) {
            chunk = Data(chunk[chunk.index(after: nl)...])
            skipFirstLine = false
        }
        var lines: [String] = []
        var start = chunk.startIndex
        while let nl = chunk[start...].firstIndex(of: 0x0A) {
            lines.append(Self.decode(chunk[start..<nl]))
            start = chunk.index(after: nl)
        }
        partial = Data(chunk[start...])
        let kept = include.map { lines.filter($0) } ?? lines
        buffer.append(transform.map { kept.flatMap($0) } ?? kept)
    }

    nonisolated static func decode(_ bytes: Data) -> String {
        var s = String(decoding: bytes, as: UTF8.self)
        if s.hasSuffix("\r") { s.removeLast() }
        return stripANSI(s)
    }
}
