import SwiftUI

struct ServiceDetail: View {
    @Environment(StackModel.self) private var model
    @Environment(Workspace.self) private var ws
    let service: ServiceInfo
    @State private var source = LogSource.server
    /// «Otra URL…» of the «Apunta a» menu (S43): which key is being typed, and the text.
    @State private var customKey: StackPointing.Key?
    @State private var customURL = ""
    /// S44: inside «Peticiones HTTP», what the service receives or the calls it makes to other services.
    @State private var outgoing = false

    enum LogSource: String, CaseIterable, Identifiable {
        case server = "Servidor (catalina.out)"
        case requests = "Peticiones HTTP"
        case artifact = "Compilado"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .server: String(localized: "Servidor (catalina.out)")
            case .requests: String(localized: "Peticiones HTTP")
            case .artifact: String(localized: "Compilado (war)")
            }
        }
    }

    var body: some View {
        let report = ws.stackWarReport(service)
        VStack(alignment: .leading, spacing: 0) {
            header(report).padding(12)
            Divider()
            PanelTabs(selection: $source) {
                ForEach(LogSource.allCases) { Text($0.title).tag($0) }
            }
            if source == .requests, let out = service.outboundLog {
                Picker("", selection: $outgoing) {
                    Text("Entrantes (las que recibe)").tag(false)
                    Text("Salientes (las que hace a otros servicios)").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .padding(.horizontal, 12).padding(.top, 8)
                if outgoing {
                    OutboundView(tailer: model.outboundTailer(for: out),
                                 missingHint: String(localized: "Recarga \(service.name) para empezar a registrar sus llamadas salientes (URL, cabeceras y bodies)."))
                        .id(out + "#salientes")
                }
            }
            if source == .requests, service.outboundLog != nil, outgoing {
                EmptyView()
            } else if source == .artifact {
                StackWarView(report: report, kept: ws.stackProject(for: service.identity.group).flatMap { ws.destinations.profile($0.path)?.compiled } ?? [], service: service.key)
            } else if let path = logPath {
                LogPane(tailer: model.tailer(for: path)).id(path)
            } else {
                ContentUnavailableView("Sin peticiones todavía", systemImage: "arrow.left.arrow.right",
                                       description: Text("Tomcat crea el access log con la primera petición del día."))
            }
        }
        .task(id: service.key) {
            if LaunchHooks.showArtifacts { source = .artifact }
            if LaunchHooks.showOutbound { source = .requests; outgoing = true }
            while !Task.isCancelled {
                await ws.refreshStackArtifacts()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// The mobile backend behind the pocket proxy: its log has every request with bodies.
    private var logPath: String? {
        switch source {
        case .server: return service.log
        case .artifact: return nil
        case .requests:
            if service.identity.role == .mobile, let d = model.snapshot?.deps, d.proxyUp { return d.requestsLog }
            return service.accessLog.isEmpty ? nil : service.accessLog
        }
    }

    private func header(_ report: StackWarReport) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle().fill(service.tint).frame(width: 10, height: 10)
                    Text(service.name).font(.title2.bold())
                    StateBadge(state: service.state, activity: model.activity(for: service.key))
                }
                HStack(spacing: 14) {
                    Link(service.url.absoluteString, destination: service.url)
                    if service.identity.role == .mobile {
                        Link("Swagger", destination: service.url.appendingPathComponent("swagger-ui.html"))
                    }
                }
                .font(.callout)
                // the JPDA debug port is not HTTP: plain text, no link
                // S34: label and value in their own columns, so every value starts on the same edge
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                    GridRow { info("Debug", "localhost:\(String(service.debugPort)) (JPDA)"); info("PID", service.pid.map(String.init)) }
                    GridRow { info("RAM", model.memoryText(service.key)); info("Arriba hace", model.uptimeText(service.key)) }
                    GridRow { info("Errores", String(service.errors)); info("BD", model.snapshot?.db) }
                    GridRow { info("War", warSummary(report)); info("Compilado para", StackArtifacts.label(report.builtFor)) }
                    if let p = service.apunta {
                        GridRow {
                            Text("Apunta a").foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.leading)
                            pointingMenu(p).gridCellColumns(3)
                        }
                    }
                }
                .font(.callout)
                // one line, so the log keeps its room; the full list lives in "Compilado (war)"
                if let first = report.warnings.first {
                    Button { source = .artifact } label: {
                        HStack(spacing: 4) {
                            Label(first, systemImage: "exclamationmark.triangle.fill").lineLimit(1).truncationMode(.tail)
                            if report.warnings.count > 1 {
                                Text("^[\(report.warnings.count - 1) aviso más](inflect: true)").fixedSize()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .help(report.warnings.joined(separator: "\n\n"))
                }
            }
            Spacer()
            actions
        }
    }

    private var actions: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                Button { model.start([service.key], build: true) } label: {
                    Label(service.state == .stopped ? "Levantar" : "Recargar", systemImage: "play.fill")
                }
                .help("Compila y (re)despliega solo este servicio")
                Button { model.start([service.key], build: false) } label: {
                    Label("Sin compilar", systemImage: "forward.fill")
                }
                .help("Redespliega el war ya compilado")
                Button(role: .destructive) { model.stop([service.key]) } label: {
                    Label("Detener", systemImage: "stop.fill")
                }
                .disabled(service.state == .stopped)
            }
            .disabled(model.isBusy)
            if model.isBusy {
                Text("Hay una acción en curso (ver Actividad)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// The pointed service as the launcher names it ("name (url.erp.rest)" in the menu).
    private func pointedName(_ key: StackPointing.Key) -> String {
        model.service(role: key == .rest ? .backend : .notifications)?.name ?? key.role.label
    }

    /// S43: «Apunta a» of this service (url.erp.rest / url.erp.notificacion), kept by the launcher (apunta-set) and
    /// written into its war on every local build; choosing while it runs rebuilds and redeploys only this service.
    private func pointingMenu(_ p: ServicePointing) -> some View {
        let destinations = ws.stackProject(for: service.identity.group)
            .flatMap { ws.destinations.profile($0.path)?.destinations.filter(\.isConfirmed) } ?? []
        let summary = (p.notif.isEmpty ? [.rest] : StackPointing.Key.allCases).map { "\(pointedName($0)): \(p.label($0))" }.joined(separator: " · ")
        return Menu {
            ForEach(StackPointing.Key.allCases, id: \.self) { key in
                Section(pointedName(key) + " (\(key.property))") {
                    ForEach(StackPointing.options(key, current: p, destinations: destinations)) { o in
                        Button { model.point(service, key, to: o.value) } label: {
                            if o.selected { Label(o.title, systemImage: "checkmark") } else { Text(verbatim: o.title) }
                        }
                        .disabled(o.selected)
                    }
                    Button("Otra URL…") { customURL = p.value(key); customKey = key }
                }
            }
            Divider()
            Text(service.state == .stopped ? "Se aplica al levantar \(service.name)" : "Recompila y redespliega solo \(service.name)")
        } label: {
            Text(verbatim: summary).lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(model.isBusy)
        .help("A dónde llama \(service.name) al levantarlo en esta Mac (docs_lm/apunta.env)")
        .alert("URL de \(pointedName(customKey ?? .rest))", isPresented: Binding(
            get: { customKey != nil }, set: { if !$0 { customKey = nil } })) {
            TextField("http://host:puerto/contexto", text: $customURL)
            Button("Apuntar") {
                let url = customURL.trimmingCharacters(in: .whitespaces)
                if let key = customKey, StackPointing.isValid(url) { model.point(service, key, to: url) }
                customKey = nil
            }
            Button("Cancelar", role: .cancel) { customKey = nil }
        } message: {
            Text("Por ejemplo http://192.168.1.10:8081/erp-back")
        }
    }

    /// "api-dev.war · Actualizado hace 25 min" (date and time in "Compilado (war)")
    private func warSummary(_ r: StackWarReport) -> String {
        guard let t = r.target else { return r.loading ? String(localized: "leyendo…") : String(localized: "sin compilar") }
        return "\(t.name) · \(t.change.label) \(t.modified.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))"
    }

    /// Two grid cells: the label (secondary, trailing gap) and the value; empty values show «—».
    @ViewBuilder private func info(_ k: LocalizedStringKey, _ v: String?) -> some View {
        Text(k).foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.leading)
        let value = v.flatMap { $0.isEmpty || $0 == "-" ? nil : $0 } ?? "—"
        Text(verbatim: value).textSelection(.enabled).monospacedDigit().lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, 16)
    }
}
