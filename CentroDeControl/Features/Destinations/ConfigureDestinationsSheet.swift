import SwiftUI

/// «Configurar destinos» (S29b): what detection found — keys with their role/service and why, services, environments
/// with the file each comes from, the destinations it proposes — corrected by the user and confirmed ONCE. Until
/// then nothing is written or built for; afterwards «Volver a detectar» shows what changed against the confirmed setup.
struct ConfigureDestinationsSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let project: Project
    /// servicios / entornos / destinos (screenshots); nil = Claves.
    var initialSegment: String? = nil

    enum Segment: Hashable { case keys, services, environments, destinations }

    @State private var segment = Segment.keys
    @State private var bindings: [KeyBinding] = []
    @State private var destinations: [Destination] = []
    @State private var fileEnvironments: [String: String] = [:]
    @State private var loaded = false
    @State private var detecting = false
    @State private var selectedDestination: String?

    private var profile: DestinationProfile? { ws.destinations.profile(project.path) }
    private var pending: Int { bindings.filter(\.isAmbiguous).count }
    private var services: [DestinationDetection.Service] { DestinationDetection.services(bindings) }
    private var configFiles: [String] { (profile?.sources ?? []).map(\.file).filter { f in bindings.contains { $0.file == f } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Configurar destinos").font(.title2.bold())
                Text(profile?.isConfirmed == true
                     ? "Configuración confirmada. Si cambias algo, confírmalo de nuevo; lo detectado nunca reemplaza lo que elegiste."
                     : "Revisa lo que se detectó y confírmalo una vez. Hasta entonces no se escribe ni se compila nada para ningún destino.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let diff = profile?.diff, !diff.isEmpty { changes(diff) }
            Picker("Vista", selection: $segment) {
                Text("Claves · \(String(bindings.count))").tag(Segment.keys)
                Text("Servicios · \(String(services.count))").tag(Segment.services)
                Text("Entornos · \(String(environments.count))").tag(Segment.environments)
                Text("Destinos · \(String(destinations.count))").tag(Segment.destinations)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Group {
                switch segment {
                case .keys: keyTable
                case .services: serviceTable
                case .environments: environmentTable
                case .destinations: destinationTable
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .padding(16)
        .frame(width: 980, height: 660)
        .onAppear(perform: load)
    }

    // MARK: State

    private func load() {
        guard !loaded, let p = profile else { return }
        loaded = true
        reset(from: p)
        segment = (initialSegment ?? LaunchHooks.destinationsSegment).flatMap { ["servicios": .services, "entornos": .environments, "destinos": .destinations][$0] } ?? .keys
    }

    private func reset(from p: DestinationProfile) {
        bindings = p.bindings
        fileEnvironments = p.store.fileEnvironments ?? [:]
        // the computed «Esta Mac <IP>» twins (S33) live outside the store: they are not configured here
        destinations = merged(stored: p.store, proposals: p.detection?.proposals ?? [])
    }

    /// Stored destinations keep their ids (builds per destination use them) and names; an unconfirmed one takes the
    /// freshly detected values; proposals not stored yet are added.
    private func merged(stored: ProjectDestinations, proposals: [Destination]) -> [Destination] {
        var out = stored.destinations.map { s -> Destination in
            guard let p = proposals.first(where: { $0.id == s.id }) else { return s }
            var d = s
            if !s.isConfirmed { d.values = p.values }
            d.environment = p.environment ?? s.environment
            d.files = p.files ?? s.files
            d.note = p.note
            return d
        }
        for p in proposals where !out.contains(where: { $0.id == p.id || $0.values == p.values }) { out.append(p) }
        return out
    }

    /// A role or environment changed: the proposals follow (the user's confirmed values do not).
    private func repropose() {
        guard let p = profile, let detection = p.detection else { return }
        var c = ws.destinationContext(project)
        c.storeFolder = DestinationStore.folder
        let input = DestinationScan.seederInput(detection, bindings: bindings, context: c, fileEnvironments: fileEnvironments)
        var store = p.store
        let proposed = Set(detection.proposals.map(\.id))
        store.destinations = destinations.filter { $0.isConfirmed || !proposed.contains($0.id) }
        destinations = merged(stored: store, proposals: DestinationSeeder.propose(input))
    }

    private func redetect() {
        detecting = true
        Task {
            await ws.refreshDestinations(project)
            if let p = profile { reset(from: p) }
            detecting = false
        }
    }

    private func confirm() {
        guard var store = profile?.store else { dismiss(); return }
        var seen = Set<String>()
        store.destinations = destinations.map { d in
            var c = d
            c.name = d.name.trimmingCharacters(in: .whitespaces).isEmpty ? d.id : d.name.trimmingCharacters(in: .whitespaces)
            while !seen.insert(c.id).inserted { c.id += "-2" }
            return c
        }
        store.fileEnvironments = fileEnvironments.isEmpty ? nil : fileEnvironments
        ws.destinations.confirm(store, bindings: bindings)
        dismiss()
        Task { await ws.refreshDestinations(project) }
    }

    // MARK: Changes since the confirmation

    private func changes(_ diff: DestinationDiff) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label("^[\(diff.count) cambio](inflect: true) desde que confirmaste", systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.orange).font(.callout.weight(.medium))
                Spacer()
                Button("Usar lo detectado") { adopt(diff) }.controlSize(.small)
            }
            ForEach(diff.values) { v in
                Text(verbatim: "\(v.destination) · \(v.slot.label): \(v.confirmed.map(ConfigText.mask) ?? "—") → \(v.detected.map(ConfigText.mask) ?? "—")")
            }
            ForEach(diff.newKeys) { b in Text("Clave nueva: \(b.file) · \(b.key) → \(b.slot?.label ?? "")") }
            ForEach(diff.goneKeys) { b in Text("Ya no está: \(b.file) · \(b.key)") }
            ForEach(diff.newDestinations) { d in Text("Entorno nuevo: \(d.name) (\(d.origin ?? ""))") }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(8)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    /// Copies the detected values into the working destinations; nothing is saved until «Confirmar».
    private func adopt(_ diff: DestinationDiff) {
        for v in diff.values {
            guard let i = destinations.firstIndex(where: { $0.name == v.destination }) else { continue }
            destinations[i].values[v.slot.key] = v.detected
        }
        for d in diff.newDestinations where !destinations.contains(where: { $0.id == d.id }) { destinations.append(d) }
    }

    // MARK: Keys

    private struct Option: Hashable {
        let slot: DestinationSlot?
        let part: BindingPart
        var label: String {
            guard let slot else { return String(localized: "Sin rol") }
            return part == .whole ? slot.label : "\(slot.label) · \(part.label)"
        }
    }

    private func options(for b: KeyBinding) -> [Option] {
        var list = [Option(slot: nil, part: .whole)]
        let slots = Set(services.map(\.slot)).union(DestinationRole.allCases.map { DestinationSlot(role: $0) })
        list += slots.sorted().map { Option(slot: $0, part: .whole) }
        list += [Option(slot: DestinationSlot(role: .devServer), part: .host), Option(slot: DestinationSlot(role: .devServer), part: .port),
                 Option(slot: DestinationSlot(role: .database), part: .user), Option(slot: DestinationSlot(role: .database), part: .password)]
        let current = Option(slot: b.slot, part: b.part)
        if !list.contains(current) { list.append(current) }
        return list
    }

    private func choose(_ o: Option, for b: KeyBinding) {
        guard let i = bindings.firstIndex(where: { $0.id == b.id }) else { return }
        bindings[i].role = o.slot?.role
        bindings[i].service = o.slot?.service
        bindings[i].part = o.part
        bindings[i].confirmed = true
        bindings[i].candidates = []
        bindings[i].reason = String(localized: "elegido por ti")
        repropose()
    }

    private func environmentName(_ file: String) -> String {
        DestinationSeeder.environment(of: file, overrides: fileEnvironments)?.name ?? String(localized: "Todos")
    }

    private var keyTable: some View {
        Table(bindings) {
            TableColumn("Archivo") { b in
                Text(verbatim: b.file).lineLimit(1).truncationMode(.head).help(b.file)
            }
            .width(min: 100, ideal: 150)
            TableColumn("Entorno") { b in Text(environmentName(b.file)).foregroundStyle(.secondary) }
                .width(min: 60, ideal: 80)
            TableColumn("Clave") { b in
                Text(verbatim: b.key).font(.callout.monospaced()).foregroundStyle(b.isAmbiguous ? Color.orange : Color.primary)
            }
            .width(min: 110, ideal: 170)
            TableColumn("Valor actual") { b in
                Text(verbatim: b.current).lineLimit(1).truncationMode(.middle).help(b.current)
            }
            .width(min: 90, ideal: 140)
            TableColumn("Rol · servicio") { b in
                Picker("Rol", selection: Binding(get: { Option(slot: b.slot, part: b.part) }, set: { choose($0, for: b) })) {
                    ForEach(options(for: b), id: \.self) { o in Text(o.label).tag(o) }
                }
                .labelsHidden()
            }
            .width(min: 140, ideal: 170)
            TableColumn("Por qué") { b in
                Text(b.isAmbiguous ? String(localized: "¿\(b.candidates.map(\.label).joined(separator: " o "))? · \(b.reason)") : b.reason)
                    .foregroundStyle(b.isAmbiguous ? Color.orange : Color.secondary)
                    .lineLimit(1).help(b.reason)
            }
        }
    }

    // MARK: Services

    private var serviceTable: some View {
        Table(services) {
            TableColumn("Servicio") { s in Text(s.label).fontWeight(.medium) }
                .width(min: 140, ideal: 200)
            TableColumn("Claves") { s in
                let keys = Array(Set(s.keys.map { RoleDetector.bareKey($0.key) })).sorted()
                Text(verbatim: keys.joined(separator: ", ")).font(.callout.monospaced()).lineLimit(1).help(s.keys.map { "\($0.file) · \($0.key)" }.joined(separator: "\n"))
            }
            .width(min: 200, ideal: 360)
            TableColumn("Por qué") { s in
                Text(Array(Set(s.keys.map(\.reason))).sorted().joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    // MARK: Environments

    private struct FileRow: Identifiable, Hashable {
        let file: String
        var id: String { file }
    }

    private var environments: [ConfigEnvironment] {
        Array(Set(configFiles.compactMap { DestinationSeeder.environment(of: $0, overrides: fileEnvironments) }))
            .sorted { $0.id < $1.id }
    }

    private var environmentChoices: [(id: String, name: String)] {
        var list: [(String, String)] = [("", String(localized: "Todos (sin entorno)"))]
        for k in [ConfigEnvironment.Kind.local, .pruebas, .produccion] { let e = ConfigEnvironment.make(kind: k, variant: ""); list.append((e.id, e.name)) }
        for f in configFiles {
            guard let e = EnvironmentClassifier.environment(file: f), !list.contains(where: { $0.0 == e.id }) else { continue }
            list.append((e.id, e.name))
        }
        return list
    }

    private var environmentTable: some View {
        Table(configFiles.map(FileRow.init)) {
            TableColumn("Archivo") { r in Text(verbatim: r.file).lineLimit(1).truncationMode(.head).help(r.file) }
                .width(min: 200, ideal: 320)
            TableColumn("Entorno") { r in
                Picker("Entorno", selection: Binding(
                    get: { fileEnvironments[r.file] ?? EnvironmentClassifier.environment(file: r.file)?.id ?? "" },
                    set: { new in
                        let detected = EnvironmentClassifier.environment(file: r.file)?.id ?? ""
                        fileEnvironments[r.file] = new == detected ? nil : new
                        repropose()
                    })) {
                    ForEach(environmentChoices, id: \.id) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
            }
            .width(min: 140, ideal: 170)
            TableColumn("Por qué") { r in
                Text(fileEnvironments[r.file] != nil ? String(localized: "elegido por ti")
                     : EnvironmentClassifier.environment(file: r.file) == nil ? String(localized: "el nombre no indica entorno: vale para todos")
                     : String(localized: "nombre del archivo"))
                    .foregroundStyle(.secondary)
            }
            TableColumn("Claves") { r in Text(verbatim: String(bindings.filter { $0.file == r.file && $0.role != nil }.count)).foregroundStyle(.secondary) }
                .width(50)
        }
    }

    // MARK: Destinations

    /// Same layout as «Editar destinos»: the list on the left, the selected destination's values on the right.
    private var destinationTable: some View {
        HStack(alignment: .top, spacing: 12) {
            List(selection: $selectedDestination) {
                ForEach(destinations) { d in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.name)
                        Text(d.isConfirmed ? String(localized: "confirmado") : String(localized: "por confirmar"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(Optional(d.id))
                }
            }
            .frame(width: 210)
            .border(Color(nsColor: .separatorColor))
            destinationDetail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { if selectedDestination == nil { selectedDestination = destinations.first?.id } }
    }

    @ViewBuilder private var destinationDetail: some View {
        if let i = destinations.firstIndex(where: { $0.id == selectedDestination }) {
            let d = destinations[i]
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        Text("Nombre").foregroundStyle(.secondary)
                        TextField("Nombre", text: $destinations[i].name).labelsHidden().frame(maxWidth: 280)
                    }
                    if let env = d.environment.flatMap(ConfigEnvironment.from(id:)) {
                        GridRow {
                            Text("Entorno").foregroundStyle(.secondary)
                            Text(env.name)
                        }
                    }
                    GridRow {
                        Text("Sale de").foregroundStyle(.secondary)
                        Text(verbatim: (d.files ?? []).isEmpty ? (d.origin ?? "—") : (d.files ?? []).joined(separator: "\n"))
                            .textSelection(.enabled)
                    }
                    if let note = d.note {
                        GridRow {
                            Text("")
                            Label(note, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    let lines = d.values.compactMap { k, v in DestinationSlot(key: k).map { ($0, v) } }.sorted { $0.0 < $1.0 }
                    ForEach(lines, id: \.0) { slot, value in
                        GridRow {
                            Text(slot.label).foregroundStyle(.secondary)
                            Text(verbatim: ConfigText.mask(value)).font(.callout.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        } else {
            ContentUnavailableView("Sin destinos", systemImage: "point.3.connected.trianglepath.dotted",
                                   description: Text("No hay valores detectados para ningún entorno."))
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if pending > 0 {
                Button { segment = .keys } label: {
                    Text("Elige el rol de ^[\(pending) clave dudosa](inflect: true)").foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            } else {
                Text("Se guarda en la app; las credenciales nunca, ni en el JSON ni en pantalla.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { redetect() } label: {
                if detecting { ProgressView().controlSize(.small) } else { Text("Volver a detectar") }
            }
            .disabled(detecting)
            Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Confirmar") { confirm() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(pending > 0 || destinations.isEmpty)
        }
    }
}
