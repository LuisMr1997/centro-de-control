import Foundation

/// What detection alone finds in a repo (S29a), nothing the user stored: services with their keys, environments
/// with the files each comes from, and the destinations it would propose. Pure; `DestinationScan.detect` builds it.
nonisolated struct DestinationDetection: Sendable {
    struct Service: Sendable, Identifiable, Hashable {
        let slot: DestinationSlot
        var keys: [KeyBinding]
        var id: String { slot.key }
        var label: String { slot.label }
    }

    struct Environment: Sendable, Identifiable, Hashable {
        let environment: ConfigEnvironment
        var files: [String]
        var id: String { environment.id }
    }

    let root: String
    let mode: ApplyMode
    var sources: [ConfigSource] = []
    /// Every key found, with its role + service (or none) and why.
    var bindings: [KeyBinding] = []
    var services: [Service] = []
    var environments: [Environment] = []
    var proposals: [Destination] = []

    var ambiguous: [KeyBinding] { bindings.filter(\.isAmbiguous) }
    func binding(file: String, key: String) -> KeyBinding? { bindings.first { $0.file == file && $0.key == key } }

    static func services(_ bindings: [KeyBinding]) -> [Service] {
        Dictionary(grouping: bindings.filter { $0.slot != nil }, by: { $0.slot! })
            .map { Service(slot: $0.key, keys: $0.value) }
            .sorted { $0.slot < $1.slot }
    }
}
