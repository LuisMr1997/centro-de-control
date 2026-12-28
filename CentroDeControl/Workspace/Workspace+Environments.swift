import Foundation

/// Environment and selection changes made from the UI.
extension Workspace {
    /// Creates <environments folder>/<name> and selects it. Returns an error text for the UI, nil when it worked.
    func createEnvironment(_ raw: String) async -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !name.isEmpty else { return String(localized: "Escribe un nombre.") }
        guard !name.contains("/"), !name.hasPrefix(".") else { return String(localized: "El nombre no puede tener «/» ni empezar con punto.") }
        let path = envHome + "/" + name
        guard !FileManager.default.fileExists(atPath: path) else { return String(localized: "Ya existe una carpeta \(name) en \(envHome).") }
        do {
            // the environments folder itself may not exist yet (~/Developer on a new Mac)
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        } catch {
            return String(localized: "No pude crear la carpeta: \(error.localizedDescription)")
        }
        await rescan()
        selectedEnv = path
        return nil
    }

    /// Shows a project: switches to its environment if needed and selects it.
    func reveal(project id: String) {
        guard let p = project(id) else { return }
        if let e = selectedEnv, e != p.env { selectedEnv = p.env }
        search = ""
        selectedProject = id
    }
}
