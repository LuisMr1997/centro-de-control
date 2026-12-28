import Foundation

/// Confirmed setup vs what detection finds now (S29b «Volver a detectar»).
nonisolated struct DestinationDiff: Sendable, Hashable {
    struct ValueChange: Sendable, Hashable, Identifiable {
        let destination: String
        let slot: DestinationSlot
        let confirmed: String?
        let detected: String?
        var id: String { destination + "|" + slot.key }
    }

    var newKeys: [KeyBinding] = []
    var goneKeys: [KeyBinding] = []
    var values: [ValueChange] = []
    var newDestinations: [Destination] = []

    var isEmpty: Bool { newKeys.isEmpty && goneKeys.isEmpty && values.isEmpty && newDestinations.isEmpty }
    var count: Int { newKeys.count + goneKeys.count + values.count + newDestinations.count }

    static func compute(store: ProjectDestinations, detected bindings: [KeyBinding], proposals: [Destination]) -> DestinationDiff {
        var d = DestinationDiff()
        let stored = Set(store.bindings.map(\.id))
        let now = Set(bindings.map(\.id))
        d.newKeys = bindings.filter { $0.role != nil && !stored.contains($0.id) }
        d.goneKeys = store.bindings.filter { !now.contains($0.id) }
        for p in proposals {
            guard let c = store.destinations.first(where: { $0.id == p.id || ($0.environment != nil && $0.environment == p.environment) }) else {
                if !store.destinations.contains(where: { $0.values == p.values }) { d.newDestinations.append(p) }
                continue
            }
            let keys = Set(p.values.keys).union(c.values.keys).sorted()
            for k in keys where p.values[k] != c.values[k] {
                guard let slot = DestinationSlot(key: k) else { continue }
                d.values.append(ValueChange(destination: c.name, slot: slot, confirmed: c.values[k], detected: p.values[k]))
            }
        }
        return d.excluding(store.ignoredChanges)
    }
}

/// S38: one change since the confirmation, accepted or discarded on its own.
nonisolated extension DestinationDiff {
    enum Item: Hashable, Sendable, Identifiable {
        case value(ValueChange)
        case newKey(KeyBinding)
        case goneKey(KeyBinding)
        case newDestination(Destination)

        /// Stable while the change is the same; a different detected value is a new change (asked again).
        var id: String {
            switch self {
            case .value(let v): "value|\(v.destination)|\(v.slot.key)|\(v.detected ?? "")"
            case .newKey(let b): "newKey|\(b.id)"
            case .goneKey(let b): "goneKey|\(b.id)"
            case .newDestination(let d): "newDestination|\(d.id)|" + d.values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            }
        }

        var text: String {
            switch self {
            case .value(let v):
                String(localized: "«\(v.destination)» · \(v.slot.label): \(v.confirmed.map(ConfigText.mask) ?? "—") → \(v.detected.map(ConfigText.mask) ?? "—")")
            case .newKey(let b): String(localized: "Clave nueva: \(b.file) · \(b.key) → \(b.slot?.label ?? "")")
            case .goneKey(let b): String(localized: "Ya no está: \(b.file) · \(b.key)")
            case .newDestination(let d): String(localized: "Entorno nuevo: \(d.name)")
            }
        }
    }

    var items: [Item] {
        values.map(Item.value) + newKeys.map(Item.newKey) + goneKeys.map(Item.goneKey) + newDestinations.map(Item.newDestination)
    }

    /// Without the changes the user already discarded.
    func excluding(_ ignored: [String]?) -> DestinationDiff {
        guard let ignored, !ignored.isEmpty else { return self }
        let skip = Set(ignored)
        var d = self
        d.values.removeAll { skip.contains(Item.value($0).id) }
        d.newKeys.removeAll { skip.contains(Item.newKey($0).id) }
        d.goneKeys.removeAll { skip.contains(Item.goneKey($0).id) }
        d.newDestinations.removeAll { skip.contains(Item.newDestination($0).id) }
        return d
    }
}
