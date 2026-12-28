import Foundation

/// One scheduled job of a project (Spring @Scheduled, NestJS @Cron, ERP tareas), identified as `Clase.metodo`.
nonisolated struct ScheduledTask: Identifiable, Hashable, Sendable {
    let id: String
    /// Fully qualified name as the ERP logs it; nil when only the source is known.
    var fqn: String?
    let schedule: TaskSchedule
    /// The annotation text as written (`cron = ${key}`), shown as the tooltip of the schedule.
    let scheduleSource: String
    var active: Bool
    /// Registered in the running scheduler (ERP); static scans report what the code declares.
    var scheduled: Bool
    var lastRun: TaskRun?
    var source: SourceLocation?

    var name: String { TaskNames.humanize(id) }
    var className: String { String(id.split(separator: ".").first ?? Substring(id)) }

    /// A log line belongs to this task when it names its FQN or `Clase.metodo` as a whole token;
    /// without an FQN (static scans) the class name is enough, since loggers print the class only.
    func matches(logLine line: String) -> Bool {
        if let fqn, !fqn.isEmpty, Self.contains(line, token: fqn) { return true }
        if Self.contains(line, token: id) { return true }
        return fqn == nil && Self.contains(line, token: className)
    }

    private static func contains(_ line: String, token: String) -> Bool {
        var from = line.startIndex
        while let r = line.range(of: token, range: from..<line.endIndex) {
            let before = r.lowerBound == line.startIndex ? nil : line[line.index(before: r.lowerBound)]
            let after = r.upperBound == line.endIndex ? nil : line[r.upperBound]
            let okBefore = before.map { !isIdentifier($0) } ?? true
            let okAfter = after.map { !isIdentifier($0) } ?? true
            if okBefore && okAfter { return true }
            from = r.upperBound
        }
        return false
    }

    private static func isIdentifier(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "$" }
}

nonisolated enum TaskRunStatus: String, Hashable, Sendable {
    case succeeded = "EXITOSO"
    case failed = "FALLIDO"
}

nonisolated struct TaskRun: Hashable, Sendable {
    let status: TaskRunStatus
    let at: Date?
    /// Row of COR_LOG_TAREAS_PROGRAMADAS (ERP).
    let logId: Int?
}

nonisolated struct SourceLocation: Hashable, Sendable {
    let file: String
    let line: Int
}

/// The loopback runner inside the jobs service that serves "Ejecutar ahora".
nonisolated struct RunnerState: Hashable, Sendable {
    let port: Int
    let up: Bool
}

nonisolated struct TaskSnapshot: Equatable, Sendable {
    var tasks: [ScheduledTask]
    var runner: RunnerState?
    /// The selection file says "todas": every task runs, including ones added later.
    var allSelected = false
}

/// Readable names from `Clase.metodo`: the method in words, or the class when the method is generic (`ejecutar`).
nonisolated enum TaskNames {
    private static let genericMethods: Set<String> = [
        "run", "execute", "ejecutar", "ejecutartarea", "procesar", "process", "handle", "handlecron", "tarea",
        "job", "cron", "scheduled", "start", "iniciar", "main", "dowork", "perform", "tick", "programar",
    ]
    private static let classPrefixes = ["TareaProgramada", "Tarea", "Task"]
    private static let classSuffixes = ["Scheduler", "Jobs", "Job", "Task", "Tarea", "Cron", "Service"]

    static func humanize(_ id: String) -> String {
        let parts = id.split(separator: ".").map(String.init)
        let method = parts.count > 1 ? parts.last! : ""
        var cls = parts.first ?? id
        if method.isEmpty || genericMethods.contains(method.lowercased()) {
            for p in classPrefixes where cls.hasPrefix(p) && cls.count > p.count { cls.removeFirst(p.count); break }
            // TValidacionESB -> ValidacionESB (the ERP's "T" prefix)
            if cls.count > 2, cls.first == "T", cls.dropFirst().first?.isUppercase == true,
               cls.dropFirst(2).first?.isLowercase == true { cls.removeFirst() }
            for s in classSuffixes where cls.hasSuffix(s) && cls.count > s.count { cls.removeLast(s.count); break }
            return sentence(words(cls))
        }
        return sentence(words(method))
    }

    /// Splits camelCase, snake_case and acronyms: `syncESBStock_now` -> [sync, ESB, Stock, now].
    static func words(_ s: String) -> [String] {
        let chars = Array(s)
        var out: [String] = []
        var cur = ""
        for (i, c) in chars.enumerated() {
            if c == "_" || c == "-" || c == " " {
                if !cur.isEmpty { out.append(cur); cur = "" }
                continue
            }
            if !cur.isEmpty, let prev = cur.last {
                let next = i + 1 < chars.count ? chars[i + 1] : nil
                let lowerToUpper = (prev.isLowercase || prev.isNumber) && c.isUppercase
                let acronymEnd = prev.isUppercase && c.isUppercase && (next?.isLowercase ?? false)
                if lowerToUpper || acronymEnd { out.append(cur); cur = "" }
            }
            cur.append(c)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    private static func sentence(_ words: [String]) -> String {
        words.enumerated().map { i, w in
            let acronym = w.count > 1 && w == w.uppercased() && w.contains { $0.isLetter }
            if acronym { return w }
            return i == 0 ? w.prefix(1).uppercased() + w.dropFirst().lowercased() : w.lowercased()
        }.joined(separator: " ")
    }
}
