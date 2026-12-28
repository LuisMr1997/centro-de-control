import Foundation

/// Detection and loading of a project's destinations: what the code holds, what the user stored, where the config
/// and the builds point. Pure over its inputs (files of the repo + `DestinationContext`); runs off the main thread.
nonisolated enum DestinationScan {
    /// Public entry point of detection (S29a, also for the corpus checker): config files, key -> role/service with
    /// the reason, environments with their files, proposed destinations. Reads the repo only; nothing is stored.
    static func detect(root: String, context c: DestinationContext = DestinationContext(), fileEnvironments: [String: String] = [:]) -> DestinationDetection {
        var mode = ConfigSources.mode(root: root)
        if let s = c.stackScript, c.group != nil { mode = .stackLauncher(script: s) }
        var sources = ConfigSources.collect(root: root, recipeFiles: c.recipeFiles)
        if case .stackLauncher = mode {
            // the ERP's own generated configs (ERP*Config.properties): the launcher owns them, the app only reads
            sources = sources.filter { ($0.file as NSString).lastPathComponent.hasPrefix("ERP") || $0.format == .pom }
        }
        var detected = RoleDetector.detect(sources, hints: c.hints)
        for (i, b) in detected.enumerated() {
            if let role = c.recipeKeys[b.key] {
                detected[i].role = role
                detected[i].service = nil
                detected[i].candidates = []
                detected[i].reason = String(localized: "declarado por la receta")
            }
        }
        for s in sources {
            for pair in s.pairs where !detected.contains(where: { $0.file == s.file && $0.key == pair.key }) {
                guard let role = c.recipeKeys[pair.key] else { continue }
                detected.append(KeyBinding(file: s.file, key: pair.key, role: role, reason: String(localized: "declarado por la receta"),
                                           current: ConfigText.mask(pair.value)))
            }
        }
        if case .stackLauncher = mode {
            detected.append(KeyBinding(file: "docs_lm/levantar-local.sh", key: "DB_PROPS", role: .database,
                                       reason: String(localized: "perfil de BD del launcher (--db)"), current: c.db ?? ""))
        }
        var out = DestinationDetection(root: root, mode: mode, sources: sources, bindings: detected)
        out.services = DestinationDetection.services(detected)
        // only environments where some key has a role (an ERP pom's dev/prod profiles hold nothing a destination sets)
        out.environments = DestinationSeeder.environments(sources, overrides: fileEnvironments).compactMap { e in
            let files = e.files.filter { f in
                detected.contains { b in
                    b.file == f && b.role != nil
                        && (ConfigSource.format(of: f) != .pom || EnvironmentClassifier.environment(key: b.key, file: f)?.id == e.environment.id)
                }
            }
            return files.isEmpty ? nil : .init(environment: e.environment, files: files)
        }
        out.proposals = DestinationSeeder.propose(seederInput(out, bindings: detected, context: c, fileEnvironments: fileEnvironments))
        return out
    }

    static func seederInput(_ d: DestinationDetection, bindings: [KeyBinding], context c: DestinationContext,
                            fileEnvironments: [String: String]) -> DestinationSeeder.Input {
        let latest = latestArtifacts(root: d.root, mode: d.mode, group: c.group, artifacts: c.artifacts, services: c.services)
        var input = DestinationSeeder.Input(bindings: bindings, sources: d.sources, local: c.local,
                                            artifacts: latest.map { ($0.name, $0.inspection) },
                                            manifests: c.compiledJSON ?? c.stackScript.map(StackDestinationLauncher.compiledOnDisk) ?? [],
                                            ctx: c.ctx, hints: c.hints)
        input.fileEnvironments = fileEnvironments
        if case .files = d.mode { input.loopbackIsLocal = true }
        if let dir = c.profilesDir { input.dbProfile = { url in Endpoint.parse(url).flatMap { StackDestinationLauncher.dbProfile(matching: $0, profilesDir: dir) } } }
        return input
    }

    static let stackRequired: [String: DestinationRole] = ["url.erp.rest": .backend, "url.erp.notificacion": .notifications,
                                                         "modo.produccion": .production]

    static func load(root: String, context c: DestinationContext) -> DestinationProfile {
        let stored = DestinationStore.load(root, folder: c.storeFolder)
        var store = stored ?? ProjectDestinations(project: root)
        let detection = detect(root: root, context: c, fileEnvironments: store.fileEnvironments ?? [:])
        let mode = detection.mode, sources = detection.sources
        var p = DestinationProfile(root: root, mode: mode, group: c.group, sources: sources,
                                   bindings: RoleDetector.merge(detected: detection.bindings, stored: store.bindings), store: store, hints: c.hints)
        let stackRoot = c.stackScript.map { ((($0 as NSString).deletingLastPathComponent) as NSString).deletingLastPathComponent }
        let profilesDir = c.profilesDir
        let latest = latestArtifacts(root: root, mode: mode, group: c.group, artifacts: c.artifacts, services: c.services)
        // proposals with the user's key choices applied
        var withChoices = detection
        if !store.bindings.isEmpty {
            withChoices.proposals = DestinationSeeder.propose(seederInput(detection, bindings: p.bindings, context: c, fileEnvironments: store.fileEnvironments ?? [:]))
        }
        p.detection = withChoices
        if stored == nil {
            store.destinations = withChoices.proposals
            p.store = store
            p.seeded = true
        } else if store.isConfirmed {
            let diff = DestinationDiff.compute(store: store, detected: p.bindings, proposals: withChoices.proposals)
            p.diff = diff
        }
        // what the config says now (ERP: `config-json` when the launcher has it)
        if let cfg = c.configJSON {
            let pairs = cfg.archivos.filter { f in c.group.map { g in c.services.group(of: f.svc) == g } ?? true }
                .flatMap { f in f.claves.map { ConfigSource.Pair(key: $0.key, value: $0.value) } }
            p.current = DestinationSeeder.values(of: pairs, file: nil, bindings: p.bindings)
        } else {
            // what a dev run reads: files of the local environment (or of none), the most specific first
            let dev = p.devFiles
            let rank = { (f: String) -> Int in EnvironmentClassifier.precedence(f) }
            for s in sources.filter({ dev.contains($0.file) }).sorted(by: { rank($0.file) < rank($1.file) }) {
                for (k, v) in DestinationSeeder.values(of: s.pairs, file: s.file, bindings: p.bindings) where p.current[k] == nil { p.current[k] = v }
            }
        }
        if case .stackLauncher = mode, let db = c.db { p.current[DestinationRole.database.rawValue] = db }
        if case .gradle = mode {
            // S33: a device on the network reaches this Mac by its current IP, not by 127.0.0.1
            p.thisMac = AndroidDestinationBuild.thisMacDestinations(store.destinations, lan: c.lanAddresses, portMap: c.lanPortMap)
        }
        p.configMatch = p.destinations.first { d in matches(current: p.current, d) }
        let verifyBindings = verificationBindings(p)
        if !latest.isEmpty {
            // a group's wars must all match the same destination; keys a war lacks are not required here
            // (the notifications war carries only modo.produccion), the launcher's own manifest says what it checked
            var comparable = false
            p.builtFor = p.destinations.first { d in
                latest.allSatisfy { a in
                    // tareas always runs with modo.produccion=true locally (the aspect blocks every run otherwise)
                    let tareas = c.services.isJobs(module: (a.module as NSString).lastPathComponent)
                    var o = overridesFor(d, profilesDir: profilesDir, tareas: false)
                    if tareas, let m = a.inspection.facts.switches["modo.produccion"] { o[.production] = m }
                    let v = DestinationVerifier.check(a.inspection, destination: d, bindings: verifyBindings, hints: c.hints, overrides: o)
                    if v.checked > 0 { comparable = true }
                    return v.ok
                }
            }
            // a build with nothing to compare (no bound key inside) says nothing about where it points
            if comparable { p.latestArtifact = latest.map(\.name).joined(separator: ", ") }
        }
        p.compiled = compiled(p, context: c, stackRoot: stackRoot, profilesDir: profilesDir)
        return p
    }

    static func isStack(_ mode: ApplyMode) -> Bool { if case .stackLauncher = mode { true } else { false } }

    /// S32: destination an apk INSTALLED on a device matches. comparable = some bound key was inside the apk
    /// (false: the apk says nothing about where it points).
    static func installedTarget(_ inspection: ArtifactInspection, profile p: DestinationProfile) -> (destination: Destination?, comparable: Bool) {
        let bindings = verificationBindings(p)
        var comparable = false
        let match = p.destinations.first { d in
            let v = DestinationVerifier.check(inspection, destination: d, bindings: bindings, hints: p.hints)
            if v.checked > 0 { comparable = true }
            return v.ok
        }
        return (match, comparable)
    }

    /// Config values vs a destination: every role both define must match, and at least one must exist.
    static func matches(current: [String: String], _ d: Destination) -> Bool {
        var compared = 0
        for (k, v) in current {
            guard let role = DestinationRole(rawValue: k), let e = d.value(role) else { continue }
            compared += 1
            if !DestinationVerifier.matches(found: v, expected: e, role: role, part: .whole) && v != e { return false }
        }
        return compared > 0
    }

    /// Bindings used when reading artifacts; the ERP database is the war's jdbc.url (profile resolved below).
    static func verificationBindings(_ p: DestinationProfile) -> [KeyBinding] {
        guard isStack(p.mode) else { return p.bindings }
        return p.bindings + [KeyBinding(file: "", key: "jdbc.url", role: .database, reason: "")]
    }

    static func overridesFor(_ d: Destination, profilesDir: String?, tareas: Bool, manifest: StackDestinationLauncher.Manifest? = nil) -> [DestinationRole: String] {
        var o: [DestinationRole: String] = [:]
        if let profilesDir, let profile = d.value(.database), DestinationVerifier.isProfileName(profile, .database),
           let url = StackDestinationLauncher.jdbcURL(profile: profile, profilesDir: profilesDir) { o[.database] = url }
        if tareas, let t = manifest?.valores.tareasModo { o[.production] = t ? "true" : "false" }
        return o
    }

    /// Newest build per stack: the group's wars in target/ (modules named like the launcher's services; every war of
    /// the repo until the launcher answers), the newest apk, the newest web bundle.
    static func latestArtifacts(root: String, mode: ApplyMode, group: StackGroup?, artifacts: [BuildArtifact],
                                services: [StackServiceIdentity] = []) -> [BuildArtifact] {
        let mine = artifacts.filter { $0.path.hasPrefix(root + "/") }
        switch mode {
        case .stackLauncher:
            let names = Set(services.filter { $0.group == group ?? .main }.map(\.name))
            var newest: [String: BuildArtifact] = [:]
            for a in mine where a.kind == .war {
                let m = (a.module as NSString).lastPathComponent
                guard services.isEmpty || names.contains(m) else { continue }
                if newest[m].map({ $0.modified < a.modified }) ?? true { newest[m] = a }
            }
            return newest.values.sorted { $0.modified > $1.modified }
        case .gradle:
            return Array(mine.filter { $0.kind == .apk }.sorted { $0.modified > $1.modified }.prefix(1))
        case .files:
            return Array(mine.sorted { $0.modified > $1.modified }.prefix(1))
        }
    }

    /// Builds kept per destination, each verified against its destination.
    static func compiled(_ p: DestinationProfile, context c: DestinationContext, stackRoot: String?, profilesDir: String?) -> [CompiledForDestination] {
        let fp = stackRoot.map { ArtifactScan.firstPartyModules($0) } ?? []
        let defaults = UserDefaults(suiteName: "destinos-compilados") ?? .standard
        switch p.mode {
        case .stackLauncher(let script):
            let manifests = c.compiledJSON ?? StackDestinationLauncher.compiledOnDisk(script: script)
            let dir = StackDestinationLauncher.compiledDir(script: script)
            return manifests.compactMap { m in
                let d = p.destination(m.destino) ?? destination(from: m)
                var group = CompiledForDestination(id: m.destino, name: d.name, folder: dir + "/" + m.destino, created: m.creado)
                for w in m.wars where p.group.map({ c.services.group(of: w.svc) == $0 }) ?? true {
                    guard let a = ArtifactScan.file(dir + "/" + m.destino + "/" + w.archivo, module: w.svc, firstParty: fp, defaults: defaults) else { continue }
                    // the launcher reports "" for keys a war does not carry (the notifications war has no URLs)
                    let required = stackRequired.filter { !(w.verificado?[$0.key] ?? "").isEmpty }
                    let v = DestinationVerifier.check(a.inspection, destination: d, bindings: verificationBindings(p), hints: p.hints,
                                                      required: required, overrides: overridesFor(d, profilesDir: profilesDir, tareas: c.services.role(of: w.svc) == .jobs, manifest: m))
                    group.items.append((a, v, w.svc))
                }
                return group.items.isEmpty ? nil : group
            }
        case .gradle, .files:
            return AndroidDestinationBuild.manifests(in: DestinationStore.buildsFolder(p.root)).map { folder, m in
                let d = p.destination(m.destino) ?? Destination(id: m.destino, name: m.nombre, values: m.valores)
                var group = CompiledForDestination(id: m.destino, name: d.name, folder: folder, created: m.creado)
                for apk in m.apks {
                    guard let a = ArtifactScan.file(folder + "/" + apk.archivo, module: ".", firstParty: [], defaults: defaults) else { continue }
                    group.items.append((a, DestinationVerifier.check(a.inspection, destination: d, bindings: p.bindings, hints: p.hints), nil))
                }
                return group
            }
        }
    }

    static func destination(from m: StackDestinationLauncher.Manifest) -> Destination {
        var v: [String: String] = [:]
        v[DestinationRole.backend.rawValue] = m.valores.rest
        v[DestinationRole.notifications.rawValue] = m.valores.notif
        v[DestinationRole.production.rawValue] = m.valores.modo.map { $0 ? "true" : "false" }
        v[DestinationRole.database.rawValue] = m.valores.db
        return Destination(id: m.destino, name: m.destino, values: v.compactMapValues { $0 })
    }
}
