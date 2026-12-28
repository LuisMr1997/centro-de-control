import Foundation

/// Proposes the first destinations of a project (S28): «Local» from what it uses on this Mac, and one per other
/// value set seen in its configs, commented alternatives, compiled artifacts and launcher manifests. Pure.
nonisolated enum DestinationSeeder {
    struct Input: Sendable {
        var bindings: [KeyBinding] = []
        var sources: [ConfigSource] = []
        /// What local runs use (ERP: launcher REST_URL/NOTIF_URL/DB_PROPS); empty = take it from the configs.
        var local: [String: String] = [:]
        var artifacts: [(label: String, inspection: ArtifactInspection)] = []
        var manifests: [StackDestinationLauncher.Manifest] = []
        var ctx = LocalContext()
        var hints = DetectionHints()
        /// jdbc URL -> launcher DB profile (ERP), so a war's database becomes `--db`.
        var dbProfile: @Sendable (String) -> String? = { _ in nil }
        /// Web/other projects run on this Mac: localhost on any port is «Local», not «the server it is deployed on».
        var loopbackIsLocal = false
        /// File -> environment id chosen by the user (wins over the file name).
        var fileEnvironments: [String: String] = [:]
    }

    /// One proposal before naming and de-duplication.
    struct Proposal {
        var values: [String: String]
        var origin: String
        var id: String? = nil
        var name: String? = nil
        var environment: ConfigEnvironment? = nil
        var files: [String] = []
    }

    /// Environment of a file: the user's choice, else its name ("" in the overrides = no environment).
    static func environment(of file: String, overrides: [String: String]) -> ConfigEnvironment? {
        if let id = overrides[file] { return id.isEmpty ? nil : ConfigEnvironment.from(id: id) }
        return EnvironmentClassifier.environment(file: file)
    }

    /// Environments of a project and the files each comes from, in display order (Local, Pruebas…, Producción, others).
    static func environments(_ sources: [ConfigSource], overrides: [String: String] = [:]) -> [(environment: ConfigEnvironment, files: [String])] {
        var groups: [String: (ConfigEnvironment, [String])] = [:]
        for s in sources {
            if let env = environment(of: s.file, overrides: overrides) { groups[env.id, default: (env, [])].1.append(s.file) }
            // Maven profile properties: prod:backend.url
            for p in s.pairs {
                guard let env = EnvironmentClassifier.environment(key: p.key, file: s.file) else { continue }
                if !(groups[env.id]?.1.contains(s.file) ?? false) { groups[env.id, default: (env, [])].1.append(s.file) }
            }
        }
        let order: [ConfigEnvironment.Kind] = [.local, .pruebas, .produccion, .otro]
        return groups.values.sorted { a, b in
            let ia = order.firstIndex(of: a.0.kind) ?? 9, ib = order.firstIndex(of: b.0.kind) ?? 9
            return ia != ib ? ia < ib : a.0.id < b.0.id
        }.map { g in
            let key = { (f: String) in ((f as NSString).deletingLastPathComponent, EnvironmentClassifier.precedence(f), f) }
            return (g.0, g.1.sorted { key($0) < key($1) })
        }
    }

    /// Values of one environment: its files only (S29a: never values of another environment file), the most
    /// specific file of each folder first; Spring profiles inherit their folder's application.yml/properties.
    static func values(environment env: ConfigEnvironment, files: [String], sources: [ConfigSource], bindings: [KeyBinding]) -> [String: String] {
        var out: [String: String] = [:]
        for file in files {
            guard let s = sources.first(where: { $0.file == file }) else { continue }
            let pairs: [ConfigSource.Pair]
            if s.format == .pom {
                // only this profile's properties, without its prefix match lost: bindings are per prefixed key
                pairs = s.pairs.filter { EnvironmentClassifier.environment(key: $0.key, file: s.file)?.id == env.id }
            } else {
                pairs = s.pairs
            }
            for (k, v) in values(of: pairs, file: s.file, bindings: bindings) where out[k] == nil { out[k] = v }
        }
        // Spring: application-prod.yml overrides application.yml of the same folder
        for file in files where (file as NSString).lastPathComponent.hasPrefix("application-") || (file as NSString).lastPathComponent.hasPrefix("bootstrap-") {
            let dir = (file as NSString).deletingLastPathComponent
            for base in sources where (base.file as NSString).deletingLastPathComponent == dir
                && ["application", "bootstrap"].contains(((base.file as NSString).lastPathComponent as NSString).deletingPathExtension) {
                for (k, v) in values(of: base.pairs, file: base.file, bindings: bindings) where out[k] == nil { out[k] = v }
            }
        }
        return out
    }

    static func propose(_ input: Input) -> [Destination] {
        var sets: [Proposal] = []
        if !input.local.isEmpty { sets.append(Proposal(values: input.local, origin: String(localized: "lo que usa al levantar en esta Mac"), id: "local", name: String(localized: "Local"))) }
        let used = Set(input.bindings.compactMap(\.role))
        for m in input.manifests {
            var v: [String: String] = [:]
            v[DestinationRole.backend.rawValue] = m.valores.rest
            v[DestinationRole.notifications.rawValue] = m.valores.notif
            v[DestinationRole.production.rawValue] = m.valores.modo.map { $0 ? "true" : "false" }
            v[DestinationRole.database.rawValue] = m.valores.db
            // the launcher's folder name stays the id, so its builds keep their destination
            sets.append(Proposal(values: v.compactMapValues { $0 }, origin: String(localized: "compilados/\(m.destino)"), id: m.destino, name: humanize(m.destino)))
        }
        // S29a(2): one destination per environment file group, named by the environment, never mixed
        let envs = environments(input.sources, overrides: input.fileEnvironments)
        let envFiles = Set(envs.flatMap(\.files))
        var perKind: [ConfigEnvironment.Kind: Int] = [:]
        for e in envs { perKind[e.environment.kind, default: 0] += 1 }
        for e in envs {
            let v = values(environment: e.environment, files: e.files, sources: input.sources, bindings: input.bindings)
            guard !v.isEmpty else { continue }
            let single = perKind[e.environment.kind] == 1 && e.environment.kind != .otro
            let name = single ? ConfigEnvironment.make(kind: e.environment.kind, variant: "").name : e.environment.name
            // files that really give a value (an empty apps/web/.env is not where this destination comes from)
            let used = e.files.filter { f in input.bindings.contains { $0.file == f && $0.role != nil } }
            sets.append(Proposal(values: v, origin: used.joined(separator: ", "), id: e.environment.id, name: name,
                                 environment: e.environment, files: used))
        }
        for s in input.sources where !envFiles.contains(s.file) || s.format == .pom {
            let pairs = s.format == .pom ? s.pairs.filter { EnvironmentClassifier.environment(key: $0.key, file: s.file) == nil } : s.pairs
            let v = values(of: pairs, file: s.file, bindings: input.bindings)
            if !v.isEmpty { sets.append(Proposal(values: v, origin: s.file)) }
            for alt in alternatives(s, bindings: input.bindings, current: v) { sets.append(Proposal(values: alt, origin: String(localized: "\(s.file) (comentado)"))) }
        }
        for a in input.artifacts {
            // only roles the project binds: an apk also carries the production URLs it switches to at runtime
            let v = values(of: a.inspection, bindings: input.bindings, hints: input.hints, dbProfile: input.dbProfile)
                .filter { DestinationRole(rawValue: $0.key).map(used.contains) ?? false }
            if !v.isEmpty { sets.append(Proposal(values: v, origin: a.label)) }
        }
        var out: [Destination] = []
        for set in sets {
            let values = set.values, origin = set.origin, fixedID = set.id, fixedName = set.name
            if let env = set.environment {
                // the same values in another variant of the same kind (.env.test = .env.e2e): one destination, both files
                if let i = out.firstIndex(where: { $0.values == values && $0.environment.flatMap(ConfigEnvironment.from(id:))?.kind == env.kind }) {
                    out[i].files = (out[i].files ?? []) + set.files
                    out[i].origin = (out[i].files ?? []).joined(separator: ", ")
                    if env.kind != .otro { out[i].name = ConfigEnvironment.make(kind: env.kind, variant: "").name }
                    continue
                }
            } else {
                // a set that only repeats part of an existing one adds nothing, nor one that only flips a switch
                // (erp-tareas always runs with modo.produccion=true)
                let addresses = values.filter { DestinationSlot(key: $0.key)?.role.kind != .bool }
                if out.contains(where: { d in values.allSatisfy { d.values[$0.key] == $0.value } }) { continue }
                if !addresses.isEmpty, out.contains(where: { d in addresses.allSatisfy { d.values[$0.key] == $0.value } }) { continue }
            }
            var name = fixedName ?? self.name(for: values, ctx: input.ctx, loopbackIsLocal: input.loopbackIsLocal)
            if out.contains(where: { $0.name == name }) {
                var n = 2
                while out.contains(where: { $0.name == "\(name) \(n)" }) { n += 1 }
                name = "\(name) \(n)"
            }
            var id = fixedID ?? Destination.slug(name)
            while out.contains(where: { $0.id == id }) { id += "-2" }
            var d = Destination(id: id, name: name, values: values, origin: origin)
            if let env = set.environment {
                d.environment = env.id
                d.files = set.files
                d.note = note(env, values: values, ctx: input.ctx)
            }
            out.append(d)
        }
        // «Local» first, as the user reads the list
        if let i = out.firstIndex(where: { $0.id == "local" }), i > 0 { out.insert(out.remove(at: i), at: 0) }
        return out
    }

    /// Role values a file declares (keys bound in that file; DEV_SERVER_IP + DEV_SERVER_PORT -> "ip:port").
    static func values(of pairs: [ConfigSource.Pair], file: String?, bindings: [KeyBinding]) -> [String: String] {
        var out: [String: String] = [:]
        // host/port keys per slot (DEV_SERVER_IP + DEV_SERVER_PORT, REDIS_HOST + REDIS_PORT, DB_HOST + DB_PORT)
        var hosts: [String: String] = [:], ports: [String: String] = [:]
        for p in pairs {
            guard let b = bindings.first(where: { $0.key == p.key && (file == nil || $0.file == file) }), let slot = b.slot,
                  !b.part.isSecret, !p.value.isEmpty, !p.value.contains("${") else { continue }
            switch b.part {
            case .host: if hosts[slot.key] == nil { hosts[slot.key] = p.value }
            case .port: if ports[slot.key] == nil { ports[slot.key] = p.value }
            default: if out[slot.key] == nil { out[slot.key] = ConfigText.stripCredentials(p.value) }
            }
        }
        // a whole URL of the slot (DATABASE_URL) says more than its host/port keys; a lone port says nothing
        for (slot, host) in hosts where out[slot] == nil { out[slot] = ports[slot].map { "\(host):\($0)" } ?? host }
        return out
    }

    /// `#DEV_SERVER_IP=…` lines: each commented host (with the commented port right after it, else the current
    /// one) is another server the team used.
    static func alternatives(_ s: ConfigSource, bindings: [KeyBinding], current: [String: String]) -> [[String: String]] {
        let mine = bindings.filter { $0.file == s.file && $0.role != nil && !$0.part.isSecret }
        guard !mine.isEmpty else { return [] }
        var out: [[String: String]] = []
        let alts = s.alternatives
        for (i, a) in alts.enumerated() {
            guard let b = mine.first(where: { $0.key == a.key }), let slot = b.slot else { continue }
            switch b.part {
            case .host:
                let next = i + 1 < alts.count ? alts[i + 1] : nil
                let nextIsPort = next.flatMap { n in mine.first { $0.key == n.key && $0.part == .port } } != nil
                let currentPort = current[slot.key].flatMap { Endpoint.parse($0)?.port }.map(String.init)
                let port = nextIsPort ? next?.value : currentPort
                out.append([slot.key: port.map { "\(a.value):\($0)" } ?? a.value])
            case .whole:
                out.append([slot.key: ConfigText.stripCredentials(a.value)])
            default:
                continue
            }
        }
        return out
    }

    /// Role values inside an artifact: bound keys by name, other keys by value; DEV_* URLs give the dev server.
    static func values(of inspection: ArtifactInspection, bindings: [KeyBinding], hints: DetectionHints,
                       dbProfile: (String) -> String? = { _ in nil }) -> [String: String] {
        var out: [String: String] = [:]
        let items = inspection.endpoints.map { ($0.key, $0.value, $0.flavor) } + inspection.facts.switches.map { ($0.key, $0.value, nil as String?) }
        let bound = Dictionary(bindings.compactMap { b in b.slot.map { (b.key, ($0, b.part)) } }, uniquingKeysWith: { a, _ in a })
        for (key, value, flavor) in items {
            var role: DestinationSlot?
            if let (r, part) = bound[key] { role = part == .whole ? r : nil }
            else if flavor == "DEV", ConfigText.looksLikeURL(value), let e = Endpoint.parse(value), bindings.contains(where: { $0.role == .devServer }) {
                if out[DestinationRole.devServer.rawValue] == nil { out[DestinationRole.devServer.rawValue] = e.hostPort }
                continue
            } else if let b = RoleDetector.bind(file: "", key: key, value: value, hints: hints), !b.isAmbiguous, b.part == .whole, b.role != .database {
                role = b.slot
            }
            guard let role, out[role.key] == nil else { continue }
            out[role.key] = role.role == .database ? (dbProfile(value) ?? ConfigText.stripCredentials(value)) : ConfigText.stripCredentials(value)
        }
        return out
    }

    /// «Local» (.env.local) that calls a public production domain: said before the user confirms it.
    static func note(_ env: ConfigEnvironment, values: [String: String], ctx: LocalContext) -> String? {
        guard env.kind == .local else { return nil }
        let order: [DestinationSlot] = [DestinationSlot(role: .backend), DestinationSlot(role: .apiBase)]
        guard let main = order.lazy.compactMap({ values[$0.key] }).first, let e = Endpoint.parse(main),
              case .external = EndpointClassifier.place(e, ctx).0, name(for: values, ctx: ctx) == String(localized: "Producción") else { return nil }
        return String(localized: "apunta a \(e.host), un dominio público")
    }

    /// «Local», «Servidor», «Pruebas 192.168.1.84», «Producción» from the main address of the set.
    /// "pruebas-1.84" -> "Pruebas 1.84".
    static func humanize(_ id: String) -> String {
        let s = id.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static func name(for values: [String: String], ctx: LocalContext, loopbackIsLocal: Bool = false) -> String {
        let order: [DestinationRole] = [.backend, .apiBase, .devServer, .notifications, .frontend, .database]
        guard let main = order.lazy.compactMap({ values[$0.rawValue] }).first, let e = Endpoint.parse(main) else {
            return String(localized: "Destino")
        }
        let (placement, _) = EndpointClassifier.place(e, ctx)
        if ctx.ownAddresses.contains(e.host) { return String(localized: "Esta Mac \(e.host)") }
        switch placement {
        case .local: return String(localized: "Local")
        case .sameHost: return loopbackIsLocal ? String(localized: "Local") : String(localized: "Servidor")
        case .lan: return String(localized: "Pruebas \(e.host)")
        case .external:
            let labels = Set(e.host.split(whereSeparator: { $0 == "." || $0 == "-" }).map(String.init))
            let test: Set<String> = ["dev", "develop", "desarrollo", "test", "testing", "qa", "stage", "staging", "uat", "sandbox", "preprod", "pre", "demo", "beta", "pruebas"]
            return labels.isDisjoint(with: test) ? String(localized: "Producción") : String(localized: "Pruebas \(e.host)")
        case .unknown: return String(localized: "Destino")
        }
    }
}
