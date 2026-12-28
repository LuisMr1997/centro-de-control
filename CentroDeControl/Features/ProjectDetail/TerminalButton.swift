import SwiftUI

/// Opens the project in the chosen terminal; the arrow lists "libre" plus every agent CLI installed.
struct TerminalButton: View {
    @Environment(Workspace.self) private var ws
    let path: String

    var body: some View {
        let tools = ws.tools
        Menu {
            Section("Abrir en \(tools.terminal?.name ?? String(localized: "la terminal"))") {
                Button { tools.open(path, agent: nil) } label: {
                    Label("Libre (solo la terminal)", systemImage: tools.agent == nil ? "checkmark" : "terminal")
                }
                ForEach(tools.agents) { a in
                    Button { tools.open(path, agent: a) } label: {
                        Label(a.name, systemImage: tools.defaultAgent == a.command ? "checkmark" : "sparkles")
                    }
                    .disabled(tools.terminal?.runsCommands == false)
                }
                if tools.detecting { Text("Buscando agentes instalados…") }
            }
            if tools.terminals.count > 1 {
                Section("Otra terminal (libre)") {
                    ForEach(tools.terminals.filter { $0.bundleID != tools.terminal?.bundleID }) { t in
                        Button(t.name) { tools.open(path, agent: nil, in: t) }
                    }
                }
            }
            Divider()
            SettingsLink { Text("Elegir terminal y agente predeterminados…") }
        } label: {
            Image(systemName: "terminal")
        } primaryAction: {
            tools.open(path, agent: tools.agent)
        }
        .menuIndicator(.visible)
        .fixedSize()
        .help(tools.agent.map { String(localized: "Abrir en \(tools.terminal?.name ?? String(localized: "la terminal")) con \($0.name) · la flecha muestra las opciones") }
              ?? String(localized: "Abrir en \(tools.terminal?.name ?? String(localized: "la terminal")) · la flecha muestra las opciones"))
    }
}
