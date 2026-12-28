import SwiftUI

/// "Tareas programadas": one table (Activa, Tarea, Programación, Última ejecución, Ejecutar ahora) with the
/// selected task's log below. ERP tasks toggle and run through the launcher; scanned projects only list.
struct TasksView: View {
    @Environment(Workspace.self) private var ws
    @Environment(StackModel.self) private var stack
    let store: ProjectTasks
    let project: Project?
    @State private var search = ""
    @State private var filter = Filter.all
    @State private var selected: ScheduledTask.ID?
    @State private var confirmApply = false
    @State private var confirmRun: ScheduledTask?

    enum Filter: Hashable, CaseIterable {
        case all, active, failed
        var title: String {
            switch self {
            case .all: String(localized: "Todas")
            case .active: String(localized: "Activas")
            case .failed: String(localized: "Con fallos")
            }
        }
    }

    private static let warning = String(localized: "Las tareas activas corren de verdad contra la base de desarrollo compartida.")

    private var isStack: Bool { store.kind == .stack }
    private var tareasState: ServiceState? { stack.service(role: .jobs)?.state }
    /// The jobs service as the launcher names it.
    private var serviceName: String { stack.service(role: .jobs)?.name ?? String(localized: "Servicio de tareas") }
    private var serviceUp: Bool { tareasState == .up }
    private var runnerUp: Bool { store.snapshot?.runner?.up == true }
    private var activeCount: Int { store.tasks.filter(store.isActive).count }
    private var failedCount: Int { store.tasks.filter { $0.lastRun?.status == .failed }.count }

    /// Active tasks first, so the ones that run are always on top.
    private var rows: [ScheduledTask] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.tasks
            .filter { t in
                switch filter {
                case .all: true
                case .active: store.isActive(t)
                case .failed: t.lastRun?.status == .failed
                }
            }
            .filter { t in
                q.isEmpty || [t.name, t.id, t.schedule.text].contains {
                    $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
            .sorted { a, b in
                let (x, y) = (store.isActive(a), store.isActive(b))
                return x != y ? x : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    var body: some View {
        VSplitView {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(12)
                Divider()
                toolbar.padding(.horizontal, 12).padding(.vertical, 8)
                table
            }
            .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
            logArea.frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: store.key) { await poll() }
        .onChange(of: tareasState) { Task { await store.refresh() } }
        .onChange(of: store.tasks.isEmpty) { selectFirstActive() }
        .onAppear { selectFirstActive() }
        .confirmationDialog("¿Aplicar y reiniciar tareas?", isPresented: $confirmApply) {
            Button("Aplicar y reiniciar") { apply() }
        } message: {
            Text(applyMessage)
        }
        .confirmationDialog("¿Ejecutar «\(confirmRun?.name ?? "")» ahora?",
                            isPresented: Binding(get: { confirmRun != nil }, set: { if !$0 { confirmRun = nil } }),
                            presenting: confirmRun) { t in
            Button("Ejecutar ahora") { run(t) }
        } message: { t in
            Text(String(localized: "\(t.id) corre una vez en \(serviceName), sin reiniciar el servicio.") + "\n\n" + Self.warning)
        }
    }

    /// The ERP list reads logs (last results), so it refreshes every 10 s only while this view is on screen.
    private func poll() async {
        guard isStack else {
            if store.snapshot == nil { await store.refresh() }
            return
        }
        while !Task.isCancelled {
            await store.refresh()
            try? await Task.sleep(for: .seconds(10))
        }
    }

    private func selectFirstActive() {
        guard selected == nil else { return }
        selected = store.tasks.first(where: store.isActive)?.id
    }

    // MARK: Header (same layout as a service: title, state line, actions on the right)

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Tareas programadas").font(.title2.bold())
                    if let tareasState, isStack { StateBadge(state: tareasState) }
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                    GridRow {
                        info("Tareas", "\(store.tasks.count)")
                        info("Activas", "\(activeCount)")
                    }
                    GridRow {
                        info("Con fallos", "\(failedCount)")
                        if isStack {
                            info("Ejecutar ahora", store.snapshot == nil ? "—"
                                 : runnerUp ? String(localized: "Disponible") : String(localized: "No disponible"))
                        } else if let kind = store.kind {
                            info("Origen", kind.label)
                        }
                    }
                }
                .font(.callout)
                statusNote.font(.callout)
            }
            Spacer()
            actions
        }
    }

    private func info(_ label: LocalizedStringKey, _ value: String) -> some View {
        Group {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }

    @ViewBuilder private var statusNote: some View {
        if let err = store.error {
            Label(err, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        } else if isStack, store.snapshot != nil, !serviceUp {
            Label("\(serviceName) no está levantado: «Aplicar y reiniciar» lo levanta con esta selección.",
                  systemImage: "info.circle").foregroundStyle(.secondary)
        } else if isStack, store.snapshot != nil, !runnerUp {
            Label("Para Ejecutar ahora, vuelve a desplegar tareas (Aplicar y reiniciar)", systemImage: "info.circle")
                .foregroundStyle(.secondary)
        } else if let kind = store.kind, !isStack {
            Label("Lista leída del código (\(kind.label)). Activar, desactivar, ejecutar y el último resultado llegan en una fase posterior.",
                  systemImage: "info.circle").foregroundStyle(.secondary)
        }
    }

    private var actions: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                if store.loading { ProgressView().controlSize(.small) }
                Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .help(isStack ? "Actualizar (se actualiza solo cada 10 s)" : "Volver a leer el código")
                    .disabled(store.loading)
                if store.capabilities.canToggle {
                    if store.hasChanges {
                        Button("Descartar") { store.discardChanges() }
                    }
                    Button { confirmApply = true } label: {
                        Label("Aplicar y reiniciar", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!store.hasChanges || stack.isBusy)
                    .help(stack.isBusy ? "Hay una acción en curso (ver Actividad)"
                          : "Guarda qué tareas corren y redespliega \(serviceName) sin compilar")
                }
            }
            if store.hasChanges {
                Text("^[\(store.edits.count) cambio](inflect: true) sin aplicar").font(.caption).foregroundStyle(.orange)
            } else if let t = store.lastRefresh {
                Text("Actualizado \(t.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("Mostrar", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            TextField("Buscar por nombre, clase o programación", text: $search)
                .textFieldStyle(.roundedBorder)
        }
    }

    // MARK: Table

    private var table: some View {
        Table(rows, selection: $selected) {
            TableColumn("Activa") { t in
                Toggle("", isOn: Binding(get: { store.isActive(t) }, set: { store.setActive(t, $0) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden().tint(.green)
                    .disabled(!store.capabilities.canToggle)
                    .help(store.capabilities.canToggle ? "Se aplica con «Aplicar y reiniciar»"
                          : "Activar o desactivar llega en una fase posterior para este tipo de proyecto")
            }
            .width(50)
            TableColumn("Tarea") { t in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        // the switch greys out when the window is inactive: the dot keeps "active" visible
                        if store.isActive(t) { Circle().fill(.green).frame(width: 7, height: 7) }
                        Text(t.name).fontWeight(store.isActive(t) ? .semibold : .regular).lineLimit(1)
                        if store.edits[t.id] != nil {
                            Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.orange)
                                .help("Cambio sin aplicar")
                        }
                    }
                    Text(t.id).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .help(sourceText(t) ?? t.fqn ?? t.id)
            }
            .width(min: 220, ideal: 380)
            TableColumn("Programación") { t in
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.schedule.text).lineLimit(1).truncationMode(.middle)
                    if isStack, store.isActive(t), store.edits[t.id] == nil, serviceUp, !t.scheduled {
                        Text("sin programar en el servicio").font(.caption).foregroundStyle(.orange)
                    }
                }
                .help(t.scheduleSource)
            }
            .width(min: 140, ideal: 200)
            TableColumn("Última ejecución") { t in LastRunView(run: t.lastRun) }
                .width(min: 120, ideal: 160)
            TableColumn("") { t in
                let why = runBlockedReason(t)
                Group {
                    if store.running == t.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Button { confirmRun = t } label: { Image(systemName: "play.fill") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(why == nil ? Color.accentColor : .secondary)
                            .disabled(why != nil)
                    }
                }
                .frame(maxWidth: .infinity)
                .help(why ?? String(localized: "Ejecutar ahora"))
            }
            .width(34)
        }
    }

    private func runBlockedReason(_ t: ScheduledTask) -> String? {
        if !store.capabilities.canRunNow { return String(localized: "Ejecutar ahora llega en una fase posterior para este tipo de proyecto") }
        if !serviceUp { return String(localized: "\(serviceName) no está levantado") }
        if !runnerUp { return String(localized: "El runner local no responde: vuelve a desplegar tareas (Aplicar y reiniciar)") }
        if store.running != nil { return String(localized: "Ya hay una ejecución pedida") }
        return nil
    }

    private func sourceText(_ t: ScheduledTask) -> String? {
        guard let s = t.source else { return nil }
        let rel = project.map { s.file.replacingOccurrences(of: $0.path + "/", with: "") } ?? s.file
        return "\(rel):\(s.line)"
    }

    // MARK: Log of the selected task

    @ViewBuilder private var logArea: some View {
        if let t = store.tasks.first(where: { $0.id == selected }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Log de \(t.name)").font(.headline)
                    if let src = sourceText(t) {
                        Text(src).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .padding([.horizontal, .top], 12)
                if let path = ws.taskLogPath(t, store: store, project: project) {
                    TaskLogPane(path: path, task: t).id(t.id + "|" + path)
                } else {
                    ContentUnavailableView("Sin log", systemImage: "doc.questionmark",
                                           description: Text("Este proyecto no tiene un proceso levantado desde aquí."))
                }
            }
        } else {
            Text("Elige una tarea para ver su log")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Actions

    private var applyMessage: String {
        var parts: [String] = []
        let on = store.turningOn.map(\.name), off = store.turningOff.map(\.name)
        if !on.isEmpty { parts.append(String(localized: "Se activan: \(on.formatted(.list(type: .and))).")) }
        if !off.isEmpty { parts.append(String(localized: "Se desactivan: \(off.formatted(.list(type: .and))).")) }
        parts.append(String(localized: "\(serviceName) se redespliega sin compilar."))
        parts.append(Self.warning)
        return parts.joined(separator: "\n\n")
    }

    private func apply() {
        Task {
            do {
                try await store.saveSelection()
                stack.start([stack.service(role: .jobs)?.key ?? StackServiceRole.jobs.contractKey], build: false)
            } catch {
                ws.postTaskFailure(String(localized: "No se pudo guardar la selección de tareas"), error, project: project)
            }
        }
    }

    private func run(_ t: ScheduledTask) {
        selected = t.id
        Task {
            do {
                try await store.runNow(t)
                try? await Task.sleep(for: .seconds(2))
                await store.refresh()
            } catch {
                ws.postTaskFailure(String(localized: "No se pudo ejecutar \(t.name)"), error, project: project)
            }
        }
    }
}

/// ✔/✘ and how long ago; red when the last run failed.
struct LastRunView: View {
    let run: TaskRun?

    var body: some View {
        if let run {
            let ok = run.status == .succeeded
            HStack(spacing: 4) {
                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(ok ? .green : .red)
                if let at = run.at {
                    Text(at, format: .relative(presentation: .named))
                } else {
                    Text(ok ? "Exitosa" : "Fallida")
                }
            }
            .foregroundStyle(ok ? AnyShapeStyle(.primary) : AnyShapeStyle(.red))
            .help(detail(run))
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }

    private func detail(_ r: TaskRun) -> String {
        var s = r.status.rawValue
        if let at = r.at { s += " · " + at.formatted(date: .abbreviated, time: .standard) }
        if let id = r.logId { s += String(localized: " · log \(id)") }
        return s
    }
}

/// The selected task's lines of its service log, through the shared LogPane renderer.
struct TaskLogPane: View {
    let path: String
    let task: ScheduledTask
    @State private var tailer: LogTailer?

    var body: some View {
        Group {
            if let tailer {
                LogPane(tailer: tailer, missingHint: String(localized: "El log aparece cuando el servicio está levantado."))
            } else {
                Color.clear
            }
        }
        .onAppear {
            let t = LogTailer(path: path) { [task] line in task.matches(logLine: line) }
            t.start()
            tailer = t
        }
        .onDisappear { tailer?.stop() }
    }
}
