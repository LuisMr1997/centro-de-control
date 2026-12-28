import SwiftUI

/// «Compilar para…»: destination + services/variant/files, the role values and exactly what will be written,
/// then the run's log and its verification in the same sheet (S28).
struct CompileForSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let initial: String?

    @State private var destinationID: String?
    @State private var services: Set<String> = []
    @State private var variant = AndroidDestinationBuild.Variant.debug
    @State private var files: Set<String> = []
    @State private var build = true
    @State private var showRun = false
    @State private var confirmInstall = false

    private var profile: DestinationProfile? { ws.destinations.profile(project.path) }
    private var destination: Destination? { profile?.destination(destinationID) }
    private var run: DestinationRun? { ws.destinations.run(project.path) }
    /// Launcher services of this repo: the contract keys until the first `json` answers.
    private var offered: [String] {
        profile?.group.map { StackDestinationLauncher.services(of: $0, known: ws.stack.identities) } ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showRun, let run { runView(run) } else if let p = profile { form(p) } else { ProgressView() }
        }
        .padding(16)
        .frame(width: 700, height: 580, alignment: .topLeading)
        .onAppear(perform: setUp)
        .onChange(of: offered) { old, new in services = StackDestinationLauncher.reselect(services, from: old, to: new) }
    }

    private func setUp() {
        guard let p = profile else { return }
        destinationID = initial ?? p.store.lastUsed.flatMap { p.destination($0)?.id } ?? p.configMatch?.id ?? p.destinations.first?.id
        services = Set(offered)
        files = p.devFiles
        build = Workspace.webBuild(project.path) != nil
        showRun = initial == nil ? false : run?.destination.id == initial && run != nil
        if let run, run.isRunning { showRun = true }
    }

    // MARK: Form

    @ViewBuilder private func form(_ p: DestinationProfile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Compilar para…").font(.title2.bold())
            Text(p.mode.label).font(.callout).foregroundStyle(.secondary)
        }
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text("Destino").foregroundStyle(.secondary)
                Picker("Destino", selection: $destinationID) {
                    ForEach(p.destinations) { d in Text(d.name).tag(Optional(d.id)) }
                }
                .labelsHidden()
                .frame(maxWidth: 280)
            }
            switch p.mode {
            case .stackLauncher:
                GridRow {
                    Text("Servicios").foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        ForEach(offered, id: \.self) { s in
                            Toggle(ws.stack.service(s)?.name ?? s, isOn: Binding(get: { services.contains(s) },
                                                                               set: { if $0 { services.insert(s) } else { services.remove(s) } }))
                        }
                    }
                }
            case .gradle:
                GridRow {
                    Text("Variante").foregroundStyle(.secondary)
                    Picker("Variante", selection: $variant) {
                        ForEach(AndroidDestinationBuild.Variant.allCases) { Text(verbatim: $0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            case .files:
                GridRow {
                    Text("Archivos").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(Set(p.writableBindings.filter { $0.role != nil }.map(\.file))).sorted(), id: \.self) { f in
                            Toggle(isOn: Binding(get: { files.contains(f) }, set: { if $0 { files.insert(f) } else { files.remove(f) } })) {
                                Text(verbatim: f).font(.callout.monospaced())
                            }
                        }
                    }
                }
                if let manager = Workspace.webBuild(project.path) {
                    GridRow {
                        Text("")
                        Toggle("Compilar después de escribir (\(manager) run build)", isOn: $build)
                    }
                }
            }
        }
        Divider()
        ScrollView {
            if let d = destination { details(p, d) }
        }
        .frame(maxHeight: .infinity)
        HStack {
            if let d = destination, let why = blocker(p, d) {
                Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
            }
            Spacer()
            Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Compilar para «\(destination?.name ?? "")»") { start(p) }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(destination.map { blocker(p, $0) != nil } ?? true)
        }
    }

    @ViewBuilder private func details(_ p: DestinationProfile, _ d: Destination) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Valores").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 3) {
                ForEach(p.slots) { r in
                    GridRow {
                        Text(r.label).foregroundStyle(.secondary)
                        Text(verbatim: d.value(r).map(ConfigText.mask) ?? "—").textSelection(.enabled)
                    }
                }
                if p.bindings.contains(where: { $0.part.isSecret && $0.role != nil }) {
                    GridRow {
                        Text("Credenciales").foregroundStyle(.secondary)
                        Text("usuario y contraseña del llavero de macOS")
                    }
                }
            }
            .font(.callout)
            Text("Qué se escribe").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 3) {
                ForEach(Array(writes(p, d).enumerated()), id: \.offset) { _, w in
                    GridRow {
                        Text(verbatim: w.file).foregroundStyle(.secondary).help(w.help)
                        Text(verbatim: w.line).textSelection(.enabled)
                    }
                }
            }
            .font(.callout)
            if case .stackLauncher = p.mode {
                Text("Las ejecuciones locales no cambian: al terminar, el launcher vuelve a generar la configuración LOCAL. Los war quedan en runtime/compilados/\(d.id)/.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if case .gradle = p.mode {
                if let host = d.value(.devServer, part: .host), AndroidDestinationBuild.cleartextMissing(root: project.path, host: host) == true {
                    Label("\(host) no está en \(AndroidDestinationBuild.networkConfig): la app no podrá llamar por HTTP a ese servidor.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                Text("El apk se copia a una carpeta por destino en Application Support; desde ahí se puede instalar en las pocket conectadas.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !p.ambiguous.isEmpty {
                Label("^[\(p.ambiguous.count) clave](inflect: true) con rol dudoso: confírmalas en «Editar destinos…».", systemImage: "questionmark.circle")
                    .foregroundStyle(.orange).font(.callout)
            }
            if let cmd = command(p, d) {
                Text("Comando").font(.headline)
                Text(verbatim: cmd).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One row per key: the file (short, full path in the tooltip) and `key=value`.
    private func writes(_ p: DestinationProfile, _ d: Destination) -> [(file: String, line: String, help: String)] {
        func rows(_ changes: [ConfigWriter.Change]) -> [(file: String, line: String, help: String)] {
            var last = ""
            return changes.sorted { ($0.file, $0.key) < ($1.file, $1.key) }.map { c in
                defer { last = c.file }
                return (c.file == last ? "" : (c.file as NSString).lastPathComponent, "\(c.key)=\(c.shownValue)", c.file)
            }
        }
        switch p.mode {
        case .stackLauncher:
            // the jobs service keeps its own modo.produccion (--tareas-modo, decided by the launcher)
            let jobs = ws.stack.service(role: .jobs)?.name
            let tareas = { (b: KeyBinding) in
                b.role == .production && (b.file.contains(StackServiceRole.jobs.contractKey) || jobs.map { b.file.hasPrefix($0 + "/") } == true)
            }
            var out = rows(ConfigWriter.plan(p.writableBindings.filter { $0.key != "DB_PROPS" && !tareas($0) }, destination: d))
            if let db = d.value(.database) { out.append((String(localized: "launcher"), "--db \(db)", "")) }
            if p.bindings.contains(where: tareas) { out.append(("", String(localized: "tareas: modo.produccion lo fija el launcher (--tareas-modo)"), "")) }
            return out.isEmpty ? [("", String(localized: "(el launcher genera los ERP*Config.properties)"), "")] : out
        case .gradle:
            let flags = AndroidDestinationBuild.flags(ConfigWriter.plan(p.writableBindings, destination: d))
            return flags.isEmpty ? [("", String(localized: "(ninguna clave de gradle.properties tiene rol)"), "")]
                : flags.enumerated().map { ($0.offset == 0 ? "Gradle" : "", $0.element, "") } + [("", String(localized: "(gradle.properties no se toca)"), "")]
        case .files:
            return rows(ConfigWriter.plan(p.writableBindings, destination: d, files: files))
        }
    }

    private func command(_ p: DestinationProfile, _ d: Destination) -> String? {
        switch p.mode {
        case .stackLauncher(let script):
            guard let args = StackDestinationLauncher.arguments(destination: d, services: offered.filter(services.contains)) else { return nil }
            return ([(script as NSString).lastPathComponent] + args).map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")
        case .gradle:
            let legacy: Bool = { if case .android(_, _, let l)? = ws.buildRunnable(project)?.kind { l } else { false } }()
            return AndroidDestinationBuild.command(root: project.path, legacy: legacy,
                                                   flags: AndroidDestinationBuild.flags(ConfigWriter.plan(p.writableBindings, destination: d)), variant: variant)
        case .files:
            return build ? Workspace.webBuild(project.path).map { "\($0) run build" } : nil
        }
    }

    private func blocker(_ p: DestinationProfile, _ d: Destination) -> String? {
        // S29b: never build for a guessed setup
        if !p.isConfirmed || !d.isConfirmed { return String(localized: "Configura los destinos primero") }
        switch p.mode {
        case .stackLauncher(let script):
            if !StackDestinationLauncher.supports(script: script) { return String(localized: "El launcher aún no tiene «compilar-para».") }
            if services.isEmpty { return String(localized: "Elige al menos un servicio.") }
            let missing = StackDestinationLauncher.missing(d)
            if !missing.isEmpty { return String(localized: "Falta: \(missing.map(\.label).joined(separator: ", "))") }
            if ws.stack.isBusy { return String(localized: "Hay una acción del ERP en curso.") }
        case .gradle:
            if AndroidDestinationBuild.flags(ConfigWriter.plan(p.writableBindings, destination: d)).isEmpty { return String(localized: "Este destino no tiene valores para las claves de gradle.properties.") }
        case .files:
            if ConfigWriter.plan(p.writableBindings, destination: d, files: files).isEmpty { return String(localized: "Nada que escribir con este destino.") }
        }
        if run?.isRunning == true { return String(localized: "Ya hay una compilación en curso.") }
        return nil
    }

    private func start(_ p: DestinationProfile) {
        guard let d = destination else { return }
        var req = Workspace.CompileRequest(destination: d)
        req.services = offered.filter(services.contains)
        req.variant = variant
        req.files = files
        req.build = build
        ws.compile(project, req)
        showRun = true
    }

    // MARK: Run

    @ViewBuilder private func runView(_ run: DestinationRun) -> some View {
        HStack {
            Text("Compilar para «\(run.destination.name)»").font(.title2.bold())
            Spacer()
        }
        DestinationRunStatus(run: run).font(.callout)
        if case .done(let v) = run.state, !v.mismatches.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(v.mismatches) { m in
                    Text(verbatim: m.text + (m.source.isEmpty ? "" : "  · \(m.source)")).foregroundStyle(.red).font(.callout).textSelection(.enabled)
                }
            }
        }
        if let job = run.job {
            ActivityView(job: job)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            Spacer()
        }
        HStack {
            if let apk = run.apks.first, case .done = run.state {
                Button("Instalar en las pocket conectadas") { confirmInstall = true }
                    .disabled(ws.devices.online.isEmpty)
                    .help((apk as NSString).lastPathComponent)
            }
            Spacer()
            if !run.isRunning { Button("Otro destino…") { showRun = false } }
            Button("Cerrar") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .confirmationDialog("¿Instalar en \(ws.devices.online.map(\.label).joined(separator: ", "))?", isPresented: $confirmInstall) {
            Button("Instalar") { if let apk = run.apks.first { ws.installOnDevices(project, apk: apk) } }
        } message: {
            Text("Se instala el apk compilado para «\(run.destination.name)» con adb install -r: si alguien está usando la app, se cerrará; sus datos se conservan.")
        }
    }
}
