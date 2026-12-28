import Foundation

/// The main stack and its mobile backend are separate projects: each one starts, stops and builds only its own services.
nonisolated enum ERPGroup: String, Hashable, Sendable {
    case erp, movil

    /// Contract keys of the group: all the app knows until the launcher's `json` lists its services.
    var keys: [String] { ERPServiceRole.allCases.filter { $0.group == self }.map(\.contractKey) }
    var title: String { self == .movil ? "ERP MOVIL" : "ERP" }

    /// Two repos share one launcher: the one that holds the file is the main one, the one that links to it is the
    /// mobile backend. The folder names say nothing.
    static func of(repo: String) -> ERPGroup { of(launcher: launcher(in: repo)) }

    static func of(launcher path: String) -> ERPGroup {
        let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
        return type == .typeSymbolicLink ? .movil : .erp
    }

    /// Repos next to the one that holds `script` whose launcher is a link to it.
    static func mobileRepos(script: String) -> [String] {
        let real = (script as NSString).resolvingSymlinksInPath
        let root = ((real as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let parent = (root as NSString).deletingLastPathComponent
        return ((try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? []).sorted().map { parent + "/" + $0 }
            .filter { of(repo: $0) == .movil && (launcher(in: $0) as NSString).resolvingSymlinksInPath == real }
    }

    private static func launcher(in repo: String) -> String { repo + "/docs_lm/levantar-local.sh" }
}
