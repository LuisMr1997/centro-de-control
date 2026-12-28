import SwiftUI

/// S48: panel of a multi-service start script (run-services.sh…): pick the services, start them headless through the
/// script, see each one's log, stop them. Same layout as the ERP panel (services on the left, detail on the right).
struct ServicesLauncherPanel: View {
    @Environment(Workspace.self) private var ws
    let runnable: Runnable
    let catalog: LauncherCatalog
    @State private var picked: Set<String> = []
    @State private var selected: String?
    @State private var tab = 0
    @State private var confirmStop = false

    private var states: [String: ServiceRunState] { ws.serviceStates[runnable.id] ?? [:] }
    private var mandatory: Set<String> { Set(catalog.mandatory ?? []) }
    private var active: [String] { catalog.services.map(\.name).filter { states[$0]?.isActive == true } }
    private var job: Job? { ws.jobs[runnable.id] }
    private var scriptName: String { ((catalog.script ?? runnable.path) as NSString).lastPathComponent }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                list
            }
            .frame(width: 290)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if picked.isEmpty { picked = Set(ws.serviceSelection(runnable)) }
            if selected == nil { selected = active.first ?? catalog.services.first?.name }
        }
        .confirmationDialog("¿Detener los servicios de \(runnable.name)?", isPresented: $confirmStop) {
            Button("Detener ^[\(active.count) servicio](inflect: true)", role: .destructive) { ws.stopServices(runnable) }
        } message: {
            Text(active.joined(separator: ", "))
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Button {
                let names = ServiceLauncher.ordered(Array(picked), catalog)
                ws.whenReady(runnable) { [ws, runnable] in ws.startServices(runnable, names) }
            } label: {
                Label("Levantar selección", systemImage: "play.fill")
            }
            .help("Levanta los servicios marcados con \(scriptName), en su orden y sin abrir ventanas")
            .disabled(job?.running == true || picked.isEmpty)
            Button(role: .destructive) { confirmStop = true } label: { Image(systemName: "stop.fill") }
                .help("Detiene los servicios que están corriendo")
                .disabled(active.isEmpty)
            Spacer()
            if job?.running == true { ProgressView().controlSize(.small) }
        }
        .padding(8)
    }

    private var list: some View {
        List(selection: $selected) {
            Section("Servicios") {
                ForEach(catalog.services) { s in
                    row(s).tag(s.name)
                }
            }
            if let job {
                Section("Actividad") {
                    JobRow(job: job).tag("#actividad")
                }
            }
        }
    }

    private func row(_ s: LauncherCatalog.Service) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { picked.contains(s.name) || mandatory.contains(s.name) },
                set: { on in
                    if on { picked.insert(s.name) } else { picked.remove(s.name) }
                    ws.setServiceSelection(runnable, Array(picked))
                }))
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(mandatory.contains(s.name))
                .help(mandatory.contains(s.name) ? String(localized: "Obligatorio: el script siempre lo levanta") : String(localized: "Levantarlo con «Levantar selección»"))
            VStack(alignment: .leading, spacing: 1) {
                Text(s.name).fontWeight(.medium)
                if let port = s.port {
                    Link(":" + String(port), destination: URL(string: "http://localhost:" + String(port))!).font(.caption)
                }
            }
            Spacer()
            badge(states[s.name] ?? .stopped)
        }
        .padding(.vertical, 2)
    }

    private func badge(_ st: ServiceRunState) -> some View {
        let (color, label): (Color, String) = switch st {
        case .stopped: (.gray, String(localized: "Detenido"))
        case .starting: (.yellow, String(localized: "Arrancando"))
        case .running: (.green, String(localized: "Corriendo"))
        }
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption)
        }
        .foregroundStyle(st == .stopped ? .secondary : .primary)
    }

    @ViewBuilder private var detail: some View {
        if selected == "#actividad", let job {
            ActivityView(job: job)
        } else if let name = selected, let s = catalog.services.first(where: { $0.name == name }) {
            serviceDetail(s)
        } else {
            ContentUnavailableView("Elige un servicio", systemImage: "server.rack",
                                   description: Text("Selecciona un servicio de la lista."))
        }
    }

    private func serviceDetail(_ s: LauncherCatalog.Service) -> some View {
        let st = states[s.name] ?? .stopped
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(s.name).font(.title3.bold())
                badge(st)
                if case .running(let pids, let ports) = st {
                    ForEach(ports, id: \.self) { port in
                        Link(":" + String(port), destination: URL(string: "http://localhost:" + String(port))!)
                    }
                    Text(verbatim: "pid " + String(pids.first ?? 0)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if st.isActive {
                    Button(role: .destructive) { ws.stopServices(runnable, [s.name]) } label: { Label("Detener", systemImage: "stop.fill") }
                } else {
                    Button {
                        ws.whenReady(runnable) { [ws, runnable] in ws.startServices(runnable, [s.name]) }
                    } label: { Label("Levantar", systemImage: "play.fill") }
                    .disabled(job?.running == true)
                    .help("Levanta este servicio (y los obligatorios) con \(scriptName)")
                }
            }
            .padding(12)
            Divider()
            PanelTabs(selection: $tab) {
                Text("Log").tag(0)
                if s.buildLog != nil { Text("Compilación").tag(1) }
            }
            let path = tab == 1 ? (s.buildLog ?? s.log) : s.log
            LogPane(tailer: ws.tailer(for: path),
                    missingHint: String(localized: "Levántalo desde aquí y su salida aparecerá en esta vista."))
                .id(path)
        }
    }
}
