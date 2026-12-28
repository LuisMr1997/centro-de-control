import SwiftUI

/// «Editar destinos…»: the project's destinations with their role values, and which key of which file holds each
/// role (auto-detected with its reason; dubious ones asked once and remembered) (S28).
struct EditDestinationsSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let project: Project

    @State private var destinations: [Destination] = []
    @State private var bindings: [KeyBinding] = []
    @State private var selected: String?
    /// destination id -> part -> value typed (Keychain on save).
    @State private var secrets: [String: [BindingPart: String]] = [:]
    @State private var loaded = false

    private var profile: DestinationProfile? { ws.destinations.profile(project.path) }
    private var slots: [DestinationSlot] {
        Array(Set((profile?.slots ?? []) + bindings.compactMap(\.slot))).sorted()
    }
    private var needsCredentials: Bool { bindings.contains { $0.role == .database && $0.part.isSecret } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Editar destinos").font(.title2.bold())
                Text("Cada destino guarda un valor por rol; cada clave de cada archivo se enlaza a un rol, aunque se llame distinto.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                destinationList.frame(width: 210)
                editor.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: 230)
            Divider()
            HStack {
                Text("Claves enlazadas").font(.headline)
                let pending = bindings.filter(\.isAmbiguous).count
                if pending > 0 { Text("^[\(pending) por confirmar](inflect: true)").foregroundStyle(.orange) }
                Spacer()
            }
            bindingTable
            HStack {
                Text("Se guarda en \(DestinationStore.file(project.path).replacingOccurrences(of: NSHomeDirectory(), with: "~")); las credenciales, en el llavero.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Guardar") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 940, height: 640)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded, let p = profile else { return }
        loaded = true
        destinations = p.store.destinations   // the computed «Esta Mac <IP>» twins (S33) are not in the store: not editable
        bindings = p.bindings
        selected = p.configMatch?.id ?? destinations.first?.id
        // the Keychain is read only when some key really takes a database user/password
        if needsCredentials {
            for d in destinations { secrets[d.id] = DestinationSecrets.secrets(project: project.path, destination: d.id) }
        }
    }

    // MARK: Destinations

    private var destinationList: some View {
        VStack(spacing: 0) {
            List(selection: $selected) {
                ForEach(destinations) { d in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.name)
                        if let o = d.origin { Text("propuesto: \(o)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    }
                    .tag(Optional(d.id))
                }
            }
            HStack(spacing: 4) {
                Button { add() } label: { Image(systemName: "plus") }.help("Nuevo destino")
                Button { remove() } label: { Image(systemName: "minus") }.disabled(selected == nil).help("Quitar el destino")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(6)
        }
        .border(Color(nsColor: .separatorColor))
    }

    private func add() {
        var n = destinations.count + 1
        while destinations.contains(where: { $0.id == "destino-\(n)" }) { n += 1 }
        let d = Destination(id: "destino-\(n)", name: String(localized: "Destino \(String(n))"),
                            values: destinations.first(where: { $0.id == selected })?.values ?? [:])
        destinations.append(d)
        selected = d.id
    }

    private func remove() {
        destinations.removeAll { $0.id == selected }
        selected = destinations.first?.id
    }

    @ViewBuilder private var editor: some View {
        if let i = destinations.firstIndex(where: { $0.id == selected }) {
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        Text("Nombre").foregroundStyle(.secondary)
                        TextField("Nombre", text: $destinations[i].name).labelsHidden()
                    }
                    ForEach(slots) { r in
                        GridRow {
                            Text(r.label).foregroundStyle(.secondary)
                            if r.role.kind == .bool {
                                Toggle("", isOn: Binding(get: { destinations[i].value(r)?.lowercased() == "true" },
                                                         set: { destinations[i].values[r.key] = $0 ? "true" : "false" }))
                                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                            } else {
                                // credentials never live here (S29a(4)): user/password go to the Keychain fields below
                                TextField(r.role.placeholder, text: Binding(get: { destinations[i].values[r.key] ?? "" },
                                                                            set: { destinations[i].values[r.key] = ConfigText.stripCredentials($0) }))
                                    .labelsHidden()
                                    .font(.callout.monospaced())
                            }
                        }
                    }
                    if needsCredentials {
                        let id = destinations[i].id
                        GridRow {
                            Text("Usuario BD").foregroundStyle(.secondary)
                            TextField("usuario", text: secretBinding(id, .user)).labelsHidden()
                        }
                        GridRow {
                            Text("Contraseña BD").foregroundStyle(.secondary)
                            SecureField("contraseña", text: secretBinding(id, .password)).labelsHidden()
                        }
                    }
                }
                .padding(.vertical, 4)
                .padding(.trailing, 4)
            }
        } else {
            ContentUnavailableView("Sin destinos", systemImage: "point.3.connected.trianglepath.dotted",
                                   description: Text("Crea uno con +."))
        }
    }

    private func secretBinding(_ id: String, _ part: BindingPart) -> Binding<String> {
        Binding(get: { secrets[id]?[part] ?? "" }, set: { secrets[id, default: [:]][part] = $0 })
    }

    // MARK: Bindings

    private struct Option: Hashable {
        let slot: DestinationSlot?
        let part: BindingPart
        var label: String {
            guard let slot else { return String(localized: "Sin rol") }
            return part == .whole ? slot.label : "\(slot.label) · \(part.label)"
        }
    }

    private var options: [Option] {
        [Option(slot: nil, part: .whole)]
            + Set(slots + DestinationRole.allCases.map { DestinationSlot(role: $0) }).sorted().map { Option(slot: $0, part: .whole) }
            + [Option(slot: DestinationSlot(role: .devServer), part: .host), Option(slot: DestinationSlot(role: .devServer), part: .port),
               Option(slot: DestinationSlot(role: .database), part: .user), Option(slot: DestinationSlot(role: .database), part: .password)]
    }

    private var bindingTable: some View {
        Table(bindings) {
            TableColumn("Archivo") { b in
                Text(verbatim: (b.file as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).help(b.file)
            }
            .width(min: 110, ideal: 170)
            TableColumn("Clave") { b in
                Text(verbatim: b.key).font(.callout.monospaced()).foregroundStyle(b.isAmbiguous ? Color.orange : Color.primary)
            }
            .width(min: 100, ideal: 150)
            TableColumn("Valor actual") { b in
                Text(verbatim: b.current).lineLimit(1).truncationMode(.middle).help(b.current)
            }
            .width(min: 90, ideal: 150)
            TableColumn("Rol") { b in
                Picker("Rol", selection: Binding(get: { Option(slot: b.slot, part: b.part) }, set: { choose($0, for: b) })) {
                    ForEach(options(for: b), id: \.self) { o in Text(o.label).tag(o) }
                }
                .labelsHidden()
            }
            .width(min: 130, ideal: 160)
            TableColumn("Por qué") { b in
                Text(b.isAmbiguous ? String(localized: "¿\(b.candidates.map(\.label).joined(separator: " o "))? · \(b.reason)") : b.reason)
                    .foregroundStyle(b.isAmbiguous ? Color.orange : Color.secondary)
                    .lineLimit(1).help(b.reason)
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// Ambiguous keys offer their candidates first.
    private func options(for b: KeyBinding) -> [Option] {
        let current = Option(slot: b.slot, part: b.part)
        var list = options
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
    }

    private func save() {
        guard var store = profile?.store else { dismiss(); return }
        // ids follow the names the first time (the folder of compilados uses them), never collide
        var seen = Set<String>()
        store.destinations = destinations.map { d in
            var c = d
            c.name = d.name.trimmingCharacters(in: .whitespaces).isEmpty ? d.id : d.name.trimmingCharacters(in: .whitespaces)
            c.values = d.values.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
            if c.id.hasPrefix("destino-") { c.id = Destination.slug(c.name) }
            // typed by the user in a confirmed setup: theirs, not a guess
            if store.isConfirmed { c.confirmed = true }
            while !seen.insert(c.id).inserted { c.id += "-2" }
            return c
        }
        for (old, new) in zip(destinations, store.destinations) where needsCredentials {
            for part in [BindingPart.user, .password] {
                let account = DestinationSecrets.account(project: project.path, destination: new.id, part: part)
                let value = secrets[old.id]?[part] ?? ""
                if value != (DestinationSecrets.read(account) ?? "") { DestinationSecrets.write(value, account: account) }
            }
        }
        ws.destinations.save(store, bindings: bindings)
        dismiss()
    }
}
