import Foundation
import Testing
@testable import Centro_de_Control

/// .env parsing (S17): keys, values, inline comments, which values the setup modal asks for.
struct EnvFileTests {
    let parsed = EnvFile.parse("# API base\nAPI_URL=http://localhost:3000\nexport TOKEN=\nSECRET=\"your-secret\" \nPORT=4000 # dev\nbad line\n")

    @Test("parse keys")
    func keys() { #expect(parsed.map(\.key) == ["API_URL", "TOKEN", "SECRET", "PORT"]) }

    @Test("parse value + inline comment")
    func values() { #expect(parsed.map(\.value) == ["http://localhost:3000", "", "your-secret", "4000"]) }

    @Test("comment kept as hint")
    func commentHint() { #expect(parsed.first?.comment == "API base") }

    @Test("placeholders asked")
    func placeholders() { #expect(parsed.map { EnvFile.isPlaceholder($0.value) } == [false, true, true, false]) }

    @Test("node match 22 -> 22.18.0")
    func nodeMatch() {
        #expect(SetupPlanner.matches("22.18.0", "22") && !SetupPlanner.matches("20.1.0", "22") && SetupPlanner.matches("16.16.0", "16.16"))
    }
}

/// Setup plan (S17) on a scratch pnpm monorepo: steps in order, dependencies at the lockfile root, .env from the
/// example. Each test builds its own folder.
struct SetupPlannerTests {
    let scratch = ScratchFolder("setup")
    var repo: String { scratch.path + "/demo" }
    var app: String { repo + "/apps/web" }
    let project: Project

    init() {
        let repo = scratch.path + "/demo", app = repo + "/apps/web"
        scratch.write("demo/apps/web/package.json", "{\"scripts\":{\"dev\":\"node s.js\"}}")
        scratch.write("demo/pnpm-lock.yaml", "")
        scratch.write("demo/apps/web/.nvmrc", "22\n")
        scratch.write("demo/apps/web/.env.example", "A=1\nKEY=\n")
        project = Project(path: repo, name: "demo", env: scratch.path, group: "x", branch: nil, lastActivity: nil,
                          runnables: [Runnable(path: app, name: "apps/web", kind: .web(manager: "pnpm", scripts: ["dev"]))])
    }

    private var plan: SetupPlan { SetupPlanner.plan(project, dockerUp: true) }

    private func env() -> String { (try? String(contentsOfFile: app + "/.env", encoding: .utf8)) ?? "" }

    /// Writes the .env from the example with KEY=abc (the first answer of the modal).
    private func writeFirstEnv() throws {
        let need = try #require(plan.envs.first)
        try EnvFile.write(need, values: ["KEY": "abc"])
    }

    @Test("plan kinds")
    func kinds() { #expect(plan.steps.map(\.kind) == [.node, .manager, .deps, .env, .launch]) }

    @Test("deps at the lockfile root")
    func depsAtRoot() { #expect(plan.steps.first { $0.kind == .deps }?.dir == repo) }

    @Test("pnpm install without TTY")
    func pnpmWithoutTTY() { #expect(plan.steps.first { $0.kind == .deps }?.command?.contains("CI=true pnpm install") == true) }

    @Test("env missing 2")
    func envMissing() { #expect(plan.envs.first?.missing.map(\.key) == ["A", "KEY"]) }

    @Test(".env created from example")
    func envCreated() throws {
        try writeFirstEnv()
        #expect(env() == "A=1\nKEY=abc\n")
    }

    @Test("only the new key is missing")
    func onlyNewKey() throws {
        try writeFirstEnv()
        scratch.write("demo/apps/web/.env.example", "A=1\nKEY=abc\nB=2\n")
        #expect(EnvFile.needs(in: app).first?.missing.map(\.key) == ["B"])
    }

    @Test("missing key appended, old values kept")
    func missingKeyAppended() throws {
        try writeFirstEnv()
        scratch.write("demo/apps/web/.env.example", "A=1\nKEY=abc\nB=2\n")
        let again = try #require(EnvFile.needs(in: app).first)
        try EnvFile.write(again, values: [:])
        #expect(env().hasPrefix("A=1\nKEY=abc\n") && env().hasSuffix("B=2\n"))
    }

    @Test("deps satisfied when node_modules exists")
    func depsSatisfied() {
        scratch.mkdir("demo/node_modules")
        #expect(SetupPlanner.plan(project, dockerUp: true).steps.first { $0.kind == .deps }?.satisfied == true)
    }
}
