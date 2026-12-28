import Foundation

/// S38: the user's answer to one change since the confirmation, applied to the stored setup.
nonisolated extension ProjectDestinations {
    /// S38: keeps what detection found now for this change.
    mutating func accept(_ item: DestinationDiff.Item) {
        switch item {
        case .value(let v):
            guard let i = destinations.firstIndex(where: { $0.name == v.destination }) else { return }
            destinations[i].values[v.slot.key] = v.detected
        case .newKey(let b):
            var c = b
            c.confirmed = true
            c.candidates = []
            bindings.removeAll { $0.id == b.id }
            bindings.append(c)
        case .goneKey(let b):
            bindings.removeAll { $0.id == b.id }
        case .newDestination(let d):
            var c = d
            c.confirmed = true
            if !destinations.contains(where: { $0.id == c.id }) { destinations.append(c) }
        }
    }

    /// S38: keeps the confirmed setup and stops counting this change.
    mutating func ignore(_ item: DestinationDiff.Item) {
        var list = ignoredChanges ?? []
        if !list.contains(item.id) { list.append(item.id) }
        ignoredChanges = list
    }
}
