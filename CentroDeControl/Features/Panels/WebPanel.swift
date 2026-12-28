import SwiftUI

/// Panel of a process runnable: Node web apps, the repo's own start script, and recipe-driven projects.
struct WebPanel: View {
    @Environment(Workspace.self) private var ws
    let runnable: Runnable
    @State private var script = ""
    @State private var confirmExternalStop = false
    @State private var confirmRecipe = false
    @State private var tab = 0
    /// S49: show the output of the run that failed (kept as output.prev.log after the automatic clear).
    @State private var showFailure = false

    private var scripts: [String] {
        if case .web(_, let s) = runnable.kind { return s }
        if case .script(let p) = runnable.kind { return [(p as NSString).lastPathComponent] }
        if let recipe { return RecipeEngine.runs(recipe, runnable.path).map(\.label) }
        return []
    }
    private var recipe: Recipe? {
        if case .recipe(let id) = runnable.kind { return RecipeCatalog.shared.recipe(id) }
        return nil
    }
    private var manager: String {
        if case .web(let m, _) = runnable.kind { return m }
        return "bash"
    }
    private var isScript: Bool { if case .script = runnable.kind { true } else { false } }
    private var isNode: Bool { if case .web = runnable.kind { true } else { false } }
    private var state: RunState { ws.states[runnable.id] ?? .stopped }
    private var node: NodeVersion { NodeVersion.detect(dir: runnable.path) }

    /// S47 a: through the readiness gate (what is missing opens the setup modal instead of launching).
    private func start() {
        let r = runnable, picked = script
        ws.whenReady(r) { [ws] in Self.launch(ws, r, script: picked) }
    }

    private static func launch(_ ws: Workspace, _ runnable: Runnable, script: String) {
        let recipe: Recipe? = if case .recipe(let id) = runnable.kind { RecipeCatalog.shared.recipe(id) } else { nil }
        if case .script(let p) = runnable.kind {
            ws.launchDetached(runnable, command: "exec bash " + ProcessManager.q(p))
        } else if let recipe, let cmd = RecipeEngine.launchCommand(recipe, runnable.path, label: script) {
            ws.launchDetached(runnable, command: cmd, longLived: RunEnd.longLived(runnable, label: script))
        } else {
            ws.launch(runnable, script: script)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                RunStateView(state: state, end: state == .stopped ? ws.ended[runnable.id] : nil, phase: ws.launchPhases[runnable.id])
                Spacer()
                scriptPicker
                runtimeBadge
                actionButtons
            }
            .padding(12)
            if case .external = state {
                Label("Lo levantaste fuera del Centro de Control (terminal o editor): su salida va a esa ventana, aquí no se puede leer. Detenlo y levántalo desde aquí para ver el log.",
                      systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
            if case .failed(let cause) = ws.launchPhases[runnable.id] {
                // S49 c: the server process is up but its app did not deploy (Mule FAILED): the cause from its log
                Label(cause ?? String(localized: "El despliegue falló: revisa el log."), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red).lineLimit(2).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
            if state == .stopped, let end = ws.ended[runnable.id] {
                // S47 b: why the last run ended (its log is emptied, the cause stays here and in the bell)
                Label(end.needsSetup ? String(localized: "\(end.cause ?? "") · falta preparar el proyecto: «Preparar» instala lo que falta y lo levanta.")
                                     : (end.cause ?? String(localized: "Terminó sin dejar un error en el log.")),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red).lineLimit(4).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.bottom, 4)
                if FileManager.default.fileExists(atPath: ProcessManager.prevLogPath(for: runnable.id)) {
                    Toggle(isOn: $showFailure) { Label("Ver salida del fallo", systemImage: "doc.text.magnifyingglass") }
                        .toggleStyle(.button).controlSize(.small)
                        .padding(.horizontal, 12).padding(.bottom, 8)
                }
            }
            Divider()
            if ws.jobs[runnable.id] != nil || isNode {
                PanelTabs(selection: $tab) {
                    Text("Log").tag(0)
                    if isNode { Text("Salientes").tag(2) }
                    if ws.jobs[runnable.id] != nil { Text("Actividad").tag(1) }
                }
            }
            if tab == 1, let job = ws.jobs[runnable.id] {
                ActivityView(job: job)
            } else if tab == 2, isNode {
                // S44: every http/https/fetch call of the Node process (hook loaded by the app) with its full URL
                let out = ProcessManager.outboundLogPath(for: runnable.id)
                OutboundView(tailer: ws.stack.outboundTailer(for: out),
                             missingHint: String(localized: "Levántalo desde el Centro de Control y aquí verás cada llamada que hace a otros servicios (http, https y fetch) con su URL, cabeceras y bodies. Lo que pide el navegador sale en sus herramientas de desarrollo, no aquí."))
                    .id(out + "#salientes")
            } else if showFailure, state == .stopped, ws.ended[runnable.id] != nil {
                let prev = ProcessManager.prevLogPath(for: runnable.id)
                LogPane(tailer: ws.stack.tailer(for: prev), missingHint: String(localized: "No quedó salida del fallo."))
                    .id(prev)
            } else {
                LogPane(tailer: ws.stack.tailer(for: ws.logPath(runnable)),
                        missingHint: String(localized: "Levántalo desde aquí y su salida aparecerá en esta vista."))
                    .id(ws.logPath(runnable))
            }
        }
        .onAppear { if script.isEmpty { script = scripts.first ?? "dev" } }
        .confirmationDialog("Receta externa «\(recipe?.name ?? "")»", isPresented: $confirmRecipe) {
            let shown = recipe   // trust what this dialog shows, not what the catalog holds when it is pressed
            Button("Confiar y levantar") { shown?.trust(); start() }
        } message: {
            Text(String(localized: "No viene con la app (\((recipe?.origin ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~"))). Va a ejecutar:\n\n")
                 + (recipe?.reviewCommands(runnable.path) ?? ""))
        }
        .confirmationDialog("¿Detener \(runnable.name)?", isPresented: $confirmExternalStop) {
            Button("Detener", role: .destructive) { ws.stop(runnable) }
        } message: {
            Text("Se levantó fuera del Centro de Control; se cierra el proceso de esa terminal.")
        }
    }

    @ViewBuilder private var scriptPicker: some View {
        if scripts.count > 1 {
            Picker("Script", selection: $script) {
                ForEach(scripts, id: \.self) { Text(recipe != nil ? $0 : "\(manager) run \($0)").tag($0) }
            }
            .frame(maxWidth: 260)
        } else {
            Text(isScript ? "bash \(script)" : recipe != nil ? script : "\(manager) run \(script)")
                .font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// The runtime this project runs on, and why that version (recipe) or that Node (web).
    @ViewBuilder private var runtimeBadge: some View {
        if let recipe {
            let rt = RecipeEngine.runtime(recipe, runnable.path)
            Text(rt?.label ?? recipe.language).font(.callout.monospaced())
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.green.opacity(0.12), in: Capsule())
                .help(rt.map { String(localized: "Receta «\(recipe.name)» · versión: \($0.reason)") } ?? String(localized: "Receta «\(recipe.name)»"))
        } else if !isScript {
            Text("Node \(node.version)").font(.callout.monospaced())
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.green.opacity(0.12), in: Capsule())
                .help("Se usa solo para este proyecto · motivo: \(node.reason)")
        }
    }

    @ViewBuilder private var actionButtons: some View {
        switch state {
        case .stopped:
            if ws.ended[runnable.id]?.needsSetup == true {
                let r = runnable, picked = script
                Button { ws.openSetup(for: r) { [ws] in Self.launch(ws, r, script: picked) } } label: { Label("Preparar…", systemImage: "wand.and.stars") }
            }
            Button { if recipe?.isTrusted == false { confirmRecipe = true } else { start() } } label: { Label("Levantar", systemImage: "play.fill") }
                .keyboardShortcut("r", modifiers: [.command])
        case .managed:
            Button {
                ws.stop(runnable)
                Task { try? await Task.sleep(for: .seconds(2)); start() }
            } label: { Label("Reiniciar", systemImage: "arrow.clockwise") }
            Button(role: .destructive) { ws.stop(runnable) } label: { Label("Detener", systemImage: "stop.fill") }
        case .external:
            Button(role: .destructive) { confirmExternalStop = true } label: { Label("Detener", systemImage: "stop.fill") }
        }
    }
}
