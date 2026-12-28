import SwiftUI

/// «Apunta a: [Destino ▾]» under the project title (S28): what the config points to, what the last build was
/// made for, the last «Compilar para…» result, and the two sheets. One line, like the rest of the header.
struct DestinationBar: View {
    @Environment(Workspace.self) private var ws
    let project: Project
    @State private var sheet: DestinationSheet?
    @State private var pendingWrite: Destination?

    private var profile: DestinationProfile? { ws.destinations.profile(project.path) }
    private var run: DestinationRun? { ws.destinations.run(project.path) }

    var body: some View {
        // a container that always exists: an empty Group would drop the task that loads the profile
        VStack(alignment: .leading, spacing: 0) {
            if let p = profile, p.hasAnything || DestinationScan.isStack(p.mode) {
                row(p)
            }
        }
        .task(id: project.id) {
            var known = ws.stack.identities
            if !ws.destinations.frozen { await ws.refreshDestinations(project) }
            if let i = CommandLine.arguments.firstIndex(of: "--show-destinos"), i + 1 < CommandLine.arguments.count, profile != nil {
                try? await Task.sleep(for: .seconds(2))
                switch CommandLine.arguments[i + 1] {
                case "edit": sheet = .edit
                case "cambios": sheet = .changes
                case let v where v.hasPrefix("configurar"): sheet = .configure
                default: sheet = .compile(nil)
                }
            }
            // Hand edits and builds made outside the app: re-read when a config file or the artifact changes, and
            // when the launcher's first `json` names its services.
            var last = signature()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                let now = signature()
                let services = ws.stack.identities
                if now != last || services != known, !ws.destinations.frozen {
                    last = now
                    known = services
                    await ws.refreshDestinations(project)
                    last = signature()
                }
            }
        }
        .onChange(of: ws.paletteRequest) { _, req in openRequested(req) }
        .onChange(of: profile != nil) { _, _ in openRequested(ws.paletteRequest) }
        .sheet(item: $sheet) { s in
            switch s {
            case .compile(let id): CompileForSheet(project: project, initial: id)
            case .edit: EditDestinationsSheet(project: project)
            case .configure: ConfigureDestinationsSheet(project: project)
            case .changes: DestinationChangesSheet(project: project) { Task { try? await Task.sleep(for: .milliseconds(300)); sheet = .configure } }
            }
        }
        .confirmationDialog("¿Apuntar \(project.name) a «\(pendingWrite?.name ?? "")»?", isPresented: Binding(get: { pendingWrite != nil }, set: { if !$0 { pendingWrite = nil } })) {
            Button("Escribir los valores") { if let d = pendingWrite { ws.point(project, to: d) } }
        } message: {
            Text(writeSummary)
        }
    }

    private var writeSummary: String {
        guard let p = profile, let d = pendingWrite else { return "" }
        return ConfigWriter.plan(p.writableBindings, destination: d, files: p.devFiles).map { "\($0.file): \($0.key) = \($0.shownValue)" }.joined(separator: "\n")
    }

    private func row(_ p: DestinationProfile) -> some View {
        HStack(spacing: 6) {
            Text("Apunta a").foregroundStyle(.secondary)
            // Always read from the code, confirmed or not: editing files by hand is a first-class way to switch.
            menu(p)
            // S46: a device app runs what «Apunta a» picked; the code's own value is shown apart when it differs
            if let run = runDestination(p), run.id != p.configMatch?.id {
                fact("Código", p.configMatch?.name ?? String(localized: "valores propios"))
                    .help(currentHelp(p))
            }
            // S34: label (grey) + value (normal) per source, so each one reads at a glance
            if p.latestArtifact != nil {
                fact("Compilado", p.builtFor?.name ?? String(localized: "otros valores"))
                    .help(String(localized: "Leído dentro de \(p.latestArtifact ?? "")"))
            }
            // S32: what each device really runs, read from its installed apk (not from build/outputs)
            if case .gradle = p.mode {
                ForEach(ws.devices.installedApps(of: project)) { app in
                    let target = DestinationScan.installedTarget(app.inspection, profile: p)
                    fact("Instalado en \(app.deviceName)", target.destination?.name ?? String(localized: "otros valores"))
                        .help(installedHelp(app, comparable: target.comparable))
                }
            }
            status
            if p.isConfirmed, let diff = p.diff, !diff.isEmpty {
                Button { sheet = .changes } label: {
                    Label("^[\(diff.count) cambio](inflect: true) desde la confirmación", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .padding(.leading, 6)
                .help(String(localized: "Lo detectado ahora no coincide con lo que confirmaste: revísalo cambio por cambio"))
            }
            if p.isConfirmed, !p.ambiguous.isEmpty {
                Button { sheet = .configure } label: {
                    Label("^[\(p.ambiguous.count) clave por confirmar](inflect: true)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .padding(.leading, 6)
            }
            // «Compilar para…» lives in the «Apunta a» menu: a loose button here floated mid-header.
        }
        .font(.callout)
        .controlSize(.small)
    }

    private func menu(_ p: DestinationProfile) -> some View {
        Menu {
            ForEach(p.destinations) { d in
                Button { choose(d, p) } label: {
                    if d.id == (runDestination(p) ?? p.configMatch)?.id { Label(d.name, systemImage: "checkmark") } else { Text(d.name) }
                }
            }
            Divider()
            Button("Compilar para…") { compile(nil, p) }
            if p.isConfirmed { Button("Editar destinos…") { sheet = .edit } }
            Button("Configurar destinos…") { sheet = .configure }
        } label: {
            Text((runDestination(p) ?? p.configMatch)?.name ?? String(localized: "valores propios"))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(runDestination(p) == nil ? currentHelp(p)
              : String(localized: "«Ejecutar» y «Compilar e instalar» usan este destino; el código no se modifica"))
    }

    /// S46: destination picked for a device app (Gradle); nil for every other kind of project.
    private func runDestination(_ p: DestinationProfile) -> Destination? {
        guard case .gradle = p.mode else { return nil }
        return AndroidDestinationBuild.runDestination(p.destinations, store: p.store)
    }

    private func currentHelp(_ p: DestinationProfile) -> String {
        let lines = p.slots.compactMap { r in p.current[r.key].map { "\(r.label): \(ConfigText.mask($0))" } }
        return ([String(localized: "Leído del código, se actualiza solo si lo cambias a mano:")] + lines).joined(separator: "\n")
    }

    /// «· Compilado Local»: separator and label secondary, value primary; one line.
    private func fact(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: "·").foregroundStyle(.tertiary)
            Text(label).foregroundStyle(.secondary)
            Text(verbatim: value)
        }
        .lineLimit(1)
    }

    private func installedHelp(_ app: InstalledApp, comparable: Bool) -> String {
        var lines = [String(localized: "Leído dentro del apk instalado en \(app.deviceName) · \(app.serial)")]
        if let v = app.fingerprint.version { lines.append(String(localized: "Versión \(v)")) }
        if let u = app.fingerprint.updated { lines.append(String(localized: "Instalado: \(u)")) }
        if !comparable { lines.append(String(localized: "El apk no trae ninguna clave de destino para comparar")) }
        return lines.joined(separator: "\n")
    }

    /// Modification dates of the files the profile was read from (configs + latest artifact).
    private func signature() -> [String: Date] {
        guard let p = profile else { return [:] }
        let fm = FileManager.default
        var out: [String: Date] = [:]
        for f in p.sources.map(\.file) + [p.latestArtifact].compactMap({ $0 }) {
            if let d = (try? fm.attributesOfItem(atPath: f))?[.modificationDate] as? Date { out[f] = d }
        }
        return out
    }

    /// S39: «Compilar para…» from ⌘K, once this project's profile is loaded.
    private func openRequested(_ req: PaletteRequest?) {
        guard let req, req.project == project.id, let p = profile else { return }
        ws.paletteRequest = nil
        switch req.sheet {
        case .compileFor: compile(nil, p)
        }
    }

    /// S29b: the first change made FROM the app asks to confirm what was detected; reading never does.
    private func compile(_ id: String?, _ p: DestinationProfile) {
        sheet = p.isConfirmed ? .compile(id) : .configure
    }

    /// Files projects: picking a destination writes it (confirmed). Android (S46): it becomes the destination
    /// «Ejecutar» installs and opens. ERP only changes through a build.
    private func choose(_ d: Destination, _ p: DestinationProfile) {
        guard p.isConfirmed else { sheet = .configure; return }
        switch p.mode {
        case .files: pendingWrite = d
        case .gradle: ws.setRunDestination(project, d)
        default: compile(d.id, p)
        }
    }

    @ViewBuilder private var status: some View {
        if let run {
            Button { sheet = .compile(run.destination.id) } label: { DestinationRunStatus(run: run) }
                .buttonStyle(.plain)
        }
    }
}

enum DestinationSheet: Identifiable {
    case compile(String?)
    case edit
    case configure
    case changes

    var id: String {
        switch self {
        case .compile(let d): "compile|" + (d ?? "")
        case .edit: "edit"
        case .configure: "configure"
        case .changes: "changes"
        }
    }
}

/// One line: running, verified, mismatches (red, in place: no bell), written or failed.
struct DestinationRunStatus: View {
    let run: DestinationRun

    var body: some View {
        HStack(spacing: 4) {
            switch run.state {
            case .running:
                ProgressView().controlSize(.mini)
                Text("Compilando para «\(run.destination.name)»…").foregroundStyle(.secondary)
            case .verifying:
                ProgressView().controlSize(.mini)
                Text("Verificando dentro del compilado…").foregroundStyle(.secondary)
            case .done(let v) where !v.mismatches.isEmpty:
                Label("No coincide con «\(run.destination.name)»: \(v.mismatches[0].text)", systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .help(v.mismatches.map(\.text).joined(separator: "\n"))
            case .done(let v) where v.checked > 0:
                Label("Verificado para «\(run.destination.name)» · ^[\(v.checked) clave](inflect: true)", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            case .done:
                Text("Compilado para «\(run.destination.name)» (sin claves que verificar)").foregroundStyle(.secondary)
            case .written(let files):
                Label("Escrito en ^[\(files.count) archivo](inflect: true)", systemImage: "checkmark")
                    .foregroundStyle(.green)
                    .help(files.joined(separator: "\n"))
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
    }
}

enum DestinationText {
    /// "data/src/main/resources/properties/ERPConfig.properties" -> "data · ERPConfig.properties"
    static func file(_ path: String) -> String {
        let parts = path.split(separator: "/")
        guard parts.count > 1, let first = parts.first, let last = parts.last else { return path }
        return "\(first) · \(last)"
    }
}
