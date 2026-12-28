import SwiftUI

/// Main window: environment picker and its projects on the left (running, pinned, recent, all),
/// the selected project on the right.
struct ContentView: View {
    @Environment(Workspace.self) private var ws
    @State private var newEnv = false

    var body: some View {
        @Bindable var ws = ws
        NavigationSplitView {
            VStack(spacing: 0) {
                EnvironmentPicker(newEnv: $newEnv)
                    .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
                projectList
            }
            .searchable(text: $ws.search, placement: .sidebar, prompt: "Buscar proyecto")
            .navigationSplitViewColumnWidth(min: 270, ideal: 310)
        } detail: {
            if let p = ws.project(ws.selectedProject) {
                ProjectDetail(project: p).id(p.id)
            } else {
                ContentUnavailableView("Elige un proyecto", systemImage: "square.stack.3d.up",
                                       description: Text("\(ws.envProjects.count) proyectos en \(ws.envLabel)"))
            }
        }
        .navigationTitle((ws.currentEnv?.name ?? String(localized: "Todos los ambientes")).uppercased())
        .toolbar {
            ToolbarItem { AgentQuotaButton() }
            ToolbarItem { EnvUsageButton() }
            ToolbarItem { EnvStopButton() }
            ToolbarItem { NoticeBell() }
            ToolbarItem {
                Button { Task { await ws.rescan() } } label: { Label("Volver a buscar", systemImage: "arrow.clockwise") }
                    .help("Vuelve a buscar ambientes y proyectos")
            }
        }
        .sheet(isPresented: $newEnv) { NewEnvironmentSheet() }
        .sheet(isPresented: $ws.paletteOpen) { CommandPalette() }
        .task {
            // screenshot hook: --show-palette [query]
            if CommandLine.arguments.contains("--show-palette") {
                try? await Task.sleep(for: .seconds(4))
                ws.paletteOpen = true
            }
        }
        // a project that just appeared in an environment (or "Preparar…" by hand): what it needs + install
        .sheet(item: Binding(get: { ws.setupQueue.first.flatMap(ws.project) },
                             set: { if $0 == nil, !ws.setupQueue.isEmpty { ws.setupQueue.removeFirst() } })) { p in
            SetupSheet(project: p)
        }
        .onAppear { ws.start() }
        .task { await ws.openSetupFromLaunchArguments() }
    }

    private var projectList: some View {
        @Bindable var ws = ws
        return List(selection: $ws.selectedProject) {
            if !ws.running.isEmpty {
                Section("En ejecución") { ForEach(ws.running) { ProjectRow(project: $0).tag($0.id) } }
            }
            if !ws.pinnedProjects.isEmpty {
                Section("Fijados") { ForEach(ws.pinnedProjects) { ProjectRow(project: $0).tag($0.id) } }
            }
            Section(ws.search.isEmpty ? "Recientes" : "Resultados") {
                ForEach(ws.recent) { ProjectRow(project: $0).tag($0.id) }
            }
            if ws.search.isEmpty {
                ForEach(ws.groups, id: \.0) { group, items in
                    Section(ws.selectedEnv == nil || ws.groups.count > 1 ? group : String(localized: "Otros proyectos")) {
                        ForEach(items) { ProjectRow(project: $0, compact: true).tag($0.id) }
                    }
                }
            }
        }
        .overlay {
            if ws.scanning && ws.projects.isEmpty {
                ProgressView("Buscando proyectos…")
            } else if !ws.scanning && ws.envProjects.isEmpty {
                ContentUnavailableView("Ambiente vacío", systemImage: "tray",
                                       description: Text("Clona o crea proyectos en \(ws.currentEnv?.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? String(localized: "esta carpeta")) y aparecerán aquí."))
            }
        }
    }
}
