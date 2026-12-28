import Foundation

/// S49 b: proprietary artifacts no public Maven repository serves, replaced by their public successor installed under
/// the old coordinates in the local repository. Applied only when the project's pom declares the old artifact.
nonisolated struct MavenAlias: Equatable, Sendable {
    /// groupId:artifactId:version the pom asks for.
    let declared: String
    /// groupId:artifactId:version published on Maven Central that replaces it.
    let replacement: String

    /// Microsoft never published sqljdbc4 4.0 to a repository; mssql-jdbc is its public successor (jre8 build: Mule 3
    /// and other Java 8 apps).
    static let table: [MavenAlias] = [
        MavenAlias(declared: "com.microsoft.sqlserver:sqljdbc4:4.0", replacement: "com.microsoft.sqlserver:mssql-jdbc:9.4.1.jre8"),
    ]

    private var parts: (group: String, artifact: String, version: String) {
        let p = declared.split(separator: ":").map(String.init)
        return (p[0], p[1], p[2])
    }

    /// The entries of the table whose artifact the pom of `dir` declares (any scope: test-scoped ones also break the
    /// dependency resolution of a build).
    static func needed(in dir: String) -> [MavenAlias] {
        guard let pom = RecipeEngine.readText(dir + "/pom.xml") else { return [] }
        let flat = pom.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        return table.filter { a in
            let (g, art, v) = a.parts
            let pattern = "<groupId>\\s*\(NSRegularExpression.escapedPattern(for: g))\\s*</groupId>\\s*<artifactId>\\s*"
                + "\(NSRegularExpression.escapedPattern(for: art))\\s*</artifactId>\\s*<version>\\s*\(NSRegularExpression.escapedPattern(for: v))\\s*</version>"
            return flat.range(of: pattern, options: .regularExpression) != nil
        }
    }

    /// The local repository Maven uses for `project`: `-Dmaven.repo.local` of its `.mvn/maven.config` (relative to the
    /// project), else `<localRepository>` of the user's settings.xml, else Maven's default.
    static func localRepository(home: String = NSHomeDirectory(), project: String? = nil) -> String {
        if let project, let cfg = RecipeEngine.readText(project + "/.mvn/maven.config"),
           let r = cfg.range(of: #"-Dmaven\.repo\.local=("[^"]+"|'[^']+'|\S+)"#, options: .regularExpression) {
            let value = String(cfg[r].dropFirst("-Dmaven.repo.local=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let path = value.replacingOccurrences(of: "${user.home}", with: home)
                .replacingOccurrences(of: "${maven.multiModuleProjectDirectory}", with: project)
            let expanded = path.hasPrefix("~/") ? home + path.dropFirst(1) : path
            return expanded.hasPrefix("/") ? expanded : project + "/" + (expanded.hasPrefix("./") ? String(expanded.dropFirst(2)) : expanded)
        }
        if let s = RecipeEngine.readText(home + "/.m2/settings.xml"),
           let r = s.range(of: #"<localRepository>\s*([^<]+?)\s*</localRepository>"#, options: .regularExpression) {
            let value = String(s[r]).replacingOccurrences(of: #"</?localRepository>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.replacingOccurrences(of: "${user.home}", with: home)
        }
        return home + "/.m2/repository"
    }

    func folder(repo: String) -> String {
        let (g, a, v) = parts
        return repo + "/" + g.replacingOccurrences(of: ".", with: "/") + "/\(a)/\(v)"
    }

    func jar(repo: String) -> String {
        let (_, a, v) = parts
        return folder(repo: repo) + "/\(a)-\(v).jar"
    }

    func isInstalled(repo: String) -> Bool {
        let (_, a, v) = parts
        return FileManager.default.fileExists(atPath: jar(repo: repo))
    }

    /// Fetches the public jar (Maven Central), installs it under the declared coordinates and drops the cached «not
    /// found» markers so the next build looks again. Runs in the project folder (its repositories apply).
    func installCommand(repo: String) -> String {
        let q = ProcessManager.q
        let (g, a, v) = parts
        let r = replacement.split(separator: ":").map(String.init)
        let jar = "$T/\(r[1])-\(r[2]).jar"
        return "set -e; T=$(mktemp -d); trap 'rm -rf \"$T\"' EXIT; "
            + "mvn -B -q dependency:copy -Dartifact=\(q(replacement + ":jar")) -DoutputDirectory=\"$T\"; "
            + "mvn -B -q install:install-file -Dfile=\"\(jar)\" -DgroupId=\(g) -DartifactId=\(a) -Dversion=\(v) -Dpackaging=jar -DgeneratePom=true; "
            + "rm -f \(q(folder(repo: repo)))/*.lastUpdated; rm -rf \"$T\"; "
            + "echo '\(declared) <- \(replacement) (instalado en el repositorio local de Maven)'"
    }
}
