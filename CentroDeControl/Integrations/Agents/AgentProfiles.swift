import Foundation

/// Agent profiles beyond the bare CLI: the user's shell aliases that wrap an agent (e.g. claude-trabajo).
/// Only aliases count: a profile the user never gave a launcher (e.g. `hermes -p coder`) stays hidden.
nonisolated enum AgentProfiles {
    struct Alias: Equatable { let name: String; let value: String }

    static func parseAliases(_ out: String) -> [Alias] {
        out.split(separator: "\n").compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("alias ") { line.removeFirst(6) }   // bash prints `alias x='…'`, zsh `x='…'`
            guard let eq = line.firstIndex(of: "="), eq != line.startIndex else { return nil }
            let name = String(line[..<eq])
            guard !name.contains(" ") else { return nil }
            return Alias(name: name, value: words(String(line[line.index(after: eq)...])).joined(separator: " "))
        }
    }

    /// Minimal POSIX word splitting: '…', "…" and backslash escapes; no expansion.
    static func words(_ s: String) -> [String] {
        var out: [String] = [], cur = "", inWord = false
        var quote: Character? = nil, escape = false
        for c in s {
            if escape { cur.append(c); escape = false; continue }
            if let q = quote {
                if c == q { quote = nil } else if c == "\\" && q == "\"" { escape = true } else { cur.append(c) }
                continue
            }
            switch c {
            case "'", "\"": quote = c; inWord = true
            case "\\": escape = true; inWord = true
            case " ", "\t":
                if inWord { out.append(cur); cur = ""; inWord = false }
            default: cur.append(c); inWord = true
            }
        }
        if inWord { out.append(cur) }
        return out
    }

    private static let wrappers: Set<String> = ["env", "command", "exec", "noglob", "nocorrect", "builtin"]
    /// Env vars that point an agent at another config home; their folder names the profile.
    private static let homeVars = ["claude": "CLAUDE_CONFIG_DIR", "hermes": "HERMES_HOME", "codex": "CODEX_HOME",
                                   "opencode": "OPENCODE_CONFIG_DIR", "gemini": "GEMINI_CLI_HOME"]

    /// Base agents, each followed by its alias profiles, by name.
    static func variants(base: [CodingAgent], aliases: [Alias], home: String) -> [CodingAgent] {
        func expand(_ p: String) -> String {
            var p = p.replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home)
            if p.hasPrefix("~/") { p = home + p.dropFirst() }
            return p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p
        }
        func label(fromDir dir: String, agent: String) -> String {
            var n = (dir as NSString).lastPathComponent
            if n.hasPrefix(".") { n.removeFirst() }
            if n.hasPrefix(agent + "-") { n.removeFirst(agent.count + 1) }
            return n
        }
        var byAgent: [String: [CodingAgent]] = [:]

        for a in aliases {
            var env: [String: String] = [:]
            var w = words(a.value)[...]
            while let f = w.first, wrappers.contains(f) || f.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil {
                if let eq = f.firstIndex(of: "=") { env[String(f[..<eq])] = expand(String(f[f.index(after: eq)...])) }
                w = w.dropFirst()
            }
            guard let exe = w.first.map({ ($0 as NSString).lastPathComponent }),
                  let b = base.first(where: { $0.command == exe }), a.name != exe else { continue }
            let args = Array(w.dropFirst())
            var profile: String?
            for (i, arg) in args.enumerated() {
                if (arg == "-p" || arg == "--profile"), i + 1 < args.count { profile = args[i + 1]; break }
                if arg.hasPrefix("--profile=") { profile = String(arg.dropFirst(10)); break }
            }
            let dir = homeVars[exe].flatMap { env[$0] }
            let name = profile ?? dir.map { label(fromDir: $0, agent: exe) }
                ?? (a.name.hasPrefix(exe + "-") ? String(a.name.dropFirst(exe.count + 1)) : a.name)
            guard !name.isEmpty else { continue }
            let homes = env.filter { Set(homeVars.values).contains($0.key) }
            byAgent[exe, default: []].append(CodingAgent(command: a.name, name: "\(b.name) · \(name)", path: b.path, env: homes))
        }
        return base.flatMap { [$0] + (byAgent[$0.command] ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }
}
