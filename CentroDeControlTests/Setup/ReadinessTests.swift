import Foundation
import Testing
@testable import Centro_de_Control

/// S47 a: before any launch the setup plan of THAT runnable is checked; what is missing opens the setup modal.
struct ReadinessTests {
    let scratch = ScratchFolder("readiness")

    /// A Next.js app as cloned: package.json + yarn.lock, no node_modules (a real case).
    private func nextApp(_ name: String = "next") -> (Project, Runnable) {
        scratch.write("\(name)/package.json", #"{"scripts":{"dev":"next dev -p 3100"},"dependencies":{"next":"16.0.0"}}"#)
        scratch.write("\(name)/yarn.lock", "")
        let path = scratch.path + "/" + name
        let r = Runnable(path: path, name: name, kind: .web(manager: "yarn", scripts: ["dev"]))
        return (Project(path: path, name: name, env: scratch.path, group: "x", branch: nil, lastActivity: nil, runnables: [r]), r)
    }

    private func blocking(_ p: Project, _ r: Runnable) -> [SetupStep] { SetupPlanner.blocking(p, r, dockerUp: true) }

    @Test("dependencies not installed -> blocks the launch")
    func depsMissingBlocks() {
        let (p, r) = nextApp()
        #expect(blocking(p, r).map(\.kind).contains(.deps))
    }

    @Test("regression: dependencies installed -> not blocked by them")
    func depsInstalled() {
        let (p, r) = nextApp()
        scratch.mkdir("next/node_modules")
        #expect(!blocking(p, r).map(\.kind).contains(.deps))
    }

    @Test("the env file the project expects is absent -> blocks, naming that file")
    func envAbsentBlocks() {
        let (p, r) = nextApp()
        scratch.mkdir("next/node_modules")
        scratch.write("next/.env.development.local.example", "API=http://localhost:4000\n")
        #expect(blocking(p, r).filter { $0.kind == .env }.map(\.id) == ["env|\(r.path)/.env.development.local"])
    }

    @Test("one env file of the folder exists -> the other templates do not block")
    func oneEnvExists() {
        let (p, r) = nextApp()
        scratch.mkdir("next/node_modules")
        scratch.write("next/.env.example", "A=1\n")
        scratch.write("next/.env.development.local.example", "B=2\n")
        scratch.write("next/.env.development.local", "B=2\n")
        #expect(!blocking(p, r).map(\.kind).contains(.env))
    }

    @Test("one env file of the folder exists -> the modal does not write the others either")
    func oneEnvExistsModal() {
        let (p, r) = nextApp()
        scratch.write("next/.env.example", "A=1\n")
        scratch.write("next/.env.development.local.example", "B=2\n")
        scratch.write("next/.env.development.local", "B=2\n")
        let envSteps = SetupPlanner.plan(p, only: r, dockerUp: true).steps.filter { $0.kind == .env }
        #expect(envSteps.count == 2 && envSteps.allSatisfy(\.satisfied))
    }

    @Test("ERP launcher projects never go through the gate")
    func stackNotGated() {
        let path = scratch.path + "/erp"
        let r = Runnable(path: path, name: "erp", kind: .stack(script: path + "/docs_lm/levantar-local.sh", group: .of(repo: path)))
        let p = Project(path: path, name: "erp", env: scratch.path, group: "x", branch: nil, lastActivity: nil, runnables: [r])
        #expect(blocking(p, r).isEmpty)
    }

    @Test("the plan of one runnable: its steps only, and it launches that runnable")
    func planOfOneRunnable() {
        scratch.write("mono/a/package.json", #"{"scripts":{"dev":"node a.js"}}"#)
        scratch.write("mono/b/package.json", #"{"scripts":{"dev":"node b.js"}}"#)
        let root = scratch.path + "/mono"
        let a = Runnable(path: root + "/a", name: "a", kind: .web(manager: "npm", scripts: ["dev"]))
        let b = Runnable(path: root + "/b", name: "b", kind: .web(manager: "npm", scripts: ["dev"]))
        let p = Project(path: root, name: "mono", env: scratch.path, group: "x", branch: nil, lastActivity: nil, runnables: [a, b])
        let plan = SetupPlanner.plan(p, only: b, dockerUp: true)
        #expect(plan.steps.filter { $0.kind == .deps }.map(\.dir) == [b.path])
        #expect(plan.steps.last?.title == SetupPlanner.plan(Project(path: root, name: "mono", env: scratch.path, group: "x", branch: nil,
                                                                            lastActivity: nil, runnables: [b]), dockerUp: true).steps.last?.title)
        #expect(plan.steps.last?.dir == b.path)
    }
}
