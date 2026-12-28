import Foundation

nonisolated enum EnvFile {
    static let examples = [".env.example", ".env.sample", ".env.template", ".env.dist", ".env.local.example", ".env.development.example"]

    /// KEY=VALUE pairs in file order; comments right above a key are kept as its hint.
    static func parse(_ text: String) -> [(key: String, value: String, comment: String?)] {
        var out: [(String, String, String?)] = []
        var comment: String?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { comment = line.drop { $0 == "#" || $0 == " " }.description; continue }
            guard !line.isEmpty, let eq = line.firstIndex(of: "=") else { comment = nil; continue }
            var key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            if key.hasPrefix("export ") { key = String(key.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard key.range(of: #"^[A-Za-z_][A-Za-z0-9_.]*$"#, options: .regularExpression) != nil else { comment = nil; continue }
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if let hash = value.range(of: " #"), !value.hasPrefix("\""), !value.hasPrefix("'") { value = String(value[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces) }
            if value.count >= 2, let f = value.first, f == value.last, f == "\"" || f == "'" { value = String(value.dropFirst().dropLast()) }
            out.append((key, value, comment))
            comment = nil
        }
        return out
    }

    /// Empty or obviously a placeholder ("your-api-key", "changeme", "<token>", "xxx").
    static func isPlaceholder(_ v: String) -> Bool {
        let l = v.lowercased()
        if l.isEmpty { return true }
        return ["your", "changeme", "change_me", "change-me", "replace", "todo", "xxx", "<", "secret_here", "aqui", "tu_"]
            .contains { l.contains($0) }
    }

    /// Template suffixes: `<name>.<suffix>` is the example of `<name>` (S47 c).
    private static let templateSuffixes = ["example", "sample", "template", "dist"]

    /// `<name>` of an env template (`.env.development.local.example` -> `.env.development.local`); nil when the file is
    /// not a dev env template.
    static func target(ofTemplate name: String) -> String? {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let suffix = parts.last, templateSuffixes.contains(suffix.lowercased()) else { return nil }
        let base = parts.dropLast().joined(separator: ".")
        // dotenv files only: `.env`, `.env.<mode>[.local]`, `<x>.env`
        let words = base.lowercased().split(separator: ".").map(String.init)
        guard let envAt = words.firstIndex(of: "env") else { return nil }
        // S47 C1: env files of modes the app never runs (it starts projects in dev mode); the words come from the
        // destinations classifier (ConfigEnvironment.kind, used by EnvironmentClassifier), the single source
        guard !words[(envAt + 1)...].contains(where: { ConfigEnvironment.kind(of: $0).map { $0 != .local } ?? false }) else { return nil }
        return base
    }

    /// The env files a folder expects (one per template found, each with its own target) and what is missing in each.
    static func needs(in dir: String) -> [EnvNeed] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { target(ofTemplate: $0) != nil }
        // the historical order first (.env.example before the rest), then the others by name
        let ordered = examples.filter(names.contains) + names.filter { !examples.contains($0) }.sorted()
        return ordered.compactMap { name -> EnvNeed? in
            let example = dir + "/" + name
            guard let targetName = target(ofTemplate: name), let text = try? String(contentsOfFile: example, encoding: .utf8) else { return nil }
            let target = dir + "/" + targetName
            let current = fm.fileExists(atPath: target) ? ((try? String(contentsOfFile: target, encoding: .utf8)) ?? "") : ""
            let have = Set(parse(current).map(\.key))
            let missing = parse(text).filter { !have.contains($0.key) }.map { EnvNeed.EnvKey(key: $0.key, value: $0.value, comment: $0.comment) }
            return EnvNeed(example: example, target: target, missing: missing)
        }
    }

    static func randomSecret() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// Creates the .env from its example (or appends the missing keys to an existing one), with the values the user typed.
    static func write(_ need: EnvNeed, values: [String: String]) throws {
        let fm = FileManager.default
        func line(_ k: EnvNeed.EnvKey) -> String {
            let v = values[k.key] ?? (k.generated && isPlaceholder(k.value) ? randomSecret() : k.needsInput ? "" : k.value)
            return v.contains(" ") || v.contains("#") ? "\(k.key)=\"\(v)\"" : "\(k.key)=\(v)"
        }
        if !fm.fileExists(atPath: need.target), need.fromConfig {
            // S47 d: the source is a framework config (application.yml), not an example to copy
            let text = "# Variables que pide \((need.example as NSString).lastPathComponent) (Centro de Control)\n"
                + need.missing.map(line).joined(separator: "\n") + "\n"
            try text.write(toFile: need.target, atomically: true, encoding: .utf8)
        } else if !fm.fileExists(atPath: need.target) {
            // keep the example's comments and order; replace only the lines of the keys we know
            let text = (try? String(contentsOfFile: need.example, encoding: .utf8)) ?? ""
            let byKey = Dictionary(need.missing.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            let out = text.split(separator: "\n", omittingEmptySubsequences: false).map { raw -> String in
                let l = raw.trimmingCharacters(in: .whitespaces)
                guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { return String(raw) }
                var k = String(l[..<eq]).trimmingCharacters(in: .whitespaces)
                if k.hasPrefix("export ") { k = String(k.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
                return byKey[k].map(line) ?? String(raw)
            }.joined(separator: "\n")
            try out.write(toFile: need.target, atomically: true, encoding: .utf8)
        } else if !need.missing.isEmpty {
            let h = try FileHandle(forWritingTo: URL(fileURLWithPath: need.target))
            defer { try? h.close() }
            h.seekToEndOfFile()
            let current = (try? String(contentsOfFile: need.target, encoding: .utf8)) ?? ""
            let block = (current.hasSuffix("\n") || current.isEmpty ? "" : "\n")
                + "\n# Añadidas por Centro de Control desde \((need.example as NSString).lastPathComponent)\n"
                + need.missing.map(line).joined(separator: "\n") + "\n"
            h.write(Data(block.utf8))
        }
    }
}
