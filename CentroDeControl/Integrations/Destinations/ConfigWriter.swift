import Foundation

/// Writes a destination's values into a project's own config files, keeping their format: comments, order,
/// `key = value` spacing, `export`, quotes and inline comments stay as they were (S28). Pure text rewriting
/// (covered by the `CentroDeControlTests` destination suites) plus one `apply` that touches the disk.
nonisolated enum ConfigWriter {
    struct Change: Hashable, Sendable, Identifiable {
        let file: String
        let key: String
        let value: String
        let role: DestinationRole
        var secret = false

        var id: String { file + "|" + key }
        /// Credentials never show (S29a(4)): secrets as dots, user/password inside URLs as ***.
        var shownValue: String { secret ? "••••" : ConfigText.mask(value) }
    }

    /// What «Compilar para…» / «Apunta a» would write: every bound key of a role the destination defines.
    /// `secrets` holds the Keychain values of the destination (user/password), never stored in JSON.
    static func plan(_ bindings: [KeyBinding], destination: Destination, secrets: [BindingPart: String] = [:],
                     files: Set<String>? = nil) -> [Change] {
        // several keys of one slot and part in one file with DIFFERENT values now (CatalogConnection and
        // IdentityConnection, FIREBASE_AUTH_DOMAIN and FIREBASE_PROJECT_ID) are not copies of one value: only the
        // keys that hold what the first one holds take the destination's value, the others are left as they are
        var firstCurrent: [String: String] = [:]
        for b in bindings where b.role != nil && !b.part.isSecret {
            let k = b.file + "|" + (b.slot?.key ?? "") + "|" + b.part.rawValue
            if firstCurrent[k] == nil { firstCurrent[k] = b.current }
        }
        return bindings.compactMap { b in
            guard let role = b.role, let slot = b.slot, files?.contains(b.file) ?? true else { return nil }
            if !b.part.isSecret {
                if firstCurrent[b.file + "|" + slot.key + "|" + b.part.rawValue] != b.current { return nil }
                // a key built from others (DATABASE_URL=postgresql://${DB_USER}@${DB_HOST}…) is a template, not a value
                if b.current.contains("${") { return nil }
            }
            var value = b.part.isSecret ? secrets[b.part] : destination.value(slot, part: b.part)
            // a key holding a URL only takes a URL (a destination read from DB_HOST + DB_PORT is "host:port")
            if b.part == .whole, ConfigText.looksLikeURL(b.current), let v = value, !ConfigText.looksLikeURL(v) { return nil }
            // a database URL takes the user/password of the destination from the Keychain when it has them
            if role == .database, b.part == .whole, let v = value, let user = secrets[.user], !user.isEmpty, ConfigText.userInfo(v) == nil,
               let r = v.range(of: "://") {
                let info = user + (secrets[.password].map { ":" + $0 } ?? "")
                value = String(v[..<r.upperBound]) + info + "@" + String(v[r.upperBound...])
            }
            guard let value, !value.isEmpty else { return nil }
            return Change(file: b.file, key: b.key, value: value, role: role, secret: b.part.isSecret)
        }
    }

    /// Rewrites `text`; keys not found come back in `missing` (appended for properties/.env, reported for YAML/pom).
    static func rewrite(_ text: String, format: ConfigSource.Format, changes: [String: String]) -> (text: String, missing: [String]) {
        var found = Set<String>()
        var lines = text.components(separatedBy: "\n")
        switch format {
        case .properties, .gradle:
            for (i, line) in lines.enumerated() {
                guard let m = match(#"^(\s*)([^#!\s=:][^=:\s]*)(\s*[=:]\s*|\s+)(.*)$"#, line), let new = changes[m[2]] else { continue }
                found.insert(m[2])
                lines[i] = m[1] + m[2] + m[3] + new
            }
        case .env:
            for (i, line) in lines.enumerated() {
                guard let m = match(#"^(\s*)(export\s+)?([A-Za-z_][A-Za-z0-9_.]*)(\s*=\s*)(.*)$"#, line), let new = changes[m[3]] else { continue }
                found.insert(m[3])
                lines[i] = m[1] + m[2] + m[3] + m[4] + requote(old: m[5], new: new)
            }
        case .yaml:
            var stack: [(indent: Int, key: String)] = []
            for (i, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("-") || trimmed == "---" { continue }
                let indent = line.prefix { $0 == " " }.count
                guard let m = match(#"^(\s*)([^:#]+?)(\s*:\s*)(.*)$"#, line) else { continue }
                while let last = stack.last, last.indent >= indent { stack.removeLast() }
                let key = m[2].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                let full = (stack.map(\.key) + [key]).joined(separator: ".")
                if m[4].isEmpty || m[4].hasPrefix("#") { stack.append((indent, key)); continue }
                guard let new = changes[full] else { continue }
                found.insert(full)
                lines[i] = m[1] + m[2] + m[3] + requote(old: m[4], new: new)
            }
        case .json:
            // appsettings / dart-define JSON are not rewritten line by line: every key comes back as missing
            break
        case .pom:
            var joined = lines.joined(separator: "\n")
            for (k, new) in changes where !k.contains(":") {
                let pattern = "<\(NSRegularExpression.escapedPattern(for: k))>[^<]*</\(NSRegularExpression.escapedPattern(for: k))>"
                if let r = joined.range(of: pattern, options: .regularExpression) {
                    joined.replaceSubrange(r, with: "<\(k)>\(xmlEscape(new))</\(k)>")
                    found.insert(k)
                }
            }
            lines = joined.components(separatedBy: "\n")
        }
        var missing = changes.keys.filter { !found.contains($0) }.sorted()
        if !missing.isEmpty, format == .properties || format == .gradle || format == .env {
            while lines.last == "" { lines.removeLast() }
            lines += missing.map { k in "\(k)=\(format == .env ? requote(old: "", new: changes[k] ?? "") : changes[k] ?? "")" }
            lines.append("")
            missing = []
        }
        return (lines.joined(separator: "\n"), missing)
    }

    /// Keeps the old value's quotes and trailing ` # comment`.
    static func requote(old: String, new: String) -> String {
        if let q = old.first, q == "\"" || q == "'" {
            if let close = old.dropFirst().firstIndex(of: q) {
                return "\(q)\(new)\(q)" + String(old[old.index(after: close)...])
            }
            return "\(q)\(new)\(q)"
        }
        if let hash = old.range(of: #"\s+#.*$"#, options: .regularExpression) { return (new.contains(" ") ? "\"\(new)\"" : new) + String(old[hash.lowerBound...]) }
        return new.contains(" ") || new.contains("#") ? "\"\(new)\"" : new
    }

    /// Writes every change into its file under `root`; returns the files written and keys that could not be.
    @discardableResult
    static func apply(root: String, changes: [Change]) throws -> (written: [String], missing: [String]) {
        var written: [String] = []
        var missing: [String] = []
        for (file, list) in Dictionary(grouping: changes, by: \.file).sorted(by: { $0.key < $1.key }) {
            let path = (root as NSString).appendingPathComponent(file)
            let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            let result = rewrite(text, format: ConfigSource.format(of: file), changes: keepingCredentials(list, in: text, file: file))
            missing += result.missing.map { "\(file): \($0)" }
            if result.text != text {
                try result.text.write(toFile: path, atomically: true, encoding: .utf8)
                written.append(file)
            }
        }
        return (written, missing)
    }

    /// Changes of one file; a URL without credentials keeps the user/password that line has now (the
    /// destination never stores them).
    static func keepingCredentials(_ list: [Change], in text: String, file: String) -> [String: String] {
        let old = Dictionary(ConfigSource.parse(file: file, text: text).pairs.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(list.map { c in (c.key, old[c.key].map { ConfigText.withCredentials(of: $0, into: c.value) } ?? c.value) },
                          uniquingKeysWith: { _, b in b })
    }

    private static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
