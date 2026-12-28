import SwiftUI

struct MenuBarContent: View {
    @Environment(Workspace.self) private var ws
    @Environment(StackModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if ws.running.isEmpty {
            Text("Nada corriendo")
        } else {
            Section("En ejecución") {
                ForEach(ws.running) { p in
                    Button("🟢 \(p.name)") { show(p) }
                }
            }
        }
        // the main stack and the mobile backend are separate projects, each with its own menu
        ForEach([StackGroup.main, .movil], id: \.self) { g in
            let services = model.services(of: g)
            if !services.isEmpty {
                Menu("\(g.title) local") {
                    ForEach(services) { s in
                        Menu("\(model.isBeingChanged(s.key) || s.state == .starting ? "🟡" : s.state == .up ? "🟢" : s.state == .error ? "🔴" : "⚪️") \(s.name)  :\(s.port)") {
                            ServiceActions(service: s)
                        }
                    }
                    Divider()
                    Button("Levantar \(g.title)") { model.start(services.map(\.key), build: true) }.disabled(model.isBusy)
                    Text("Detener: desde la ventana (pide confirmación)")
                }
            }
        }
        Section("Recientes") {
            ForEach(ws.recent.prefix(6)) { p in Button(p.name) { show(p) } }
        }
        Divider()
        Button("Abrir Centro de Control") { open() }
        Button("Salir (lo que levantaste sigue corriendo)") { NSApp.terminate(nil) }
    }

    private func show(_ p: Project) {
        ws.selectedProject = p.id
        open()
    }

    private func open() {
        openWindow(id: "main")
        NSApp.activate()
    }
}
