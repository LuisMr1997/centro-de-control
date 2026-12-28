import Foundation

/// What a project needs, read from its files and this Mac. Pure: no installs here.
nonisolated enum SetupPlanner {
    static func plan(_ p: Project, only: Runnable? = nil, dockerUp: Bool? = nil, node machine: NodeMachine? = nil) -> SetupPlan {
        var steps: [SetupStep] = []
        var envs: [EnvNeed] = []
        var unreviewed: [Recipe] = []
        var seen = Set<String>()
        func add(_ s: SetupStep) { if seen.insert(s.id).inserted { steps.append(s) } }
        let nodeMachine = machine ?? NodeMachine.current

        for r in only.map({ [$0] }) ?? p.runnables {
            switch r.kind {
            case .stack:
                continue   // driven by its own levantar-local.sh (builds and deploys itself)
            case .web, .mobileJS:
                nodeSteps(r, repo: p.path, machine: nodeMachine, add)
            case .android(_, _, let legacy):
                androidSteps(r, legacy: legacy, add)
            case .compose:
                add(dockerStep(r, dockerUp: dockerUp))
            case .recipe(let id):
                guard let recipe = RecipeCatalog.shared.recipe(id) else { break }
                if !recipe.isTrusted {
                    if !unreviewed.contains(recipe) { unreviewed.append(recipe) }
                    add(SetupStep(id: "review|\(recipe.id)", kind: .review, title: String(localized: "Receta externa: no viene con la app"),
                                  detail: String(localized: "Externa · sin revisar"), command: nil, dir: r.path, satisfied: false,
                                  shownCommand: recipe.reviewCommands(r.path)))
                }
                recipeSteps(recipe, r.path, add)
            case .script:
                break
            }
            let generated: Set<String> = if case .recipe(let id) = r.kind { Set(RecipeCatalog.shared.recipe(id)?.envGenerated ?? []) } else { [] }
            let templates = EnvFile.needs(in: r.path)
            // S47 c: the env templates of a folder are alternatives/layers: once one of their files exists, the others
            // are not written (e.g. a Next.js app: .env.development.local in use, .env.example only documents the variables)
            let inUse = templates.first { FileManager.default.fileExists(atPath: $0.target) }
            for found in templates + configNeeds(r) where !envs.contains(where: { $0.target == found.target }) {
                let e = EnvNeed(example: found.example, target: found.target, missing: found.missing.map { k in
                    var k = k; k.generated = generated.contains(k.key); return k
                }, fromConfig: found.fromConfig)
                let optional = !e.fromConfig && !FileManager.default.fileExists(atPath: e.target) ? inUse : nil
                envs.append(e)
                add(SetupStep(id: "env|\(e.target)", kind: .env, title: String(localized: "\((e.target as NSString).lastPathComponent) en \(relative(r.path, p.path))"),
                              detail: optional.map { String(localized: "No hace falta: ya existe \(($0.target as NSString).lastPathComponent)") }
                                ?? (e.missing.isEmpty ? String(localized: "Completo") : String(localized: "\(e.missing.count) variables desde \((e.example as NSString).lastPathComponent)")),
                              command: nil, dir: r.path, satisfied: e.missing.isEmpty || optional != nil))
            }
        }
        // steps that need the .env (migrations, key:generate) go after it
        let afters = steps.filter { $0.kind == .after }
        steps.removeAll { $0.kind == .after }
        steps += afters
        if let first = only ?? p.runnables.first {
            let stack = if case .stack = first.kind { true } else { false }
            add(SetupStep(id: "launch", kind: .launch, title: String(localized: "Levantar \(first.name)"),
                          detail: stack ? String(localized: "Con docs_lm/levantar-local.sh (compila y despliega)") : first.kindLabel,
                          command: nil, dir: first.path, satisfied: false, shownCommand: launchDisplay(first)))
        }
        return SetupPlan(project: p, steps: steps, envs: envs, unreviewed: unreviewed)
    }

    /// S47 d: required variables of the framework config of a recipe app (Spring `${VAR}`), kept in the app's .env.
    private static func configNeeds(_ r: Runnable) -> [EnvNeed] {
        guard case .recipe(let id) = r.kind, RecipeCatalog.shared.recipe(id)?.configEnv == "spring" else { return [] }
        let vars = SpringConfig.requiredVariables(in: r.path)
        guard !vars.isEmpty else { return [] }
        let target = r.path + "/.env"
        let have = Set(EnvFile.parse((try? String(contentsOfFile: target, encoding: .utf8)) ?? "").map(\.key))
        let files = SpringConfig.configFiles(in: r.path)
        let source = files.first { f in vars.contains { ((try? String(contentsOfFile: f, encoding: .utf8)) ?? "").contains("${\($0)") } } ?? files.first ?? target
        let missing = vars.filter { !have.contains($0) }.map { EnvNeed.EnvKey(key: $0, value: "", comment: nil) }
        return [EnvNeed(example: source, target: target, missing: missing, fromConfig: true)]
    }

    private static let nvm = "export NVM_DIR=\"$HOME/.nvm\"; . \"$NVM_DIR/nvm.sh\"\n"

    /// Node (any install of this Mac that fits: nvm, Volta, fnm, mise, asdf, Homebrew/PATH), yarn/pnpm for that Node,
    /// and the dependencies at the lockfile root. A missing Node is installed with nvm when the Mac has it, else mise.
    private static func nodeSteps(_ r: Runnable, repo: String, machine: NodeMachine, _ add: (SetupStep) -> Void) {
        let fm = FileManager.default
        let nodes = machine.installs.map(\.version)
        let node = NodeVersion.detect(dir: r.path, machine: machine)
        let have = node.version == "default" ? !nodes.isEmpty : nodes.contains { matches($0, node.version) }
        let viaNvm = machine.hasNvm
        let mise = ToolLocator.mise.map(ProcessManager.q) ?? (ToolLocator.miseBootstrap + " && ~/.local/bin/mise")
        let raw = "node@" + (node.version == "default" ? "lts" : node.version)
        let spec = raw.range(of: #"^[A-Za-z0-9@._-]+$"#, options: .regularExpression) != nil ? raw : ProcessManager.q(raw)
        add(SetupStep(id: "node|\(node.version)", kind: .node,
                      title: node.version == "default" ? (viaNvm ? "Node (nvm default)" : "Node") : "Node \(node.version)",
                      detail: have ? String(localized: "Instalado · \(node.reason)")
                        : (viaNvm ? String(localized: "Se instala con nvm · \(node.reason)") : String(localized: "Se instala con mise · \(node.reason)")),
                      command: have ? nil : (viaNvm ? nvm + "nvm install \(ProcessManager.q(node.version))"
                                                    : RecipeEngine.pathPrelude + "\(mise) install \(spec)"),
                      dir: r.path, satisfied: have))
        let manager: String
        if case .web(let m, _) = r.kind { manager = m } else { manager = packageManager(r.path) }
        if manager == "yarn" || manager == "pnpm" {
            let ok = managerInstalled(manager, node: node.version, machine: machine)
            add(SetupStep(id: "pm|\(manager)|\(node.version)", kind: .manager, title: String(localized: "\(manager) para Node \(node.version)"),
                          detail: ok ? String(localized: "Instalado") : "npm install -g \(manager)",
                          command: ok ? nil : ProcessManager.nodePrelude(dir: r.path) + "npm install -g \(manager)",
                          dir: r.path, satisfied: ok))
        }
        let root = lockRoot(r.path, repo: repo)
        // S47 A1: Yarn Berry Plug'n'Play installs without node_modules
        let installed = [root, r.path].contains { d in
            ["/node_modules", "/.pnp.cjs", "/.pnp.loader.mjs", "/.yarn/install-state.gz"].contains { fm.fileExists(atPath: d + $0) }
        }
        let install = installCommand(manager, dir: root)
        add(SetupStep(id: "deps|\(root)", kind: .deps, title: String(localized: "Dependencias"),
                      detail: installed ? ([root, r.path].contains { fm.fileExists(atPath: $0 + "/node_modules") } ? String(localized: "node_modules ya existe") : String(localized: "Ya instaladas")) : String(localized: "\(install) · en \(relative(root, repo))"),
                      command: installed ? nil : ProcessManager.nodePrelude(dir: root) + WebCommand.ensure(manager) + "CI=true " + install,
                      dir: root, satisfied: installed))
    }

    /// JDK through mise (never Homebrew) and the Android SDK, which only Android Studio installs.
    private static func androidSteps(_ r: Runnable, legacy: Bool, _ add: (SetupStep) -> Void) {
        let major = legacy ? 11 : 17
        let java = MachinePaths.jdk(major)
        let jdkInstall = ToolLocator.mise.map { "\(ProcessManager.q($0)) install java@temurin-\(major)" } ?? "\(ToolLocator.miseBootstrap) && ~/.local/bin/mise install java@temurin-\(major)"
        add(SetupStep(id: "jdk|\(legacy)", kind: .tool, title: "JDK \(major)", detail: java.map { String(localized: "Instalado · \($0.replacingOccurrences(of: NSHomeDirectory(), with: "~"))") } ?? "mise install java@temurin-\(major)",
                      command: java == nil ? jdkInstall : nil, dir: r.path, satisfied: java != nil))
        let sdk = MachinePaths.androidSDK
        add(SetupStep(id: "sdk", kind: .tool, title: "Android SDK", detail: sdk.map { String(localized: "Instalado · \($0.replacingOccurrences(of: NSHomeDirectory(), with: "~"))") } ?? String(localized: "Instala Android Studio (trae el SDK) y vuelve a abrir esta ventana"),
                      command: sdk == nil ? "open 'https://developer.android.com/studio'; echo 'Instala Android Studio y su SDK, luego pulsa Reintentar'; exit 1" : nil,
                      dir: r.path, satisfied: sdk != nil))
    }

    private static func dockerStep(_ r: Runnable, dockerUp: Bool?) -> SetupStep {
        let up = dockerUp ?? (Compose.running() != nil)
        return SetupStep(id: "docker", kind: .docker, title: "Docker Desktop", detail: up ? String(localized: "Corriendo") : String(localized: "Se abre y se espera a que arranque"),
                         command: up ? nil : "open -a Docker && for i in $(seq 1 90); do \(ProcessManager.q(Compose.docker)) info >/dev/null 2>&1 && exit 0; sleep 2; done; echo 'Docker no arrancó en 3 min'; exit 1",
                         dir: r.path, satisfied: up)
    }

    /// The command the launch step runs, as the user would type it.
    static func launchDisplay(_ r: Runnable) -> String? {
        switch r.kind {
        case .stack(let script, let g): "bash \((script as NSString).lastPathComponent) levantar \(g.keys.sorted().joined(separator: ","))"
        case .web(let m, let scripts): "\(m) run \(scripts.first ?? "dev")"
        case .script(let p): "bash \((p as NSString).lastPathComponent)"
        case .recipe(let id): RecipeCatalog.shared.recipe(id).flatMap { RecipeEngine.runs($0, r.path).first?.command }
        case .mobileJS(_, _, let l?): "bash \((l as NSString).lastPathComponent)"
        case .mobileJS(let fw, _, _): fw == "expo" ? "npx expo start" : "npx react-native start"
        case .android: String(localized: "gradlew :app:installDebug + abrir la app")
        case .compose: "docker compose up -d"
        }
    }

    static func installedNodeVersions() -> [String] {
        let dir = NSString(string: "~/.nvm/versions/node").expandingTildeInPath
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasPrefix("v") }.map { String($0.dropFirst()) }
    }

    /// "22" matches 22.18.0, "16.16" matches 16.16.0, "lts/*" is treated as installed when any Node is.
    static func matches(_ installed: String, _ wanted: String) -> Bool {
        if wanted.hasPrefix("lts") || wanted == "node" || wanted == "default" { return true }
        let w = wanted.split(separator: ".").map(String.init), have = installed.split(separator: ".").map(String.init)
        return w.count <= have.count && zip(w, have).allSatisfy { $0 == $1 }
    }

    private static func managerInstalled(_ m: String, node: String, machine: NodeMachine) -> Bool {
        if node != "default", let i = machine.best(node, manager: "nvm") ?? machine.best(node) {
            if FileManager.default.isExecutableFile(atPath: "\(i.bin)/\(m)") { return true }
            if i.manager == "nvm" { return false }
        }
        return ["/opt/homebrew/bin/", "/usr/local/bin/"].contains { FileManager.default.isExecutableFile(atPath: $0 + m) }
    }

    /// Folder that holds the lockfile (monorepo root) between the app folder and the repo root.
    static func lockRoot(_ dir: String, repo: String) -> String {
        var d = dir
        while true {
            for f in ["pnpm-lock.yaml", "yarn.lock", "package-lock.json", "bun.lockb", "bun.lock", "pnpm-workspace.yaml"]
            where FileManager.default.fileExists(atPath: d + "/" + f) { return d }
            if d == repo || d.count <= repo.count { return dir }
            d = (d as NSString).deletingLastPathComponent
        }
    }

    static func packageManager(_ dir: String) -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir + "/pnpm-lock.yaml") { return "pnpm" }
        if fm.fileExists(atPath: dir + "/yarn.lock") { return "yarn" }
        if fm.fileExists(atPath: dir + "/bun.lockb") || fm.fileExists(atPath: dir + "/bun.lock") { return "bun" }
        return "npm"
    }

    static func installCommand(_ manager: String, dir: String) -> String {
        switch manager {
        case "yarn": "yarn install"
        case "pnpm": "pnpm install"
        case "bun": "bun install"
        default: FileManager.default.fileExists(atPath: dir + "/package-lock.json") ? "npm ci" : "npm install"
        }
    }

    private static func relative(_ path: String, _ repo: String) -> String {
        path == repo ? String(localized: "la raíz") : String(path.dropFirst(repo.count + 1))
    }
}
