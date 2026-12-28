import Foundation

/// S47 d: apps that live inside a multi-module build below the repo root (Spring Boot modules of a Maven reactor or a
/// Gradle build, e.g. `services/<app>`). The generic scan skips modules built by the root; these are added as extra run
/// options, each with its own run command (`JVMBuild`). File reads only.
nonisolated enum NestedApps {
    static let mavenRecipe = "java-spring-maven-module"
    static let gradleRecipe = "java-spring-gradle-module"

    /// `starts`: the folders the scan already looks at (root, its subfolders, apps/services/… children). Only builds
    /// found there are followed, through the modules they declare: no walk of the whole tree (the scan stays fast).
    static func find(repo: String, starts: [String], existing: [Runnable]) -> [Runnable] {
        // the ERP launcher (levantar-local.sh) builds and starts everything: never a second way to do it
        if existing.contains(where: { if case .stack = $0.kind { true } else { false } }) { return [] }
        // S47 D2: a repo script (run-services.sh…) hides only the modules it names (it starts those itself)
        let scripts = existing.compactMap { r -> String? in
            if case .script(let path) = r.kind { RecipeEngine.readText(path) } else { nil }
        }
        func coveredByScript(_ dir: String) -> Bool {
            let rel = String(dir.dropFirst(repo.count + 1)), name = (dir as NSString).lastPathComponent
            return scripts.contains { $0.contains(rel) || $0.range(of: #"\b"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#,
                                                                    options: .regularExpression) != nil }
        }
        let taken = Set(existing.map(\.path))
        var seen = Set<String>(), apps = Set<String>()
        func visit(_ dir: String, depth: Int) {
            guard depth <= 4, seen.insert(dir).inserted else { return }
            if dir != repo, !taken.contains(dir), recipe(for: dir) != nil { apps.insert(dir); return }
            for m in modules(of: dir) { visit(m, depth: depth + 1) }
        }
        for s in [repo] + starts { visit(s, depth: 0) }
        return apps.filter { $0.hasPrefix(repo + "/") && !coveredByScript($0) }.sorted().compactMap { dir in
            recipe(for: dir).map { Runnable(path: dir, name: String(dir.dropFirst(repo.count + 1)), kind: .recipe(id: $0)) }
        }
    }

    /// Module folders a build declares: `<module>` of a pom.xml, `include(...)` of a settings.gradle(.kts).
    static func modules(of dir: String) -> [String] {
        var out: [String] = []
        if let pom = read(dir + "/pom.xml"), let re = try? NSRegularExpression(pattern: #"<module>\s*([^<]+?)\s*</module>"#) {
            // commented-out modules (<!-- <module>docs</module> -->) are not part of the build
            let live = pom.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
            for m in re.matches(in: live, range: NSRange(live.startIndex..., in: live)) {
                if let r = Range(m.range(at: 1), in: live) { out.append(dir + "/" + live[r]) }
            }
        }
        for f in ["settings.gradle", "settings.gradle.kts"] {
            guard let text = read(dir + "/" + f), let re = try? NSRegularExpression(pattern: #"["']:?([\w.\-]+(?::[\w.\-]+)*)["']"#) else { continue }
            for line in text.split(separator: "\n") where line.trimmingCharacters(in: .whitespaces).hasPrefix("include") {
                let l = String(line)
                for m in re.matches(in: l, range: NSRange(l.startIndex..., in: l)) {
                    if let r = Range(m.range(at: 1), in: l) { out.append(dir + "/" + l[r].replacingOccurrences(of: ":", with: "/")) }
                }
            }
        }
        return out.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            .filter { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &d) && d.boolValue }
    }

    /// Recipe of a Spring Boot app in that folder (its build applies the Spring Boot plugin, or a
    /// `@SpringBootApplication` class exists); nil for libraries and aggregators.
    static func recipe(for dir: String) -> String? {
        if let pom = read(dir + "/pom.xml") {
            guard pom.range(of: #"<packaging>\s*pom\s*</packaging>"#, options: .regularExpression) == nil,
                  pom.contains("spring-boot") else { return nil }
            return pom.contains("spring-boot-maven-plugin") || hasBootMain(dir) ? mavenRecipe : nil
        }
        if let gradle = read(dir + "/build.gradle") ?? read(dir + "/build.gradle.kts") {
            guard gradle.contains("org.springframework.boot") || gradle.contains("spring-boot") else { return nil }
            let plugin = gradle.range(of: #"(id\s*\(?\s*["']org\.springframework\.boot["']|apply\s+plugin\s*:\s*["']org\.springframework\.boot["'])"#,
                                      options: .regularExpression) != nil
            return plugin || hasBootMain(dir) ? gradleRecipe : nil
        }
        return nil
    }

    private static func hasBootMain(_ dir: String) -> Bool {
        var seen = 0
        for sub in ["/src/main/java", "/src/main/kotlin"] {
            guard let e = FileManager.default.enumerator(atPath: dir + sub) else { continue }
            while let f = e.nextObject() as? String, seen < 3000 {
                guard f.hasSuffix(".java") || f.hasSuffix(".kt") else { continue }
                seen += 1
                if read(dir + sub + "/" + f)?.contains("@SpringBootApplication") == true { return true }
            }
        }
        return false
    }

    private static func read(_ path: String) -> String? { RecipeEngine.readText(path) }
}
