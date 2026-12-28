import Foundation

nonisolated enum TechDetector {
    static func badge(repo: String, runnables: [Runnable]) -> TechBadge? {
        // a repo started by its own script (Flutter app with run.sh) is still described by its stack
        if let root = runnables.first(where: { $0.path == repo }), [5, 4].contains(rank(root)),
           let r = RecipeCatalog.shared.match(repo), (r.priority ?? 0) >= 30 {
            return TechBadge(name: r.badge ?? r.name, hex: r.color ?? "#8E8E93")
        }
        let ordered = runnables.sorted { (rank($0), $0.path.count) < (rank($1), $1.path.count) }
        // monorepo root without a framework of its own (turbo, pnpm workspaces): the first app that has one
        if let first = ordered.first, case .web = first.kind, web(first.path) == node,
           let app = ordered.dropFirst().compactMap({ r -> TechBadge? in
               if case .web = r.kind { let b = web(r.path); return b == node ? nil : b }; return nil })
               .min(by: { frameworkOrder($0) < frameworkOrder($1) }) {
            return app
        }
        guard let main = ordered.first else { return nil }
        switch main.kind {
        case .stack: return TechBadge(name: "Java", hex: "#ED8B00")
        case .web: return web(main.path)
        case .mobileJS(let fw, _, _):
            return fw == "expo" ? TechBadge(name: "Expo", hex: "#4630EB") : TechBadge(name: "React Native", hex: "#61DAFB")
        case .android: return kotlin(main.path) ? TechBadge(name: "Kotlin", hex: "#7F52FF") : TechBadge(name: "Android", hex: "#3DDC84")
        case .compose: return TechBadge(name: "Docker", hex: "#2496ED")
        case .script: return TechBadge(name: "Shell", hex: "#4EAA25")
        case .recipe(let id):
            guard let r = RecipeCatalog.shared.recipe(id) else { return nil }
            return TechBadge(name: r.badge ?? r.name, hex: r.color ?? "#8E8E93")
        }
    }

    /// The runnable that best describes the project: the app itself before helpers (compose, scripts, Makefiles).
    private static func rank(_ r: Runnable) -> Int {
        switch r.kind {
        case .stack: 0
        case .web: 1
        case .mobileJS, .android: 2
        case .recipe(let id): (RecipeCatalog.shared.recipe(id)?.priority ?? 0) >= 30 ? 3 : 6
        case .compose: 4
        case .script: 5
        }
    }

    private static let webFrameworks: [(dependency: String, badge: TechBadge)] = [
        ("next", TechBadge(name: "Next.js", hex: "#000000")),
        ("nuxt", TechBadge(name: "Nuxt", hex: "#00DC82")),
        ("@nestjs/core", TechBadge(name: "NestJS", hex: "#E0234E")),
        ("@angular/core", TechBadge(name: "Angular", hex: "#DD0031")),
        ("@sveltejs/kit", TechBadge(name: "SvelteKit", hex: "#FF3E00")),
        ("svelte", TechBadge(name: "Svelte", hex: "#FF3E00")),
        ("astro", TechBadge(name: "Astro", hex: "#BC52EE")),
        ("@remix-run/react", TechBadge(name: "Remix", hex: "#3992FF")),
        ("vue", TechBadge(name: "Vue", hex: "#42B883")),
        ("react", TechBadge(name: "React", hex: "#61DAFB")),
        ("electron", TechBadge(name: "Electron", hex: "#47848F")),
        ("express", TechBadge(name: "Express", hex: "#5FA04E")),
        ("fastify", TechBadge(name: "Fastify", hex: "#5FA04E")),
        ("vite", TechBadge(name: "Vite", hex: "#646CFF")),
    ]

    private static let node = TechBadge(name: "Node.js", hex: "#5FA04E")

    /// Front-end frameworks describe a monorepo better than its API.
    private static func frameworkOrder(_ b: TechBadge) -> Int {
        let order = ["Next.js", "Nuxt", "Angular", "SvelteKit", "Svelte", "Astro", "Remix", "Vue", "React", "NestJS"]
        return order.firstIndex(of: b.name) ?? order.count
    }

    /// What the dev script really runs wins over the dependency list (a CRA app may also list `next`).
    private static let devCommands: [(token: String, badge: TechBadge)] = [
        ("react-scripts", TechBadge(name: "React", hex: "#61DAFB")), ("react-app-rewired", TechBadge(name: "React", hex: "#61DAFB")),
        ("craco ", TechBadge(name: "React", hex: "#61DAFB")), ("next ", TechBadge(name: "Next.js", hex: "#000000")),
        ("ng ", TechBadge(name: "Angular", hex: "#DD0031")), ("nest ", TechBadge(name: "NestJS", hex: "#E0234E")),
        ("nuxt", TechBadge(name: "Nuxt", hex: "#00DC82")), ("astro", TechBadge(name: "Astro", hex: "#BC52EE")),
    ]

    private static func web(_ dir: String) -> TechBadge {
        let pkg = FileManager.default.contents(atPath: dir + "/package.json")
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let scripts = (pkg["scripts"] as? [String: String]) ?? [:]
        let dev = ["dev", "start", "serve"].compactMap { scripts[$0] }.joined(separator: " ") + " "
        if let hit = devCommands.first(where: { dev.contains($0.token) }) { return hit.badge }
        let deps = ((pkg["dependencies"] as? [String: Any]) ?? [:]).merging((pkg["devDependencies"] as? [String: Any]) ?? [:]) { a, _ in a }
        return webFrameworks.first { deps[$0.dependency] != nil }?.badge ?? node
    }

    private static func kotlin(_ dir: String) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir + "/app/build.gradle.kts") || fm.fileExists(atPath: dir + "/build.gradle.kts") { return true }
        let gradle = (try? String(contentsOfFile: dir + "/app/build.gradle", encoding: .utf8)) ?? ""
        return gradle.contains("kotlin")
    }
}
