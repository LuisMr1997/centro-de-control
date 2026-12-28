import Foundation

/// Runs the CodexBar CLI once per account, in parallel.
nonisolated enum QuotaLoader {
    static let appPath = "/Applications/CodexBar.app"
    static var cli: String? { ToolLocator.codexbar }

    static func load(agents: [CodingAgent]) async -> [QuotaAccount] {
        let plan = QuotaSources.plan(agents)
        guard let cli else { return plan.map { var a = $0; a.error = String(localized: "Falta CodexBar"); return a } }
        return await withTaskGroup(of: (Int, QuotaAccount).self) { g in
            for (i, acc) in plan.enumerated() { g.addTask { (i, fetch(acc, cli: cli)) } }
            var out = Array(plan)
            for await (i, a) in g { out[i] = a }
            return out
        }
    }

    static func fetch(_ acc: QuotaAccount, cli: String) -> QuotaAccount {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = ["usage", "--provider", acc.provider, "--format", "json"]
        var env = Shell.environment
        for (k, v) in acc.env { env[k] = v }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { var a = acc; a.error = String(localized: "No pude ejecutar CodexBar"); return a }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        var a = CodexBarParsing.parse(data, into: acc)
        if a.error == nil && a.windows.isEmpty && data.isEmpty { a.error = String(localized: "CodexBar no respondió a tiempo") }
        if a.error == nil, !a.windows.isEmpty {
            LastGood.save(a.windows, for: a.id)
        } else if !a.notConnected, let last = LastGood.load(for: a.id) {
            a.windows = last.windows; a.updated = last.date; a.stale = true
        }
        return a
    }
}

/// Last good answer per account (percentages and dates only), shown when a refresh fails for a passing reason.
nonisolated enum LastGood {
    private struct Entry: Codable { let date: Date; let windows: [QuotaWindow] }
    static func save(_ w: [QuotaWindow], for id: String) {
        if let d = try? JSONEncoder().encode(Entry(date: Date(), windows: w)) { UserDefaults.standard.set(d, forKey: "quota." + id) }
    }
    static func load(for id: String) -> (date: Date, windows: [QuotaWindow])? {
        guard let d = UserDefaults.standard.data(forKey: "quota." + id), let e = try? JSONDecoder().decode(Entry.self, from: d) else { return nil }
        return (e.date, e.windows)
    }
}
