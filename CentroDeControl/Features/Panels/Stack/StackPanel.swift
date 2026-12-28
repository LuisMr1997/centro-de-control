import SwiftUI

/// Panel of one ERP project (levantar-local.sh): only its services, dependencies, logs and the last action.
/// The main stack and the mobile backend are separate projects: nothing here touches the other group.
struct StackPanel: View {
    @Environment(StackModel.self) private var model
    @Environment(Workspace.self) private var ws
    let group: StackGroup
    @State private var confirmStopAll = false

    private var services: [ServiceInfo] { model.services(of: group) }
    private var keys: [String] { services.map(\.key) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                sidebar
                footer
            }
            .frame(width: 290)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .confirmationDialog("¿Detener \(group.title)?", isPresented: $confirmStopAll) {
            Button("Detener \(group.title)", role: .destructive) { model.stopAll([group]) }
        } message: {
            Text(group == .main ? "Se detienen \((services.map(\.name) + ["Mailpit"]).formatted(.list(type: .and))). ERP MOVIL no se toca."
                               : "Se detienen \(services.map(\.name).formatted(.list(type: .and))) y el proxy de la pocket. ERP no se toca.")
        }
        .onAppear(perform: keepSelectionInGroup)
        .onChange(of: model.services) { keepSelectionInGroup() }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Button { model.start(keys, build: true) } label: {
                Label("Levantar \(group.title)", systemImage: "play.fill")
            }
            .help("Compila y levanta solo los servicios de \(group.title)")
            Button { model.start(keys, build: false) } label: {
                Image(systemName: "forward.fill")
            }
            .help("Redespliega los servicios de \(group.title) con los war ya compilados")
            Button(role: .destructive) { confirmStopAll = true } label: { Image(systemName: "stop.fill") }
                .help("Detiene los servicios de \(group.title)")
            Spacer()
            if model.isBusy { ProgressView().controlSize(.small) }
        }
        .disabled(model.isBusy || services.isEmpty)
        .padding(8)
    }

    private var sidebar: some View {
        @Bindable var model = model
        return List(selection: $model.selection) {
            Section("Servicios") {
                ForEach(services) { s in
                    ServiceRow(service: s)
                        .tag(Selection.service(s.key))
                        .contextMenu { ServiceActions(service: s) }
                }
            }
            if group == .main {
                Section("Tareas") {
                    Label("Tareas programadas", systemImage: "calendar.badge.clock").tag(Selection.tasks)
                }
            }
            if let d = model.snapshot?.deps {
                Section("Dependencias") {
                    DependencyRow(name: "Oracle", detail: "\(d.oracleHost):\(d.oraclePort) · \(model.snapshot?.db ?? "")", up: model.oracleUp)
                    DependencyRow(name: "Mongo", detail: "\(d.mongoHost):27017", up: model.mongoUp)
                    if group == .main {
                        DependencyRow(name: "Mailpit", detail: "localhost:\(d.mailUI)", up: model.mailUp,
                                      url: URL(string: "http://localhost:\(d.mailUI)"))
                    } else {
                        let mobile = model.service(role: .mobile)
                        DependencyRow(name: "Proxy pocket", detail: ":\(d.proxyPort)" + (mobile.map { " → " + $0.name } ?? ""), up: d.proxyUp,
                                      url: URL(string: "http://localhost:\(d.proxyPort)/" + (mobile.map { $0.context + "/" } ?? "")))
                    }
                }
                Section("Otros logs") {
                    // each project compiles in its own Maven run (levantar-local.sh build_run)
                    let buildLog = group == .main ? d.buildLog
                        : d.mobileBuildLog ?? (d.buildLog as NSString).deletingLastPathComponent + "/build-movil.log"
                    Label("Compilación (Maven)", systemImage: "hammer").tag(Selection.file(title: String(localized: "Compilación \(group.title) (Maven)"), path: buildLog))
                    if group == .main {
                        Label("Mailpit", systemImage: "envelope").tag(Selection.file(title: "Mailpit", path: d.mailLog))
                    } else {
                        Label("Peticiones pocket", systemImage: "iphone").tag(Selection.file(title: String(localized: "Peticiones pocket (proxy)"), path: d.requestsLog))
                    }
                }
            }
            if let job = model.job {
                Section("Actividad") {
                    JobRow(job: job).tag(Selection.activity)
                }
            }
        }
    }

    /// The selection is shared by both panels: never show the other project's service here.
    private func keepSelectionInGroup() {
        if case .service(let k)? = model.selection, !services.contains(where: { $0.key == k }), let first = services.first {
            model.selection = .service(first.key)
        }
        if model.selection == .tasks, group != .main, let first = services.first {
            model.selection = .service(first.key)
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .service(let key):
            if let s = model.service(key) { ServiceDetail(service: s) }
            else { placeholder }
        case .file(let title, let path):
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.title3.bold()).padding([.horizontal, .top], 12).padding(.bottom, 6)
                LogPane(tailer: model.tailer(for: path))
            }
        case .activity:
            if let job = model.job { ActivityView(job: job) } else { placeholder }
        case .tasks:
            if group == .main, model.scriptExists {
                TasksView(store: ws.tasks.stackStore(script: model.scriptPath), project: ws.stackProject)
            } else { placeholder }
        case nil:
            placeholder
        }
    }

    private var placeholder: some View {
        ContentUnavailableView(model.lastError == nil ? "Elige un servicio" : "Sin estado",
                               systemImage: "server.rack",
                               description: Text(model.lastError ?? String(localized: "Selecciona un servicio de la lista.")))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let err = model.lastError {
                Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            } else if let t = model.lastRefresh {
                Text("Actualizado \(t.formatted(date: .omitted, time: .standard))")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
    }
}
