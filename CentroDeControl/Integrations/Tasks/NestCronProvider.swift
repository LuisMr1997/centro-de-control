import Foundation

/// Static scan of NestJS `@Cron(...)` handlers in a repo that depends on @nestjs/schedule.
nonisolated struct NestCronProvider: TaskProvider {
    let root: String
    var kind: TaskProviderKind { .nest }
    var capabilities: TaskCapabilities { TaskCapabilities(canToggle: false, canRunNow: false) }

    func load() async throws -> TaskSnapshot { TaskSnapshot(tasks: scan()) }

    /// package.json at the root or one level into the usual monorepo folders.
    static func applies(to root: String) -> Bool {
        let fm = FileManager.default
        var manifests = [root + "/package.json"]
        for dir in ["apps", "packages", "libs", "services"] {
            let base = root + "/" + dir
            for sub in (try? fm.contentsOfDirectory(atPath: base)) ?? [] { manifests.append("\(base)/\(sub)/package.json") }
        }
        return manifests.contains { SourceTree.read($0)?.contains("\"@nestjs/schedule\"") == true }
    }

    func scan() -> [ScheduledTask] {
        SourceTree.files(in: root, extensions: ["ts"]).flatMap(Self.tasks(in:))
    }

    static func tasks(in file: String) -> [ScheduledTask] {
        guard !file.hasSuffix(".d.ts"), let text = SourceTree.read(file), text.contains("@Cron") else { return [] }
        let code = CodeText(text)
        let fileClass = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        return code.annotations("Cron").compactMap { at in
            guard let args = code.arguments(after: at + "@Cron".count),
                  let method = code.declaredName(after: args.end) else { return nil }
            let cls = code.enclosingClass(before: at) ?? fileClass
            let first = firstArgument(args.text)
            return ScheduledTask(id: "\(cls).\(method)", fqn: nil, schedule: TaskSchedule.humanize(.nest(first)),
                                 scheduleSource: args.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                 active: true, scheduled: true, lastRun: nil,
                                 source: SourceLocation(file: file, line: code.line(of: at)))
        }
    }

    /// `CronExpression.EVERY_HOUR, { name: 'x' }` -> `CronExpression.EVERY_HOUR`; quoted strings keep their quotes.
    private static func firstArgument(_ args: String) -> String {
        let s = args.trimmingCharacters(in: .whitespacesAndNewlines)
        if let q = s.first, "'\"`".contains(q), let end = s.dropFirst().firstIndex(of: q) {
            return String(s[s.startIndex...end])
        }
        return String(s.prefix { $0 != "," }).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
