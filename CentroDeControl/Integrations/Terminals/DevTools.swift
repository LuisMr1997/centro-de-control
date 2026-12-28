import AppKit
import Observation

/// Detects terminals, editors and agent CLIs (nothing is hard-coded to this machine) and opens a project in them.
@Observable
final class DevTools {
    /// Known terminals, in the order we prefer them when the user has not chosen one.
    nonisolated static let knownTerminals: [(String, String)] = [
        ("dev.warp.Warp-Stable", "Warp"), ("dev.warp.Warp-Preview", "Warp Preview"),
        ("com.mitchellh.ghostty", "Ghostty"), ("com.googlecode.iterm2", "iTerm2"),
        ("net.kovidgoyal.kitty", "kitty"), ("com.github.wez.wezterm", "WezTerm"),
        ("org.alacritty", "Alacritty"), ("co.zeit.hyper", "Hyper"), ("org.tabby", "Tabby"),
        ("com.apple.Terminal", "Terminal"),
    ]

    /// Agent CLIs we know how to name; anything installed among them is offered.
    nonisolated static let knownAgents: [(String, String)] = [
        ("claude", "Claude Code"), ("opencode", "OpenCode"), ("hermes", "Hermes"), ("codex", "Codex"),
        ("gemini", "Gemini CLI"), ("cursor-agent", "Cursor Agent"), ("amp", "Amp"), ("goose", "Goose"),
        ("aider", "Aider"), ("qwen", "Qwen Code"), ("crush", "Crush"), ("droid", "Factory Droid"),
        ("kiro-cli", "Kiro"), ("copilot", "GitHub Copilot CLI"), ("cline", "Cline"), ("kilo", "Kilo Code"),
        ("gentle-shell", "Gentle Shell"),
    ]

    private(set) var terminals: [TerminalApp] = []
    private(set) var editors: [EditorApp] = []
    private(set) var agents: [CodingAgent] = []
    /// Editor bundle id chosen in Settings ("" = automatic: the best one for each project).
    var editorChoice: String {
        didSet { UserDefaults.standard.set(editorChoice, forKey: "editorBundle") }
    }
    private(set) var detecting = false

    /// Terminal bundle id chosen in Settings ("" = automatic).
    var terminalChoice: String {
        didSet { UserDefaults.standard.set(terminalChoice, forKey: "terminalBundle") }
    }
    /// Agent opened by the terminal button ("" = libre).
    var defaultAgent: String {
        didSet { UserDefaults.standard.set(defaultAgent, forKey: "terminalAgent") }
    }

    init() {
        terminalChoice = UserDefaults.standard.string(forKey: "terminalBundle") ?? ""
        defaultAgent = UserDefaults.standard.string(forKey: "terminalAgent") ?? ""
        editorChoice = UserDefaults.standard.string(forKey: "editorBundle") ?? ""
        detectTerminals()
    }

    func editor(for p: Project) -> EditorApp? {
        editors.first { $0.bundleID == editorChoice } ?? EditorApp.best(for: p, among: editors)
    }

    func openInEditor(_ path: String, with e: EditorApp?) {
        guard let e else { NSWorkspace.shared.open(URL(fileURLWithPath: path)); return }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: e.url, configuration: NSWorkspace.OpenConfiguration())
    }

    var terminal: TerminalApp? {
        terminals.first { $0.bundleID == terminalChoice } ?? terminals.first
    }

    var agent: CodingAgent? { agents.first { $0.command == defaultAgent } }

    func detectTerminals() {
        terminals = Self.knownTerminals.compactMap { id, name in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { TerminalApp(bundleID: id, name: name, url: $0) }
        }
        editors = EditorApp.installed()
    }

    func detectAgents() async {
        detecting = true
        let found = await Task.detached { Self.findAgents() }.value
        agents = found
        detecting = false
    }

    /// Asks the user's own login+interactive shell, so nvm/asdf/brew paths from their rc files count.
    nonisolated static func findAgents() -> [CodingAgent] {
        let names = knownAgents.map(\.0).joined(separator: " ")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: userShell)
        p.arguments = ["-lic", "for a in \(names); do p=$(command -v $a 2>/dev/null) && [ -x \"$p\" ] && echo \"@@AGENT $a=$p\"; done; echo @@ALIASES; alias"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: killer)
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        killer.cancel()
        var found: [String: String] = [:]
        let parts = out.components(separatedBy: "@@ALIASES\n")
        for line in parts[0].split(separator: "\n") where line.hasPrefix("@@AGENT ") {
            let kv = line.dropFirst(8).split(separator: "=", maxSplits: 1)
            if kv.count == 2 { found[String(kv[0])] = String(kv[1]) }
        }
        let base = knownAgents.compactMap { cmd, name in found[cmd].map { CodingAgent(command: cmd, name: name, path: $0) } }
        return AgentProfiles.variants(base: base, aliases: AgentProfiles.parseAliases(parts.count > 1 ? parts[1] : ""),
                                      home: NSHomeDirectory())
    }

    /// A variable as the user's login shell sets it (GUI apps do not read .zshrc). Empty -> nil.
    nonisolated static func loginEnv(_ name: String) -> String? {
        guard name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
        return MachinePaths.run(userShell, ["-lic", "printf '%s' \"$\(name)\""]).map { $0.split(separator: "\n").last.map(String.init) ?? $0 }
    }

    nonisolated static var userShell: String {
        if let pw = getpwuid(getuid()), let sh = pw.pointee.pw_shell { return String(cString: sh) }
        return ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    }

    /// Opens `dir` in `terminal` (default: the chosen one); with an agent, starts it there and
    /// leaves the shell open when the agent exits.
    func open(_ dir: String, agent: CodingAgent?, in terminal: TerminalApp? = nil) {
        guard let term = terminal ?? self.terminal else { return }
        let command = (agent != nil && term.runsCommands) ? agent!.command : nil
        Self.launch(term, dir: dir, command: command)
    }
}
