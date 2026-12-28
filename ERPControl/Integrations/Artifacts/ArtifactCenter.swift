import Foundation
import Observation

/// Build artifacts of every project the user opened, refreshed only while their view is on screen. Scans run
/// off the main thread; unchanged artifacts come from the inspector's cache, so a poll is a few stats.
@Observable
final class ArtifactCenter {
    private(set) var byRoot: [String: [BuildArtifact]] = [:]
    /// Copies deployed by a launcher (ERP runtime/instances/<svc>/webapps), by path.
    private(set) var deployed: [String: BuildArtifact] = [:]
    @ObservationIgnored private var inFlight = Set<String>()

    func artifacts(_ root: String) -> [BuildArtifact] { byRoot[root] ?? [] }
    func scanned(_ root: String) -> Bool { byRoot[root] != nil }

    func refresh(root: String, recipeIDs: [String] = []) async {
        guard inFlight.insert(root).inserted else { return }
        defer { inFlight.remove(root) }
        let list = await Task.detached(priority: .utility) { ArtifactScan.run(root: root, recipeIDs: recipeIDs) }.value
        if list != byRoot[root] { byRoot[root] = list }
    }

    func refreshDeployed(_ files: [(path: String, module: String)], firstPartyOf root: String) async {
        let key = "deployed|" + root
        guard inFlight.insert(key).inserted else { return }
        defer { inFlight.remove(key) }
        let found = await Task.detached(priority: .utility) { () -> [String: BuildArtifact] in
            let fp = ArtifactScan.firstPartyModules(root)
            var out: [String: BuildArtifact] = [:]
            for f in files { if let a = ArtifactScan.file(f.path, module: f.module, firstParty: fp) { out[f.path] = a } }
            return out
        }.value
        for f in files where deployed[f.path] != found[f.path] { deployed[f.path] = found[f.path] }
    }

    /// Context roots declared by every Java artifact seen so far (jboss-web.xml), for the classifier.
    func addContexts(into ctx: inout LocalContext) {
        for list in byRoot.values {
            for a in list {
                guard let root = a.inspection.facts.contextRoot?.trimmingCharacters(in: CharacterSet(charactersIn: "/")), !root.isEmpty else { continue }
                if ctx.serverContexts[root] == nil { ctx.serverContexts[root] = (a.module as NSString).lastPathComponent }
                let module = (a.module as NSString).lastPathComponent
                if ctx.tomcatToServer[module] == nil { ctx.tomcatToServer[module] = "/" + root }
            }
        }
    }
}
