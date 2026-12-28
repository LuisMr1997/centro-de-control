import SwiftUI

/// S38: the changes since the confirmation, one per row: «Aceptar» keeps what the code says now, «Descartar» keeps
/// the confirmed setup and stops counting it. Each answer is saved at once.
struct DestinationChangesSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let project: Project
    var openConfigure: () -> Void

    private var profile: DestinationProfile? { ws.destinations.profile(project.path) }
    private var items: [DestinationDiff.Item] { profile?.diff?.items ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Cambios desde la confirmación").font(.title3.bold())
                Text("Lo que el código dice ahora frente a lo que confirmaste. Acepta lo que quieras usar; descarta lo que deba quedarse como estaba.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            Divider()
            if items.isEmpty {
                ContentUnavailableView("Todo revisado", systemImage: "checkmark.circle",
                                       description: Text("No quedan cambios por revisar."))
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                List(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: icon(item)).foregroundStyle(.orange).frame(width: 16)
                        Text(verbatim: item.text).lineLimit(2).textSelection(.enabled)
                        Spacer(minLength: 8)
                        Button("Descartar") { answer(item, accept: false) }
                        Button("Aceptar") { answer(item, accept: true) }.buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
                .frame(minHeight: 160, maxHeight: 320)
            }
            Divider()
            HStack {
                Button("Revisar todo en Configurar destinos…") { dismiss(); openConfigure() }
                Spacer()
                Button("Listo") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 620)
    }

    private func icon(_ item: DestinationDiff.Item) -> String {
        switch item {
        case .value: "arrow.left.arrow.right"
        case .newKey: "plus.circle"
        case .goneKey: "minus.circle"
        case .newDestination: "server.rack"
        }
    }

    private func answer(_ item: DestinationDiff.Item, accept: Bool) {
        guard let p = profile else { return }
        var store = p.store
        if accept { store.accept(item) } else { store.ignore(item) }
        ws.destinations.save(store, bindings: store.bindings)
        Task { await ws.refreshDestinations(project) }
    }
}
