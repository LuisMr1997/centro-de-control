import Foundation

/// A bound key whose value inside the artifact is not the destination's.
nonisolated struct DestinationMismatch: Hashable, Sendable, Identifiable {
    let key: String
    let role: DestinationRole
    let expected: String
    /// nil = the key is not inside the artifact.
    let found: String?
    let source: String

    var id: String { key + "|" + source }
    var text: String {
        String(localized: "\(key) = \(found ?? String(localized: "(no está)")) · esperado \(expected)")
    }
}

nonisolated struct DestinationVerification: Hashable, Sendable {
    var checked = 0
    var mismatches: [DestinationMismatch] = []
    var ok: Bool { checked > 0 && mismatches.isEmpty }
}

/// After every «Compilar para…»: reads the artifact with the S27 inspector and checks every key of every role
/// against the destination. Pure: covered by the `CentroDeControlTests` destination suites.
nonisolated enum DestinationVerifier {
    /// - required: keys that must be inside (ERP wars: url.erp.rest, url.erp.notificacion, modo.produccion).
    /// - overrides: expected value per role when it differs from the destination (tareas modo, DB profile -> jdbc).
    static func check(_ inspection: ArtifactInspection, destination: Destination, bindings: [KeyBinding],
                      hints: DetectionHints = DetectionHints(), required: [String: DestinationRole] = [:],
                      overrides: [DestinationRole: String] = [:]) -> DestinationVerification {
        var items: [(key: String, value: String, source: String, flavor: String?)] =
            inspection.endpoints.map { ($0.key, $0.value, $0.source, $0.flavor) }
        items += inspection.facts.switches.sorted { $0.key < $1.key }.map { ($0.key, $0.value, "switch", nil) }
        let bound = Dictionary(bindings.compactMap { b in b.slot.map { (b.key, (slot: $0, part: b.part)) } }, uniquingKeysWith: { a, _ in a })
        var out = DestinationVerification()
        var seen = Set<String>()
        for item in items {
            var role: DestinationRole?
            var slot: DestinationSlot?
            var part = BindingPart.whole
            if let b = bound[item.key] ?? required[item.key].map({ (slot: DestinationSlot(role: $0), part: BindingPart.whole) }) {
                role = b.slot.role; slot = b.slot; part = b.part
            } else if item.flavor == "DEV", ConfigText.looksLikeURL(item.value), destination.value(.devServer) != nil {
                // Android: DEV_*_URL fields are built from the dev server host:port
                role = .devServer
            } else if let b = RoleDetector.bind(file: item.source, key: item.key, value: item.value, hints: hints), !b.isAmbiguous,
                      b.role != .database {
                // an artifact can carry several databases (tarjetas, mongo…): only a bound/required key says which one
                role = b.role; slot = b.slot; part = b.part
            }
            guard let role, !part.isSecret else { continue }
            guard let expected = overrides[role] ?? destination.value(slot ?? DestinationSlot(role: role), part: part), !isProfileName(expected, role) else { continue }
            seen.insert(item.key)
            out.checked += 1
            if !matches(found: item.value, expected: expected, role: role, part: part) {
                out.mismatches.append(DestinationMismatch(key: item.key, role: role, expected: expected, found: item.value, source: item.source))
            }
        }
        for (key, role) in required.sorted(by: { $0.key < $1.key }) where !seen.contains(key) {
            guard let expected = overrides[role] ?? destination.value(role), !isProfileName(expected, role) else { continue }
            out.checked += 1
            out.mismatches.append(DestinationMismatch(key: key, role: role, expected: expected, found: nil, source: ""))
        }
        return out
    }

    /// "database_local": a profile the launcher resolves; without its jdbc URL there is nothing to compare.
    static func isProfileName(_ v: String, _ role: DestinationRole) -> Bool {
        role == .database && !v.contains(":") && !v.contains("/")
    }

    static func matches(found: String, expected: String, role: DestinationRole, part: BindingPart) -> Bool {
        let f = found.trimmingCharacters(in: .whitespaces), e = expected.trimmingCharacters(in: .whitespaces)
        if part == .host || part == .port { return f.lowercased() == e.lowercased() }
        switch role.kind {
        case .bool:
            return f.lowercased() == e.lowercased()
        case .url:
            let nf = normalize(f), ne = normalize(e)
            return nf == ne || nf.hasPrefix(ne + "/")
        case .database:
            guard let pf = Endpoint.parse(f), let pe = Endpoint.parse(e) else { return f == e }
            return pf.databaseText.lowercased() == pe.databaseText.lowercased()
        case .hostPort:
            guard let pf = Endpoint.parse(f) else { return false }
            let pe = Endpoint.parse(e)
            if let pe, pe.port != nil { return pf.host == pe.host && pf.effectivePort == pe.port }
            return pf.host == (pe?.host ?? e.lowercased())
        }
    }

    /// Scheme and host lowercased, no trailing slash.
    static func normalize(_ url: String) -> String {
        var s = url.trimmingCharacters(in: .whitespaces)
        while s.hasSuffix("/") { s.removeLast() }
        guard let e = Endpoint.parse(s), let scheme = e.scheme else { return s.lowercased() }
        return "\(scheme)://\(e.hostPort)\(e.path.hasSuffix("/") ? String(e.path.dropLast()) : e.path)"
    }

    /// The destination whose values an artifact matches (all roles it carries), for «Apunta a» / «compilado».
    static func match(_ inspection: ArtifactInspection, among list: [Destination], bindings: [KeyBinding],
                      hints: DetectionHints, required: [String: DestinationRole] = [:],
                      overrides: (Destination) -> [DestinationRole: String] = { _ in [:] }) -> Destination? {
        list.first { d in check(inspection, destination: d, bindings: bindings, hints: hints, required: required, overrides: overrides(d)).ok }
    }
}
