import SwiftUI

struct MobileJSPanel: View {
    @Environment(Workspace.self) private var ws
    let runnable: Runnable
    @State private var tab = 0

    private var launcher: String? {
        if case .mobileJS(_, _, let l) = runnable.kind { return l }
        return nil
    }
    private var state: RunState { ws.states[runnable.id] ?? .stopped }
    /// S50 b: the device is remembered per project.
    private var projectPath: String { ws.owner(runnable)?.path ?? runnable.path }
    /// The repo launcher writes Metro to .run-logs/metro.log; otherwise the app's own log.
    private var metroLog: String {
        launcher != nil ? runnable.path + "/.run-logs/metro.log" : ws.logPath(runnable)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    DevicePicker(project: projectPath)
                    Spacer()
                    if let pkg = runnable.androidPackage {
                        Text(pkg).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                HStack(spacing: 10) {
                    Text("Metro:").foregroundStyle(.secondary)
                    RunStateView(state: state, ownsLog: launcher != nil, end: state == .stopped ? ws.ended[runnable.id] : nil)
                    Divider().frame(height: 14)
                    let pid = ws.devices.appPids[runnable.id]
                    Circle().fill(pid == nil ? Color.gray : Color.green).frame(width: 8, height: 8)
                    Text(pid == nil ? "App cerrada" : "App abierta")
                    Spacer()
                    actions
                }
                if let note = ws.devices.choiceNotes[projectPath] {
                    // S50 e: where the app went and why
                    Label(note, systemImage: "arrow.triangle.swap").font(.callout).foregroundStyle(.secondary).lineLimit(1).help(note)
                }
            }
            .padding(12)
            Divider()
            PanelTabs(selection: $tab) {
                Text("Metro (JS)").tag(0)
                Text("Logcat de la app").tag(1)
                if ws.jobs[runnable.id] != nil { Text("Actividad").tag(2) }
            }
            switch tab {
            case 1:
                if let session = ws.logcat(for: runnable) {
                    LogPane(tailer: ws.stack.tailer(for: session.logPath)).id(session.logPath)
                } else {
                    ContentUnavailableView("Sin dispositivo", systemImage: "iphone.slash",
                                           description: Text("Conecta un teléfono por USB o abre un emulador."))
                }
            case 2:
                if let job = ws.jobs[runnable.id] { ActivityView(job: job) }
            default:
                LogPane(tailer: ws.stack.tailer(for: metroLog),
                        missingHint: String(localized: "Levanta Metro desde aquí y los console.log de la app aparecerán en esta vista."))
                    .id(metroLog)
            }
        }
        .onChange(of: ws.jobs[runnable.id]?.id) { _, new in if new != nil { tab = 2 } }
        .task(id: ws.devices.online.map(\.serial)) { ws.devices.applyProject(projectPath) }
    }

    @ViewBuilder private var actions: some View {
        if let launcher {
            launcherActions(launcher)
        } else {
            switch state {
            case .stopped:
                Button {
                    // S50 a: Metro starts at once; the device check (and an AVD boot, if needed) follows on its own
                    if let cmd = WebCommand.metro(for: runnable) { let r = runnable; ws.whenReady(r) { [ws] in ws.launchDetached(r, command: cmd); ws.withFreeDevice(r) {} } }
                } label: { Label("Levantar Metro", systemImage: "play.fill") }
            default:
                Button(role: .destructive) { ws.stop(runnable) } label: { Label("Detener Metro", systemImage: "stop.fill") }
            }
        }
        Button {
            let r = runnable
            if launcher == nil { ws.openMobileApp(r) } else { ws.withFreeDevice(r) { [ws] in ws.openApp(r) } }
        } label: { Label("Abrir app", systemImage: "arrow.up.forward.app") }
            .help("Abrir la app en el dispositivo").disabled(ws.devices.selectedSerial == nil)
        Button { ws.stopApp(runnable) } label: { Label("Cerrar app", systemImage: "xmark.app") }
            .help("Cerrar la app en el dispositivo").disabled(ws.devices.appPids[runnable.id] == nil)
        if let launcher { launcherMenu(launcher) }   // S34: secondary actions last
    }

    private func launcherMenu(_ launcher: String) -> some View {
        Menu {
            Button("Recompilar app nativa (--build)") {
                // S50 m1: same free-emulator check as «Ejecutar»; DEVICE is read after it
                let r = runnable
                ws.withFreeDevice(r) { [ws] in
                    let env = ws.devices.selectedSerial.map { ["NO_LOG_WINDOW": "1", "DEVICE": $0] } ?? ["NO_LOG_WINDOW": "1"]
                    ws.runLauncher(r, script: launcher, args: ["--build"], env: env)
                }
            }
            Button("Recargar la app (--reload)") { ws.runLauncher(runnable, script: launcher, args: ["--reload"]) }
            Divider()
            Button("Detener todo (--exit)") { ws.runLauncher(runnable, script: launcher, args: ["--exit"]) }
        } label: { Label("Más", systemImage: "ellipsis.circle") }
        .fixedSize()
        .help("Recompilar, recargar o detener todo con el launcher del repo")
    }

    /// Everything through the repo's docs_lm/run.sh: it owns Metro, the dev client and the emulator.
    @ViewBuilder private func launcherActions(_ launcher: String) -> some View {
        let busy = ws.jobs[runnable.id]?.running == true
        if state.isRunning {
            Button { ws.runLauncher(runnable, script: launcher, args: ["--reload"]) } label: { Label("Recargar", systemImage: "arrow.clockwise") }
                .disabled(busy).help("Reinicia la app con el JS actual de Metro (run.sh --reload)")
            Button(role: .destructive) { ws.runLauncher(runnable, script: launcher, args: ["--exit"]) } label: { Label("Detener", systemImage: "stop.fill") }
                .disabled(busy).help("Detiene Metro, la app y el emulador que levantó el script (run.sh --exit)")
        } else {
            Button {
                let r = runnable
                ws.whenReady(r) { [ws] in
                    // S50 a: DEVICE is read after the free-emulator check, not when the button was drawn
                    ws.withFreeDevice(r) { [ws] in
                        let env = ws.devices.selectedSerial.map { ["NO_LOG_WINDOW": "1", "DEVICE": $0] } ?? ["NO_LOG_WINDOW": "1"]
                        ws.runLauncher(r, script: launcher, env: env)
                    }
                }
            } label: { Label("Ejecutar", systemImage: "play.fill") }
                .disabled(busy)
                .help("Usa el launcher del repo (docs_lm/run.sh): Metro y abre la app; instala el dev client solo si falta. Sin dispositivo levanta el emulador")
        }
    }
}
