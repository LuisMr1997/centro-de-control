import SwiftUI

/// Opens the project in its editor (the one in Settings, or the best fit); the arrow lists every installed one.
struct EditorButton: View {
    @Environment(Workspace.self) private var ws
    let project: Project

    var body: some View {
        let tools = ws.tools
        let current = tools.editor(for: project)
        Menu {
            ForEach(tools.editors) { e in
                Button { tools.openInEditor(project.path, with: e) } label: {
                    Label(e.name, systemImage: e.bundleID == current?.bundleID ? "checkmark" : "app")
                }
            }
            if tools.editors.isEmpty { Text("No encontré editores instalados") }
            Divider()
            SettingsLink { Text("Elegir editor predeterminado…") }
        } label: {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
        } primaryAction: {
            tools.openInEditor(project.path, with: current)
        }
        .menuIndicator(.visible)
        .fixedSize()
        .help("Abrir en \(current?.name ?? String(localized: "el editor")) · la flecha muestra los editores instalados")
    }
}
