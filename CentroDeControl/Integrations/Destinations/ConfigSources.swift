import Foundation

/// A config file of a project, read as flat key/value pairs (S28). Comments that look like `#KEY=value` are kept
/// apart as alternatives the team switches between (gradle.properties) to propose destinations.
nonisolated struct ConfigSource: Hashable, Sendable {
    enum Format: String, Sendable { case properties, yaml, env, gradle, pom, json }

    struct Pair: Hashable, Sendable {
        let key: String
        let value: String
    }

    /// Relative to the repo.
    let file: String
    let format: Format
    var pairs: [Pair]
    var alternatives: [Pair] = []

    static func format(of file: String) -> Format {
        let name = (file as NSString).lastPathComponent.lowercased()
        if name == "pom.xml" { return .pom }
        if name == "gradle.properties" { return .gradle }
        // appsettings.Development.json, .env.stg.json (Flutter --dart-define-from-file)
        if name.hasSuffix(".json") { return .json }
        if name.hasPrefix(".env") || name.hasSuffix(".env") { return .env }
        if name.hasSuffix(".yml") || name.hasSuffix(".yaml") { return .yaml }
        return .properties
    }

    static func parse(file: String, text: String) -> ConfigSource {
        let format = format(of: file)
        switch format {
        case .yaml: return ConfigSource(file: file, format: format, pairs: ConfigText.yaml(text).map { Pair(key: $0.key, value: $0.value) })
        case .pom: return ConfigSource(file: file, format: format, pairs: pomProperties(text))
        case .json: return ConfigSource(file: file, format: format, pairs: ConfigText.json(text).map { Pair(key: $0.key, value: $0.value) })
        case .env: return ConfigSource(file: file, format: format, pairs: EnvFile.parse(text).map { Pair(key: $0.key, value: $0.value) },
                                       alternatives: commented(text))
        case .properties, .gradle:
            return ConfigSource(file: file, format: format, pairs: ConfigText.properties(text).map { Pair(key: $0.key, value: $0.value) },
                                alternatives: commented(text))
        }
    }

    /// `#DEV_SERVER_IP=192.168.1.181` lines: values the team used before.
    static func commented(_ text: String) -> [Pair] {
        text.components(separatedBy: .newlines).compactMap { raw in
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("#") else { return nil }
            let body = l.drop { $0 == "#" || $0 == " " }
            guard let m = body.range(of: #"^[A-Za-z_][A-Za-z0-9_.\-]*\s*=\s*\S+$"#, options: .regularExpression) else { return nil }
            let line = String(body[m])
            guard let eq = line.firstIndex(of: "=") else { return nil }
            return Pair(key: line[..<eq].trimmingCharacters(in: .whitespaces), value: line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces))
        }
    }

    /// `<properties>` of the pom and of each Maven profile (profile id as prefix: `servidor:backend.url`).
    static func pomProperties(_ xml: String) -> [Pair] {
        let clean = xml.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        var out: [Pair] = []
        func props(_ block: String, prefix: String) {
            guard let re = try? NSRegularExpression(pattern: #"<([A-Za-z0-9_.\-]+)>\s*([^<]*?)\s*</\1>"#) else { return }
            for m in re.matches(in: block, range: NSRange(block.startIndex..., in: block)) {
                guard let k = Range(m.range(at: 1), in: block), let v = Range(m.range(at: 2), in: block) else { continue }
                out.append(Pair(key: prefix + String(block[k]), value: String(block[v])))
            }
        }
        func blocks(_ tag: String, in text: String) -> [String] {
            guard let re = try? NSRegularExpression(pattern: "<\(tag)>([\\s\\S]*?)</\(tag)>") else { return [] }
            return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        }
        let profiles = blocks("profile", in: clean)
        var top = clean
        for p in profiles { top = top.replacingOccurrences(of: p, with: "") }
        for b in blocks("properties", in: top) { props(b, prefix: "") }
        for p in profiles {
            let id = ArtifactInspector.tag("id", in: p) ?? "perfil"
            for b in blocks("properties", in: p) { props(b, prefix: id + ":") }
        }
        return out
    }
}

/// How a destination reaches a project: the ERP launcher contract, Gradle -P flags or writing its files.
nonisolated enum ApplyMode: Hashable, Sendable {
    case stackLauncher(script: String)
    case gradle
    case files

    var label: String {
        switch self {
        case .stackLauncher: String(localized: "launcher del ERP (compilar-para)")
        case .gradle: String(localized: "Gradle con -P (gradle.properties no se toca)")
        case .files: String(localized: "escribe las claves en sus archivos")
        }
    }
}

/// Finds the config files of a project, per stack, read-only.
nonisolated enum ConfigSources {
    static let maxBytes = 256 * 1024

    static func mode(root: String) -> ApplyMode {
        let script = root + "/docs_lm/levantar-local.sh"
        if FileManager.default.fileExists(atPath: script) { return .stackLauncher(script: (script as NSString).resolvingSymlinksInPath) }
        if isAndroid(root) { return .gradle }
        return .files
    }

    static func isAndroid(_ root: String) -> Bool {
        let fm = FileManager.default
        return (fm.fileExists(atPath: root + "/app/build.gradle") || fm.fileExists(atPath: root + "/app/build.gradle.kts"))
            && fm.fileExists(atPath: root + "/gradle.properties") && !fm.fileExists(atPath: root + "/package.json")
    }

    static func collect(root: String, recipeFiles: [String] = []) -> [ConfigSource] {
        var files: [String] = []
        let java = JavaArtifactProvider(root: root)
        if java.applies {
            for module in java.modules { files += javaConfigs(module + "/src/main/resources") }
            if FileManager.default.fileExists(atPath: root + "/pom.xml") { files.append(root + "/pom.xml") }
        }
        if isAndroid(root) { files.append(root + "/gradle.properties") }
        files += envFiles(root) + appSettings(root) + dockerCopied(root) + flutterAssets(root)
        for dir in ["apps", "packages"] {
            for c in ArtifactProviders.children(root + "/" + dir) { files += envFiles(root + "/" + dir + "/" + c) }
        }
        // a project in a child folder (frontend/, backend/, src/PublicApi/): its own env files and appsettings
        for c in projectChildren(root) { files += envFiles(c) + appSettings(c) + flutterAssets(c) }
        for g in recipeFiles { files += ArtifactProviders.glob(g, root: root) }
        var seen = Set<String>()
        return files.filter { seen.insert($0).inserted }.compactMap { path in
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path), (attrs[.size] as? NSNumber)?.intValue ?? 0 <= maxBytes,
                  let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? (try? String(contentsOfFile: path, encoding: .isoLatin1)) else { return nil }
            return ConfigSource.parse(file: ArtifactProviders.relative(path, to: root), text: text)
        }
    }

    /// `.env`, `.env.local`, `.env.production`… (never the examples: they are templates).
    static func envFiles(_ dir: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { name in
            (name == ".env" || name.hasPrefix(".env.")) && !EnvFile.examples.contains(name)
                && ![".example", ".sample", ".template", ".dist"].contains { name.hasSuffix($0) }
        }.sorted().map { dir + "/" + $0 }
    }

    /// Manifests that make a child folder a project of its own (its env files are read like the root's).
    static let projectManifests = ["package.json", "pubspec.yaml", "composer.json", "pyproject.toml", "requirements.txt", "Gemfile",
                                   "go.mod", "Cargo.toml"]

    /// Child folders (one level, and `src/*`) that are projects: a manifest or a .NET `*.csproj`.
    static func projectChildren(_ root: String) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        for base in [root, root + "/src"] {
            for c in ArtifactProviders.children(base) where !c.hasPrefix(".") && !["node_modules", "apps", "packages", "build", "dist", "target"].contains(c) {
                let dir = base + "/" + c
                let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
                if names.contains(where: { projectManifests.contains($0) || $0.hasSuffix(".csproj") }) { out.append(dir) }
            }
        }
        return out
    }

    /// .NET `appsettings.json` + `appsettings.<Environment>.json` of a folder.
    static func appSettings(_ dir: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { name in
            let l = name.lowercased()
            return l.hasPrefix("appsettings") && l.hasSuffix(".json")
        }.sorted().map { dir + "/" + $0 }
    }

    /// Env templates a Dockerfile copies into its build (`COPY .env.staging.sample .env.production`): there the
    /// template IS the environment's file, not an example.
    static func dockerCopied(_ root: String) -> [String] {
        let fm = FileManager.default
        var dockerfiles: [String] = []
        func scan(_ dir: String, depth: Int) {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !name.hasPrefix(".") && name != "node_modules" {
                let path = dir + "/" + name
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: path, isDirectory: &isDir) else { continue }
                if isDir.boolValue { if depth > 0 { scan(path, depth: depth - 1) } } else if name.hasPrefix("Dockerfile") { dockerfiles.append(path) }
            }
        }
        scan(root, depth: 2)
        var out: [String] = []
        for df in dockerfiles {
            guard let text = try? String(contentsOfFile: df, encoding: .utf8) else { continue }
            for raw in text.components(separatedBy: .newlines) {
                let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init).filter { !$0.hasPrefix("--") }
                guard parts.count >= 3, ["COPY", "ADD"].contains(parts[0].uppercased()) else { continue }
                for src in parts[1..<(parts.count - 1)] {
                    let name = (src as NSString).lastPathComponent
                    guard name.hasPrefix(".env"), !src.contains("*") else { continue }
                    // the build context is the root (docker build -f docker/x/Dockerfile .) or the Dockerfile's folder
                    for base in [root, (df as NSString).deletingLastPathComponent] {
                        let path = (base as NSString).appendingPathComponent(src)
                        if fm.fileExists(atPath: path) { out.append((path as NSString).standardizingPath); break }
                    }
                }
            }
        }
        return out.sorted()
    }

    /// flutter_dotenv: dotenv files declared as `assets:` in pubspec.yaml (`- env/` folder or `- .env.dev`).
    static func flutterAssets(_ dir: String) -> [String] {
        guard let text = try? String(contentsOfFile: dir + "/pubspec.yaml", encoding: .utf8) else { return [] }
        let fm = FileManager.default
        var out: [String] = []
        var inAssets = false, indent = 0
        for raw in text.components(separatedBy: .newlines) {
            let t = raw.trimmingCharacters(in: .whitespaces)
            let ind = raw.prefix { $0 == " " }.count
            if t.hasPrefix("assets:") { inAssets = true; indent = ind; continue }
            guard inAssets, !t.isEmpty, !t.hasPrefix("#") else { continue }
            if ind <= indent && !t.hasPrefix("-") { inAssets = false; continue }
            guard t.hasPrefix("-") else { continue }
            let entry = t.dropFirst().trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let path = dir + "/" + entry
            if entry.hasSuffix("/") {
                for name in ((try? fm.contentsOfDirectory(atPath: path)) ?? []).sorted() where isDotenvName(name) { out.append(path + name) }
            } else if isDotenvName((entry as NSString).lastPathComponent), fm.fileExists(atPath: path) {
                out.append(path)
            }
        }
        return out
    }

    /// `.env`, `.env.dev`, `.dev`, `.staging`: a dotenv by name (templates and examples excluded).
    static func isDotenvName(_ name: String) -> Bool {
        guard name.hasPrefix("."), !EnvFile.examples.contains(name),
              ![".example", ".sample", ".template", ".dist"].contains(where: { name.hasSuffix($0) }) else { return false }
        return name == ".env" || name.hasPrefix(".env.") || EnvironmentClassifier.environment(file: name) != nil
    }

    /// Runtime configs of a Java module: no i18n, no templates, no per-environment variants (database_test…),
    /// which the app switches with a profile (ERP: --db), not key by key.
    static func javaConfigs(_ resources: String) -> [String] {
        guard let walker = FileManager.default.enumerator(atPath: resources) else { return [] }
        var out: [String] = []
        for case let rel as String in walker {
            if rel.split(separator: "/").count > 3 { walker.skipDescendants(); continue }
            guard ConfigText.isConfigCandidate(rel) else { continue }
            let name = (rel as NSString).lastPathComponent.lowercased()
            if name.hasPrefix("hibernate") || name.hasPrefix("database") || name.hasPrefix("application-test") { continue }
            out.append(resources + "/" + rel)
        }
        return out.sorted()
    }
}
