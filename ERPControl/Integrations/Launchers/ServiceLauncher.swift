import Foundation

/// S48: catalog a repo start script prints with `bash <script> json` (contract in the feature doc, S48).
nonisolated struct LauncherCatalog: Codable, Equatable, Sendable {
    struct Command: Codable, Equatable, Sendable {
        var args: [String]
        var env: [String: String]?
    }
    struct Service: Codable, Equatable, Sendable, Identifiable {
        var name: String
        /// Folder of the service, relative to the script's folder.
        var dir: String
        var port: Int?
        var log: String
        var buildLog: String?
        /// Substring of the argv of the started service process.
        var match: String
        var id: String { name }
    }
    var v: Int
    var script: String?
    var logDir: String?
    var mandatory: [String]?
    var preselect: [String]?
    var start: Command?
    var stop: Command?
    var services: [Service]
}

/// S48: what a service of the catalog is doing, read from the real processes of this Mac.
nonisolated enum ServiceRunState: Equatable, Sendable {
    case stopped
    /// Something runs in its folder (pre-build, Maven) but the service process is not up yet.
    case starting(pids: [Int32])
    case running(pids: [Int32], ports: [Int])

    var isActive: Bool { self != .stopped }
    var pids: [Int32] {
        switch self {
        case .stopped: []
        case .starting(let p), .running(let p, _): p
        }
    }
}

/// S48: pure rules of a multi-service start script: detection, selection, commands, state.
nonisolated enum ServiceLauncher {
    /// Placeholder of `start.args` / `stop.args` replaced by the chosen names, one per argument.
    static let servicesToken = "{services}"

    /// The script declares a `json` branch in a `case` (`json)` or `a|json)`): only then is it asked for its catalog
    /// (the scan never runs a script that might start something or wait for input).
    static func supportsJSON(_ scriptText: String) -> Bool {
        scriptText.range(of: #"(?m)^[ \t]*(?:[\w-]+\|)*json(?:\|[\w-]+)*\)"#, options: .regularExpression) != nil
    }

    /// The JSON object of the output (banner lines before it are ignored); nil without services.
    static func parse(_ output: String) -> LauncherCatalog? {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end,
              let c = try? JSONDecoder().decode(LauncherCatalog.self, from: Data(output[start...end].utf8)),
              !c.services.isEmpty else { return nil }
        return c
    }

    /// Known names in the catalog's order, mandatory ones always in.
    static func ordered(_ names: [String], _ c: LauncherCatalog) -> [String] {
        let wanted = Set(names).union(c.mandatory ?? [])
        return c.services.map(\.name).filter(wanted.contains)
    }

    /// What to start: the last choice saved for the project, else the script's suggestion, else the mandatory ones.
    static func selection(saved: [String]?, _ c: LauncherCatalog) -> [String] {
        ordered(saved ?? c.preselect ?? [], c)
    }

    static func startArgs(_ c: LauncherCatalog, _ names: [String]) -> [String] {
        expand(c.start?.args ?? [servicesToken], ordered(names, c))
    }

    /// Stop never adds the mandatory services: only the ones asked.
    static func stopArgs(_ c: LauncherCatalog, _ names: [String]) -> [String] {
        let set = Set(names)
        return expand(c.stop?.args ?? ["exit", servicesToken], c.services.map(\.name).filter(set.contains))
    }

    /// Always headless: the app reads each service's log, a Terminal window per service is never wanted.
    static func startEnv(_ c: LauncherCatalog) -> [String: String] {
        (c.start?.env ?? [:]).merging(["NO_LOG_WINDOW": "1"]) { a, _ in a }
    }

    /// The script's stop for those services, then their logs emptied (a finished run leaves no log behind, S10).
    static func stopCommand(script: String, _ c: LauncherCatalog, _ names: [String]) -> String {
        let set = Set(names)
        let logs = c.services.filter { set.contains($0.name) }.flatMap { [$0.log] + ($0.buildLog.map { [$0] } ?? []) }
        let stop = "bash " + ([script] + stopArgs(c, names)).map(ProcessManager.q).joined(separator: " ")
        return ([stop] + logs.map { "{ [ -f \(ProcessManager.q($0)) ] && : > \(ProcessManager.q($0)); true; }" }).joined(separator: "; ")
    }

    private static func expand(_ args: [String], _ names: [String]) -> [String] {
        args.flatMap { $0 == servicesToken ? names : [$0] }
    }

    /// Per service: a process whose argv contains `match` (and its tree) = running with its ports; else any process
    /// whose cwd is inside the service folder = starting. `root` = the script's folder.
    static func states(_ c: LauncherCatalog, root: String, _ s: SystemState) -> [String: ServiceRunState] {
        var out: [String: ServiceRunState] = [:]
        for svc in c.services {
            let roots = s.procs.values.filter { !svc.match.isEmpty && $0.args.contains(svc.match) }.map(\.pid)
            if !roots.isEmpty {
                let tree = Array(Set(roots + roots.flatMap { s.descendants(of: $0) })).sorted()
                out[svc.name] = .running(pids: tree, ports: s.ports(of: tree))
                continue
            }
            let dir = root + "/" + svc.dir
            let inside = s.procs.values.filter { ($0.cwd == dir || $0.cwd.hasPrefix(dir + "/")) && !StateResolver.isTool($0.args) }
                .map(\.pid).sorted()
            out[svc.name] = inside.isEmpty ? .stopped : .starting(pids: inside)
        }
        return out
    }

    /// The runnable as a whole (sidebar, «Detener todo»): started by the script, so never a single app pid.
    static func overall(_ states: [String: ServiceRunState]) -> RunState {
        let pids = Array(Set(states.values.flatMap(\.pids))).sorted()
        guard !pids.isEmpty else { return .stopped }
        let ports = Array(Set(states.values.flatMap { st -> [Int] in
            if case .running(_, let p) = st { return p }
            return []
        })).sorted()
        return .external(pids: pids, ports: ports)
    }
}
