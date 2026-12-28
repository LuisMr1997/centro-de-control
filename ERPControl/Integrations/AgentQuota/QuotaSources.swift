import Foundation

/// What to fetch for the detected agents: one CodexBar provider per agent CLI, one account per config home.
nonisolated enum QuotaSources {
    /// Agent CLI -> CodexBar provider id. Agents that only use API keys (aider, goose…) have no quota to show.
    static let providerOf: [String: String] = [
        "claude": "claude", "codex": "codex", "copilot": "copilot", "gemini": "gemini", "opencode": "opencode",
        "cursor-agent": "cursor", "amp": "amp", "kiro-cli": "kiro", "kilo": "kilo", "droid": "factory", "qwen": "qwen-cloud",
    ]
    /// Env var that selects another account of the same provider.
    static let accountVar: [String: String] = ["claude": "CLAUDE_CONFIG_DIR", "codex": "CODEX_HOME"]

    static let displayName: [String: String] = [
        "claude": "Claude", "codex": "Codex", "copilot": "Copilot", "gemini": "Gemini", "opencode": "OpenCode",
        "cursor": "Cursor", "amp": "Amp", "kiro": "Kiro", "kilo": "Kilo", "factory": "Droid", "qwen-cloud": "Qwen",
    ]

    /// One account per (provider, config home), in agent order; launchers sharing a home share the account.
    static func plan(_ agents: [CodingAgent]) -> [QuotaAccount] {
        var out: [QuotaAccount] = []
        for a in agents {
            // the CLI behind the entry: its own command, or the one an alias's config home belongs to
            let base = a.command.split(separator: " ").first.map(String.init) ?? a.command
            var provider = providerOf[base]
            if provider == nil { provider = accountVar.first { a.env[$0.value] != nil }?.key }
            guard let provider else { continue }
            let key = accountVar[provider]
            let home = key.flatMap { a.env[$0] }
            let id = provider + (home.map { ":" + $0 } ?? "")
            if let i = out.firstIndex(where: { $0.id == id }) { out[i].usedBy.append(a.name); continue }
            let profile = a.name.components(separatedBy: " · ").dropFirst().first
            let name = (displayName[provider] ?? provider.capitalized) + (home != nil ? profile.map { " · \($0)" } ?? "" : "")
            out.append(QuotaAccount(id: id, provider: provider, name: name, usedBy: [a.name],
                                    env: home.map { [key!: $0] } ?? [:]))
        }
        return out
    }
}
