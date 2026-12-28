import SwiftUI

struct SettingsView: View {
    @Environment(Workspace.self) private var ws
    @Environment(StackModel.self) private var model
    @State private var path = ""
    @State private var home = ""
    @State private var extras: [String] = []
    @State private var recipes = RecipeCatalog.shared

    var body: some View {
        Form {
            environmentsSection
            extraEnvironmentsSection
            terminalSection
            recipesSection
            stackSection
        }
        .formStyle(.grouped)
        .frame(width: 640, height: 680)
        .onAppear { path = model.scriptPath; home = ws.envHome; extras = ws.extraEnvs }
    }

    private var environmentsSection: some View {
        Section("Ambientes") {
            HStack {
                Image(systemName: "building.2")
                Text(home.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                Spacer()
                Button("Cambiar…") { if let p = pick(multiple: false).first { home = p } }
            }
            Text("Cada carpeta dentro de esta es un ambiente (Trabajo, Personal, Clientes…).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var extraEnvironmentsSection: some View {
        Section("Ambientes extra (la carpeta completa es un ambiente)") {
            ForEach(extras, id: \.self) { r in
                HStack {
                    Image(systemName: "folder")
                    Text(r.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    Spacer()
                    Button(role: .destructive) { extras.removeAll { $0 == r } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            HStack {
                Button("Agregar carpeta…") { for p in pick(multiple: true) where !extras.contains(p) { extras.append(p) } }
                Button("Detectar") { home = MachinePaths.detectProjectsHome(); extras = [] }
                Spacer()
                Button("Guardar y buscar") {
                    ws.envHome = home
                    ws.extraEnvs = extras
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var terminalSection: some View {
        Section("Terminal") {
            Picker("Terminal predeterminada", selection: Binding(
                get: { ws.tools.terminalChoice }, set: { ws.tools.terminalChoice = $0 })) {
                Text("Automática (\(ws.tools.terminals.first?.name ?? String(localized: "ninguna")))").tag("")
                ForEach(ws.tools.terminals) { t in Text(t.name).tag(t.bundleID) }
            }
            Picker("Editor", selection: Binding(
                get: { ws.tools.editorChoice }, set: { ws.tools.editorChoice = $0 })) {
                Text("Automático (el que mejor encaja con cada proyecto)").tag("")
                ForEach(ws.tools.editors) { e in Text(e.name).tag(e.bundleID) }
            }
            Picker("Al pulsar el botón de terminal", selection: Binding(
                get: { ws.tools.defaultAgent }, set: { ws.tools.defaultAgent = $0 })) {
                Text("Libre (solo la terminal)").tag("")
                ForEach(ws.tools.agents) { a in Text("Con \(a.name)").tag(a.command) }
            }
            .disabled(ws.tools.terminal?.runsCommands == false)
            HStack {
                Text(agentsSummary).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Volver a detectar") {
                    ws.tools.detectTerminals()
                    Task { await ws.tools.detectAgents() }
                }
                .disabled(ws.tools.detecting)
            }
            Text("Se detectan solas las terminales instaladas, los agentes que tu shell encuentra (claude, opencode, hermes, codex, gemini…) y sus perfiles: los alias de tu shell que los envuelven (claude-trabajo, hermes-trabajo). La terminal se abre en la carpeta del proyecto.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var recipesSection: some View {
        Section("Recetas de proyectos") {
            let cat = recipes
            Text("\(cat.recipes.count) recetas: \(Array(Set(cat.recipes.map(\.language))).sorted().joined(separator: ", "))")
                .font(.callout)
            ForEach(cat.recipes.filter { !$0.isBundled }) { r in
                HStack {
                    Image(systemName: r.isTrusted ? "checkmark.shield" : "exclamationmark.shield").foregroundStyle(r.isTrusted ? .green : .orange)
                    Text(r.name)
                    Text(((r.origin ?? "") as NSString).lastPathComponent).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Text(r.isTrusted ? "Externa · revisada" : "Externa · sin revisar").font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(cat.errors, id: \.self) { e in
                Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.caption)
            }
            HStack {
                Button("Abrir carpeta de recetas") {
                    try? FileManager.default.createDirectory(atPath: RecipeCatalog.userFolder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(URL(fileURLWithPath: RecipeCatalog.userFolder))
                }
                Button("Ver recetas incluidas") {
                    if let url = Bundle.main.url(forResource: "recipes", withExtension: "json") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Spacer()
                Button("Recargar y buscar") {
                    RecipeCatalog.reload()
                    recipes = RecipeCatalog.shared
                    Task { await ws.rescan() }
                }
            }
            Text("Cada receta (JSON) dice cómo reconocer un tipo de proyecto, qué versión del lenguaje usa (se instala con mise), cómo instalar sus dependencias y cómo levantarlo en modo desarrollo. Un .json en la carpeta de recetas agrega uno nuevo o reemplaza uno incluido con el mismo id; se puede compartir con otros.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var stackSection: some View {
        Section("ERP local") {
            TextField("Script levantar-local.sh", text: $path)
            HStack {
                Button("Guardar") { model.scriptPath = NSString(string: path).expandingTildeInPath }
                Button("Restaurar") { path = StackModel.defaultScript }
                Spacer()
                Text(FileManager.default.isReadableFile(atPath: NSString(string: path).expandingTildeInPath)
                     ? "✔ existe" : "✘ no existe")
                    .foregroundStyle(.secondary)
            }
            Text("La app solo llama a este script (json, levantar, stop). La terminal sigue funcionando igual.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var agentsSummary: String {
        if ws.tools.detecting { return String(localized: "Buscando agentes…") }
        if ws.tools.agents.isEmpty { return String(localized: "No encontré agentes instalados.") }
        return String(localized: "Agentes: \(ws.tools.agents.map(\.name).joined(separator: ", "))")
    }

    private func pick(multiple: Bool) -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = multiple
        return panel.runModal() == .OK ? panel.urls.map(\.path) : []
    }
}
