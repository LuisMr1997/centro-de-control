import Foundation
import Observation

/// Scheduled tasks of one project: the provider chosen for it, the last snapshot and the pending toggles.
@Observable
final class ProjectTasks {
    let key: String
    private(set) var provider: (any TaskProvider)?
    private(set) var detected = false
    private(set) var snapshot: TaskSnapshot?
    private(set) var error: String?
    private(set) var loading = false
    private(set) var lastRefresh: Date?
    /// Task id -> desired active state, only where it differs from the snapshot.
    private(set) var edits: [String: Bool] = [:]
    /// Task whose "Ejecutar ahora" request is in flight.
    private(set) var running: String?

    init(key: String) { self.key = key }

    var tasks: [ScheduledTask] { snapshot?.tasks ?? [] }
    var kind: TaskProviderKind? { provider?.kind }
    var capabilities: TaskCapabilities { provider?.capabilities ?? TaskCapabilities(canToggle: false, canRunNow: false) }
    var hasChanges: Bool { !edits.isEmpty }

    func isActive(_ t: ScheduledTask) -> Bool { edits[t.id] ?? t.active }

    func setActive(_ t: ScheduledTask, _ on: Bool) {
        edits[t.id] = on == t.active ? nil : on
    }

    func discardChanges() { edits = [:] }

    var turningOn: [ScheduledTask] { tasks.filter { edits[$0.id] == true } }
    var turningOff: [ScheduledTask] { tasks.filter { edits[$0.id] == false } }

    /// Chooses the provider off the main thread (file walks) and loads once.
    func detect(path: String, stackScript: String?) async {
        guard !detected else { return }
        provider = await Task.detached(priority: .utility) { TaskProviders.detect(path: path, stackScript: stackScript) }.value
        detected = true
        await refresh()
    }

    func use(_ p: any TaskProvider) {
        guard !detected else { return }
        provider = p
        detected = true
    }

    func refresh() async {
        guard let provider, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let snap = try await Task.detached(priority: .utility) { try await provider.load() }.value
            if snap != snapshot { snapshot = snap }
            // a toggle that now matches the service is no longer a change
            edits = edits.filter { id, on in snap.tasks.first { $0.id == id }.map { $0.active != on } ?? false }
            error = nil
            lastRefresh = Date()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Writes the selection (no restart); the caller redeploys the service through its own action path.
    func saveSelection() async throws {
        guard let provider else { return }
        let ids = tasks.filter(isActive).map(\.id)
        try await provider.select(ids, all: ids.count == tasks.count && !tasks.isEmpty)
        edits = [:]
    }

    func runNow(_ t: ScheduledTask) async throws {
        guard let provider, running == nil else { return }
        running = t.id
        defer { running = nil }
        try await provider.runNow(t.id)
    }
}

/// One `ProjectTasks` per project, kept for the whole session (detection and scans are not repeated).
@Observable
final class TaskCenter {
    @ObservationIgnored private var stores: [String: ProjectTasks] = [:]

    func store(_ key: String) -> ProjectTasks {
        if let s = stores[key] { return s }
        let s = ProjectTasks(key: key)
        stores[key] = s
        return s
    }

    /// The ERP launcher is known up front: no scan needed.
    func stackStore(script: String) -> ProjectTasks {
        let s = store("erp|" + script)
        s.use(StackTaskProvider(script: script))
        return s
    }
}
