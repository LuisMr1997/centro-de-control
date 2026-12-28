import Foundation

/// Machine reads that used to close `--agents-check` / `--quota-check` (the pure cases live in `CentroDeControlTests`):
/// - `--agents-scan`: the agent CLIs and profiles detected on this Mac.
/// - `--quota-scan`: the live usage of every account of those agents, through CodexBar (network).
nonisolated enum AgentsDiagnostics {
    static func agents() -> Int32 {
        print("--- este Mac")
        for a in DevTools.findAgents() { print("  \(a.name)  ->  \(a.command)") }
        return 0
    }

    static func quota() -> Int32 {
        print("--- este Mac")
        let live = DevTools.findAgents()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: [QuotaAccount] = []
        Task.detached { out = await QuotaLoader.load(agents: live); done.signal() }
        done.wait()
        for a in out {
            print("  \(a.name) [\(a.plan ?? "-")] ← \(a.usedBy.joined(separator: ", "))", a.error.map { "· \($0.prefix(90))" } ?? "")
            for w in a.windows { print("     \(w.title): usado \(Int(w.used)) %") }
        }
        return 0
    }
}
