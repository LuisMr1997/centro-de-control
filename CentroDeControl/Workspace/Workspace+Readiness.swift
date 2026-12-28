import Foundation

/// A launch held back by the readiness gate: the setup modal runs it after «Instalar y levantar» (S47 a).
struct SetupFocus {
    let runnable: String
    let launch: () -> Void
}

/// S47 a: nothing launches while its setup plan still lacks something (dependencies, runtime/tool, the env file the
/// project expects). The app never installs on its own: the setup modal opens with what is missing.
extension Workspace {
    /// Runs `action` when `r` is ready; otherwise opens the setup modal for `r`, which runs `action` as its last step.
    /// A runnable whose project left the list (moved, or changed since the panel was drawn) has no setup modal: it
    /// launches, unless it is a user recipe without its review or one the catalog no longer has (S13).
    func whenReady(_ r: Runnable, _ action: @escaping () -> Void) {
        guard let p = owner(r) else {
            if case .recipe(let id) = r.kind, RecipeCatalog.shared.recipe(id)?.isTrusted != true {
                notices.post(key: r.id + "|review", project: nil, title: String(localized: "Receta externa: no viene con la app"),
                             detail: String(localized: "Revisa los comandos de la receta externa y márcala como confiable"), severity: .warning)
            } else { action() }
            return
        }
        Task {
            let missing = await Task.detached { SetupPlanner.blocking(p, r) }.value
            if missing.isEmpty { action() } else { openSetup(for: r, then: action) }
        }
    }

    /// The setup modal for one runnable; its launch step runs `action` (the button the user pressed).
    func openSetup(for r: Runnable, then action: @escaping () -> Void) {
        guard let p = owner(r) else { return }
        setupFocus[p.id] = SetupFocus(runnable: r.id, launch: action)
        prepare(p)
    }

    /// The runnable the open setup modal prepares (nil = the whole project, as for a new repo).
    func setupRunnable(_ p: Project) -> Runnable? {
        setupFocus[p.id].flatMap { f in p.runnables.first { $0.id == f.runnable } }
    }

    /// Last step of the setup modal: the held-back launch, else the project's usual start action.
    func launchAfterSetup(_ p: Project) {
        if let f = setupFocus.removeValue(forKey: p.id) { f.launch() } else { launchDefault(p) }
    }
}
