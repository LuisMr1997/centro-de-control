import Foundation
import Observation

/// One «Compilar para…» (or «Apunta a» write) and its verification.
@Observable
final class DestinationRun: Identifiable {
    enum State: Equatable {
        case running
        case verifying
        case done(DestinationVerification)
        /// Written without a build (files mode): nothing to read back yet.
        case written([String])
        case failed(String)
    }

    let id = UUID()
    let destination: Destination
    let started = Date()
    var job: Job?
    var state = State.running
    /// Android: apks copied to the destination folder, ready to install.
    var apks: [String] = []

    init(destination: Destination, job: Job? = nil) {
        self.destination = destination
        self.job = job
    }

    var isRunning: Bool { state == .running || state == .verifying }
}

/// Destinations of every project opened (S28): profiles loaded off the main thread, runs and their checks.
@Observable
final class DestinationCenter {
    private(set) var profiles: [String: DestinationProfile] = [:]
    private(set) var runs: [String: DestinationRun] = [:]
    @ObservationIgnored private var inFlight = Set<String>()

    func profile(_ root: String) -> DestinationProfile? { profiles[root] }
    func run(_ root: String) -> DestinationRun? { runs[root] }

    /// `--render-destinos`: the profile was set by the renderer; nothing reloads or saves it.
    @ObservationIgnored var frozen = false

    func refresh(root: String, context: DestinationContext) async {
        guard !frozen, inFlight.insert(root).inserted else { return }
        defer { inFlight.remove(root) }
        let p = await Task.detached(priority: .utility) { DestinationScan.load(root: root, context: context) }.value
        // proposals are saved once: from then on the destinations are the user's
        if p.seeded, !p.store.destinations.isEmpty { try? DestinationStore.save(p.store) }
        profiles[root] = p
    }

    /// Saves the user's edits (destinations, bound keys) and keeps the profile in step until the next refresh.
    func save(_ store: ProjectDestinations, bindings: [KeyBinding]) {
        var s = store
        s.bindings = bindings
        try? DestinationStore.save(s)
        guard var p = profiles[store.project] else { return }
        // «Esta Mac <IP>» twins (`thisMac`) stay as they are until the next refresh recomputes them
        p.store = s
        p.bindings = bindings
        p.configMatch = p.destinations.first { DestinationScan.matches(current: p.current, $0) }
        profiles[store.project] = p
    }

    /// «Configurar destinos» → Confirmar (S29b): every key and destination shown becomes the user's decision; from
    /// now on detection never changes them, it only reports differences.
    func confirm(_ store: ProjectDestinations, bindings: [KeyBinding]) {
        var s = store
        s.version = 2
        s.confirmedAt = Date()
        s.destinations = store.destinations.map { var d = $0; d.confirmed = true; return d }
        let confirmed = bindings.map { b -> KeyBinding in
            var c = b
            if !c.confirmed { c.confirmed = true; c.candidates = [] }
            return c
        }
        save(s, bindings: confirmed)
        if var p = profiles[store.project] { p.diff = DestinationDiff(); profiles[store.project] = p }
    }

    func start(_ run: DestinationRun, root: String) { runs[root] = run }

    /// Screenshot harness only: shows a profile built off-line, never saved.
    func show(_ p: DestinationProfile) {
        frozen = true
        profiles[p.root] = p
    }
}
