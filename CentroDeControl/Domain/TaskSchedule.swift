import Foundation

/// When a task runs. Sources (`millis`, `cron`, `nest`) normalize through `humanize` into `every`/`daily`,
/// or stay as the raw cron/text when there is no short Spanish reading.
nonisolated enum TaskSchedule: Hashable, Sendable {
    case every(seconds: Int)
    case daily(hour: Int, minute: Int)
    case cron(String)
    case millis(Int)
    /// A NestJS `@Cron` argument: `CronExpression.X` or a cron string.
    case nest(String)
    /// Unresolved placeholder (`${key}`) or anything else shown as written.
    case text(String)

    static func humanize(_ s: TaskSchedule) -> TaskSchedule {
        switch s {
        case .millis(let ms):
            if ms > 0, ms % 1000 == 0 { return .every(seconds: ms / 1000) }
            return .text("\(ms) ms")
        case .cron(let expr): return parseCron(expr)
        case .nest(let arg): return parseNest(arg)
        default: return s
        }
    }

    var text: String {
        switch Self.humanize(self) {
        case .every(let s):
            if s >= 3600, s % 3600 == 0 {
                return s == 3600 ? String(localized: "cada hora") : String(localized: "cada \(s / 3600) h")
            }
            if s >= 120, s % 60 == 0 { return String(localized: "cada \(s / 60) min") }
            return String(localized: "cada \(s) s")
        case .daily(let h, let m):
            return String(localized: "todos los días \(String(format: "%02d:%02d", h, m))")
        case .cron(let expr): return "cron \(expr)"
        case .text(let t): return t
        case .millis, .nest: return ""
        }
    }

    // MARK: Cron (Spring 6 fields, unix 5 fields)

    private static func parseCron(_ raw: String) -> TaskSchedule {
        let expr = raw.trimmingCharacters(in: .whitespaces)
        var f = expr.split(whereSeparator: \.isWhitespace).map(String.init)
        if f.count == 5 { f.insert("0", at: 0) }
        if f.count == 7, ["*", "?"].contains(f[6]) { f.removeLast() }
        guard f.count == 6 else { return .cron(expr) }
        let anyDay = ["*", "?"].contains(f[3]) && f[4] == "*" && ["*", "?"].contains(f[5])
        guard anyDay else { return .cron(expr) }
        let (s, m, h) = (Field(f[0]), Field(f[1]), Field(f[2]))
        if case .step(let n) = s, m == .step(1), h == .step(1) { return .every(seconds: n) }
        if case .fixed = s, case .step(let n) = m, h == .step(1) { return .every(seconds: n * 60) }
        if s == .fixed(0), m == .fixed(0), case .step(let n) = h { return .every(seconds: n * 3600) }
        if s == .fixed(0), case .fixed(let mm) = m, case .fixed(let hh) = h { return .daily(hour: hh, minute: mm) }
        return .cron(expr)
    }

    /// One cron field: `*` is a step of 1, `*/n` and `0/n` a step of n, a number a fixed value.
    private enum Field: Equatable {
        case step(Int), fixed(Int), other
        init(_ s: String) {
            if s == "*" { self = .step(1); return }
            let parts = s.split(separator: "/")
            if parts.count == 2, ["*", "0"].contains(parts[0]), let n = Int(parts[1]), n > 0 { self = .step(n); return }
            if let n = Int(s) { self = .fixed(n); return }
            self = .other
        }
    }

    // MARK: NestJS CronExpression

    private static func parseNest(_ raw: String) -> TaskSchedule {
        let arg = raw.trimmingCharacters(in: .whitespaces)
        if let q = arg.first, "'\"`".contains(q) { return parseCron(String(arg.dropFirst().dropLast())) }
        let name = String(arg.split(separator: ".").last ?? Substring(arg))
        let units: [(String, Int)] = [("SECOND", 1), ("MINUTE", 60), ("HOUR", 3600)]
        for (unit, secs) in units {
            if name == "EVERY_\(unit)" { return .every(seconds: secs) }
            if let n = capture(name, "^EVERY_(\\d+)_\(unit)S$") { return .every(seconds: n * secs) }
        }
        if name == "EVERY_DAY_AT_MIDNIGHT" { return .daily(hour: 0, minute: 0) }
        if name == "EVERY_DAY_AT_NOON" { return .daily(hour: 12, minute: 0) }
        if let r = name.range(of: "^EVERY_DAY_AT_(\\d{1,2})(AM|PM)$", options: .regularExpression) {
            let s = name[r].dropFirst("EVERY_DAY_AT_".count)
            let pm = s.hasSuffix("PM")
            if let h = Int(s.dropLast(2)) { return .daily(hour: h % 12 + (pm ? 12 : 0), minute: 0) }
        }
        return .text(name)
    }

    private static func capture(_ s: String, _ pattern: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return Int(s[r])
    }
}
