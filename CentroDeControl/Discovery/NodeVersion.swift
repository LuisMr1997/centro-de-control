import Foundation

/// Which Node a project needs. Order: .nvmrc / .node-version, package.json engines/volta, the build
/// Dockerfile (FROM node:X), then the toolchain age (CRA 4 / webpack 4 break on Node 17+ with OpenSSL 3).
nonisolated struct NodeVersion: Sendable {
    let version: String
    let reason: String

    /// `machine`: the Node installs to consider (nil = nvm first, the rest of this Mac only when no nvm Node fits).
    static func detect(dir: String, machine: NodeMachine? = nil) -> NodeVersion {
        let fm = FileManager.default
        func read(_ f: String) -> String? { try? String(contentsOfFile: dir + "/" + f, encoding: .utf8) }
        for f in [".nvmrc", ".node-version"] {
            if let v = read(f)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                return NodeVersion(version: v.hasPrefix("v") ? String(v.dropFirst()) : v, reason: f)
            }
        }
        let pkg = fm.contents(atPath: dir + "/package.json")
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if let volta = (pkg["volta"] as? [String: Any])?["node"] as? String {
            return NodeVersion(version: volta, reason: String(localized: "volta en package.json"))
        }
        if let engines = (pkg["engines"] as? [String: Any])?["node"] as? String,
           let v = engineVersion(engines, installed: enginesCandidates(engines, machine)) {
            return NodeVersion(version: v, reason: "engines.node \(engines)")
        }
        // monorepos keep the Dockerfile in the app folder (apps/shop/Dockerfile)
        let dockerfiles = ["Dockerfile"] + ["apps", "packages"].flatMap { sub in
            ((try? fm.contentsOfDirectory(atPath: dir + "/" + sub)) ?? []).sorted().map { "\(sub)/\($0)/Dockerfile" }
        }
        for f in dockerfiles {
            if let docker = read(f), let r = docker.range(of: #"FROM\s+node:(\d+(\.\d+){0,2})"#, options: .regularExpression) {
                let v = docker[r].split(separator: ":")[1]
                return NodeVersion(version: String(v), reason: "\(f) (FROM node:\(v))")
            }
        }
        let deps = ((pkg["dependencies"] as? [String: Any]) ?? [:]).merging((pkg["devDependencies"] as? [String: Any]) ?? [:]) { a, _ in a }
        func major(_ k: String) -> Int? {
            (deps[k] as? String)?.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
        }
        /// Version actually installed (also catches webpack 4 pulled in by @nrwl or other tooling).
        func installedMajor(_ k: String) -> Int? {
            fm.contents(atPath: dir + "/node_modules/\(k)/package.json")
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap { $0["version"] as? String }?.split(separator: ".").first.flatMap { Int($0) }
        }
        if let rs = major("react-scripts") ?? installedMajor("react-scripts"), rs < 5 { return NodeVersion(version: "16", reason: String(localized: "react-scripts \(rs) no corre en Node 17+")) }
        if let wp = major("webpack") ?? installedMajor("webpack"), wp < 5 { return NodeVersion(version: "16", reason: String(localized: "webpack \(wp) no corre en Node 17+")) }
        return NodeVersion(version: "default", reason: "nvm default")
    }

    /// nvm majors when one of them fits the range (unchanged behavior); otherwise every Node of this Mac (S47 A2).
    private static func enginesCandidates(_ range: String, _ machine: NodeMachine?) -> [Int] {
        let nvm = machine.map { $0.majors(manager: "nvm") } ?? installedNodes()
        if nvm.contains(where: { allows(range, $0) }) { return nvm }
        return (machine ?? NodeMachine.current).majors()
    }

    /// Majors installed with nvm (~/.nvm/versions/node/vX.Y.Z).
    static func installedNodes() -> [Int] {
        let dir = NSString(string: "~/.nvm/versions/node").expandingTildeInPath
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .compactMap { Int($0.dropFirst().split(separator: ".").first ?? "") }
    }

    /// The engines range accepts that major.
    static func allows(_ range: String, _ major: Int) -> Bool { engineVersion(range, installed: [major]) == String(major) }

    /// Node major for an engines range (">=24 <25", "^20 || ^22", "18.x", ">=18"): the highest installed major
    /// that satisfies it, else the lowest major the range allows (nvm installs it).
    static func engineVersion(_ range: String, installed: [Int]) -> String? {
        func ok(_ m: Int, _ alt: Substring) -> Bool {
            for raw in alt.split(separator: " ") {
                let t = raw.trimmingCharacters(in: .whitespaces)
                let op = String(t.prefix { "<>=^~".contains($0) })
                guard let n = Int(t.dropFirst(op.count).split(whereSeparator: { !$0.isNumber }).first ?? "") else { continue }
                let pass: Bool = switch op {
                case ">=": m >= n
                case ">": m > n
                case "<": m < n
                case "<=": m <= n
                default: m == n   // "", "=", "^", "~", "18.x"
                }
                if !pass { return false }
            }
            return true
        }
        let alts = range.replacingOccurrences(of: ">= ", with: ">=").replacingOccurrences(of: "<= ", with: "<=")
            .replacingOccurrences(of: "> ", with: ">").replacingOccurrences(of: "< ", with: "<")
            .components(separatedBy: "||").map { Substring($0.trimmingCharacters(in: .whitespaces)) }
        if let best = installed.filter({ m in alts.contains { ok(m, $0) } }).max() { return String(best) }
        return (4...40).first { m in alts.contains { ok(m, $0) } }.map(String.init)
    }
}
