import SwiftUI

struct ProjectDetail: View {
    @Environment(Workspace.self) private var ws
    let project: Project
    @State private var runnableID: String?
    @State private var pane = Pane.run

    enum Pane: Hashable { case run, tasks, artifacts }

    /// Scheduled tasks found in the code (Spring / Nest); the ERP shows its own inside the ERP panel.
    private var taskStore: ProjectTasks? { ws.isStack(project) ? nil : ws.taskStore(for: project) }
    private var taskCount: Int { taskStore?.tasks.count ?? 0 }
    /// Build outputs (S27); the ERP repos show their wars per service in the ERP panel.
    private var showsArtifacts: Bool { !ws.isStackRepo(project) }
    private var artifactCount: Int {
        guard showsArtifacts else { return 0 }
        let kept = ws.destinations.profile(project.path)?.compiled.reduce(0) { $0 + $1.items.count } ?? 0
        return ws.artifacts.artifacts(project.path).count + kept
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(12)
            // S34: the parts of a monorepo, leading like every other tab row; the view picker lives in the header
            if project.runnables.count > 1, pane == .run {
                Picker("Parte", selection: Binding(get: { current?.id }, set: { runnableID = $0 })) {
                    ForEach(project.runnables) { r in
                        Label("\(r.name) · \(r.kindLabel)", systemImage: r.icon).tag(Optional(r.id))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.horizontal, 12).padding(.bottom, 10)
            }
            Divider()
            if pane == .tasks, taskCount > 0, let store = taskStore {
                TasksView(store: store, project: project)
            } else if pane == .artifacts, artifactCount > 0 {
                ArtifactsView(project: project)
            } else if let r = current {
                panel(for: r)
            } else {
                ContentUnavailableView("Nada que levantar aquí", systemImage: "questionmark.folder",
                                       description: Text("Ninguna receta lo reconoce. Puedes agregar una en Ajustes › Recetas de proyectos."))
            }
        }
        .task(id: project.id) {
            await taskStore?.detect(path: project.path, stackScript: nil)
            if showsArtifacts { await ws.refreshArtifacts(project) }
            if LaunchHooks.showArtifacts, artifactCount > 0 { pane = .artifacts }
        }
        .onChange(of: project.id) { pane = .run }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var current: Runnable? {
        project.runnables.first { $0.id == runnableID } ?? project.runnables.first
    }

    @ViewBuilder private func panel(for r: Runnable) -> some View {
        switch r.kind {
        case .stack(_, let g): StackPanel(group: g).id(g)
        case .web: WebPanel(runnable: r).id(r.id)
        case .android: AndroidPanel(runnable: r).id(r.id)
        case .mobileJS: MobileJSPanel(runnable: r).id(r.id)
        case .script:
            if let c = ws.launchers[r.id] { ServicesLauncherPanel(runnable: r, catalog: c).id(r.id) }
            else { WebPanel(runnable: r).id(r.id) }
        case .recipe: WebPanel(runnable: r).id(r.id)
        case .compose: ComposePanel(runnable: r).id(r.id)
        }
    }

    /// S34: title block on the left; tools on the right with the view picker under them, on the last header line
    /// (a row of its own left the picker floating alone on the right).
    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(project.name).font(.title2.bold())
                    if let b = project.branch {
                        Label(b, systemImage: "arrow.triangle.branch").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Text(project.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                DestinationBar(project: project)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                tools
                if taskCount > 0 || artifactCount > 0 { viewPicker }
            }
        }
    }

    private var viewPicker: some View {
        Picker("Vista", selection: $pane) {
            Text("Ejecución").tag(Pane.run)
            if taskCount > 0 { Text("Tareas programadas · \(taskCount)").tag(Pane.tasks) }
            if artifactCount > 0 { Text("Compilados · \(artifactCount)").tag(Pane.artifacts) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    @ViewBuilder private var tools: some View {
        HStack {
            Button { ws.togglePin(project) } label: {
                Image(systemName: ws.pinned.contains(project.id) ? "pin.fill" : "pin")
            }
            .help("Fijar arriba en la lista")
            Button { ws.prepare(project) } label: { Image(systemName: "wand.and.stars") }
                .help("Preparar: revisa qué le falta (Node, dependencias, .env…) y lo instala con un clic")
                .disabled(project.runnables.isEmpty)
            Button { NSWorkspace.shared.open(URL(fileURLWithPath: project.path)) } label: { Image(systemName: "folder") }
                .help("Abrir en Finder")
            TerminalButton(path: project.path)
            EditorButton(project: project)
        }
    }
}
