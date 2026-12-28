import Foundation
import Testing
@testable import Centro_de_Control

/// S47 verifier findings on the readiness gate: installs that are not node_modules/nvm, build outputs, wrapper-less modules.
struct ReadinessFixTests {
    let scratch = ScratchFolder("readiness-fix")

    private func project(_ r: Runnable) -> Project {
        Project(path: r.path, name: r.name, env: scratch.path, group: "x", branch: nil, lastActivity: nil, runnables: [r])
    }

    /// A Node install on this Mac that answers `node -v` (Homebrew/PATH style: a loose binary, version unknown by path).
    private func fakeNode(_ dir: String, version: String, works: Bool = true) {
        let p = scratch.write("\(dir)/node", works ? "#!/bin/sh\necho v\(version)\n" : "#!/bin/sh\necho 'dyld: Library not loaded' >&2\nexit 134\n")
        chmod(p, 0o755)
    }

    // MARK: A1 Yarn Berry PnP

    @Test("Yarn PnP install (.pnp.cjs) counts as installed dependencies", arguments: [".pnp.cjs", ".pnp.loader.mjs", ".yarn/install-state.gz"])
    func yarnPnP(_ marker: String) {
        scratch.write("pnp/package.json", #"{"packageManager":"yarn@4.5.0","scripts":{"dev":"vite"}}"#)
        scratch.write("pnp/yarn.lock", "")
        scratch.write("pnp/" + marker, "")
        let r = Runnable(path: scratch.path + "/pnp", name: "pnp", kind: .web(manager: "yarn", scripts: ["dev"]))
        #expect(!SetupPlanner.blocking(project(r), r, dockerUp: true).map(\.kind).contains(.deps))
    }

    // MARK: A2 Node outside nvm

    @Test("a working Node outside nvm is found with its version; a broken one is not")
    func nodeDiscovery() {
        fakeNode("brew/bin", version: "24.1.0")
        fakeNode("broken/bin", version: "25.0.0", works: false)
        let found = NodeMachine.scan(home: scratch.path + "/home", pathDirs: [scratch.path + "/broken/bin", scratch.path + "/brew/bin"])
        #expect(found.installs.map(\.version) == ["24.1.0"] && !found.hasNvm)
    }

    @Test("Node from Homebrew/PATH satisfying engines.node -> not gated on Node")
    func nodeOutsideNvmSatisfies() {
        fakeNode("brew/bin", version: "24.1.0")
        scratch.write("app/package.json", #"{"engines":{"node":">=22.15"},"scripts":{"dev":"node s.js"}}"#)
        scratch.mkdir("app/node_modules")
        let r = Runnable(path: scratch.path + "/app", name: "app", kind: .web(manager: "npm", scripts: ["dev"]))
        let machine = NodeMachine.scan(home: scratch.path + "/home", pathDirs: [scratch.path + "/brew/bin"])
        let node = SetupPlanner.plan(project(r), only: r, dockerUp: true, node: machine).steps.first { $0.kind == .node }
        #expect(node?.satisfied == true)
    }

    @Test("no Node satisfies and nvm is absent -> the step installs with mise, never nvm")
    func nodeMissingWithoutNvm() {
        fakeNode("brew/bin", version: "24.1.0")
        scratch.write("old/.nvmrc", "18\n")
        scratch.write("old/package.json", #"{"scripts":{"dev":"node s.js"}}"#)
        let r = Runnable(path: scratch.path + "/old", name: "old", kind: .web(manager: "npm", scripts: ["dev"]))
        let machine = NodeMachine.scan(home: scratch.path + "/home", pathDirs: [scratch.path + "/brew/bin"])
        let node = SetupPlanner.plan(project(r), only: r, dockerUp: true, node: machine).steps.first { $0.kind == .node }
        #expect(node?.satisfied == false)
        #expect(node?.command?.contains("install node@18") == true && node?.command?.contains("nvm") == false)
    }

    @Test("regression: nvm installs are still found by folder")
    func nvmStillFound() {
        scratch.mkdir("home/.nvm/versions/node/v22.18.0/bin")
        scratch.write("home/.nvm/nvm.sh", "")
        let found = NodeMachine.scan(home: scratch.path + "/home", pathDirs: [])
        #expect(found.installs.map(\.version) == ["22.18.0"] && found.hasNvm)
    }

    // MARK: A3 build outputs are not dependencies

    @Test("fresh clone of a build-tool project (no target/build/obj yet) is not gated on «Dependencias»",
          arguments: [("pom.xml", "<project><artifactId>a</artifactId></project>", "java-maven"),
                      ("Cargo.toml", "[package]\nname = \"a\"\n", "rust")])
    func buildOutputsNotDeps(_ file: String, _ text: String, _ recipe: String) {
        scratch.write("b/" + file, text)
        scratch.write("b/mvnw", "#!/bin/sh\n")
        let r = Runnable(path: scratch.path + "/b", name: "b", kind: .recipe(id: recipe))
        #expect(!SetupPlanner.blocking(project(r), r, dockerUp: true).map(\.kind).contains(.deps))
    }

    @Test("regression: real dependency folders still gate (Python venv)")
    func realDepsStillGate() {
        scratch.write("py/manage.py", "")
        scratch.write("py/requirements.txt", "django\n")
        let r = Runnable(path: scratch.path + "/py", name: "py", kind: .recipe(id: "python-django"))
        #expect(SetupPlanner.blocking(project(r), r, dockerUp: true).map(\.kind).contains(.deps))
    }

    // MARK: A4 module without a wrapper

    @Test("Gradle module whose build has no gradlew and no gradle on PATH -> a gradle tool step")
    func moduleNeedsBuildTool() throws {
        scratch.write(["settings.gradle": "include 'svc:api'\n", "build.gradle": "",
                       "svc/api/build.gradle": "plugins { id 'org.springframework.boot' version '3.3.0' }\n"], under: "gr")
        let r = Runnable(path: scratch.path + "/gr/svc/api", name: "svc/api", kind: .recipe(id: NestedApps.gradleRecipe))
        let steps = SetupPlanner.plan(project(r), only: r, dockerUp: true).steps
        let tool = try #require(steps.first { $0.id == "tool|gradle" })
        #expect(tool.satisfied == RecipeEngine.onPath("gradle"))
        #expect(tool.detail.contains("gradle") && (tool.satisfied || tool.command?.contains("gradle") == true))
    }

    @Test("regression: module with the wrapper at its build root needs no build tool")
    func moduleWithWrapper() {
        scratch.write(["settings.gradle": "include 'api'\n", "gradlew": "#!/bin/sh\n",
                       "api/build.gradle": "plugins { id 'org.springframework.boot' version '3.3.0' }\n"], under: "gw")
        let r = Runnable(path: scratch.path + "/gw/api", name: "api", kind: .recipe(id: NestedApps.gradleRecipe))
        #expect(!SetupPlanner.plan(project(r), only: r, dockerUp: true).steps.contains { $0.id == "tool|gradle" })
    }
}
