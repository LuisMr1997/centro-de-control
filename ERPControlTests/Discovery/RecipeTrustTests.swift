import Foundation
import Testing
@testable import Centro_de_Control

/// S13: no command of a user recipe runs before its review. In the serialized suite that owns `trustedRecipes`.
/// Each command leaves a marker file in the scratch folder when it runs.
extension UserRecipeTests {
    private var checked: String { scratch.path + "/checked" }
    private var installed: String { scratch.path + "/ran-install" }
    private var launched: String { scratch.path + "/launched" }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    private func recipeJSON(checkArg: String = "", extra: String = "") -> String {
        """
        {"id":"s13","name":"Probe","language":"Probe","priority":100,"detect":{"files":["probe.txt"]},\(extra)
         "installedCheck":"touch '\(checked)' \(checkArg)","install":[{"run":"touch '\(installed)'"}],
         "run":[{"label":"dev","run":"touch '\(launched)'"},{"label":"other","run":"echo other"}]}
        """
    }

    /// A repo recognised only by the user recipe, scanned and planned with a catalog that has it.
    private func withUserRecipe(_ json: String? = nil, _ body: (Project, Runnable, Recipe) throws -> Void) throws {
        scratch.write("user/s13.json", json ?? recipeJSON())
        scratch.write("repo/probe.txt", "")
        let catalog = RecipeCatalog.load(bundled: bundled, userDir: userDir)
        try RecipeCatalog.$scoped.withValue(catalog) {
            let p = ProjectScanner.project(at: scratch.path + "/repo", env: scratch.path, group: "x")
            try body(p, try #require(p.runnables.first), try #require(catalog.recipe("s13")))
        }
    }

    /// What `body` writes to the process's stderr, with its result.
    private func capturingStderr(_ body: () -> Int32) throws -> (code: Int32, text: String) {
        let file = scratch.write("stderr-\(UUID().uuidString)", "")
        let out = open(file, O_WRONLY | O_APPEND), saved = dup(2)
        try #require(out >= 0 && saved >= 0)
        dup2(out, 2)
        let code = body()
        dup2(saved, 2)
        close(saved); close(out)
        return (code, try String(contentsOfFile: file, encoding: .utf8))
    }

    private var refusal: String {
        "RECETA SIN REVISAR «Probe» (\(userDir)/s13.json): no se ejecutó ninguno de sus comandos. Abre el proyecto en la app, revisa la receta en «Preparar» o «Levantar» y vuelve a intentarlo.\n"
    }

    @Test("unreviewed recipe: plan and readiness ask for the review and never run its installedCheck")
    func unreviewedNeverChecks() throws {
        try keepingTrust {
            try withUserRecipe { p, r, _ in
                let plan = SetupPlanner.plan(p, dockerUp: true)
                #expect(!exists(checked))
                let gate = SetupPlanner.blocking(p, r, dockerUp: true)
                #expect(!exists(checked))
                #expect(gate.first?.id == "review|s13")
                #expect(plan.steps.first { $0.kind == .deps }?.satisfied == false)
                let shown = plan.steps.first { $0.id == "review|s13" }?.display ?? ""
                #expect(shown.contains("touch '\(checked)'") && shown.contains("touch '\(launched)'") && shown.contains("echo other"))
            }
        }
    }

    @Test("unreviewed recipe with nothing left to install still does not pass the readiness gate")
    func unreviewedInstalledStillGated() throws {
        try keepingTrust {
            try withUserRecipe(recipeJSON(extra: #""installed":["probe.txt"],"#)) { p, r, _ in
                #expect(SetupPlanner.blocking(p, r, dockerUp: true).map(\.id) == ["review|s13"])
            }
        }
    }

    @Test("reviewed recipe: its installedCheck runs and decides")
    func reviewedChecks() throws {
        try keepingTrust {
            try withUserRecipe { p, r, recipe in
                recipe.trust()
                #expect(SetupPlanner.blocking(p, r, dockerUp: true).isEmpty)
                #expect(exists(checked))
            }
        }
    }

    @Test("a reviewed recipe that changed needs the review again before its installedCheck runs")
    func changedNeedsReview() throws {
        try keepingTrust {
            try withUserRecipe { _, _, recipe in recipe.trust() }
            try withUserRecipe(recipeJSON(checkArg: "&& true")) { p, r, _ in
                #expect(SetupPlanner.blocking(p, r, dockerUp: true).first?.id == "review|s13")
                #expect(!exists(checked))
            }
        }
    }

    @Test("the review shows every line of a command, not only the last one")
    func reviewShowsWholeCommand() throws {
        try keepingTrust {
            let json = #"{"id":"s13","name":"Probe","language":"Probe","priority":100,"detect":{"files":["probe.txt"]},"#
                + #""tools":[{"command":"s13-no-such-tool","install":"echo t1\necho t2"}],"install":[{"run":"echo i1\necho i2"}],"#
                + #""after":[{"run":"echo a1\necho a2"}],"run":[{"run":"true"}]}"#
            try withUserRecipe(json) { p, _, _ in
                let shown = SetupPlanner.plan(p, dockerUp: true).steps.compactMap(\.display)
                #expect(shown.contains("echo t1\necho t2") && shown.contains("echo i1\necho i2") && shown.contains("echo a1\necho a2"))
            }
        }
    }

    @Test("a bundled recipe never takes a tool installer from an unreviewed user recipe",
          .enabled(if: !RecipeEngine.onPath("gradle"), "gradle is installed: there is no installer step"))
    func noInstallerFromUnreviewed() throws {
        try keepingTrust {
            scratch.write(["settings.gradle": "include 'api'\n", "build.gradle": "",
                           "api/build.gradle": "plugins { id 'org.springframework.boot' version '3.3.0' }\n"], under: "gr")
            let r = Runnable(path: scratch.path + "/gr/api", name: "api", kind: .recipe(id: NestedApps.gradleRecipe))
            try withUserRecipe(recipeJSON(extra: #""tools":[{"command":"gradle","install":"echo from-user"}],"#)) { _, _, _ in
                let p = Project(path: r.path, name: "api", env: scratch.path, group: "x", branch: nil, lastActivity: nil, runnables: [r])
                let step = try #require(SetupPlanner.plan(p, dockerUp: true).steps.first { $0.id == "tool|gradle" })
                #expect(step.command?.contains("from-user") == false && !step.detail.contains("from-user"))
            }
        }
    }

    @Test("--setup-run refuses an unreviewed recipe: stderr, exit 77, nothing run or written")
    func setupRunRefuses() throws {
        try keepingTrust {
            scratch.write("repo/.env.example", "A=1\n")
            try withUserRecipe { p, _, _ in
                let r = try capturingStderr { SetupRun.run(p.path) }
                #expect(r.code == 77)
                #expect(r.text.contains(refusal))
                #expect(!exists(checked) && !exists(installed) && !exists(p.path + "/.env"))
            }
        }
    }

    @Test("--selftest refuses an unreviewed recipe: stderr, exit 77, nothing launched")
    func selfTestRefuses() throws {
        try keepingTrust {
            try withUserRecipe { p, _, _ in
                let r = try capturingStderr { SelfTest.run([p.path]) }
                #expect(r.code == 77)
                #expect(r.text.contains(refusal))
                #expect(!exists(checked) && !exists(installed) && !exists(launched))
            }
        }
    }

    @Test("regression: --setup-run runs the steps of a reviewed recipe")
    func setupRunReviewed() throws {
        try keepingTrust {
            try withUserRecipe(recipeJSON(checkArg: "&& false")) { p, _, recipe in
                recipe.trust()
                let r = try capturingStderr { SetupRun.run(p.path) }
                #expect(r.code == 0 && !r.text.contains("RECETA SIN REVISAR"))
                #expect(exists(checked) && exists(installed))
            }
        }
    }

    @Test("regression: a bundled recipe's installedCheck runs with no review")
    func bundledChecks() throws {
        scratch.write("repo/probe.txt", "")
        let catalog = RecipeCatalog.load(bundled: Data("[\(recipeJSON())]".utf8), userDir: scratch.path + "/none")
        try RecipeCatalog.$scoped.withValue(catalog) {
            let p = ProjectScanner.project(at: scratch.path + "/repo", env: scratch.path, group: "x")
            let r = try #require(p.runnables.first)
            #expect(SetupPlanner.blocking(p, r, dockerUp: true).isEmpty)
            #expect(exists(checked))
            #expect(!SetupPlanner.plan(p, dockerUp: true).steps.contains { $0.id.hasPrefix("review|") })
        }
    }
}
