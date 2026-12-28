import Foundation

/// The war of one ERP service (levantar-local.sh svc table): the one in target/, the copy deployed in
/// runtime/instances/<svc>/webapps, where each points and what is inconsistent between them (S27).
nonisolated struct StackWarReport: Sendable {
    let target: BuildArtifact?
    let deployed: BuildArtifact?
    let endpoints: [ArtifactEndpoint]
    let deployedEndpoints: [ArtifactEndpoint]
    let builtFor: EndpointClassifier.Target
    let warnings: [String]
    /// The repos were not read yet (first open of the panel).
    var loading = false

    var databases: [ArtifactEndpoint] { endpoints.filter { $0.raw.role == .database } }
    var services: [ArtifactEndpoint] { endpoints.filter { $0.raw.role == .service } }
}

nonisolated enum StackArtifacts {
    /// Plain service facts (from ServiceInfo) so the rules stay testable without the launcher.
    struct Service: Sendable {
        let key: String
        /// Name the launcher reports: also the Maven module folder of its war.
        let name: String
        /// Local Tomcat context (= deployed war name).
        let context: String
        /// catalina.out of its instance: the instance folder is two levels up.
        let log: String
    }

    static func service(_ s: ServiceInfo) -> Service { Service(key: s.key, name: s.name, context: s.context, log: s.log) }

    static func deployedPath(_ s: Service) -> String {
        let instance = ((s.log as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        return instance + "/webapps/" + s.context + ".war"
    }

    /// The service's war in target/: module folder named like the service, a war, newest first.
    static func targetWar(_ s: Service, in artifacts: [BuildArtifact]) -> BuildArtifact? {
        artifacts.filter { ($0.module as NSString).lastPathComponent == s.name && ($0.kind == .war || $0.kind == .ear) }
            .max { $0.modified < $1.modified }
    }

    /// Context roots of the ERP wars: WildFly root -> service, Tomcat name -> WildFly root.
    static func contexts(_ services: [Service], artifacts: [BuildArtifact], into ctx: inout LocalContext) {
        for s in services {
            guard let war = targetWar(s, in: artifacts), let root = war.inspection.facts.contextRoot else { continue }
            let clean = root.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !clean.isEmpty else { continue }
            ctx.serverContexts[clean] = s.name
            ctx.tomcatToServer[s.context] = "/" + clean
        }
    }

    static func report(_ s: Service, target: BuildArtifact?, deployed: BuildArtifact?, ctx: LocalContext,
                       others: [(name: String, builtFor: EndpointClassifier.Target)]) -> StackWarReport {
        let te = EndpointClassifier.classify(target?.inspection.endpoints ?? [], ctx)
        let de = EndpointClassifier.classify(deployed?.inspection.endpoints ?? [], ctx)
        let builtFor = EndpointClassifier.target(te)
        var w: [String] = []
        let time = Date.FormatStyle(date: .omitted, time: .shortened)

        if let target, let deployed {
            let differing = differences(target: te, deployed: de)
            if !differing.isEmpty {
                let text = differing.prefix(2).map { "\($0.key): \($0.deployed) ≠ \($0.target)" }.joined(separator: "; ")
                w.append(String(localized: "La copia desplegada en esta Mac no apunta igual que la de target/ (desplegada ≠ target): \(text)."))
            }
            if target.modified.timeIntervalSince(deployed.modified) > 5 {
                w.append(String(localized: "target/ tiene un war más nuevo (\(target.modified.formatted(time))) que el desplegado aquí (\(deployed.modified.formatted(time)))."))
            }
            if !differing.isEmpty, let bad = te.first(where: { $0.placement == .sameHost && $0.raw.role == .service }), let port = bad.parsed?.effectivePort.map(String.init) {
                w.append(String(localized: "Si despliegas este war en esta Mac («Sin compilar»), \(bad.key) llamará a localhost:\(port), donde aquí no escucha nada."))
            }
        } else if target != nil, deployed == nil {
            w.append(String(localized: "Compilado pero nunca desplegado en esta Mac."))
        }
        if let bad = de.first(where: { $0.placement == .sameHost && $0.raw.role == .service }), let port = bad.parsed?.effectivePort.map(String.init) {
            w.append(String(localized: "La copia desplegada aquí llama a \(bad.key) en localhost:\(port) y en esta Mac nada escucha en ese puerto."))
        }
        if builtFor == .mixed {
            let server = te.first { $0.placement == .sameHost && $0.raw.role == .service }
            let local = te.first { $0.placement == .local && $0.raw.role == .service }
            if let server, let local {
                w.append(String(localized: "El war de target/ mezcla destinos: \(server.key) va al servidor (\(server.parsed?.hostPort ?? server.value)) y \(local.key) a un servicio local (\(local.parsed?.hostPort ?? local.value))."))
            }
        }
        let serverOthers = others.filter { $0.builtFor == .server || $0.builtFor == .mixed }.map(\.name)
        let localOthers = others.filter { $0.builtFor == .local }.map(\.name)
        if builtFor == .local, !serverOthers.isEmpty, localOthers.isEmpty {
            w.append(String(localized: "Este war está compilado para esta Mac (puertos de levantar-local) y \(serverOthers.formatted(.list(type: .and))) para servidor."))
        } else if builtFor == .server || builtFor == .mixed, !localOthers.isEmpty, serverOthers.isEmpty {
            w.append(String(localized: "Este war está compilado para servidor y \(localOthers.formatted(.list(type: .and))) para esta Mac."))
        }
        for e in te where e.placement == .sameHost && e.raw.role == .service {
            guard let seg = e.parsed?.path.split(separator: "/").first.map(String.init),
                  let root = ctx.tomcatToServer[seg], root != "/" + seg else { continue }
            w.append(String(localized: "\(e.key) usa /\(seg), pero en el servidor ese war vive en \(root) (jboss-web.xml)."))
        }
        return StackWarReport(target: target, deployed: deployed, endpoints: te, deployedEndpoints: de, builtFor: builtFor, warnings: w)
    }

    struct Difference: Hashable { let key: String; let target: String; let deployed: String }

    /// Keys whose host:port (or value) differ between both copies.
    static func differences(target: [ArtifactEndpoint], deployed: [ArtifactEndpoint]) -> [Difference] {
        func flat(_ l: [ArtifactEndpoint]) -> [String: String] {
            var d: [String: String] = [:]
            for e in l { for r in [e.raw] + e.siblings where d[r.key] == nil { d[r.key] = Endpoint.parse(r.value).map { $0.hostPort + $0.path } ?? r.value } }
            return d
        }
        let t = flat(target), d = flat(deployed)
        return t.keys.sorted().compactMap { k in
            guard let dv = d[k], let tv = t[k], dv != tv else { return nil }
            return Difference(key: k, target: tv, deployed: dv)
        }
    }

    /// Text for "Compilado para".
    static func label(_ t: EndpointClassifier.Target) -> String {
        switch t {
        case .local: String(localized: "esta Mac (puertos locales)")
        case .server: String(localized: "servidor")
        case .mixed: String(localized: "mezcla local y servidor")
        case .none: "—"
        }
    }
}
