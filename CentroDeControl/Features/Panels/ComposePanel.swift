import SwiftUI

struct ComposePanel: View {
    @Environment(Workspace.self) private var ws
    let runnable: Runnable
    @State private var tab = 0
    @State private var confirmDown = false

    private var file: String {
        if case .compose(let f) = runnable.kind { return f }
        return ""
    }
    private var running: Bool { ws.composeRunning?.contains(file) == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(running ? Color.green : Color.gray).frame(width: 8, height: 8)
                Text(ws.composeRunning == nil ? "Docker Desktop no está corriendo" : running ? "Contenedores arriba" : "Detenido")
                Text((file as NSString).lastPathComponent).font(.callout.monospaced()).foregroundStyle(.secondary)
                Spacer()
                actions
            }
            .disabled(ws.jobs[runnable.id]?.running == true)
            .padding(12)
            Divider()
            PanelTabs(selection: $tab) {
                Text("Logs de los contenedores").tag(0)
                if ws.jobs[runnable.id] != nil { Text("Actividad").tag(1) }
            }
            if tab == 1, let job = ws.jobs[runnable.id] {
                ActivityView(job: job)
            } else {
                LogPane(tailer: ws.tailer(for: Compose.logPath(runnable)),
                        missingHint: String(localized: "Levanta el stack desde aquí y los logs de todos sus contenedores aparecerán en esta vista."))
                    .id(Compose.logPath(runnable))
            }
        }
        .onAppear { if running { Compose.followLogs(runnable) } }
        .onChange(of: running) { _, up in if up { Compose.followLogs(runnable) } }
        .onChange(of: ws.jobs[runnable.id]?.id) { _, new in if new != nil { tab = 1 } }
        .confirmationDialog("¿Detener el stack \(runnable.name)?", isPresented: $confirmDown) {
            Button("docker compose down", role: .destructive) {
                ws.runJob(runnable, title: "docker compose down", command: Compose.command(file, "down"))
            }
        } message: {
            Text("Se detienen y eliminan los contenedores. Los volúmenes (datos) se conservan.")
        }
    }

    @ViewBuilder private var actions: some View {
        if ws.composeRunning == nil {
            Button { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Docker.app")) } label: {
                Label("Abrir Docker Desktop", systemImage: "shippingbox")
            }
        } else if running {
            Button {
                ws.runJob(runnable, title: "docker compose restart", command: Compose.command(file, "restart"))
            } label: { Label("Reiniciar", systemImage: "arrow.clockwise") }
            Button(role: .destructive) { confirmDown = true } label: { Label("Detener", systemImage: "stop.fill") }
        } else {
            Button {
                let r = runnable, f = file
                ws.whenReady(r) { [ws] in ws.runJob(r, title: "docker compose up -d", command: Compose.command(f, "up -d")) }
            } label: { Label("Levantar", systemImage: "play.fill") }
        }
    }
}
