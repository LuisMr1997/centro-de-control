import Foundation

/// Where an endpoint lands, seen from this Mac.
nonisolated enum EndpointPlacement: String, Hashable, Sendable {
    /// A service of this Mac: a launcher port, a project the app runs, something listening now.
    case local
    /// localhost on a port nothing here uses: the host the artifact is deployed on (WildFly :8080…).
    case sameHost
    /// A machine of the internal network (private IP, .local, single-label name).
    case lan
    /// A public host (production, or a public test domain).
    case external
    /// Not a network address (file:, unresolved).
    case unknown

    var label: String {
        switch self {
        case .local: String(localized: "Local")
        case .sameHost, .lan: String(localized: "Servidor")
        case .external: String(localized: "Externo")
        case .unknown: "—"
        }
    }

    var isServer: Bool { self == .sameHost || self == .lan || self == .external }
}

/// An endpoint with its classification and the reason, ready to show.
nonisolated struct ArtifactEndpoint: Hashable, Sendable, Identifiable {
    let raw: RawEndpoint
    let parsed: Endpoint?
    let placement: EndpointPlacement
    let reason: String
    /// Other endpoints of the same artifact on the same origin, folded under this one.
    var siblings: [RawEndpoint] = []

    var id: String { raw.key + "|" + raw.value + "|" + raw.source }
    var key: String { raw.key }
    var value: String { raw.value }
}

/// What this Mac knows about local services when classifying: built by the Workspace (launcher snapshot,
/// running projects, recipes) or by `--artifacts-scan`. Plain values so the classifier stays pure.
nonisolated struct LocalContext: Sendable {
    /// Port -> service that owns it locally ("api local (levantar-local)").
    var services: [Int: String] = [:]
    /// Port -> process listening on it now ("node · tienda").
    var listening: [Int: String] = [:]
    /// IPs of this Mac's interfaces.
    var ownAddresses: Set<String> = []
    /// Server context root -> artifact deployed there ("erp-back" -> "api-dev.war").
    var serverContexts: [String: String] = [:]
    /// Local (Tomcat) context name -> server context root ("api" -> "/erp-back").
    var tomcatToServer: [String: String] = [:]

    /// Port -> "process · folder" of every listening process.
    static func listeners(_ state: SystemState) -> [Int: String] {
        var out: [Int: String] = [:]
        for (pid, ports) in state.ports {
            let p = state.procs[pid]
            let folder = p.map { ($0.cwd as NSString).lastPathComponent }.flatMap { $0.isEmpty || $0 == "/" ? nil : $0 }
            let label = [p?.name, folder].compactMap { $0 }.joined(separator: " · ")
            for port in ports where out[port] == nil { out[port] = label.isEmpty ? "pid \(pid)" : label }
        }
        return out
    }
}

/// Local vs server, with the reason (S27). Pure: `ArtifactsTests` covers every rule.
nonisolated enum EndpointClassifier {
    static func classify(_ raw: RawEndpoint, _ ctx: LocalContext) -> ArtifactEndpoint {
        guard let e = Endpoint.parse(raw.value) else {
            return ArtifactEndpoint(raw: raw, parsed: nil, placement: .unknown, reason: String(localized: "no es una dirección de red"))
        }
        let (placement, reason) = place(e, ctx)
        return ArtifactEndpoint(raw: raw, parsed: e, placement: placement, reason: reason)
    }

    static func isLoopback(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        return h == "localhost" || h.hasSuffix(".localhost") || h.hasPrefix("127.") || h == "0.0.0.0" || h == "::1" || h == "::"
    }

    /// RFC 1918 / link-local / CGNAT IPs, mDNS names and single-label hosts.
    static func isPrivate(_ host: String) -> Bool {
        let h = host.lowercased()
        if h.hasSuffix(".local") || h.hasSuffix(".lan") || h.hasSuffix(".internal") || h.hasSuffix(".intranet") || h.hasSuffix(".corp") { return true }
        let o = h.split(separator: ".").compactMap { Int($0) }
        if o.count == 4 {
            if o[0] == 10 || (o[0] == 192 && o[1] == 168) || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 169 && o[1] == 254)
                || (o[0] == 100 && (64...127).contains(o[1])) { return true }
            return false
        }
        if h.hasPrefix("fd") || h.hasPrefix("fc") { return true }
        return !h.contains(".") && !h.contains(":")
    }

    private static let testLabels: Set<String> = ["dev", "develop", "desarrollo", "test", "testing", "qa", "stage", "staging",
                                                  "uat", "sandbox", "preprod", "pre", "demo", "beta", "pruebas"]

    static func place(_ e: Endpoint, _ ctx: LocalContext) -> (EndpointPlacement, String) {
        let hp = e.hostPort
        // the Android emulator reaches this Mac's localhost through 10.0.2.2
        let emulator = e.host == "10.0.2.2"
        let own = ctx.ownAddresses.contains(e.host)
        if isLoopback(e.host) || emulator || own {
            let who = emulator ? String(localized: "esta Mac vista desde el emulador") : own ? String(localized: "esta Mac") : nil
            let shown = e.port.map { "\(e.host):\($0)" } ?? e.host
            if let port = e.effectivePort, let service = ctx.services[port] {
                return (.local, [String(localized: "\(shown) = \(service)"), who].compactMap { $0 }.joined(separator: " · "))
            }
            if let port = e.effectivePort, let process = ctx.listening[port] {
                return (.local, [String(localized: "\(shown) = en uso en esta Mac (\(process))"), who].compactMap { $0 }.joined(separator: " · "))
            }
            if emulator || own {
                return (.local, String(localized: "\(shown) = \(who ?? "") (nada escucha ahora en ese puerto)"))
            }
            let segment = e.path.split(separator: "/").first.map(String.init)
            if let segment, let owner = ctx.serverContexts[segment] {
                return (.sameHost, String(localized: "\(shown)/\(segment) = \(owner) en el servidor donde se despliegue (en esta Mac nada escucha en ese puerto)"))
            }
            return (.sameHost, String(localized: "\(shown) = el mismo servidor donde se despliegue (en esta Mac nada escucha en ese puerto)"))
        }
        if isPrivate(e.host) {
            return (.lan, String(localized: "\(hp) = servidor de la red interna"))
        }
        let labels = Set(e.host.split(whereSeparator: { $0 == "." || $0 == "-" }).map(String.init))
        if !labels.isDisjoint(with: testLabels) {
            return (.external, String(localized: "\(hp) = dominio público de pruebas"))
        }
        return (.external, String(localized: "\(hp) = dominio público (producción)"))
    }

    /// Classifies and folds endpoints that share origin and placement under the shortest one (/mobile/ keeps
    /// /mobile/seg/, /mobile/bdg/… as siblings), databases last.
    static func classify(_ list: [RawEndpoint], _ ctx: LocalContext) -> [ArtifactEndpoint] {
        var out: [ArtifactEndpoint] = []
        var index: [String: Int] = [:]
        for raw in list {
            let c = classify(raw, ctx)
            let origin = c.parsed.map { "\($0.scheme ?? "")|\($0.hostPort)|\(raw.flavor ?? "")|\(raw.role.rawValue)" } ?? raw.value
            if raw.role == .service, let i = index[origin] {
                // the *BASE* key (DEV_BASE_URL) heads its group, else the shortest URL
                let base = { (k: String) in k.uppercased().contains("BASE") }
                if base(c.key) != base(out[i].key) ? base(c.key) : c.value.count < out[i].value.count {
                    var shorter = c
                    shorter.siblings = out[i].siblings + [out[i].raw]
                    out[i] = shorter
                } else {
                    out[i].siblings.append(raw)
                }
            } else {
                index[origin] = out.count
                out.append(c)
            }
        }
        return out.sorted { a, b in
            if a.raw.role != b.raw.role { return a.raw.role == .service }
            return false
        }
    }

    /// Who the artifact was built for, from its service endpoints.
    enum Target: Hashable { case local, server, mixed, none }

    static func target(_ endpoints: [ArtifactEndpoint]) -> Target {
        let services = endpoints.filter { $0.raw.role == .service && $0.placement != .unknown }
        let local = services.contains { $0.placement == .local }
        let server = services.contains { $0.placement == .sameHost }
        if local && server { return .mixed }
        if local { return .local }
        if server || services.contains(where: { $0.placement.isServer }) { return .server }
        return .none
    }
}
