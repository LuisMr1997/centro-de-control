import Foundation

/// Zip archives (war, jar, apk, aab) through /usr/bin/unzip, present on every Mac. Reads are bounded:
/// only listed entries under a size limit are extracted, into a scratch folder removed afterwards.
nonisolated enum ArchiveReader {
    static let unzip = "/usr/bin/unzip"

    struct Entry: Hashable, Sendable {
        let name: String
        let size: Int
    }

    /// `unzip -l`: "  Length  Date  Time  Name" rows.
    static func list(_ archive: String) -> [Entry] {
        guard let out = run([ "-l", archive ]) else { return [] }
        var entries: [Entry] = []
        for line in out.split(separator: "\n") {
            let cols = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard cols.count == 4, let size = Int(cols[0]), cols[1].contains("-"), cols[2].contains(":") else { continue }
            let name = cols[3].trimmingCharacters(in: .whitespaces)
            if !name.hasSuffix("/") { entries.append(Entry(name: name, size: size)) }
        }
        return entries
    }

    /// Extracts the given entries into `dir` (paths kept) and returns entry -> extracted file path.
    @discardableResult
    static func extract(_ archive: String, entries: [String], to dir: String) -> [String: String] {
        guard !entries.isEmpty else { return [:] }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var out: [String: String] = [:]
        // unzip treats [ ] * ? as wildcards; escape them so odd names still extract literally
        for chunk in stride(from: 0, to: entries.count, by: 200).map({ Array(entries[$0..<min($0 + 200, entries.count)]) }) {
            let names = chunk.map { $0.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
                .replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "?", with: "\\?") }
            _ = run(["-qq", "-o", archive] + names + ["-d", dir])
        }
        for e in entries {
            let p = dir + "/" + e
            if FileManager.default.fileExists(atPath: p) { out[e] = p }
        }
        return out
    }

    /// A text entry, read whole (callers only ask for small ones).
    static func text(_ archive: String, _ entry: String) -> String? {
        run(["-p", archive, entry])
    }

    static func scratchDir() -> String {
        let base = NSTemporaryDirectory() + "centrodecontrol-artifacts-\(getpid())-\(UUID().uuidString.prefix(8))"
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        return base
    }

    private static func run(_ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: unzip)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        // waitUntilExit spins a run loop and adds ~0.5 s per call off the main thread; a semaphore does not
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        done.wait()
        return String(decoding: data, as: UTF8.self)
    }
}
