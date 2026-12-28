import Foundation

/// Static scan of Spring `@Scheduled` methods (commented-out ones excluded). `${key}` / `${key:default}`
/// resolve from the module's application*.properties|yml, then from any in the repo.
nonisolated struct SpringScheduledProvider: TaskProvider {
    let root: String
    var kind: TaskProviderKind { .spring }
    var capabilities: TaskCapabilities { TaskCapabilities(canToggle: false, canRunNow: false) }

    func load() async throws -> TaskSnapshot { TaskSnapshot(tasks: scan()) }

    static func applies(to root: String) -> Bool {
        SourceTree.files(in: root, extensions: ["java", "kt"]).contains { !tasks(in: $0, config: nil).isEmpty }
    }

    func scan() -> [ScheduledTask] {
        let config = SpringConfig(root: root)
        return SourceTree.files(in: root, extensions: ["java", "kt"]).flatMap { Self.tasks(in: $0, config: config) }
    }

    /// `config` nil = detection only (no placeholder resolution).
    static func tasks(in file: String, config: SpringConfig?) -> [ScheduledTask] {
        guard let text = SourceTree.read(file), text.contains("@Scheduled") else { return [] }
        let code = CodeText(text)
        let fileClass = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        return code.annotations("Scheduled").compactMap { at in
            guard let args = code.arguments(after: at + "@Scheduled".count),
                  let method = code.declaredName(after: args.end) else { return nil }
            let cls = code.enclosingClass(before: at) ?? fileClass
            let attrs = Self.attributes(args.text)
            let schedule = config.map { schedule(attrs, config: $0, file: file) } ?? .text("")
            return ScheduledTask(id: "\(cls).\(method)", fqn: nil, schedule: schedule,
                                 scheduleSource: args.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                 active: true, scheduled: true, lastRun: nil,
                                 source: SourceLocation(file: file, line: code.line(of: at)))
        }
    }

    private static func schedule(_ a: [String: String], config: SpringConfig, file: String) -> TaskSchedule {
        let resolve = { (raw: String) in config.resolve(raw, file: file) }
        let unit = a["timeUnit"].map(Self.unitMillis) ?? 1
        if let raw = a["cron"] {
            guard let v = resolve(raw) else { return .text(raw) }
            return TaskSchedule.humanize(.cron(v))
        }
        for k in ["fixedRate", "fixedDelay"] {
            if let raw = a[k], let n = Self.number(raw) { return TaskSchedule.humanize(.millis(n * unit)) }
            if let raw = a[k + "String"] {
                guard let v = resolve(raw) else { return .text(raw) }
                if let n = Self.number(v) { return TaskSchedule.humanize(.millis(n * unit)) }
                return .text(v)   // ISO-8601 durations (PT5M) and the like stay as written
            }
        }
        return .text("")
    }

    /// `cron = "0 0 * * * *", fixedRate = 60 * 1000` -> [cron: 0 0 * * * *, fixedRate: 60 * 1000].
    static func attributes(_ args: String) -> [String: String] {
        guard let re = try? NSRegularExpression(pattern: #"(\w+)\s*=\s*("(?:[^"\\]|\\.)*"|[^,]+)"#) else { return [:] }
        var out: [String: String] = [:]
        let ns = args as NSString
        for m in re.matches(in: args, range: NSRange(location: 0, length: ns.length)) {
            var v = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
            out[ns.substring(with: m.range(at: 1))] = v
        }
        return out
    }

    /// `60000`, `60_000L`, `5 * 60 * 1000`.
    static func number(_ s: String) -> Int? {
        let factors = s.replacingOccurrences(of: "_", with: "").split(separator: "*")
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "lL")) }
        guard !factors.isEmpty else { return nil }
        var n = 1
        for f in factors { guard let v = Int(f) else { return nil }; n *= v }
        return n
    }

    private static func unitMillis(_ s: String) -> Int {
        if s.hasSuffix("HOURS") { return 3_600_000 }
        if s.hasSuffix("MINUTES") { return 60_000 }
        if s.hasSuffix("SECONDS") && !s.hasSuffix("MILLISECONDS") && !s.hasSuffix("MICROSECONDS") { return 1000 }
        return 1
    }
}

/// Flat key/value view of a Spring repo's application*.properties|yml files.
nonisolated struct SpringConfig {
    private let files: [String]
    private var cache: [String: [String: String]] = [:]

    init(root: String) {
        files = SourceTree.files(in: root, extensions: ["properties", "yml", "yaml"])
            .filter { ($0 as NSString).lastPathComponent.hasPrefix("application") }
            .sorted { Self.rank($0) < Self.rank($1) }
        for f in files { cache[f] = Self.parse(f) }
    }

    /// The base file before profile files (application-dev).
    private static func rank(_ f: String) -> (Int, String) {
        ((f as NSString).lastPathComponent.contains("-") ? 1 : 0, f)
    }

    /// `${key}` / `${key:default}` -> value (module files first, then the rest); literal text as is; nil = unresolved.
    func resolve(_ raw: String, file: String) -> String? {
        guard raw.hasPrefix("${"), raw.hasSuffix("}") else { return raw }
        let inner = String(raw.dropFirst(2).dropLast())
        let parts = inner.split(separator: ":", maxSplits: 1).map(String.init)
        let key = parts[0]
        let module = file.components(separatedBy: "/src/main/").first ?? ""
        let ordered = files.filter { $0.hasPrefix(module + "/") } + files.filter { !$0.hasPrefix(module + "/") }
        for f in ordered {
            if let v = cache[f]?[key] { return v.hasPrefix("${") && v != raw ? resolve(v, file: file) : v }
        }
        return parts.count > 1 ? parts[1] : nil
    }

    static func parse(_ file: String) -> [String: String] {
        guard let text = SourceTree.read(file) else { return [:] }
        return file.hasSuffix(".properties") ? properties(text) : yaml(text)
    }

    static func properties(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("!"),
                  let sep = line.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
            let key = line[..<sep].trimmingCharacters(in: .whitespaces)
            out[key] = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    /// Nested maps flattened to dotted keys; lists and multi-line values are ignored (schedules are scalars).
    static func yaml(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        var stack: [(indent: Int, key: String)] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let indent = raw.prefix { $0 == " " }.count
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("-"), !line.hasPrefix("---"),
                  let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if let hash = value.range(of: " #") { value = value[..<hash.lowerBound].trimmingCharacters(in: .whitespaces) }
            while let last = stack.last, last.indent >= indent { stack.removeLast() }
            let full = (stack.map(\.key) + [key]).joined(separator: ".")
            if value.isEmpty {
                stack.append((indent, key))
            } else {
                out[full] = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
        }
        return out
    }
}
