import Foundation
import Testing
@testable import Centro_de_Control

/// Pace of a usage window (S12): elapsed share, status, how far ahead, when it runs out.
struct QuotaPaceTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(_ used: Double, leftDays: Double) -> QuotaWindow {
        QuotaWindow(title: "Semana", used: used, resetsAt: now.addingTimeInterval(leftDays * 86400), duration: 7 * 86400)
    }

    private var fast: QuotaPace { QuotaPace.of(window(80, leftDays: 3.5), now: now) }

    @Test("pace elapsed")
    func elapsed() { #expect(fast.elapsed == 0.5) }

    @Test("pace fast")
    func isFast() { #expect(fast.status == .fast) }

    @Test("pace delta")
    func delta() { #expect(fast.delta.map { Int($0.rounded()) } == 30) }

    @Test("runs out before reset")
    func runsOut() { #expect(fast.runsOutAt.map { Int($0.timeIntervalSince(now) / 3600) } == 21) }

    @Test("pace on track")
    func onTrack() { #expect(QuotaPace.of(window(50, leftDays: 3.5), now: now).status == .onTrack) }

    @Test("pace relaxed")
    func relaxed() { #expect(QuotaPace.of(window(10, leftDays: 3.5), now: now).status == .relaxed) }

    @Test("pace exhausted")
    func exhausted() { #expect(QuotaPace.of(window(100, leftDays: 1), now: now).status == .exhausted) }
}

/// One usage account per provider and config home, from the detected agents (`--quota-scan` shows the live ones).
struct QuotaSourcesTests {
    let accounts = QuotaSources.plan([
        CodingAgent(command: "claude", name: "Claude Code", path: "/b/claude"),
        CodingAgent(command: "claude-trabajo", name: "Claude Code · trabajo", path: "/b/claude", env: ["CLAUDE_CONFIG_DIR": "/u/.claude-trabajo"]),
        CodingAgent(command: "hermes", name: "Hermes", path: "/b/hermes"),
        CodingAgent(command: "hermes-trabajo", name: "Hermes · trabajo", path: "/b/hermes", env: ["CLAUDE_CONFIG_DIR": "/u/.claude-trabajo"]),
        CodingAgent(command: "copilot", name: "GitHub Copilot CLI", path: "/b/copilot"),
        CodingAgent(command: "aider", name: "Aider", path: "/b/aider"),
    ])

    @Test("accounts")
    func names() { #expect(accounts.map(\.name) == ["Claude", "Claude · trabajo", "Copilot"]) }

    @Test("account env")
    func env() { #expect(accounts.map { $0.env["CLAUDE_CONFIG_DIR"] ?? "-" } == ["-", "/u/.claude-trabajo", "-"]) }

    @Test("used by")
    func usedBy() {
        #expect(accounts.map { $0.usedBy.joined(separator: "+") } == ["Claude Code", "Claude Code · trabajo+Hermes · trabajo", "GitHub Copilot CLI"])
    }
}

/// `codexbar usage --format json` answers: windows, plan, errors and labels.
struct CodexBarParsingTests {
    let blank = QuotaAccount(id: "t", provider: "claude", name: "Claude", usedBy: [])
    let ok = #"[{"provider":"claude","source":"claude","rateWindowLabels":{"primary":"Session","secondary":"Weekly","tertiary":"Sonnet"},"usage":{"accountEmail":"a@b.com","loginMethod":"Ultra","updatedAt":"2026-11-18T20:53:15Z","primary":{"usedPercent":12,"resetsAt":"2026-11-18T23:00:00Z","windowMinutes":300},"secondary":{"usedPercent":70,"resetsAt":"2026-11-22T13:00:00Z","windowMinutes":10080},"tertiary":null}}]"#
    let err = #"[{"provider":"copilot","source":"auto","error":{"code":1,"kind":"provider","message":"No available fetch strategy for copilot."}}]"#

    private var parsed: QuotaAccount { CodexBarParsing.parse(Data(ok.utf8), into: blank) }
    private var failed: QuotaAccount { CodexBarParsing.parse(Data(err.utf8), into: blank) }

    @Test("windows")
    func windows() { #expect(parsed.windows.map { "\($0.title) \(Int($0.used))" } == ["Sesión 12", "Semana 70"]) }

    @Test("plan/email")
    func planEmail() { #expect([parsed.plan ?? "-", parsed.email ?? "-"] == ["Ultra", "a@b.com"]) }

    @Test("reset + duration")
    func resetAndDuration() {
        #expect(parsed.windows.first.map { [Int($0.resetsAt?.timeIntervalSince1970 ?? 0), Int($0.duration ?? 0)] } == [1795042800, 18000])
    }

    @Test("error kept")
    func errorKept() { #expect(failed.error == "No available fetch strategy for copilot.") }

    @Test("not connected")
    func notConnected() { #expect(failed.notConnected == true) }

    @Test("timeout is not 'not connected'")
    func timeoutConnected() { #expect(CodexBarParsing.isNotConnected("The request timed out.") == false) }

    @Test("labels")
    func labels() {
        #expect([CodexBarParsing.label("Weekly", minutes: nil), CodexBarParsing.label(nil, minutes: 43200),
                 CodexBarParsing.label("Premium requests", minutes: nil)] == ["Semana", "Mes", "Premium requests"])
    }
}
