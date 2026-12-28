import SwiftUI

/// Header stop: pick which running projects to stop (with "Todos"), then confirm.
struct EnvStopButton: View {
    @Environment(Workspace.self) private var ws
    @State private var open = false

    var body: some View {
        let running = ws.envProjects.filter(ws.isRunning)
        Button { open = true } label: {
            Label("Detener", systemImage: "stop.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(running.isEmpty ? Color.secondary : Color.red)
        }
        .disabled(running.isEmpty)
        .help(running.isEmpty ? "No hay nada levantado en \(ws.envLabel)"
                              : "Elegir qué detener de lo levantado en \(ws.envLabel)")
        .opensForScreenshot("--show-stop", after: 8, isPresented: $open)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            StopPicker(running: running, close: { open = false }).environment(ws)
        }
    }
}
