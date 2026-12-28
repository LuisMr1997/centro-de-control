import Foundation

/// Build artifacts (S27): which local context classifies their endpoints and the ERP wars per service.
extension Workspace {
    /// Everything this Mac knows about local services right now: launcher ports, Mailpit, pocket proxy, ports of the
    /// projects running, listening processes, own IPs and the context roots of the wars seen.
    var artifactContext: LocalContext {
        var ctx = LocalContext()
        ctx.ownAddresses = Self.ownAddresses
        if let snap = erp.snapshot {
            for s in snap.services { ctx.services[s.port] = String(localized: "\(s.name) local (levantar-local)") }
            ctx.services[snap.deps.mailUI] = "Mailpit"
            ctx.services[snap.deps.mailSmtp] = String(localized: "Mailpit (SMTP)")
            ctx.services[snap.deps.proxyPort] = String(localized: "proxy de la pocket")
        }
        // ports of the projects running now (a recipe's default port means nothing while it is stopped)
        for p in projects {
            for r in p.runnables {
                for port in states[r.id]?.ports ?? [] where ctx.services[port] == nil {
                    ctx.services[port] = String(localized: "\(p.name) corriendo en esta Mac")
                }
            }
        }
        ctx.listening = LocalContext.listeners(system)
        artifacts.addContexts(into: &ctx)
        let services = erp.services.map(ERPArtifacts.service)
        ERPArtifacts.contexts(services, artifacts: erpRoots.values.flatMap { artifacts.artifacts($0) }, into: &ctx)
        return ctx
    }

    nonisolated(unsafe) private static var cachedAddresses: (Date, Set<String>)?

    /// Interface IPs change with the network: re-read at most once a minute.
    private static var ownAddresses: Set<String> {
        if let (at, ips) = cachedAddresses, Date().timeIntervalSince(at) < 60 { return ips }
        let ips = HostNetwork.ownIPs()
        cachedAddresses = (Date(), ips)
        return ips
    }

    /// Repo of each ERP group, from the scan (the main stack and the mobile backend are separate repos).
    var erpRoots: [ERPGroup: String] {
        var out: [ERPGroup: String] = [:]
        for p in projects {
            for r in p.runnables { if case .erp(_, let g) = r.kind, out[g] == nil { out[g] = p.path } }
        }
        return out
    }

    /// Projects whose builds are shown per service in the ERP panel instead of a "Compilados" view.
    func isERPRepo(_ project: Project) -> Bool {
        project.runnables.contains { if case .erp = $0.kind { true } else { false } }
    }

    func recipeIDs(_ project: Project) -> [String] {
        project.runnables.compactMap { if case .recipe(let id) = $0.kind { id } else { nil } }
    }

    func refreshArtifacts(_ project: Project) async {
        await artifacts.refresh(root: project.path, recipeIDs: recipeIDs(project))
    }

    /// Both ERP repos (contexts and group comparisons need every war) plus the deployed copies.
    func refreshERPArtifacts() async {
        let roots = erpRoots
        for root in roots.values { await artifacts.refresh(root: root) }
        guard let root = roots[.erp] ?? roots.values.first else { return }
        let files = erp.services.map { s in (path: ERPArtifacts.deployedPath(ERPArtifacts.service(s)), module: s.name) }
        await artifacts.refreshDeployed(files, firstPartyOf: root)
    }

    func erpWarReport(_ service: ServiceInfo) -> ERPWarReport {
        let ctx = artifactContext
        let all = erpRoots.values.flatMap { artifacts.artifacts($0) }
        let s = ERPArtifacts.service(service)
        let target = ERPArtifacts.targetWar(s, in: all)
        let deployed = artifacts.deployed[ERPArtifacts.deployedPath(s)]
        let group = service.identity.group
        let others = erp.services.filter { $0.key != service.key && $0.identity.group == group }.compactMap { o -> (name: String, builtFor: EndpointClassifier.Target)? in
            guard let war = ERPArtifacts.targetWar(ERPArtifacts.service(o), in: all) else { return nil }
            return (o.name, EndpointClassifier.target(EndpointClassifier.classify(war.inspection.endpoints, ctx)))
        }
        var report = ERPArtifacts.report(s, target: target, deployed: deployed, ctx: ctx, others: others)
        report.loading = !erpRoots.values.allSatisfy(artifacts.scanned)
        return report
    }
}
