import AppKit

/// S39: the items ⌘K offers and what each one does. Destructive or device actions are not here: they keep their
/// confirmation in their own panel.
extension Workspace {
    func paletteItems() -> [PaletteItem] {
        let ordered = running + pinnedProjects + projectsByActivity
        var seen = Set<String>()
        var items: [PaletteItem] = []
        for p in ordered where seen.insert(p.id).inserted {
            let tech = p.tech?.name ?? ""
            let env = (p.env as NSString).lastPathComponent
            let detail = [tech, env, p.branch ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            items.append(PaletteItem(project: p.id, projectName: p.name, action: .open, title: p.name, detail: detail))
            if destinations.profile(p.path)?.hasAnything == true || p.runnables.contains(where: { if case .android = $0.kind { true } else { false } }) {
                items.append(PaletteItem(project: p.id, projectName: p.name, action: .compileFor,
                                         title: String(localized: "Compilar para… \(p.name)"), detail: detail))
            }
            if !p.runnables.isEmpty {
                items.append(PaletteItem(project: p.id, projectName: p.name, action: .prepare,
                                         title: String(localized: "Preparar \(p.name)"), detail: detail))
            }
            items.append(PaletteItem(project: p.id, projectName: p.name, action: .finder,
                                     title: String(localized: "Abrir \(p.name) en Finder"), detail: detail))
            items.append(PaletteItem(project: p.id, projectName: p.name, action: .pin,
                                     title: pinned.contains(p.id) ? String(localized: "Quitar \(p.name) de fijados") : String(localized: "Fijar \(p.name)"),
                                     detail: detail))
        }
        return items
    }

    /// Every project of the environment (or all), most recent activity first.
    private var projectsByActivity: [Project] { envProjects.sorted { activity($0) > activity($1) } }

    func runPalette(_ item: PaletteItem) {
        guard let p = project(item.project) else { return }
        switch item.action {
        case .open:
            selectedProject = p.id
        case .compileFor:
            selectedProject = p.id
            paletteRequest = PaletteRequest(project: p.id, sheet: .compileFor)
        case .prepare:
            selectedProject = p.id
            prepare(p)
        case .finder:
            NSWorkspace.shared.open(URL(fileURLWithPath: p.path))
        case .pin:
            togglePin(p)
        }
    }
}

/// S39: a sheet ⌘K asked a project's header to open (the header owns its sheets).
struct PaletteRequest: Equatable {
    enum Sheet: Equatable {
        /// «Compilar para…» (or «Configurar destinos» first when the setup is not confirmed).
        case compileFor
    }

    let project: String
    let sheet: Sheet
}
