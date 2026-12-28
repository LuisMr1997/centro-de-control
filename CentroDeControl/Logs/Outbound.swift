import Foundation

/// S45: one outgoing HTTP call of a project (JSONL contract in docs/launcher-contract.md), written by the ERP
/// launcher's outbound proxy and the Node hook, and rebuilt from OkHttp's logcat for Android apps.
nonisolated struct OutboundRecord: Codable, Hashable, Sendable {
    var v: Int? = 1
    var t: String
    var src: String? = nil
    var method: String
    var url: String
    var status: Int? = nil
    var ms: Int? = nil
    var reqHeaders: [String: String]? = nil
    var reqBody: String? = nil
    var reqBodyBytes: Int? = nil
    var resHeaders: [String: String]? = nil
    var resBody: String? = nil
    var resBodyBytes: Int? = nil
    var error: String? = nil
    var truncated: Bool? = nil

    static func decode(_ line: String) -> OutboundRecord? {
        guard line.hasPrefix("{") else { return nil }
        return try? JSONDecoder().decode(OutboundRecord.self, from: Data(line.utf8))
    }

    func encoded() -> String? { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } }

    /// «11:30:14.027» out of the ISO time.
    var timeLabel: String {
        guard let i = t.firstIndex(of: "T") else { return t }
        return String(t[t.index(after: i)...].prefix(12))
    }

    var statusLabel: String { status.map(String.init) ?? "✗ " + (error ?? String(localized: "sin respuesta")) }

    var isError: Bool { error != nil || status == nil || (status ?? 0) >= 400 }

    /// Every word of the query must appear in the method, URL, status, error or one of the bodies.
    func matches(_ query: String) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let hay = [method, url, status.map(String.init) ?? "", error ?? "", reqBody ?? "", resBody ?? ""].joined(separator: "\n").lowercased()
        return words.allSatisfy { hay.contains($0) }
    }

    /// The same call as a cURL command (masked or transport headers left out).
    var curl: String {
        let skip: Set<String> = ["content-length", "host", "connection", "transfer-encoding", "accept-encoding"]
        // The method comes from a project's log: keep plain verbs readable, quote anything else.
        let verb = !method.isEmpty && method.allSatisfy({ $0.isASCII && $0.isLetter }) ? method : ProcessManager.q(method)
        var parts = ["curl -X \(verb) \(ProcessManager.q(url))"]
        for (k, v) in (reqHeaders ?? [:]).sorted(by: { $0.key < $1.key }) where v != "***" && !skip.contains(k.lowercased()) {
            parts.append("-H " + ProcessManager.q("\(k): \(v)"))
        }
        if let b = reqBody, !b.isEmpty, !b.hasPrefix("[binario"), b != "[stream]" { parts.append("--data-raw " + ProcessManager.q(b)) }
        return parts.joined(separator: " ")
    }
}

/// S45 c: rebuilds records from an Android app's logcat (OkHttp HttpLoggingInterceptor, level BODY or BASIC).
nonisolated final class AndroidOutboundParser {
    private enum Phase { case reqHeaders, reqBody, resHeaders, resBody }
    private struct Call { var record: OutboundRecord; var phase: Phase; var body: [String] = [] }

    private var current: Call?
    /// Requests sent (`--> END`) waiting for their `<--` line.
    private var pending: [Call] = []

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    private static let prefix = rx(#"^(\d{2})-(\d{2}) (\d{2}:\d{2}:\d{2}\.\d{3}) \w/okhttp\.OkHttpClient\(\s*\d+\): ?(.*)$"#)
    private static let request = rx(#"^--> ([A-Z]+) (https?://\S+)"#)
    private static let response = rx(#"^<-- (\d{3})\b.*? (https?://\S+) \((\d+)ms(.*)\)$"#)
    private static let header = rx(#"^([A-Za-z0-9-]+): (.*)$"#)

    func feed(_ line: String) -> [String] {
        guard let g = Self.groups(Self.prefix, line) else { return [] }
        let msg = g[3]
        let year = Calendar.current.component(.year, from: Date())
        let iso = "\(year)-\(g[0])-\(g[1])T\(g[2])"
        var out: [String] = []
        if let r = Self.groups(Self.request, msg) {
            out += flushCurrent()
            current = Call(record: OutboundRecord(t: iso, src: "android", method: r[0], url: r[1], reqHeaders: [:]), phase: .reqHeaders)
            return out
        }
        if msg.hasPrefix("--> END") {
            if var c = current, c.phase == .reqHeaders || c.phase == .reqBody {
                c.record.reqBody = Self.body(c.body)
                c.body = []
                pending.append(c)
                if pending.count > 200 { pending.removeFirst() }
                current = nil
            }
            return out
        }
        if let r = Self.groups(Self.response, msg) {
            out += flushCurrent()
            let i = pending.firstIndex { $0.record.url == r[1] }
            var c = i.map { pending.remove(at: $0) }
                ?? Call(record: OutboundRecord(t: iso, src: "android", method: "", url: r[1]), phase: .resHeaders)
            c.record.status = Int(r[0]); c.record.ms = Int(r[2]); c.record.resHeaders = [:]
            c.phase = .resHeaders; c.body = []
            if r[3].contains("body") { out.append(contentsOf: c.record.encoded().map { [$0] } ?? []) }   // BASIC level: no END line
            else { current = c }
            return out
        }
        if msg.hasPrefix("<-- END HTTP") {
            if var c = current, c.phase == .resHeaders || c.phase == .resBody {
                c.record.resBody = Self.body(c.body)
                current = nil
                if let e = c.record.encoded() { out.append(e) }
            }
            return out
        }
        if msg.hasPrefix("<-- HTTP FAILED: ") {
            out += flushCurrent()
            if var c = pending.popLast() {
                c.record.error = String(msg.dropFirst("<-- HTTP FAILED: ".count))
                if let e = c.record.encoded() { out.append(e) }
            }
            return out
        }
        guard var c = current else { return out }
        switch c.phase {
        case .reqHeaders, .resHeaders:
            if msg.isEmpty { c.phase = c.phase == .reqHeaders ? .reqBody : .resBody }
            else if let h = Self.groups(Self.header, msg) {
                if c.phase == .reqHeaders { c.record.reqHeaders?[h[0]] = h[1] } else { c.record.resHeaders?[h[0]] = h[1] }
            }
        case .reqBody, .resBody:
            c.body.append(msg)
        }
        current = c
        return out
    }

    /// A response cut short (a new call started before `<-- END HTTP`) is still shown.
    private func flushCurrent() -> [String] {
        guard var c = current else { return [] }
        current = nil
        switch c.phase {
        case .reqHeaders, .reqBody:
            c.record.reqBody = Self.body(c.body)
            c.body = []
            pending.append(c)
            return []
        case .resHeaders, .resBody:
            c.record.resBody = Self.body(c.body)
            return c.record.encoded().map { [$0] } ?? []
        }
    }

    private static func body(_ lines: [String]) -> String? {
        let b = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return b.isEmpty ? nil : b
    }

    private static func groups(_ r: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }
}

/// The Node hook (Resources/outbound-hook.cjs), copied to a path the app controls so NODE_OPTIONS can load it.
nonisolated enum OutboundHook {
    static var path: String { ProcessManager.baseDir + "/hooks/outbound-hook.cjs" }

    /// Copies the bundled hook when missing or different; false when the app has no hook to offer.
    @discardableResult
    static func install() -> Bool {
        guard let src = Bundle.main.url(forResource: "outbound-hook", withExtension: "cjs"),
              let data = try? Data(contentsOf: src) else { return false }
        if (try? Data(contentsOf: URL(fileURLWithPath: path))) == data { return true }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        return (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
    }

    /// Exports for a Node process: its outgoing log and the hook on top of any NODE_OPTIONS it already has
    /// (double quotes inside NODE_OPTIONS keep a path with spaces in one piece).
    static func exports(logPath: String) -> String {
        // only when the hook is in place: a missing --require file would stop Node from starting
        "if [ -f \(ProcessManager.q(path)) ]; then export CENTRODECONTROL_OUTBOUND_LOG=\(ProcessManager.q(logPath)); " +
            "export NODE_OPTIONS=\"${NODE_OPTIONS:+$NODE_OPTIONS }--require \\\"\(path)\\\"\"; fi; "
    }
}
