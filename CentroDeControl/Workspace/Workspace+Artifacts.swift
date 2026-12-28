import Foundation

/// Build artifacts (S27): which local context classifies their endpoints and the ERP wars per service.
extension Workspace {
    /// Everything this Mac knows about local services right now: launcher ports, Mailpit, pocket proxy, ports of the
    /// projects running, listening processes, own IPs and the context roots of the wars seen.
    var artifactContext: LocalContext {
        var ctx = LocalContext()
        ctx.ownAddresses = Self.ownAddresses
        if let snap = stack.snapshot {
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
        let services = stack.services.map(StackArtifacts.service)
        StackArtifacts.contexts(services, artifacts: stackRoots.values.flatMap { artifacts.artifacts($0) }, into: &ctx)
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
    var stackRoots: [StackGroup: String] {
        var out: [StackGroup: String] = [:]
        for p in projects {
            for r in p.runnables { if case .stack(_, let g) = r.kind, out[g] == nil { out[g] = p.path } }
        }
        return out
    }

    /// Projects whose builds are shown per service in the ERP panel instead of a "Compilados" view.
    func isStackRepo(_ project: Project) -> Bool {
        project.runnables.contains { if case .stack = $0.kind { true } else { false } }
    }

    func recipeIDs(_ project: Project) -> [String] {
        project.runnables.compactMap { if case .recipe(let id) = $0.kind { id } else { nil } }
    }

    func refreshArtifacts(_ project: Project) async {
        await artifacts.refresh(root: project.path, recipeIDs: recipeIDs(project))
    }

    /// Both ERP repos (contexts and group comparisons need every war) plus the deployed copies.
    func refreshStackArtifacts() async {
        let roots = stackRoots
        for root in roots.values { await artifacts.refresh(root: root) }
        guard let root = roots[.main] ?? roots.values.first else { return }
        let files = stack.services.map { s in (path: StackArtifacts.deployedPath(StackArtifacts.service(s)), module: s.name) }
        await artifacts.refreshDeployed(files, firstPartyOf: root)
    }

    func stackWarReport(_ service: ServiceInfo) -> StackWarReport {
        let ctx = artifactContext
        let all = stackRoots.values.flatMap { artifacts.artifacts($0) }
        let s = StackArtifacts.service(service)
        let target = StackArtifacts.targetWar(s, in: all)
        let deployed = artifacts.deployed[StackArtifacts.deployedPath(s)]
        let group = service.identity.group
        let others = stack.services.filter { $0.key != service.key && $0.identity.group == group }.compactMap { o -> (name: String, builtFor: EndpointClassifier.Target)? in
            guard let war = StackArtifacts.targetWar(StackArtifacts.service(o), in: all) else { return nil }
            return (o.name, EndpointClassifier.target(EndpointClassifier.classify(war.inspection.endpoints, ctx)))
        }
        var report = StackArtifacts.report(s, target: target, deployed: deployed, ctx: ctx, others: others)
        report.loading = !stackRoots.values.allSatisfy(artifacts.scanned)
        return report
    }
}
