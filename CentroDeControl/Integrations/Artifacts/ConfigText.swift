import Foundation

/// Reading config text found inside artifacts: .properties / .env / YAML into flat keys, which keys are
/// endpoints, and masking of credentials. Pure: covered by `ArtifactsTests`.
nonisolated enum ConfigText {
    // MARK: Parsing

    /// `key=value`, `key: value` or `key value` (Java properties rules, `#`/`!` comments, `\` continuations).
    static func properties(_ text: String) -> [(key: String, value: String)] {
        var out: [(String, String)] = []
        var pending = ""
        for raw in text.components(separatedBy: .newlines) {
            var line = pending + raw.trimmingCharacters(in: .whitespaces)
            pending = ""
            if line.hasSuffix("\\") { pending = String(line.dropLast()); continue }
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("!") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)) }
            guard let sep = line.firstIndex(where: { $0 == "=" || $0 == ":" || $0 == " " || $0 == "\t" }) else { continue }
            let key = line[..<sep].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
            if line[sep] == " " || line[sep] == "\t", let first = value.first, first == "=" || first == ":" {
                value = value.dropFirst().trimmingCharacters(in: .whitespaces)
            }
            guard !key.isEmpty else { continue }
            out.append((key, unquote(value)))
        }
        return out
    }

    /// Nested YAML maps flattened to dotted keys (`spring.datasource.url`); lists and multi-docs are skipped.
    static func yaml(_ text: String) -> [(key: String, value: String)] {
        var out: [(String, String)] = []
        var stack: [(indent: Int, key: String)] = []
        for raw in text.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("-") || trimmed == "---" { continue }
            let indent = raw.prefix { $0 == " " }.count
            guard let colon = trimmed.range(of: ":") else { continue }
            let key = unquote(String(trimmed[..<colon.lowerBound]).trimmingCharacters(in: .whitespaces))
            var value = String(trimmed[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
            if let hash = value.range(of: " #") { value = String(value[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces) }
            while let last = stack.last, last.indent >= indent { stack.removeLast() }
            let full = (stack.map(\.key) + [key]).joined(separator: ".")
            if value.isEmpty { stack.append((indent, key)) } else { out.append((full, unquote(value))) }
        }
        return out
    }

    /// JSON objects flattened to dotted keys (`ConnectionStrings.CatalogConnection`, `baseUrls.apiBase`): .NET
    /// appsettings*.json, Flutter `--dart-define-from-file` .env.<mode>.json. Comments and trailing commas are
    /// accepted (appsettings allows them); arrays are skipped; keys sorted so detection is deterministic.
    static func json(_ text: String) -> [(key: String, value: String)] {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed, .fragmentsAllowed]) as? [String: Any] else { return [] }
        var out: [(String, String)] = []
        func walk(_ obj: [String: Any], _ prefix: String) {
            for key in obj.keys.sorted() {
                let full = prefix.isEmpty ? key : prefix + "." + key
                switch obj[key] {
                case let d as [String: Any]: walk(d, full)
                case let s as String: out.append((full, s))
                case let n as NSNumber:
                    out.append((full, CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : n.stringValue))
                default: continue
                }
            }
        }
        walk(root, "")
        return out
    }

    static func pairs(file: String, text: String) -> [(key: String, value: String)] {
        let ext = (file as NSString).pathExtension.lowercased()
        return ext == "yml" || ext == "yaml" ? yaml(text) : properties(text)
    }

    private static func unquote(_ s: String) -> String {
        guard s.count >= 2, let f = s.first, let l = s.last, f == l, f == "\"" || f == "'" else { return s }
        return String(s.dropFirst().dropLast())
    }

    // MARK: Which keys are endpoints

    private static let secretWords = ["password", "passwd", "pwd", "secret", "clave", "token", "apikey", "api-key",
                                      "api_key", "credential", "private"]
    private static let hostWords = ["url", "uri", "host", "hostname", "server", "endpoint", "address", "baseurl",
                                    "base-url", "base_url", "api", "domain", "origin", "broker", "dsn"]
    private static let databaseWords = ["jdbc", "datasource", "database", "db", "mongo", "mongodb", "redis", "postgres",
                                        "mysql", "oracle", "sqlserver", "r2dbc", "elastic", "cassandra"]
    /// Switches worth showing next to the endpoints.
    static let switchKeys: Set<String> = ["modo.produccion", "spring.profiles.active", "spring.profiles.default",
                                          "node_env", "app_env", "environment", "env", "profile", "debug",
                                          "wicket.configuration", "app.debug"]

    static func isSecretKey(_ key: String) -> Bool {
        let k = key.lowercased()
        return secretWords.contains { k.contains($0) }
    }

    static func looksLikeURL(_ v: String) -> Bool {
        v.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://[^\s]+$"#, options: .regularExpression) != nil
            || v.lowercased().hasPrefix("jdbc:")
    }

    /// `host`, `host:port` or an IP: only when the key names a host, never free text.
    static func looksLikeHost(_ v: String) -> Bool {
        guard v.range(of: #"^\[?[A-Za-z0-9.:-]+\]?(:\d{1,5})?$"#, options: .regularExpression) != nil else { return false }
        return v.contains(".") || v.lowercased().hasPrefix("localhost") || v.contains(":")
    }

    /// The endpoint a key/value describes, masked; nil when it is not an endpoint (or empty / a placeholder).
    static func endpoint(key: String, value: String, source: String) -> RawEndpoint? {
        let v = value.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty, !v.contains("${"), !v.contains("{{") else { return nil }
        let words = key.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let url = looksLikeURL(v)
        if isSecretKey(key) && !url { return nil }
        let namesHost = words.contains { hostWords.contains($0) } || key.lowercased().hasSuffix("url")
        guard url || (namesHost && looksLikeHost(v)) else { return nil }
        // "jdbc:oracle:thin:" with nothing after it, "http://" alone: declared but pointing nowhere
        guard let parsed = Endpoint.parse(v), !isSchemaHost(parsed.host) else { return nil }
        let isDB = v.lowercased().hasPrefix("jdbc:") || words.contains { databaseWords.contains($0) }
            || ["mongodb", "redis", "postgres", "postgresql", "mysql", "amqp"].contains(URLComponents(string: v)?.scheme?.lowercased() ?? "")
        return RawEndpoint(key: key, value: mask(v), source: source, role: isDB ? .database : .service, flavor: flavor(of: key))
    }

    /// DEV / PROD from the key name (DEV_BASE_URL, PROD_API, VITE_API_URL_STAGING…).
    static func flavor(of key: String) -> String? {
        let parts = Set(key.uppercased().split { !$0.isLetter }.map(String.init))
        if !parts.isDisjoint(with: ["PROD", "PRODUCTION", "PRODUCCION", "RELEASE", "LIVE"]) { return "PROD" }
        if !parts.isDisjoint(with: ["DEV", "DEVELOP", "DEVELOPMENT", "DESARROLLO", "DEBUG", "LOCAL"]) { return "DEV" }
        if !parts.isDisjoint(with: ["TEST", "QA", "STAGING", "STAGE", "UAT", "PRE", "SANDBOX"]) { return "QA" }
        return nil
    }

    /// XML namespaces and documentation links that live in every artifact and point nowhere.
    static func isSchemaHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return noiseHosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    private static let noiseHosts = [
        "w3.org", "w3c.org", "xmlsoap.org", "springframework.org", "java.sun.com", "jcp.org", "jboss.org", "jboss.com",
        "apache.org", "oracle.com", "eclipse.org", "xmlns.com", "purl.org", "schemas.android.com", "android.com",
        "schema.org", "json-schema.org", "example.com", "example.org", "github.com", "githubusercontent.com",
        "mozilla.org", "reactjs.org", "react.dev", "fb.me", "facebook.github.io", "nextjs.org", "vercel.com",
        "vuejs.org", "angular.io", "angular.dev", "svelte.dev", "npmjs.com", "npmjs.org", "unpkg.com", "jsdelivr.net",
        "whatwg.org", "ietf.org", "tc39.es", "ecma-international.org", "opensource.org", "stackoverflow.com",
        "ogp.me", "ns.adobe.com", "iptc.org", "feross.org", "lodash.com", "momentjs.com", "babeljs.io",
        "webpack.js.org", "tailwindcss.com", "mui.com", "getbootstrap.com", "jquery.com", "jquery.org", "goo.gl",
        "bit.ly", "googleapis.com", "gstatic.com", "google.com", "developer.android.com", "issuetracker.google.com",
        "amazonaws.com", "ngs.ac.uk", "openxmlformats.org", "microsoft.com", "jasperreports.sourceforge.net",
        "sourceforge.net", "swagger.io", "openapis.org", "hibernate.org", "slf4j.org", "logback.qos.ch", "kotlinlang.org",
        "jetbrains.com", "gradle.org", "maven.org", "spring.io", "redux.js.org", "reactrouter.com", "sentry.io",
        "mapbox.com", "openstreetmap.org", "nodejs.org", "python.org", "rust-lang.org", "golang.org", "go.dev", "typescriptlang.org", "googletagmanager.com", "google-analytics.com", "doubleclick.net", "tile.openstreetmap.org", "localhost.localdomain", "cdnjs.cloudflare.com",
    ]

    // MARK: Masking

    /// Removes user/password from URLs, Oracle `thin:USER/PASS@` and query parameters.
    static func mask(_ v: String) -> String {
        var s = v
        // jdbc:oracle:thin:USER/PASS@host / USER/PASS@//host
        s = s.replacingOccurrences(of: #"(?i)(thin:)[^@/\s]+/[^@\s]*@"#, with: "$1***@", options: .regularExpression)
        // scheme://user:pass@host
        s = s.replacingOccurrences(of: #"(://)[^/@\s]+@"#, with: "$1***@", options: .regularExpression)
        // ;password=x / ?user=x&password=y
        s = s.replacingOccurrences(of: #"(?i)([;?&]\s*(?:password|pwd|pass|user|username|user id|uid|secret|token|apikey|api_key|key)=)[^;&?\s]*"#,
                                   with: "$1***", options: .regularExpression)
        return s
    }

    /// The value without its credentials, to store or show it (S29a(4)): `postgresql://alice@h/db` ->
    /// `postgresql://h/db`, `thin:USER/PASS@h` -> `thin:@h`, `?password=x` dropped.
    static func stripCredentials(_ v: String) -> String {
        var s = v
        s = s.replacingOccurrences(of: #"(?i)(thin:)[^@/\s]+/[^@\s]*@"#, with: "$1@", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(://)[^/@\s]+@"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)[;&]\s*(?:password|pwd|pass|user|username|user id|uid|secret|token|apikey|api_key)=[^;&?\s]*"#,
                                   with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)\?(?:password|pwd|pass|user|username|secret|token|apikey|api_key)=[^;&?\s]*&?"#,
                                   with: "?", options: .regularExpression)
        if s.hasSuffix("?") { s.removeLast() }
        return s
    }

    /// `user[:password]@` of a URL, nil when it has none.
    static func userInfo(_ v: String) -> String? {
        guard let r = v.range(of: #"://[^/@\s]+@"#, options: .regularExpression) else { return nil }
        return String(v[r].dropFirst(3).dropLast())
    }

    /// Writing a destination value that carries no credentials keeps the ones the file already had (the
    /// destination never stores them): `postgresql://h2/db` over `postgresql://alice:pw@h1/db` -> `postgresql://alice:pw@h2/db`.
    static func withCredentials(of old: String, into new: String) -> String {
        guard userInfo(new) == nil, let info = userInfo(old), let r = new.range(of: "://") else { return new }
        return String(new[..<r.upperBound]) + info + "@" + String(new[r.upperBound...])
    }

    // MARK: Spring XML: which property files are really loaded

    /// `classpath:properties/database_local.properties` references outside XML comments.
    /// In load order: Spring's placeholder configurer lets a later location override an earlier one.
    static func referencedProperties(xml: String) -> [String] {
        let clean = xml.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        guard let re = try? NSRegularExpression(pattern: #"(?:classpath\*?|file):/?([A-Za-z0-9_./${}-]+\.(?:properties|ya?ml))"#) else { return [] }
        let r = NSRange(clean.startIndex..., in: clean)
        var seen = Set<String>()
        return re.matches(in: clean, range: r).compactMap { m in Range(m.range(at: 1), in: clean).map { (String(clean[$0]) as NSString).lastPathComponent } }
            .filter { seen.insert($0).inserted }
    }

    /// Variants of one config family (database_test … database_produccion) keep only the loaded ones,
    /// so a war does not "point" to every database it merely ships.
    static func activeConfigs(_ files: [String], referenced: Set<String>) -> [String] {
        // when the archive's Spring XML names its property files, unnamed ones inside Java packages
        // (com/example/erp/…/Configuracion.properties) are legacy or code-only defaults, not what the app loads
        let packageRoots: Set<String> = ["com", "org", "net", "io", "ec", "es", "mx", "co", "de", "br", "uk", "fr", "it"]
        let files = referenced.isEmpty ? files : files.filter { f in
            var parts = f.split(separator: "/").map(String.init)
            if parts.count > 2, ["WEB-INF", "BOOT-INF"].contains(parts[0]), parts[1] == "classes" { parts.removeFirst(2) }
            return !(parts.count >= 3 && packageRoots.contains(parts[0])) || referenced.contains(parts.last ?? "")
        }
        func family(_ f: String) -> String? {
            let name = (f as NSString).lastPathComponent
            guard let us = name.firstIndex(of: "_") else { return nil }
            return (f as NSString).deletingLastPathComponent + "/" + name[..<us]
        }
        var groups: [String: [String]] = [:]
        for f in files { if let fam = family(f) { groups[fam, default: []].append(f) } }
        return files.filter { f in
            guard let fam = family(f), let members = groups[fam], members.count > 1 else { return true }
            let loaded = members.filter { referenced.contains(($0 as NSString).lastPathComponent) }
            if loaded.isEmpty { return members.count < 3 }
            return loaded.contains(f)
        }
    }

    /// i18n bundles (Mensajes_es_EC.properties), templates and examples are never runtime config.
    static func isConfigCandidate(_ entry: String) -> Bool {
        let lower = entry.lowercased()
        guard [".properties", ".yml", ".yaml", ".env"].contains(where: { lower.hasSuffix($0) }) || lower.hasSuffix("/.env") else { return false }
        if lower.hasPrefix("meta-inf/maven/") || lower.contains("/maven/") { return false }
        if [".template", ".example", ".sample", ".dist"].contains(where: { lower.contains($0) }) { return false }
        if ["/i18n/", "/messages/", "/mensajes/", "/idiomas/", "/lang/", "/locale/", "/locales/"].contains(where: { lower.contains($0) }) { return false }
        let name = (entry as NSString).lastPathComponent
        if name.range(of: #"_[a-z]{2}(_[A-Z]{2})?\.properties$"#, options: .regularExpression) != nil { return false }
        if name.hasPrefix("messages") || name.hasPrefix("ValidationMessages") || name.hasPrefix("log4j") || name.hasPrefix("logback") { return false }
        return true
    }
}

/// A parsed endpoint value: scheme, host, port and path.
nonisolated struct Endpoint: Hashable, Sendable {
    let scheme: String?
    let host: String
    let port: Int?
    let path: String
    /// Oracle SID / database name of a JDBC URL.
    var database: String? = nil
    /// ":" for an Oracle SID, "/" for a service or database name.
    var databaseSeparator = "/"

    /// Port used when the URL does not say it.
    var effectivePort: Int? { port ?? (scheme == "https" || scheme == "wss" ? 443 : scheme == "http" || scheme == "ws" ? 80 : nil) }

    var hostPort: String { port.map { "\(host):\($0)" } ?? host }

    static func parse(_ value: String) -> Endpoint? {
        let v = value.trimmingCharacters(in: .whitespaces)
        if v.lowercased().hasPrefix("jdbc:") { return jdbc(v) }
        if v.contains("://"), let c = URLComponents(string: v), let host = c.host, !host.isEmpty {
            return Endpoint(scheme: c.scheme?.lowercased(), host: host.lowercased(), port: c.port, path: c.path)
        }
        // host[:port]
        let parts = v.split(separator: ":", maxSplits: 1).map(String.init)
        guard let h = parts.first, !h.isEmpty, h.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil else { return nil }
        return Endpoint(scheme: nil, host: h.lowercased(), port: parts.count > 1 ? Int(parts[1]) : nil, path: "")
    }

    /// jdbc:oracle:thin:@host:port:sid, jdbc:oracle:thin:@//host:port/service, jdbc:<db>://host:port/name;opts
    private static func jdbc(_ v: String) -> Endpoint? {
        if let at = v.range(of: "@") {
            var rest = String(v[at.upperBound...])
            if rest.hasPrefix("//") { rest.removeFirst(2) }
            if rest.hasPrefix("(") { // TNS descriptor
                let host = capture(#"(?i)HOST\s*=\s*([^)\s]+)"#, rest) ?? ""
                let port = capture(#"(?i)PORT\s*=\s*(\d+)"#, rest).flatMap { Int($0) }
                return host.isEmpty ? nil : Endpoint(scheme: "jdbc", host: host.lowercased(), port: port, path: "",
                                                     database: capture(#"(?i)(?:SERVICE_NAME|SID)\s*=\s*([^)\s]+)"#, rest))
            }
            let bits = rest.split(whereSeparator: { $0 == ":" || $0 == "/" }).map(String.init)
            guard let host = bits.first else { return nil }
            let sid = bits.count > 2 && rest.split(separator: "/").count < 2
            return Endpoint(scheme: "jdbc", host: host.lowercased(), port: bits.count > 1 ? Int(bits[1]) : nil, path: "",
                            database: bits.count > 2 ? bits[2] : nil, databaseSeparator: sid ? ":" : "/")
        }
        guard let slashes = v.range(of: "://") else { return nil }
        let rest = String(v[slashes.upperBound...])
        let hostPort = rest.split(whereSeparator: { $0 == "/" || $0 == ";" || $0 == "?" }).first.map(String.init) ?? ""
        let hp = hostPort.split(separator: ":").map(String.init)
        guard let host = hp.first, !host.isEmpty else { return nil }
        var db: String?
        if let slash = rest.firstIndex(of: "/") {
            db = rest[rest.index(after: slash)...].split(whereSeparator: { $0 == "?" || $0 == ";" }).first.map(String.init)
        } else {
            db = capture(#"(?i)databaseName=([^;]+)"#, rest)
        }
        return Endpoint(scheme: "jdbc", host: host.lowercased(), port: hp.count > 1 ? Int(hp[1]) : nil, path: "", database: db)
    }

    private static func capture(_ pattern: String, _ s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1,
              let g = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[g])
    }

    /// "192.168.1.79:1521:erpdb" — host, port and database, never the user.
    var databaseText: String { database.map { hostPort + databaseSeparator + $0 } ?? hostPort }
}
