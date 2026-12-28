import Foundation

/// Finds git repositories under the environments and what each one can run. Pure file reads, no shell.
nonisolated enum ProjectScanner {
    static var defaultHome: String { UserDefaults.standard.string(forKey: "envHome") ?? MachinePaths.detectProjectsHome() }
    static let defaultExtras: [String] = []

    /// Every folder inside `home` is an environment; each extra folder is one environment as a whole.
    static func environments(home: String, extras: [String]) -> [DevEnvironment] {
        let children = ((try? fm.contentsOfDirectory(atPath: home)) ?? [])
            .filter { !$0.hasPrefix(".") && !skip.contains($0) && !$0.hasSuffix("-worktrees") }
            .map { home + "/" + $0 }
            .filter { isDir($0) && !isSymlink($0) }
        let all = children + extras.filter { isDir($0) && !children.contains($0) }
        return all.map { DevEnvironment(name: ($0 as NSString).lastPathComponent, path: $0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static let skip: Set<String> = ["node_modules", "build", "dist", "target", "Pods", "DerivedData",
                                            ".git", ".gradle", ".next", "Library", "vendor", "venv", ".venv"]
    private static var fm: FileManager { .default }

    static func scan(envs: [DevEnvironment]) -> [Project] {
        var found: [String: Project] = [:]
        for env in envs {
            // an environment can itself be a repo (~/Developer/ACME)
            let list = isDir(env.path + "/.git") ? [env.path] : repos(in: env.path, depth: 3)
            for repo in list {
                let rel = repo == env.path ? "" : String(repo.dropFirst(env.path.count + 1))
                let parent = (rel as NSString).deletingLastPathComponent
                let g = parent.isEmpty ? env.name : (parent as NSString).lastPathComponent
                found[repo] = project(at: repo, env: env.path, group: g)
            }
        }
        return found.values.sorted { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
    }

    /// Git repo roots (a `.git` directory, not worktree files) up to `depth` levels below `dir`.
    private static func repos(in dir: String, depth: Int) -> [String] {
        guard depth > 0, let children = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        var out: [String] = []
        for c in children.sorted() where !c.hasPrefix(".") && !skip.contains(c) && !c.hasSuffix("-worktrees") {
            let p = dir + "/" + c
            guard isDir(p), !isSymlink(p) else { continue }
            if isDir(p + "/.git") { out.append(p) } else { out += repos(in: p, depth: depth - 1) }
        }
        return out
    }

    static func project(at path: String, env: String, group: String) -> Project {
        var candidates = [path]
        for sub in subdirs(path) where !["deploy", "infra", "k8s"].contains((sub as NSString).lastPathComponent) {
            candidates.append(sub)
            let name = (sub as NSString).lastPathComponent
            if ["apps", "trunk", "packages", "services", "prototipo"].contains(name) {
                candidates += subdirs(sub).filter { !["deploy", "infra", "k8s"].contains(($0 as NSString).lastPathComponent) }
            }
        }
        // a subfolder built by the root (Maven/Gradle modules, the .xcodeproj of the root app) is not a project
        let rootLanguage = RecipeCatalog.shared.match(path)?.language
        var runnables = candidates.compactMap { detect(in: $0, repo: path) }.filter { r in
            guard r.path != path, case .recipe(let id) = r.kind else { return true }
            return RecipeCatalog.shared.recipe(id)?.language != rootLanguage
        }
        // the ERP launcher builds and deploys every Java module of its repo
        if runnables.contains(where: { if case .stack = $0.kind { true } else { false } }) {
            runnables.removeAll { if case .recipe(let id) = $0.kind { RecipeCatalog.shared.recipe(id)?.language == "Java" } else { false } }
        }
        // an Expo/RN app's android/ folder is the same app: keep only the JS runnable
        let jsPackages = Set(runnables.compactMap { r -> String? in
            if case .mobileJS(_, let pkg, _) = r.kind { return pkg } else { return nil }
        })
        runnables.removeAll { r in
            if case .android(let id, _, _) = r.kind { return jsPackages.contains(id) } else { return false }
        }
        // S47 d: apps inside a multi-module build below the root (services/<app>) are extra run options
        runnables += NestedApps.find(repo: path, starts: candidates, existing: runnables)
        return Project(path: path, name: (path as NSString).lastPathComponent, env: env, group: group,
                       branch: branch(path), lastActivity: activity(path), runnables: runnables,
                       tech: TechDetector.badge(repo: path, runnables: runnables))
    }

    private static func detect(in dir: String, repo: String) -> Runnable? {
        let name = dir == repo ? (repo as NSString).lastPathComponent : String(dir.dropFirst(repo.count + 1))
        let script = dir + "/docs_lm/levantar-local.sh"
        if fm.fileExists(atPath: script) {
            // the mobile repo keeps a symlink to the main one's launcher (one script), but each repo only drives its own services
            let real = (try? fm.destinationOfSymbolicLink(atPath: script))
                .map { URL(fileURLWithPath: $0, relativeTo: URL(fileURLWithPath: dir + "/docs_lm/")).standardizedFileURL.path } ?? script
            return Runnable(path: dir, name: name, kind: .stack(script: real, group: .of(launcher: script)))
        }
        if let pkg = json(dir + "/package.json") {
            let deps = ((pkg["dependencies"] as? [String: Any]) ?? [:])
                .merging((pkg["devDependencies"] as? [String: Any]) ?? [:]) { a, _ in a }
            let scripts = (pkg["scripts"] as? [String: Any]).map { Array($0.keys) } ?? []
            let launcher = file(dir + "/docs_lm/run.sh")
            if deps["expo"] != nil {
                let app = json(dir + "/app.json")?["expo"] as? [String: Any]
                let pkgName = (app?["android"] as? [String: Any])?["package"] as? String ?? gradleAppId(dir + "/android/app")
                return Runnable(path: dir, name: name, kind: .mobileJS(framework: "expo", package: pkgName, launcher: launcher))
            }
            if deps["react-native"] != nil {
                return Runnable(path: dir, name: name,
                                kind: .mobileJS(framework: "react-native", package: gradleAppId(dir + "/android/app"), launcher: launcher))
            }
            let runnable = ["dev", "start", "serve", "develop"].filter { scripts.contains($0) }
                + scripts.filter { !["dev", "start", "serve", "develop"].contains($0) && ($0.hasPrefix("dev") || $0.hasPrefix("start")) }.sorted()
            if !runnable.isEmpty {
                return Runnable(path: dir, name: name, kind: .web(manager: manager(dir, pkg), scripts: runnable))
            }
        }
        if fm.fileExists(atPath: dir + "/gradlew"), let appId = gradleAppId(dir + "/app") {
            let gradle = (try? String(contentsOfFile: dir + "/build.gradle", encoding: .utf8)) ?? ""
            let legacy = gradle.range(of: #"com\.android\.tools\.build:gradle:[1-4]\."#, options: .regularExpression) != nil
            let launcher = file(dir + "/docs_lm/run-emulator.sh") ?? file(repo + "/docs/run-emulator.sh")
                ?? file(repo + "/docs_lm/run-emulator.sh")
            return Runnable(path: dir, name: name, kind: .android(appId: appId, launcher: launcher, legacy: legacy))
        }
        for f in ["compose.yaml", "compose.yml", "docker-compose.yml", "docker-compose.yaml"] where fm.fileExists(atPath: dir + "/" + f) {
            return Runnable(path: dir, name: name, kind: .compose(file: dir + "/" + f))
        }
        if dir == repo, let script = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted()
            .first(where: { ($0.hasPrefix("run") || $0.hasPrefix("start")) && $0.hasSuffix(".sh") }) {
            return Runnable(path: dir, name: name, kind: .script(path: dir + "/" + script))
        }
        // everything else: the recipe catalog. Generic recipes (Makefile, index.html...) only at the repo root,
        // and folders that are assets or docs of the project never become runnables of their own.
        let leaf = (dir as NSString).lastPathComponent.lowercased()
        if dir != repo && (recipeSkip.contains(leaf) || leaf.contains(".")) { return nil }
        if let recipe = RecipeCatalog.shared.recipes.first(where: { $0.nested != true && (dir == repo || ($0.priority ?? 0) >= 30) && RecipeEngine.matches($0.detect, dir) }),
           !RecipeEngine.runs(recipe, dir).isEmpty {
            return Runnable(path: dir, name: name, kind: .recipe(id: recipe.id))
        }
        return nil
    }

    private static let recipeSkip: Set<String> = ["public", "static", "assets", "docs", "doc", "test", "tests", "examples", "example",
                                                  "fixtures", "scripts", "tools", "resources", "templates", "migrations", "config",
                                                  "docs_lm", "website", "storybook", "e2e", "samples", "sample", "benchmarks", "vendor",
                                                  // host shells of cross-platform apps (Flutter, React Native, Capacitor)
                                                  "ios", "macos", "android", "windows", "linux"]

    private static func manager(_ dir: String, _ pkg: [String: Any]) -> String {
        if let pm = pkg["packageManager"] as? String { return String(pm.prefix { $0 != "@" }) }
        var d = dir
        // monorepo apps keep the lockfile at the repo root
        for _ in 0..<3 {
            if fm.fileExists(atPath: d + "/pnpm-lock.yaml") { return "pnpm" }
            if fm.fileExists(atPath: d + "/yarn.lock") { return "yarn" }
            if fm.fileExists(atPath: d + "/bun.lockb") || fm.fileExists(atPath: d + "/bun.lock") { return "bun" }
            if fm.fileExists(atPath: d + "/package-lock.json") { return "npm" }
            d = (d as NSString).deletingLastPathComponent
        }
        return "npm"
    }

    static func gradleAppId(_ appDir: String) -> String? {
        for f in ["build.gradle", "build.gradle.kts"] {
            guard let s = try? String(contentsOfFile: appDir + "/" + f, encoding: .utf8),
                  let r = s.range(of: #"applicationId\s*=?\s*["']([^"']+)["']"#, options: .regularExpression) else { continue }
            let m = s[r]
            if let q = m.firstIndex(where: { $0 == "\"" || $0 == "'" }) {
                return String(m[m.index(after: q)...].dropLast())
            }
        }
        return nil
    }

    private static func subdirs(_ dir: String) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { !$0.hasPrefix(".") && !skip.contains($0) }
            .map { dir + "/" + $0 }
            .filter { isDir($0) && !isSymlink($0) }
            .sorted()
    }

    private static func activity(_ repo: String) -> Date? {
        for f in ["/.git/logs/HEAD", "/.git/index", "/.git/HEAD"] {
            if let d = (try? fm.attributesOfItem(atPath: repo + f))?[.modificationDate] as? Date { return d }
        }
        return nil
    }

    private static func branch(_ repo: String) -> String? {
        guard let head = try? String(contentsOfFile: repo + "/.git/HEAD", encoding: .utf8) else { return nil }
        let t = head.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("ref: refs/heads/") ? String(t.dropFirst(16)) : String(t.prefix(8))
    }

    private static func json(_ path: String) -> [String: Any]? {
        guard let d = fm.contents(atPath: path) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    private static func file(_ path: String) -> String? { fm.fileExists(atPath: path) ? path : nil }

    private static func isDir(_ p: String) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }

    private static func isSymlink(_ p: String) -> Bool {
        ((try? fm.attributesOfItem(atPath: p))?[.type] as? FileAttributeType) == .typeSymbolicLink
    }
}
