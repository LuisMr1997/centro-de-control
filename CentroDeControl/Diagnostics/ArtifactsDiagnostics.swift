import Foundation

/// `--artifacts-scan <repo>`: artifacts of a real repo, their facts and classified endpoints; ERP repos also get the
/// per-service war report (read-only). The pure rules are covered by `CentroDeControlTests` (Artifacts suites).
nonisolated enum ArtifactsDiagnostics {
    /// Real repo, read-only: artifacts, facts and classified endpoints; ERP repos also get the per-service report.
    @MainActor static func scan(_ path: String) -> Int32 {
        let repo = (path as NSString).standardizingPath
        var ctx = LocalContext()
        ctx.ownAddresses = HostNetwork.ownIPs()
        ctx.listening = LocalContext.listeners(SystemProbe.snapshot())
        let script = repo + "/docs_lm/levantar-local.sh"
        var snapshot: Snapshot?
        if FileManager.default.fileExists(atPath: script) {
            let sem = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var data: Data?
            Task.detached { data = try? await Shell.capture(script: script, args: ["json"]); sem.signal() }
            sem.wait()
            snapshot = data.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
            for s in snapshot?.services ?? [] { ctx.services[s.port] = "\(s.name) local (levantar-local)" }
            if let d = snapshot?.deps { ctx.services[d.mailUI] = "Mailpit"; ctx.services[d.proxyPort] = "proxy de la pocket" }
        }
        let start = Date()
        let list = ArtifactScan.run(root: repo, defaults: UserDefaults(suiteName: "artifacts-scan") ?? .standard)
        // ERP: the other repo of the launcher holds wars this one calls (contexts) and the group comparison
        var stackAll = list
        if let snap = snapshot {
            let stackRoot = ((snap.script as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            for other in [stackRoot] + StackGroup.mobileRepos(script: snap.script) where other != repo && FileManager.default.fileExists(atPath: other) {
                stackAll += ArtifactScan.run(root: other, defaults: UserDefaults(suiteName: "artifacts-scan") ?? .standard)
            }
            StackArtifacts.contexts(snap.services.map(StackArtifacts.service), artifacts: stackAll, into: &ctx)
        }
        print("ARTIFACTS \(repo) · \(list.count) · \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        for a in list {
            let f = a.inspection.facts
            print("\n\(a.kind.rawValue.uppercased()) \(a.module)/\(a.name) · \(a.change.rawValue) \(a.modified.formatted(date: .abbreviated, time: .standard)) · \(ByteCountFormatter.string(fromByteCount: a.size, countStyle: .file)) · \(a.provider)")
            var facts: [String] = []
            if let c = f.contextRoot { facts.append("context-root \(c)") }
            for (k, v) in f.switches.sorted(by: { $0.key < $1.key }) { facts.append("\(k)=\(v)") }
            if let v = f.versionName { facts.append("version \(v)\(f.versionCode.map { " (\($0))" } ?? "")") }
            if let id = f.applicationId { facts.append(id) }
            if let b = f.buildType { facts.append(b) }
            if !a.inspection.nested.isEmpty { facts.append("nested " + a.inspection.nested.joined(separator: ",")) }
            facts.append("scanned \(f.scanned)")
            print("  " + facts.joined(separator: " · "))
            let classified = EndpointClassifier.classify(a.inspection.endpoints, ctx)
            if a.kind == .war || a.kind == .jar { print("  built for: \(EndpointClassifier.target(classified))") }
            for e in classified {
                print("  [\(e.placement.rawValue)] \(e.raw.role == .database ? "DB " : "")\(e.key)\(e.raw.flavor.map { " " + $0 } ?? "") = \(e.raw.role == .database ? e.parsed?.databaseText ?? e.value : e.value)"
                      + (e.siblings.isEmpty ? "" : " (+\(e.siblings.count))") + " · \(e.reason)")
            }
            if let n = a.inspection.note { print("  note: \(n)") }
        }
        if let snap = snapshot {
            let group = StackGroup.of(repo: repo)
            let services = snap.services.filter { $0.identity.group == group }
            for s in services {
                let svc = StackArtifacts.service(s)
                let target = StackArtifacts.targetWar(svc, in: stackAll)
                let deployed = ArtifactScan.file(StackArtifacts.deployedPath(svc), module: s.name, firstParty: ArtifactScan.firstPartyModules(repo),
                                                 defaults: UserDefaults(suiteName: "artifacts-scan") ?? .standard)
                let others = snap.services.filter { $0.key != s.key && $0.identity.group == group }.compactMap { o -> (name: String, builtFor: EndpointClassifier.Target)? in
                    StackArtifacts.targetWar(StackArtifacts.service(o), in: stackAll).map { (o.name, EndpointClassifier.target(EndpointClassifier.classify($0.inspection.endpoints, ctx))) }
                }
                let r = StackArtifacts.report(svc, target: target, deployed: deployed, ctx: ctx, others: others)
                print("\nSERVICE \(s.key) (\(s.name)) · war \(target?.name ?? "—") · built for \(r.builtFor) · deployed \(deployed.map { $0.modified.formatted(date: .omitted, time: .standard) } ?? "—")")
                for e in r.deployedEndpoints where e.raw.role == .service { print("  deployed [\(e.placement.rawValue)] \(e.key) = \(e.value)") }
                for w in r.warnings { print("  ! \(w)") }
            }
        }
        UserDefaults(suiteName: "artifacts-scan")?.removePersistentDomain(forName: "artifacts-scan")
        return 0
    }
}
