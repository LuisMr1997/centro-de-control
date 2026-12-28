import Foundation

/// S49: JDBC drivers a Mule 3 app's sources use that neither its pom nor the Mule CE runtime provide (Studio teams copy
/// them by hand into the runtime's lib/opt). Keyed by the Java package the sources reference.
nonisolated struct MuleDriver: Equatable, Sendable {
    /// Java package the sources import or name in their Spring XML ("oracle.jdbc").
    let package: String
    let group: String
    let artifact: String
    /// Version line taken from the local repository (newest of it), and the one downloaded when there is none.
    let line: String
    let fallback: String
    /// Artifact/jar name fragments that mean the driver is already provided (pom dependency or runtime jar).
    let providedBy: [String]

    /// ojdbc8 = the Java 8 build (Mule 3 runs on Java 8). Line 19: the last one that still connects to Oracle 11.2 and
    /// 12c (the 23 driver needs a 19c+ server), so a newer 23.x in ~/.m2 is not taken.
    static let table: [MuleDriver] = [
        MuleDriver(package: "oracle.jdbc", group: "com.oracle.database.jdbc", artifact: "ojdbc8",
                   line: "19.", fallback: "19.33.0.0", providedBy: ["ojdbc"]),
    ]

    /// The table entries whose package the app's sources reference (Java imports or qualified names, Spring/Mule XML,
    /// properties) and that neither the pom (outside comments) nor the runtime's lib/ provides.
    static func needed(in dir: String, runtimeHome: String) -> [MuleDriver] {
        let pom = (RecipeEngine.readText(dir + "/pom.xml") ?? "")
            .replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression).lowercased()
        let runtimeJars = ["mule", "opt", "user"].flatMap { sub in
            ((try? FileManager.default.contentsOfDirectory(atPath: runtimeHome + "/lib/" + sub)) ?? []).map { $0.lowercased() }
        }
        return table.filter { d in
            let provided = d.providedBy.contains { frag in
                pom.range(of: "<artifactid>\\s*[^<]*\(NSRegularExpression.escapedPattern(for: frag))", options: .regularExpression) != nil
                    || runtimeJars.contains { $0.hasSuffix(".jar") && $0.contains(frag) }
            }
            return !provided && referenced(d.package, under: dir + "/src/main")
        }
    }

    private static func referenced(_ package: String, under root: String) -> Bool {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: package) + "\\."
        guard let files = FileManager.default.enumerator(atPath: root) else { return false }
        for case let rel as String in files where ["java", "xml", "properties", "groovy"].contains((rel as NSString).pathExtension) {
            if let text = RecipeEngine.readText(root + "/" + rel), text.range(of: pattern, options: .regularExpression) != nil { return true }
        }
        return false
    }

    private func base(repo: String) -> String {
        repo + "/" + group.replacingOccurrences(of: ".", with: "/") + "/" + artifact
    }

    /// Newest version of `line` whose jar is in the local repository; the fallback otherwise.
    func version(repo: String) -> String {
        let fm = FileManager.default
        let have = ((try? fm.contentsOfDirectory(atPath: base(repo: repo))) ?? []).filter {
            $0.hasPrefix(line) && fm.fileExists(atPath: base(repo: repo) + "/\($0)/\(artifact)-\($0).jar")
        }
        return have.max { $0.compare($1, options: .numeric) == .orderedAscending } ?? fallback
    }

    func coordinates(repo: String) -> String { "\(group):\(artifact):\(version(repo: repo))" }

    func jar(repo: String) -> String {
        let v = version(repo: repo)
        return base(repo: repo) + "/\(v)/\(artifact)-\(v).jar"
    }

    func isInstalled(repo: String) -> Bool { FileManager.default.fileExists(atPath: jar(repo: repo)) }

    /// From Maven Central into the local repository, failing on a checksum mismatch. Runs in the project folder.
    func installCommand(repo: String) -> String {
        "mvn -B -q --strict-checksums dependency:get -Dartifact=\(group):\(artifact):\(fallback) -Dtransitive=false"
            + " && echo '\(group):\(artifact):\(fallback) instalado en el repositorio local de Maven'"
    }
}
