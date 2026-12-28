import SwiftUI

struct AndroidPanel: View {
    @Environment(Workspace.self) private var ws
    let runnable: Runnable
    @State private var tab = 0
    @State private var confirmInstall = false
    /// S33: destination picked in the «Compilar e instalar» menu, waiting for its confirmation.
    @State private var pendingInstall: Destination?
    @State private var confirmReinstall = false
    /// S46: «Ejecutar» found the app installed for another destination than the one picked in «Apunta a».
    @State private var pendingRun: Destination?

    private var appId: String { runnable.androidPackage ?? "" }
    private var launcher: String? {
        if case .android(_, let l, _) = runnable.kind { return l }
        return nil
    }
    /// S50 b: the device is remembered per project.
    private var projectPath: String { ws.owner(runnable)?.path ?? runnable.path }
    private var busyOrOffline: Bool { ws.devices.selected?.state != "device" || ws.jobs[runnable.id]?.running == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    DevicePicker(project: projectPath)
                    Spacer()
                    Text(appId).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    appState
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
                Text("Logcat de la app").tag(0)
                Text("Salientes").tag(2)
                if ws.jobs[runnable.id] != nil { Text("Actividad").tag(1) }
            }
            if tab == 1, let job = ws.jobs[runnable.id] {
                ActivityView(job: job)
            } else if tab == 2, let session = ws.logcat(for: runnable) {
                // S44: the app's own OkHttp log (HttpLoggingInterceptor) as one line per call with its full URL
                OutboundView(tailer: ws.stack.outboundTailer(for: session.logPath, logcat: true),
                             missingHint: String(localized: "Salen del log de OkHttp de la app (HttpLoggingInterceptor en nivel BODY)."))
                    .id(session.logPath + "#salientes")
            } else if let session = ws.logcat(for: runnable) {
                LogPane(tailer: ws.stack.tailer(for: session.logPath)).id(session.logPath)
            } else {
                ContentUnavailableView("Sin dispositivo", systemImage: "iphone.slash",
                                       description: Text("El logcat sale del dispositivo: conecta la pocket por USB (depuración USB activa) o abre un emulador."))
            }
        }
        .onChange(of: ws.jobs[runnable.id]?.id) { _, new in if new != nil { tab = 1 } }
        .task(id: ws.devices.online.map(\.serial)) { ws.devices.applyProject(projectPath) }
        .task(id: ws.devices.selectedSerial) {
            // S35: re-asked every 30 s while the panel is open (networks and servers come and go)
            while !Task.isCancelled {
                await ws.refreshDeviceReach(runnable)
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: ws.hasSignatureConflict(runnable)) { _, conflict in if conflict { confirmReinstall = true } }
        .confirmationDialog("¿Instalar \(runnable.name) en \(ws.devices.selected?.label ?? "")?", isPresented: $confirmInstall) {
            Button("Compilar e instalar") { let r = runnable; ws.whenReady(r) { [ws] in ws.withFreeDevice(r) { [ws] in ws.buildAndInstall(r) } } }
        } message: {
            Text("Se compila como está el código. Si alguien está usando la app en ese dispositivo, se cerrará al instalar. Los datos de la app se conservan.")
        }
        // S33: the destination comes from the menu (a dialog with many buttons hid some on macOS); this confirms it
        .confirmationDialog("¿Instalar \(runnable.name) para «\(pendingInstall?.name ?? "")» en \(ws.devices.selected?.label ?? "")?",
                            isPresented: Binding(get: { pendingInstall != nil }, set: { if !$0 { pendingInstall = nil } })) {
            Button("Compilar e instalar para \(pendingInstall?.name ?? "")") { if let d = pendingInstall { let r = runnable; ws.whenReady(r) { [ws] in ws.withFreeDevice(r) { [ws] in ws.buildAndInstall(r, destination: d) } } } }
        } message: {
            let unreachable = pendingInstall.flatMap { ws.devices.reaches($0) } == false
            Text("La app instalada apuntará a \(pendingInstall?.value(.devServer) ?? pendingInstall?.name ?? "") (el código apunta a \(ws.codeDestination(runnable)?.name ?? String(localized: "valores propios"))). Si alguien está usando la app en ese dispositivo, se cerrará al instalar. Los datos de la app se conservan.")
                + Text(unreachable ? String(localized: "\n\nOjo: ahora mismo el dispositivo no recibe respuesta de esa dirección; la app no podrá conectar hasta que esté en la misma red.") : "")
        }
        .confirmationDialog("¿Instalar \(runnable.name) para «\(pendingRun?.name ?? "")» y abrirla en \(ws.devices.selected?.label ?? "")?",
                            isPresented: Binding(get: { pendingRun != nil }, set: { if !$0 { pendingRun = nil } })) {
            Button("Compilar, instalar y abrir") { if let d = pendingRun { ws.buildAndInstall(runnable, thenOpen: true, destination: d) } }
            Button("Abrir la instalada") { ws.openApp(runnable) }
        } message: {
            let installed = ws.devices.selectedSerial.flatMap { ws.installedDestination(runnable, serial: $0) }?.name ?? String(localized: "otros valores")
            Text("«Apunta a» dice \(pendingRun?.name ?? ""), pero la app instalada apunta a \(installed). Si alguien está usando la app en ese dispositivo, se cerrará al instalar. Los datos de la app se conservan.")
        }
        .confirmationDialog("La app de \(ws.devices.selected?.label ?? "") está firmada con otra llave", isPresented: $confirmReinstall) {
            Button("Respaldar, desinstalar e instalar", role: .destructive) { ws.reinstallReplacingForeignApp(runnable) }
        } message: {
            Text("Se instaló desde otra máquina, así que Android no deja actualizarla con tu compilación. Hay que desinstalarla: se borran sus datos en ese dispositivo (sesión y datos sin sincronizar). Antes se guarda una copia en \(Workspace.deviceBackupDir).")
        }
    }

    private var runHelp: String {
        if let d = ws.runDestination(runnable) {
            return String(localized: "Abre la app apuntando a \(d.name) (lo elegido en «Apunta a»); si la instalada apunta a otro destino, la compila e instala primero")
        }
        return String(localized: "Abre la app en el dispositivo; si no está instalada, la compila e instala primero")
    }

    @ViewBuilder private var actions: some View {
        Button {
            let r = runnable
            ws.whenReady(r) { [ws] in ws.withFreeDevice(r) { [ws] in ws.runAndroid(r) { pendingRun = $0 } } }
        } label: { Label("Ejecutar", systemImage: "play.fill") }
            .disabled(busyOrOffline)
            .help(runHelp)
        let choices = ws.installChoices(runnable)
        if choices.isEmpty {
            Button { confirmInstall = true } label: { Label("Compilar e instalar", systemImage: "hammer.fill") }
                .disabled(busyOrOffline)
        } else {
            // S31/S33: one entry per destination (the last used first), built with its -P flags like «Compilar para…»
            Menu {
                ForEach(choices) { d in
                    // S35: what the device answers, asked from the device itself
                    switch ws.devices.reaches(d) {
                    case true?: Button { pendingInstall = d } label: { Label("Para \(d.name) · responde", systemImage: "checkmark.circle") }
                    case false?: Button { pendingInstall = d } label: { Label("Para \(d.name) · no responde desde \(ws.devices.selected?.model ?? "")", systemImage: "exclamationmark.triangle") }
                    case nil: Button("Para \(d.name)") { pendingInstall = d }
                    }
                }
            } label: { Label("Compilar e instalar", systemImage: "hammer.fill") }
            .fixedSize()
            .disabled(busyOrOffline)
            .help("Elige a qué servidor apuntará la app instalada")
        }
        if ws.hasSignatureConflict(runnable) {
            Button(role: .destructive) { confirmReinstall = true } label: { Label("Reinstalar", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(busyOrOffline)
                .help("La app del dispositivo tiene otra firma: respalda sus datos, la desinstala e instala tu compilación")
        }
        Button(role: .destructive) { ws.stopApp(runnable) } label: { Label("Detener app", systemImage: "stop.fill") }
            .disabled(ws.devices.appPids[runnable.id] == nil)
        if let launcher {
            Menu {
                Button("Levantar emulador e instalar (\((launcher as NSString).lastPathComponent))") {
                    ws.runLauncher(runnable, script: launcher, env: ["NO_MONITOR": "1"])
                }
                Button("Detener emulador (--exit)") { ws.runLauncher(runnable, script: launcher, args: ["--exit"]) }
            } label: { Label("Emulador", systemImage: "iphone.gen3") }
            .fixedSize()
        }
    }

    private var appState: some View {
        HStack(spacing: 6) {
            let pid = ws.devices.appPids[runnable.id]
            Circle().fill(pid == nil ? Color.gray : Color.green).frame(width: 8, height: 8)
            Text(pid.map { String(localized: "App abierta en el dispositivo · pid \(String($0))") } ?? String(localized: "App cerrada en el dispositivo"))
        }
    }
}
