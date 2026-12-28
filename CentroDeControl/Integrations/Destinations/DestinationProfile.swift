import Foundation

/// What the destinations of one project look like now: sources, bindings, stored destinations, where the config
/// and the last build point, and the builds kept per destination. Built off the main thread.
nonisolated struct DestinationProfile: Sendable {
    let root: String
    let mode: ApplyMode
    var group: StackGroup?
    var sources: [ConfigSource] = []
    var bindings: [KeyBinding] = []
    var store: ProjectDestinations
    /// The store did not exist: the destinations shown are the proposals (saved on first load by the app).
    var seeded = false
    /// Role values the project's config holds now.
    var current: [String: String] = [:]
    /// Destination the config matches (nil = values of its own).
    var configMatch: Destination?
    /// Latest build of the project and the destination it matches.
    var latestArtifact: String?
    var builtFor: Destination?
    var compiled: [CompiledForDestination] = []
    var hints = DetectionHints()
    /// What detection alone finds now (S29a), with the user's key choices applied: «Configurar destinos» lists it
    /// and compares it with the confirmed setup.
    var detection: DestinationDetection?
    /// Confirmed setup vs what detection finds now; nil when nothing was confirmed yet.
    var diff: DestinationDiff?
    /// S33: «Esta Mac <IP>» twins of the loopback destinations of a device app, computed on every load from this
    /// Mac's current IP. Kept out of `store` on purpose: they are never saved and never edited.
    var thisMac: [Destination] = []

    /// What «Apunta a», «Compilar para…» and «Compilar e instalar» offer and what builds are matched against: the
    /// stored destinations, then the twins.
    var destinations: [Destination] {
        store.destinations + thisMac.filter { twin in !store.destinations.contains { $0.id == twin.id } }
    }

    /// A stored destination or a twin (`lastUsed` may name a twin).
    func destination(_ id: String?) -> Destination? { destinations.first { $0.id == id } }

    /// S29b: nothing is written, compiled for or applied until the user confirmed the setup.
    var isConfirmed: Bool { store.isConfirmed }
    /// Keys whose value a destination may write: confirmed by the user, never a guess.
    var writableBindings: [KeyBinding] { isConfirmed ? bindings.filter(\.confirmed) : [] }
    /// Files a dev run reads (local environment + files without one): where «Apunta a» writes.
    var devFiles: Set<String> {
        let all = Set(bindings.filter { $0.role != nil }.map(\.file))
        let dev = all.filter { f in
            guard let env = DestinationSeeder.environment(of: f, overrides: store.fileEnvironments ?? [:]) else { return true }
            return env.kind == .local
        }
        return dev.isEmpty ? all : dev
    }

    var slots: [DestinationSlot] {
        var r = Set(RoleDetector.slots(bindings))
        if case .stackLauncher = mode {
            for x in [DestinationRole.backend, .notifications, .production, .database] { r.insert(DestinationSlot(role: x)) }
        }
        return r.sorted()
    }

    var roles: [DestinationRole] {
        var r = RoleDetector.roles(bindings)
        if case .stackLauncher = mode {
            for x in [DestinationRole.backend, .notifications, .production, .database] where !r.contains(x) { r.append(x) }
            r = DestinationRole.allCases.filter(r.contains)
        }
        return r
    }
    var hasAnything: Bool { !bindings.filter { $0.role != nil }.isEmpty }
    var ambiguous: [KeyBinding] { bindings.filter(\.isAmbiguous) }
}
