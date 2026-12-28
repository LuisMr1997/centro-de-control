import Foundation

/// What the detector knows about this Mac: which launcher service owns each local port.
nonisolated struct DetectionHints: Sendable {
    var servicePorts: [Int: StackServiceIdentity] = [:]
}

/// Binds config keys to roles (S28): by VALUE first (URL context root, launcher port, jdbc:, booleans), by key
/// NAME second, through Spring `${…}` placeholders / Maven properties third. Pure: covered by the `CentroDeControlTests` destination suites.
nonisolated enum RoleDetector {
    struct Guess: Hashable, Sendable {
        let role: DestinationRole
        var service: String? = nil
        var part: BindingPart = .whole
        let reason: String

        init(role: DestinationRole, service: String? = nil, part: BindingPart = .whole, reason: String) {
            self.role = role
            self.service = service
            self.part = part
            self.reason = reason
        }

        var slot: DestinationSlot { DestinationSlot(role: role, service: service) }
    }

    // MARK: By value

    static func byValue(_ value: String, hints: DetectionHints) -> Guess? {
        let v = value.trimmingCharacters(in: .whitespaces)
        if v.lowercased().hasPrefix("jdbc:") { return Guess(role: .database, reason: String(localized: "valor jdbc:")) }
        guard v.contains("://"), let e = Endpoint.parse(v) else { return nil }
        if let scheme = e.scheme {
            let db = ServiceDetector.databaseService(scheme: scheme)
            if db.isDatabase { return Guess(role: .database, service: db.service, reason: String(localized: "valor \(scheme):")) }
        }
        if let vendor = ServiceDetector.vendor(host: e.host) {
            return Guess(role: .service, service: vendor.id, reason: String(localized: "dominio de \(vendor.label)"))
        }
        let segment = e.path.split(separator: "/").first.map { String($0).lowercased() } ?? ""
        if segment.contains("notificacion") || segment.contains("notification") {
            return Guess(role: .notifications, reason: String(localized: "ruta /\(segment)"))
        }
        if segment == "erp-back" || segment.hasSuffix("-rest") {
            return Guess(role: .backend, reason: String(localized: "ruta /\(segment)"))
        }
        if EndpointClassifier.isLoopback(e.host), let port = e.port, let svc = hints.servicePorts[port] {
            let reason = String(localized: "puerto \(String(port)) = \(svc.name) local")
            switch svc.role {
            case .backend: return Guess(role: .backend, reason: reason)
            case .notifications: return Guess(role: .notifications, reason: reason)
            default: break
            }
        }
        return nil
    }

    // MARK: By name

    static func words(_ key: String) -> [String] {
        // camelCase -> camel Case, then split on anything that is not a letter or digit
        let spaced = key.replacingOccurrences(of: #"([a-z0-9])([A-Z])"#, with: "$1 $2", options: .regularExpression)
        return spaced.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func isBool(_ v: String) -> Bool { ["true", "false"].contains(v.lowercased().trimmingCharacters(in: .whitespaces)) }

    /// Words that name the project's SQL database in a key (DB_HOST, POSTGRES_USER, spring.datasource.url).
    static let databaseWords: Set<String> = ["jdbc", "datasource", "database", "db", "postgres", "postgresql", "mysql", "mariadb",
                                             "mssql", "sqlserver"]
    /// Infrastructure named in a key family (REDIS_HOST, spring.mail.port, MEMCACHED_HOST): role + service.
    static let infrastructure: [String: (role: DestinationRole, service: String)] = [
        "redis": (.database, "redis"), "memcached": (.database, "memcached"), "rabbitmq": (.database, "amqp"), "amqp": (.database, "amqp"),
        "elasticsearch": (.database, "elasticsearch"), "mail": (.service, "mail"), "smtp": (.service, "smtp"), "kafka": (.service, "kafka"),
        "mqtt": (.service, "mqtt"), "minio": (.service, "minio"),
    ]
    static let hostWords: Set<String> = ["host", "hostname", "server", "address", "addr"]
    static let passwordWords: Set<String> = ["password", "pass", "pwd", "clave"]
    static let userWords: Set<String> = ["user", "username", "usuario"]

    /// The part a key holds by its LAST word (REDIS_HOST -> host, spring.data.redis.port -> port), checked against
    /// the value: a host must look like one, a port must be a number.
    static func part(lastWord: String, value: String) -> BindingPart? {
        if hostWords.contains(lastWord) {
            // DATABASE_HOST=postgres, MAIL_HOST=maildev: a bare name (compose service) is a host when the key says HOST
            let bare = ["host", "hostname"].contains(lastWord) && value.range(of: #"^[A-Za-z][A-Za-z0-9-]{0,62}$"#, options: .regularExpression) != nil
            return ConfigText.looksLikeHost(value) || bare ? .host : nil
        }
        if lastWord == "port" { return Int(value) != nil ? .port : nil }
        if userWords.contains(lastWord) { return .user }
        if passwordWords.contains(lastWord) { return .password }
        if ["url", "uri", "dsn"].contains(lastWord) { return ConfigText.looksLikeURL(value) || value.contains("${") ? .whole : nil }
        return nil
    }

    /// `<FAMILY>_<PART>`: the word right before the part names the family (REDIS_HOST, DB_PORT, spring.mail.host;
    /// MAIL_CLIENT_PORT is another port, not the mail server's).
    static func family(_ w: [String]) -> String? {
        guard w.count >= 2 else { return nil }
        var i = w.count - 2
        if w[i] == "server", i > 0, w[i + 1] != "server" { i -= 1 }   // SMTP_SERVER_HOST
        return w[i]
    }

    static func byName(_ key: String, value: String) -> [Guess] {
        let name = key.split(separator: ":").last.map(String.init) ?? key   // pom profile prefix
        let list = words(name)
        let w = Set(list)
        let why = String(localized: "nombre \(name)")
        var out: [Guess] = []
        let urlish = ConfigText.looksLikeURL(value) || value.contains("${")
        let db = !w.isDisjoint(with: databaseWords)
        let fam = family(list)
        let lastPart = list.last.flatMap { part(lastWord: $0, value: value) }
        if isBool(value), !w.isDisjoint(with: ["prod", "production", "produccion", "productivo", "produccio"]) {
            out.append(Guess(role: .production, reason: why))
        }
        // REDIS_HOST, spring.data.redis.password, MAIL_PORT: a part of that infrastructure's address
        if let fam, let infra = infrastructure[fam], let p = lastPart {
            out.append(Guess(role: infra.role, service: infra.service, part: p, reason: why))
        } else if db {
            if !w.isDisjoint(with: passwordWords) { out.append(Guess(role: .database, part: .password, reason: why)) }
            else if !w.isDisjoint(with: userWords) { out.append(Guess(role: .database, part: .user, reason: why)) }
            // a URL of the database, never a pattern (druid url-pattern=/druid/*)
            else if !w.isDisjoint(with: ["url", "uri", "jdbc"]), urlish || ConfigText.looksLikeHost(value) {
                out.append(Guess(role: .database, reason: why))
            } else if let fam, databaseWords.contains(fam), let p = lastPart, p == .host || p == .port {
                out.append(Guess(role: .database, part: p, reason: why))
            }
        }
        // .NET ConnectionStrings:<name> = ADO.NET connection string or URL
        if !out.contains(where: { $0.role == .database }), w.contains("connection"), !w.isDisjoint(with: ["strings", "string"]),
           value.contains("=") || urlish {
            out.append(Guess(role: .database, reason: why))
        }
        if urlish, !w.isDisjoint(with: ["notif", "notificacion", "notificaciones", "notification", "notifications"]) {
            out.append(Guess(role: .notifications, reason: why))
        }
        if urlish, !db, !w.isDisjoint(with: ["rest", "backend"]) { out.append(Guess(role: .backend, reason: why)) }
        // the dev server of the project (DEV_SERVER_IP/PORT), not every «server» (snail-job.server.host)
        let devWords: Set<String> = ["server", "ip", "host", "hostname", "port", "address", "dev", "development", "develop", "local", "debug"]
        if w.contains("server"), w.isSubset(of: devWords), ConfigText.flavor(of: name) != "PROD" {
            if w.contains("port"), Int(value) != nil { out.append(Guess(role: .devServer, part: .port, reason: why)) }
            else if !w.isDisjoint(with: ["ip", "host"]), ConfigText.looksLikeHost(value) || Endpoint.parse(value) != nil {
                out.append(Guess(role: .devServer, part: .host, reason: why))
            }
        }
        let vendor = ServiceDetector.vendor(words: ServiceDetector.words(name))
        // a vendor's project: its URL, its host (FIREBASE_AUTH_DOMAIN=x.firebaseapp.com) or which project (…_PROJECT_ID)
        // (a host only when the key names an address or the host is the vendor's: SUPABASE_ANON_KEY=eyJ… is a token)
        let hostKey = !w.isDisjoint(with: ServiceDetector.addressWords.union(["bucket"]))
        let vendorHost = ConfigText.looksLikeHost(value) && !ConfigText.isSecretKey(name)
            && (hostKey || Endpoint.parse(value).flatMap { ServiceDetector.vendor(host: $0.host) } != nil)
        let vendorAddress = urlish || vendorHost || (w.contains("project") && !w.isDisjoint(with: ["id", "ref"]))
        // VUE_APP_BASE_API=/dev-api: an API path the dev server proxies
        let apiPath = value.range(of: #"^/[A-Za-z0-9._~/-]+$"#, options: .regularExpression) != nil && w.contains("api")
        // one address guess per key: what the name already said wins over the generic fallbacks below
        let taken = out.contains { $0.role != .production && $0.role != .devServer }
        if vendorAddress, !db, let vendor, !taken {
            out.append(Guess(role: .service, service: vendor.id, reason: why))
        } else if urlish, !db, ServiceDetector.isFrontend(name), !taken {
            out.append(Guess(role: .frontend, reason: why))
        } else if (urlish && (!w.isDisjoint(with: ["api", "service", "services", "gateway", "graphql"]) || (w.contains("base") && w.contains("url")) || name.lowercased().hasSuffix("baseurl"))) || apiPath,
           !db, !taken {
            out.append(Guess(role: .apiBase, service: ServiceDetector.apiQualifier(name), reason: why))
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.slot.key + $0.part.rawValue).inserted }
    }

    // MARK: Placeholders

    /// `${name}` / `${name:default}` -> (name, default).
    static func placeholder(_ value: String) -> (name: String, fallback: String?)? {
        guard let open = value.range(of: "${"), let close = value.range(of: "}", range: open.upperBound..<value.endIndex) else { return nil }
        let inner = String(value[open.upperBound..<close.lowerBound])
        guard let colon = inner.firstIndex(of: ":") else { return (inner, nil) }
        return (String(inner[..<colon]), String(inner[inner.index(after: colon)...]))
    }

    // MARK: Binding

    static func detect(_ sources: [ConfigSource], hints: DetectionHints) -> [KeyBinding] {
        // every key of every file (and pom properties without profile prefix) for placeholder lookups
        var index: [String: (file: String, value: String)] = [:]
        for s in sources {
            for p in s.pairs {
                let bare = p.key.split(separator: ":").last.map(String.init) ?? p.key
                if index[bare] == nil { index[bare] = (s.file, p.value) }
            }
        }
        var out: [KeyBinding] = []
        var raw: [String: String] = [:]
        for s in sources {
            for p in s.pairs {
                if let b = bind(file: s.file, key: p.key, value: p.value, hints: hints, index: index) {
                    out.append(b)
                    raw[b.id] = p.value
                }
            }
        }
        sameServiceByPort(&out)
        changesBetweenEnvironments(&out, raw: raw)
        return out
    }

    /// An unnamed localhost URL on the port of the project's own API is that API (API_INTERNAL=http://localhost:3001).
    static func sameServiceByPort(_ list: inout [KeyBinding]) {
        var ports: [Int: KeyBinding] = [:]
        for b in list where b.role == .apiBase && b.part == .whole {
            if let e = Endpoint.parse(b.current), EndpointClassifier.isLoopback(e.host), let p = e.port, ports[p] == nil { ports[p] = b }
        }
        for i in list.indices where list[i].role == nil {
            guard let e = Endpoint.parse(list[i].current), EndpointClassifier.isLoopback(e.host), let p = e.port, let api = ports[p] else { continue }
            list[i].role = .apiBase
            list[i].service = api.service
            list[i].reason = String(localized: "puerto \(String(p)) = \(api.key)")
        }
    }

    /// S29a(3): a key without a role whose value changes between environment files is something a destination
    /// must set: it gets a service of its own named after the key.
    static func changesBetweenEnvironments(_ list: inout [KeyBinding], raw: [String: String]) {
        var values: [String: [String: Set<String>]] = [:]   // bare key -> environment -> values
        for b in list where b.role == nil {
            guard let env = EnvironmentClassifier.environment(file: b.file), let v = raw[b.id] else { continue }
            values[bareKey(b.key), default: [:]][env.id, default: []].insert(v)
        }
        for i in list.indices where list[i].role == nil {
            let key = bareKey(list[i].key)
            guard let perEnv = values[key], perEnv.count > 1, Set(perEnv.values.flatMap { $0 }).count > 1 else { continue }
            let stem = ServiceDetector.stem(key).joined(separator: "-")
            list[i].role = .service
            list[i].service = stem.isEmpty ? key.lowercased() : stem
            list[i].reason = String(localized: "cambia entre entornos")
        }
    }

    static func bareKey(_ key: String) -> String { key.split(separator: ":").last.map(String.init) ?? key }

    static func bind(file: String, key: String, value raw: String, hints: DetectionHints,
                     index: [String: (file: String, value: String)] = [:]) -> KeyBinding? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        // `null` (Laravel MAIL_USERNAME=null) is no value
        guard !value.isEmpty, value.lowercased() != "null" else { return nil }
        var v = byValue(value, hints: hints)
        var names = byName(key, value: value)
        // a value that IS a placeholder (${x} / ${x:default}) or a URL built from them; `2${server.port}` is a number
        // computed from another key, not that key's address
        let inherits = (value.hasPrefix("${") && value.hasSuffix("}")) || value.contains("://") || value.lowercased().hasPrefix("jdbc:")
        if v == nil, inherits, let ph = placeholder(value) {
            if let ref = index[ph.name], !ref.value.contains("${") {
                let inherited = byValue(ref.value, hints: hints) ?? byName(ph.name, value: ref.value).first
                if let g = inherited { v = Guess(role: g.role, service: g.service, part: g.part, reason: String(localized: "placeholder ${\(ph.name)} = \(ref.file)")) }
            }
            if v == nil, let d = ph.fallback, !d.isEmpty, let g = byValue(d, hints: hints) {
                v = Guess(role: g.role, service: g.service, part: g.part, reason: String(localized: "placeholder ${\(ph.name)}: \(g.reason)"))
            }
            if v == nil, let g = byName(ph.name, value: ph.fallback ?? "${}").first {
                v = Guess(role: g.role, service: g.service, part: g.part, reason: String(localized: "placeholder ${\(ph.name)}"))
            }
            // the key still says which credential it is: spring.datasource.username=${MYSQL_USER:petclinic}
            names = names.filter { $0.part == .whole || $0.part.isSecret }
        }
        let secret = ConfigText.isSecretKey(key)
        let shown = secret ? "***" : ConfigText.mask(value)
        func binding(_ g: Guess?, candidates: [DestinationRole] = []) -> KeyBinding {
            KeyBinding(file: file, key: key, role: g?.role, service: g?.service, part: g?.part ?? .whole,
                       reason: g?.reason ?? String(localized: "sin rol detectado"), current: shown, candidates: candidates)
        }
        if let v {
            if names.isEmpty || names.contains(where: { $0.role == v.role }) {
                let byNameToo = names.first { $0.role == v.role }
                // the value's family names the service (supabase.co); the key names it otherwise (API_INTERNAL_URL)
                return binding(Guess(role: v.role, service: v.service ?? byNameToo?.service, part: byNameToo?.part ?? v.part,
                                     reason: byNameToo == nil ? v.reason : v.reason + " · " + (byNameToo?.reason ?? "")))
            }
            return binding(v, candidates: [v.role] + names.map(\.role).filter { $0 != v.role })
        }
        if names.count == 1 { return binding(names[0]) }
        if names.count > 1 { return binding(names[0], candidates: names.map(\.role)) }
        // an address with no role: listed so the user can bind it, never a secret
        guard !secret, ConfigText.endpoint(key: key, value: value, source: file) != nil else { return nil }
        return binding(nil)
    }

    /// The user's choices win over detection; the current value always comes from the files.
    static func merge(detected: [KeyBinding], stored: [KeyBinding]) -> [KeyBinding] {
        let chosen = Dictionary(stored.filter(\.confirmed).map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        return detected.map { d in
            guard let s = chosen[d.id] else { return d }
            var m = d
            m.role = s.role
            m.service = s.service
            m.part = s.part
            m.confirmed = true
            m.candidates = []
            // the detected reason stays when the user kept the same role; otherwise it is their choice
            if s.role != d.role || s.service != d.service || s.part != d.part { m.reason = String(localized: "elegido por ti") }
            return m
        }
    }

    /// Roles the project really uses, in display order.
    static func roles(_ bindings: [KeyBinding]) -> [DestinationRole] {
        let used = Set(bindings.compactMap(\.role))
        return DestinationRole.allCases.filter(used.contains)
    }

    /// Role + service values the project really uses, in display order.
    static func slots(_ bindings: [KeyBinding]) -> [DestinationSlot] {
        Array(Set(bindings.compactMap(\.slot))).sorted()
    }
}
