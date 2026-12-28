import Foundation

/// `--destinos-scan <repo>` and `--installed-scan <repo>`: what the destinations of a real repo look like on this
/// Mac (read-only: nothing is saved, nothing is built, nothing is installed). The pure rules are covered by the
/// `CentroDeControlTests` destination suites.
nonisolated enum DestinationsDiagnostics {
    // MARK: Real repo (read-only)

    /// `--installed-scan <repo>` (S32): what each connected device runs of this Android app, read from its
    /// installed apk (adb pm path + pull to the cache; nothing is installed or changed on the device).
    @MainActor static func installedScan(_ path: String) -> Int32 {
        let repo = (path as NSString).standardizingPath
        guard let pkg = ProjectScanner.gradleAppId(repo + "/app") ?? ProjectScanner.gradleAppId(repo) else {
            print("INSTALADO \(repo): sin applicationId (no es una app Android)"); return 1
        }
        var c = scanContext(repo, verbose: false)
        let scratch = c.storeFolder
        defer { try? FileManager.default.removeItem(atPath: scratch) }
        // the user's destinations, read only (load never writes): names match what the app shows
        c.storeFolder = DestinationStore.folder
        let p = DestinationScan.load(root: repo, context: c)
        let online = Adb.devices().filter { $0.state == "device" }
        print("INSTALADO \(repo) · \(pkg) · \(online.count) dispositivo(s) · destinos: " + p.destinations.map(\.name).joined(separator: ", "))
        for d in online {
            let start = Date()
            guard let fp = InstalledApks.fingerprint(serial: d.serial, package: pkg) else { print("  \(d.label): no instalada"); continue }
            guard let app = InstalledApks.read(serial: d.serial, model: d.model, package: pkg, fingerprint: fp) else {
                print("  \(d.label): no pude copiar \(fp.devicePath)"); continue
            }
            let t = DestinationScan.installedTarget(app.inspection, profile: p)
            print("  \(d.label): versión \(fp.version ?? "?") · instalado \(fp.updated ?? "?") · \(fp.size) bytes · copia \(app.localPath)"
                  + " · \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
            print("    apunta a: \(t.destination?.name ?? (t.comparable ? "otros valores" : "sin claves para comparar"))")
            for e in app.inspection.endpoints { print("    \(e.key) = \(ConfigText.mask(e.value)) (\(e.source))") }
        }
        for item in p.diff?.items ?? [] { print("  CAMBIO \(item.text)") }
        // S35: what each device answers, per destination server
        for d in online {
            let targets = p.destinations.compactMap { $0.value(.devServer) }
            let reach = DeviceReach.probe(serial: d.serial, targets: targets)
            for dest in p.destinations {
                guard let t = dest.value(.devServer) else { continue }
                print("  ALCANCE \(d.model) -> «\(dest.name)» \(t): \(reach[t].map { $0 ? "responde" : "no responde" } ?? "?")")
            }
        }
        return 0
    }

    // MARK: Real repo (read-only) — destinations

    @MainActor static func scan(_ path: String) -> Int32 {
        let repo = (path as NSString).standardizingPath
        let c = scanContext(repo, verbose: true)
        defer { try? FileManager.default.removeItem(atPath: c.storeFolder) }
        let start = Date()
        let p = DestinationScan.load(root: repo, context: c)
        return report(p, repo: repo, context: c, start: start)
    }

    /// What the app would know about a repo, read-only: its launcher (or the ERP's next to it), artifacts built.
    @MainActor static func scanContext(_ repo: String, verbose: Bool) -> DestinationContext {
        var c = DestinationContext()
        c.ctx.ownAddresses = HostNetwork.ownIPs()
        c.lanAddresses = HostNetwork.lanIPv4()
        c.lanPortMap = HostNetwork.lanPortMap(serials: Adb.devices().filter { $0.state == "device" }.map(\.serial))
        c.storeFolder = NSTemporaryDirectory() + "destinos-scan-\(getpid())"   // never the user's store
        // the launcher of this repo or of the ERP next to it (an Android app's Local is the ERP on this Mac)
        let candidates = [repo + "/docs_lm/levantar-local.sh", (repo as NSString).deletingLastPathComponent + "/erp/docs_lm/levantar-local.sh"]
        if let script = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            let resolved = (script as NSString).resolvingSymlinksInPath
            let sem = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var data: Data?
            Task.detached { data = try? await Shell.capture(script: resolved, args: ["json"]); sem.signal() }
            sem.wait()
            if let snap = data.flatMap({ try? JSONDecoder().decode(Snapshot.self, from: $0) }) {
                for s in snap.services {
                    c.hints.servicePorts[s.port] = s.identity
                    c.ctx.services[s.port] = "\(s.name) local (levantar-local)"
                }
                c.ctx.services[snap.deps.proxyPort] = "proxy de la pocket"
                c.services = snap.services.map(\.identity)
                c.dbProfilesDir = snap.dbProfilesDir
                if script.hasPrefix(repo + "/") {
                    c.stackScript = resolved
                    c.group = StackGroup.of(repo: repo)
                    c.db = snap.db
                    if let rest = snap.services.first(where: { $0.identity.role == .backend }), let notif = snap.services.first(where: { $0.identity.role == .notifications }) {
                        c.local = ["backend": "http://localhost:\(rest.port)/\(rest.context)", "notifications": "http://localhost:\(notif.port)/\(notif.context)",
                                   "production": "false", "database": snap.db]
                    }
                }
            }
            if c.stackScript != nil, StackDestinationLauncher.supports(script: resolved) {
                for (cmd, apply) in [("config-json", { (d: Data) in c.configJSON = StackDestinationLauncher.config(d) }),
                                     ("compilados-json", { (d: Data) in c.compiledJSON = StackDestinationLauncher.compiled(d) })] {
                    let sem2 = DispatchSemaphore(value: 0)
                    nonisolated(unsafe) var out: Data?
                    Task.detached { out = try? await Shell.capture(script: resolved, args: [cmd]); sem2.signal() }
                    sem2.wait()
                    if let out { apply(out) }
                    if verbose { print("LAUNCHER \(cmd): \(out.map { String(decoding: $0.prefix(400), as: UTF8.self) } ?? "sin respuesta")") }
                }
            }
        }
        // artifacts already built (S27 inspector), the other ERP repo too for contexts
        let defaults = UserDefaults(suiteName: "destinos-scan") ?? .standard
        c.artifacts = ArtifactScan.run(root: repo, defaults: defaults)
        return c
    }

    @MainActor static func report(_ p: DestinationProfile, repo: String, context c: DestinationContext, start: Date) -> Int32 {
        print("DESTINOS \(repo) · modo \(p.mode.label) · \(p.sources.count) archivos de config · \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        if let s = c.stackScript { print("  launcher \(s) · compilar-para \(StackDestinationLauncher.supports(script: s) ? "disponible" : "aún no")") }
        print("\nCLAVES (archivo · clave = valor actual -> rol · por qué)")
        for b in p.bindings {
            let role = b.slot.map { $0.key + (b.part == .whole ? "" : "." + b.part.rawValue) } ?? "—"
            print("  \(b.isAmbiguous ? "?" : " ") \(b.file) · \(b.key) = \(b.current) -> \(role) · \(b.reason)\(b.isAmbiguous ? " · candidatos " + b.candidates.map(\.rawValue).joined(separator: "/") : "")")
        }
        print("\nSERVICIOS")
        for svc in p.detection?.services ?? [] {
            print("  \(svc.slot.key) «\(svc.label)»: " + Set(svc.keys.map { RoleDetector.bareKey($0.key) }).sorted().joined(separator: ", "))
        }
        print("\nENTORNOS")
        for e in p.detection?.environments ?? [] { print("  \(e.environment.id) «\(e.environment.name)»: " + e.files.joined(separator: ", ")) }
        print("\nDESTINOS PROPUESTOS · \(p.isConfirmed ? "confirmados" : "sin confirmar")")
        for d in p.destinations {
            print("  «\(d.name)» (\(d.id)) · origen: \(d.origin ?? "-")\(d.note.map { " · OJO: " + $0 } ?? "")")
            for (k, v) in d.values.sorted(by: { (DestinationSlot(key: $0.key) ?? DestinationSlot(role: .service)) < (DestinationSlot(key: $1.key) ?? DestinationSlot(role: .service)) }) {
                print("      \(k) = \(ConfigText.mask(v))")
            }
        }
        print("\nAPUNTA A: config = \(p.configMatch?.name ?? "valores propios") \(p.current.sorted { $0.key < $1.key }.map { "\($0.key)=\(ConfigText.mask($0.value))" })")
        print("          compilado = \(p.latestArtifact.map { "\($0) -> \(p.builtFor?.name ?? "otros valores")" } ?? "sin compilado")")
        let latest = DestinationScan.latestArtifacts(root: repo, mode: p.mode, group: p.group, artifacts: c.artifacts, services: c.services)
        let profilesDir = c.profilesDir
        for a in latest {
            let best = p.destinations.map { d -> (String, DestinationVerification) in
                var o = DestinationScan.overridesFor(d, profilesDir: profilesDir, tareas: false)
                if c.services.isJobs(module: (a.module as NSString).lastPathComponent), let m = a.inspection.facts.switches["modo.produccion"] { o[.production] = m }
                return (d.name, DestinationVerifier.check(a.inspection, destination: d, bindings: DestinationScan.verificationBindings(p), hints: p.hints,
                                                          overrides: o))
            }.min { $0.1.mismatches.count < $1.1.mismatches.count }
            print("  \(a.module)/\(a.name): " + (best.map { "\($0.0) · \($0.1.ok ? "coincide" : $0.1.mismatches.map(\.text).joined(separator: "; "))" } ?? "-"))
        }
        for g in p.compiled {
            print("COMPILADO PARA «\(g.name)» \(g.folder): " + g.items.map { "\($0.artifact.name) \($0.verification.ok ? "OK" : "NO COINCIDE " + $0.verification.mismatches.map(\.text).joined(separator: "; "))" }.joined(separator: " · "))
        }
        if case .gradle = p.mode {
            for d in p.destinations {
                guard let h = d.value(.devServer, part: .host) else { continue }
                print("network_security_config \(h): \(AndroidDestinationBuild.cleartextMissing(root: repo, host: h).map { $0 ? "FALTA" : "ok" } ?? "sin archivo")")
            }
        }
        return 0
    }
}
