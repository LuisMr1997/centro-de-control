import Foundation

/// S47 d: variables a Spring Boot app needs before it can start: `${VAR}` without a default in its config files, that
/// no config key and no variable of this Mac's environment provides. Asked by the setup modal like .env values.
extension SpringConfig {
    /// application*/bootstrap* (.yml, .yaml, .properties) of the module: the base files and the dev-like profiles
    /// (the app starts projects in dev mode, so -prod/-test profile files are not read).
    nonisolated static func configFiles(in dir: String) -> [String] {
        let res = dir + "/src/main/resources"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: res)) ?? []
        return names.filter { n in
            let ext = (n as NSString).pathExtension, base = (n as NSString).deletingPathExtension
            guard ["yml", "yaml", "properties"].contains(ext) else { return false }
            return ["application", "bootstrap"].contains { prefix in
                base == prefix || ["dev", "local", "development", "default"].contains { base == "\(prefix)-\($0)" }
            }
        }.sorted().map { res + "/" + $0 }
    }

    nonisolated static func requiredVariables(in dir: String,
                                              environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        let files = configFiles(in: dir)
        let defined = Set(files.flatMap { parse($0).keys })
        var out = Set<String>()
        for f in files {
            guard let text = try? String(contentsOfFile: f, encoding: .utf8) else { continue }
            for (name, hasDefault) in placeholders(text) where !hasDefault
                && name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil   // env var names only
                && !defined.contains(name) && environment[name] == nil {
                out.insert(name)
            }
        }
        return out.sorted()
    }

    /// Top-level `${name}` / `${name:default}` of a config text (comments skipped; a default may hold more `${…}`,
    /// which are only needed when the outer one is missing).
    nonisolated static func placeholders(_ text: String) -> [(name: String, hasDefault: Bool)] {
        var out: [(String, Bool)] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), !line.hasPrefix("!") else { continue }
            let c = Array(line)
            var i = 0
            while i + 1 < c.count {
                guard c[i] == "$", c[i + 1] == "{" else { i += 1; continue }
                var j = i + 2, name = ""
                while j < c.count, c[j] != "}", c[j] != ":" { name.append(c[j]); j += 1 }
                out.append((name.trimmingCharacters(in: .whitespaces), j < c.count && c[j] == ":"))
                var depth = 1
                j = i + 2
                while j < c.count, depth > 0 {
                    if c[j] == "$", j + 1 < c.count, c[j + 1] == "{" { depth += 1; j += 2; continue }
                    if c[j] == "}" { depth -= 1 }
                    j += 1
                }
                i = j
            }
        }
        return out
    }
}
