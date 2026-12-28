import Foundation

extension SetupPlanner {
    /// Runtime (mise or the recipe's installer), tools, dependencies and post-install steps of a recipe.
    nonisolated static func recipeSteps(_ recipe: Recipe, _ dir: String, _ add: (SetupStep) -> Void) {
        let path = RecipeEngine.pathPrelude
        let rtChoice = RecipeEngine.runtime(recipe, dir)
        let pendingTools = (recipe.tools ?? []).filter { ($0.when == nil || RecipeEngine.holds([$0.when!], dir)) && !RecipeEngine.onPath($0.command) }
        if !RecipeEngine.miseInstalled && (rtChoice?.viaMise == true || pendingTools.contains { $0.install.hasPrefix("mise ") }) {
            add(SetupStep(id: "mise", kind: .tool, title: "mise", detail: String(localized: "Gestor de versiones de lenguajes · instalador oficial mise.run (sin Homebrew)"),
                          command: path + ToolLocator.miseBootstrap, dir: dir, satisfied: false))
        }
        if let rt = rtChoice {
            let ok = rt.home != nil || (rt.viaMise ? miseHas(rt.tool, rt.version ?? "latest") : RecipeEngine.onPath(recipe.runtime?.binary ?? rt.tool))
            let how = rt.viaMise ? "mise install \(rt.spec ?? rt.tool)" : (recipe.runtime?.install ?? String(localized: "instálalo a mano"))
            add(SetupStep(id: "runtime|\(rt.spec ?? rt.tool)", kind: .runtime, title: rt.label,
                          detail: ok ? (rt.version == nil ? String(localized: "Instalado") : String(localized: "Instalado · \(rt.reason)")) : "\(how) · \(rt.reason)",
                          command: ok ? nil : path + (rt.viaMise ? "mise install \(ProcessManager.q(rt.spec ?? rt.tool))" : (recipe.runtime?.install ?? "false")),
                          dir: dir, satisfied: ok, shownCommand: ok || rt.viaMise ? nil : recipe.runtime?.install))
        }
        for t in recipe.tools ?? [] where t.when == nil || RecipeEngine.holds([t.when!], dir) {
            let ok = RecipeEngine.onPath(t.command)
            add(SetupStep(id: "tool|\(t.command)", kind: .tool, title: t.command, detail: ok ? String(localized: "Instalado") : t.install,
                          command: ok ? nil : RecipeEngine.prelude(recipe, dir) + t.install, dir: dir, satisfied: ok, shownCommand: ok ? nil : t.install))
        }
        // S47 A4: a module of a multi-module build runs with its build root's wrapper; without one, the build tool must
        // be on this Mac (same install as the root recipes that use it: java-maven, java-gradle)
        if recipe.nested == true, let b = JVMBuild.locate(dir), !b.command.hasPrefix("sh ./") {
            let tool = b.command
            let ok = RecipeEngine.onPath(tool)
            // never the installer of a user recipe nobody reviewed (S13)
            let how = RecipeCatalog.shared.recipes.lazy.filter(\.isTrusted).compactMap { $0.tools?.first { $0.command == tool }?.install }.first
                ?? (tool == "mvn" ? "mise use -g maven@latest" : "mise use -g \(tool)@latest")
            add(SetupStep(id: "tool|\(tool)", kind: .tool, title: tool, detail: ok ? String(localized: "Instalado") : how,
                          command: ok ? nil : RecipeEngine.prelude(recipe, dir) + how, dir: dir, satisfied: ok))
        }
        // S49 b: the application server the app is deployed into (Mule CE of the pom's version, official distribution)
        if recipe.container == "mule3", let m = MuleProject.detect(dir) {
            let ok = MuleRuntime.isInstalled(m.version)
            let home = MuleRuntime.home(m.version).replacingOccurrences(of: NSHomeDirectory(), with: "~")
            add(SetupStep(id: "mule|\(m.version)", kind: .runtime, title: "Mule \(m.version) CE",
                          detail: ok ? String(localized: "Instalado · \(home)") : String(localized: "Se descarga de MuleSoft (repositorio público) a \(home)"),
                          command: ok ? nil : path + MuleRuntime.installCommand(m.version), dir: dir, satisfied: ok))
            // JDBC drivers the sources use and nothing provides (Studio teams copy them into the runtime's lib/opt)
            let repo = MavenAlias.localRepository(project: dir)
            for d in MuleDriver.needed(in: dir, runtimeHome: MuleRuntime.home(m.version)) {
                let ok = d.isInstalled(repo: repo)
                add(SetupStep(id: "driver|\(d.package)", kind: .tool, title: d.coordinates(repo: repo),
                              detail: ok ? String(localized: "Driver de \(d.package): en el repositorio local de Maven, va al classpath y a lib/ de la app")
                                         : String(localized: "Driver de \(d.package): lo usa el código y ni el pom ni Mule lo traen; se descarga de Maven Central"),
                              command: ok ? nil : RecipeEngine.prelude(recipe, dir) + d.installCommand(repo: repo), dir: dir, satisfied: ok))
            }
        }
        // S49 b: artifacts no public repository serves, declared by the pom: their public successor under those coordinates
        if FileManager.default.fileExists(atPath: dir + "/pom.xml") {
            let repo = MavenAlias.localRepository(project: dir)
            for a in MavenAlias.needed(in: dir) {
                let ok = a.isInstalled(repo: repo)
                add(SetupStep(id: "alias|\(a.declared)", kind: .tool, title: a.declared,
                              detail: ok ? String(localized: "Instalado en el repositorio local de Maven")
                                         : String(localized: "No está en ningún repositorio público: se instala \(a.replacement) con esas coordenadas"),
                              command: ok ? nil : RecipeEngine.prelude(recipe, dir) + a.installCommand(repo: repo), dir: dir, satisfied: ok))
            }
        }
        if let install = RecipeEngine.installCommand(recipe, dir) {
            let ok = RecipeEngine.depsInstalled(recipe, dir)
            add(SetupStep(id: "deps|\(dir)", kind: .deps, title: String(localized: "Dependencias"), detail: ok ? String(localized: "Ya instaladas") : install,
                          command: ok ? nil : RecipeEngine.prelude(recipe, dir) + install, dir: dir, satisfied: ok, shownCommand: ok ? nil : install))
        }
        for (i, a) in (recipe.after ?? []).enumerated() where RecipeEngine.holds(a.when, dir) {
            let run = RecipeEngine.expand(a.run, recipe, dir)
            add(SetupStep(id: "after|\(dir)|\(i)", kind: .after, title: a.label ?? a.run, detail: String(localized: "Opcional: si falla, se sigue"),
                          command: RecipeEngine.prelude(recipe, dir) + run, dir: dir, satisfied: false, shownCommand: run))
        }
    }

    /// mise keeps each version in ~/.local/share/mise/installs/<tool>/<version>.
    nonisolated static func miseHas(_ tool: String, _ version: String) -> Bool {
        let dir = NSString(string: "~/.local/share/mise/installs/\(tool)").expandingTildeInPath
        let have = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return version == "latest" ? !have.isEmpty : have.contains { $0 == version || $0.hasPrefix(version + ".") || $0.hasPrefix(version + "-") }
    }
}
