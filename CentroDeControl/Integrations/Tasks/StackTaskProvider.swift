import Foundation

/// The scheduled-jobs service through the repo launcher (S25 contract): `tareas-json` lists, `tareas-set` writes the
/// selection without restarting, `tareas-ejecutar` asks the loopback runner to run one task now.
nonisolated struct StackTaskProvider: TaskProvider {
    let script: String
    var kind: TaskProviderKind { .stack }
    var capabilities: TaskCapabilities { TaskCapabilities(canToggle: true, canRunNow: true) }

    func load() async throws -> TaskSnapshot {
        let data = try await Shell.capture(script: script, args: ["tareas-json"])
        return try Self.parse(data)
    }

    func select(_ ids: [String], all: Bool) async throws {
        let arg = all ? "todas" : ids.isEmpty ? "ninguna" : ids.joined(separator: ",")
        try await command(["tareas-set", arg])
    }

    func runNow(_ id: String) async throws {
        try await command(["tareas-ejecutar", id])
    }

    private func command(_ args: [String]) async throws {
        let r = await Shell.run(script: script, args: args)
        guard r.status == 0 else {
            let last = r.output.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces)
            throw TaskError.command(last.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "el script terminó con código \(r.status)"))
        }
    }

    // MARK: tareas-json

    private struct Payload: Decodable {
        let selection: Selection?
        let runner: Runner?
        let tasks: [Item]
    }

    /// `["Clase.metodo", ...]` or `"todas"`.
    private enum Selection: Decodable {
        case all, list([String])
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { self = s == "todas" ? .all : .list(s.isEmpty ? [] : [s]) }
            else { self = .list(try c.decode([String].self)) }
        }
    }

    private struct Runner: Decodable { let port: Int; let up: Bool }

    private struct Item: Decodable {
        let id: String
        let fqn: String?
        let schedule: String?
        let cron: String?
        let fixedRate: Int?
        let fixedDelay: Int?
        let key: String?
        let active: Bool
        let scheduled: Bool?
        let lastRun: Run?
    }

    private struct Run: Decodable { let status: String; let at: String?; let logId: Int? }

    static func parse(_ data: Data) throws -> TaskSnapshot {
        let p: Payload
        do { p = try JSONDecoder().decode(Payload.self, from: data) } catch { throw TaskError.launcherOutdated }
        let all: Bool
        if case .all? = p.selection { all = true } else { all = false }
        let tasks = p.tasks.map { t in
            let source = t.schedule ?? ""
            let schedule: TaskSchedule = if let c = t.cron, !c.isEmpty { TaskSchedule.humanize(.cron(c)) }
                else if let ms = t.fixedRate ?? t.fixedDelay { TaskSchedule.humanize(.millis(ms)) }
                else { .text(t.key.map { "${\($0)}" } ?? source) }
            let run = t.lastRun.map { r in
                TaskRun(status: r.status.uppercased() == "EXITOSO" ? .succeeded : .failed, at: r.at.flatMap(date), logId: r.logId)
            }
            return ScheduledTask(id: t.id, fqn: t.fqn, schedule: schedule, scheduleSource: source,
                                 active: t.active, scheduled: t.scheduled ?? t.active, lastRun: run, source: nil)
        }
        return TaskSnapshot(tasks: tasks, runner: p.runner.map { RunnerState(port: $0.port, up: $0.up) }, allSelected: all)
    }

    /// ISO-8601 with or without fractional seconds or zone (a zone-less time is local, as the ERP logs it).
    static func date(_ s: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
