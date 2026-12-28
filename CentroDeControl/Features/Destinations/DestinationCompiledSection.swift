import SwiftUI

/// Builds kept for one destination (S28) inside «Compilados»: the destination, whether every bound key inside
/// matches it (red in place when not), and each artifact with the usual section.
struct DestinationCompiledSection: View {
    @Environment(Workspace.self) private var ws
    let group: CompiledForDestination
    /// ERP: only this service's war.
    var service: String? = nil

    private var items: [(artifact: BuildArtifact, verification: DestinationVerification, service: String?)] {
        group.items.filter { service == nil || $0.service == service }
    }

    var body: some View {
        if !items.isEmpty {
            let ctx = ws.artifactContext
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(.secondary)
                    Text("Compilado para «\(group.name)»").font(.headline)
                    Text(verbatim: group.folder.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    Spacer()
                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: group.folder)) } label: { Image(systemName: "folder") }
                        .buttonStyle(.borderless).help("Abrir la carpeta")
                }
                ForEach(items, id: \.artifact.id) { item in
                    verification(item.verification)
                    let endpoints = EndpointClassifier.classify(item.artifact.inspection.endpoints, ctx)
                    ArtifactSection(artifact: item.artifact, endpoints: endpoints, caption: item.service)
                }
            }
        }
    }

    @ViewBuilder private func verification(_ v: DestinationVerification) -> some View {
        if !v.mismatches.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(v.mismatches) { m in
                    Label(m.text, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                }
            }
            .font(.callout)
        } else if v.checked > 0 {
            Label("Verificado: ^[\(v.checked) clave](inflect: true) igual que en «\(group.name)»", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green).font(.callout)
        }
    }
}
