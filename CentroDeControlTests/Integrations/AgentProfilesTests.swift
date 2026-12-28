import Testing
@testable import Centro_de_Control

/// Alias parsing and profile detection on fixed cases (`--agents-scan` lists what this Mac really has).
struct AgentProfilesTests {
    let home = "/Users/u"
    let base = [CodingAgent(command: "claude", name: "Claude Code", path: "/bin/claude"),
                CodingAgent(command: "hermes", name: "Hermes", path: "/bin/hermes")]
    let zsh = """
    claude-trabajo='CLAUDE_CONFIG_DIR=$HOME/.claude-trabajo claude'
    hermes-trabajo='CLAUDE_CONFIG_DIR=$HOME/.claude-trabajo hermes -p trabajo'
    ll='ls -la'
    claude='claude --verbose'
    cx='codex --profile x'
    """

    private var variants: [CodingAgent] {
        AgentProfiles.variants(base: base, aliases: AgentProfiles.parseAliases(zsh), home: home)
    }

    @Test("zsh aliases parsed")
    func zshAliases() {
        #expect(AgentProfiles.parseAliases(zsh).map(\.name) == ["claude-trabajo", "hermes-trabajo", "ll", "claude", "cx"])
    }

    @Test("bash alias format")
    func bashAlias() {
        #expect(AgentProfiles.parseAliases("alias claude-x='claude --model opus'").map(\.value) == ["claude --model opus"])
    }

    @Test("quote escape")
    func quoteEscape() {
        #expect(AgentProfiles.parseAliases("say='echo '\\''hi'\\'''").map(\.value) == ["echo 'hi'"])
    }

    @Test("names (only aliased profiles)")
    func names() {
        #expect(variants.map(\.name) == ["Claude Code", "Claude Code · trabajo", "Hermes", "Hermes · trabajo"])
    }

    @Test("commands")
    func commands() {
        #expect(variants.map(\.command) == ["claude", "claude-trabajo", "hermes", "hermes-trabajo"])
    }

    @Test("no aliases keeps base")
    func noAliases() {
        #expect(AgentProfiles.variants(base: base, aliases: [], home: home).map(\.command) == ["claude", "hermes"])
    }

    @Test("alias keeps its config home")
    func configHome() {
        #expect(variants.map { $0.env["CLAUDE_CONFIG_DIR"] ?? "-" } == ["-", "/Users/u/.claude-trabajo", "-", "/Users/u/.claude-trabajo"])
    }

    @Test("Gentle Shell is a known agent")
    func gentleShellKnown() {
        #expect(DevTools.knownAgents.first { $0.0 == "gentle-shell" }?.1 == "Gentle Shell")
        #expect(DevTools.knownAgents.first { $0.0 == "claude" }?.1 == "Claude Code")
    }
}
