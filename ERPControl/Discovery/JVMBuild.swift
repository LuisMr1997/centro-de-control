import Foundation

/// The multi-module build a JVM module belongs to (S47 d): where to run the build from, with which wrapper, and how to
/// name the module there. File reads only.
nonisolated struct JVMBuild: Equatable, Sendable {
    enum Tool: Sendable { case maven, gradle }
    let tool: Tool
    /// Folder the build runs from (the reactor / settings root).
    let root: String
    /// `sh ./mvnw`, `mvn`, `sh ./gradlew`, `gradle` (wrappers may lack the executable bit in a fresh clone).
    let command: String
    /// Path of the module relative to `root` ("" when the module is the root).
    let module: String

    /// Maven: `-pl '<module>' -am` builds that module and the modules it depends on.
    var mavenModuleArgs: String { module.isEmpty ? "" : "-pl \(ProcessManager.q(module)) -am" }
    /// Gradle: `':a:b:'` task prefix of the subproject.
    var gradleProject: String { module.isEmpty ? "" : ProcessManager.q(":" + module.replacingOccurrences(of: "/", with: ":") + ":") }

    static func locate(_ dir: String) -> JVMBuild? {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir + "/pom.xml") { return maven(dir) }
        if fm.fileExists(atPath: dir + "/build.gradle") || fm.fileExists(atPath: dir + "/build.gradle.kts") { return gradle(dir) }
        return nil
    }

    /// Up the chain of aggregator poms that list this module; the highest one with `mvnw` runs the build (it builds the
    /// sibling modules this one depends on), else the top of the chain with `mvn`.
    private static func maven(_ dir: String) -> JVMBuild {
        let fm = FileManager.default
        var chain = [dir]
        var current = dir
        while chain.count < 6 {
            let parent = (current as NSString).deletingLastPathComponent
            guard parent != current, let pom = RecipeEngine.readText(parent + "/pom.xml"),
                  listsModule(pom, parent: parent, child: current) else { break }
            chain.append(parent)
            current = parent
        }
        let wrapped = chain.last { fm.fileExists(atPath: $0 + "/mvnw") }
        let root = wrapped ?? chain.last ?? dir
        return JVMBuild(tool: .maven, root: root, command: wrapped == nil ? "mvn" : "sh ./mvnw", module: relative(dir, to: root))
    }

    private static func listsModule(_ pom: String, parent: String, child: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: #"<module>\s*([^<]+?)\s*</module>"#) else { return false }
        let target = URL(fileURLWithPath: child).standardizedFileURL.path
        return re.matches(in: pom, range: NSRange(pom.startIndex..., in: pom)).contains { m in
            guard let r = Range(m.range(at: 1), in: pom) else { return false }
            return URL(fileURLWithPath: parent + "/" + pom[r]).standardizedFileURL.path == target
        }
    }

    /// The nearest folder above with a settings.gradle(.kts) that includes this module.
    private static func gradle(_ dir: String) -> JVMBuild {
        let fm = FileManager.default
        var current = dir
        for _ in 0..<5 {
            let parent = (current as NSString).deletingLastPathComponent
            guard parent != current else { break }
            current = parent
            let settings = ["settings.gradle", "settings.gradle.kts"].compactMap { RecipeEngine.readText(parent + "/" + $0) }.first
            guard let settings else { continue }
            let rel = relative(dir, to: parent)
            let name = rel.replacingOccurrences(of: "/", with: ":")
            guard settings.contains("\"\(name)\"") || settings.contains("'\(name)'") || settings.contains("\":\(name)\"")
                    || settings.contains("':\(name)'") else { break }
            let wrapped = fm.fileExists(atPath: parent + "/gradlew")
            return JVMBuild(tool: .gradle, root: parent, command: wrapped ? "sh ./gradlew" : "gradle", module: rel)
        }
        return JVMBuild(tool: .gradle, root: dir, command: fm.fileExists(atPath: dir + "/gradlew") ? "sh ./gradlew" : "gradle", module: "")
    }

    private static func relative(_ path: String, to root: String) -> String {
        path == root ? "" : String(path.dropFirst(root.count + 1))
    }
}
