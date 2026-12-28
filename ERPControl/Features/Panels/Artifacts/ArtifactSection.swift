import SwiftUI

/// One build artifact: name, created/updated, size, path, facts read from inside and where it points.
/// Same title + info Grid pattern as a service header.
struct ArtifactSection: View {
    let artifact: BuildArtifact
    let endpoints: [ArtifactEndpoint]
    /// "target/", "copia desplegada en esta Mac"…
    var caption: String? = nil
    /// "Compilado para": who the endpoints say it was built for.
    var builtFor: String? = nil

    private var services: [ArtifactEndpoint] { endpoints.filter { $0.raw.role == .service } }
    private var databases: [ArtifactEndpoint] { endpoints.filter { $0.raw.role == .database } }
    private var facts: ArtifactFacts { artifact.inspection.facts }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: artifact.kind.icon).foregroundStyle(.secondary)
                Text(artifact.name).font(.headline).textSelection(.enabled)
                if let caption { Text(caption).foregroundStyle(.secondary) }
                Spacer()
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: artifact.path)]) } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("Mostrar en Finder")
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 3) {
                row("Estado", ArtifactText.change(artifact))
                row("Tamaño", ByteCountFormatter.string(fromByteCount: artifact.size, countStyle: .file) + " · " + artifact.kind.label)
                row("Ruta", artifact.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                if let v = facts.versionName {
                    row("Versión", [v + (facts.versionCode.map { " (\($0))" } ?? ""), facts.buildType].compactMap { $0 }.joined(separator: " · "))
                }
                if let id = facts.applicationId { row("Paquete", id) }
                if let root = facts.contextRoot { row("Contexto en servidor", root) }
                ForEach(facts.switches.keys.sorted(), id: \.self) { k in
                    row(k == "modo.produccion" ? "Modo producción" : LocalizedStringKey(k), facts.switches[k] ?? "")
                }
                if let builtFor { row("Compilado para", builtFor) }
                if services.isEmpty && databases.isEmpty {
                    row("Apunta a", artifact.inspection.note ?? String(localized: "no encontré direcciones dentro"))
                }
                ForEach(Array(services.enumerated()), id: \.element.id) { i, e in
                    GridRow {
                        Text(i == 0 ? "Apunta a" : "").foregroundStyle(.secondary)
                        EndpointLine(endpoint: e)
                    }
                }
                ForEach(Array(databases.enumerated()), id: \.element.id) { i, e in
                    GridRow {
                        Text(i == 0 ? "Base de datos" : "").foregroundStyle(.secondary)
                        EndpointLine(endpoint: e, database: true)
                    }
                }
            }
            .font(.callout)
        }
    }

    private func row(_ k: LocalizedStringKey, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled).monospacedDigit()
        }
    }
}

/// "Local  url.erp.rest  http://localhost:38080/api" + the reason under it.
struct EndpointLine: View {
    let endpoint: ArtifactEndpoint
    var database = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(endpoint.placement.label).foregroundStyle(endpoint.placement.tint).fontWeight(.medium)
                Text(endpoint.key).foregroundStyle(.secondary)
                if let f = endpoint.raw.flavor { Text(verbatim: f).foregroundStyle(.secondary) }
                value
                if !endpoint.siblings.isEmpty {
                    Text("+\(endpoint.siblings.count)").foregroundStyle(.secondary)
                        .help(endpoint.siblings.map { "\($0.key) = \($0.value)" }.joined(separator: "\n"))
                }
            }
            Text(endpoint.reason).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .help(String(localized: "Leído de \(endpoint.raw.source)"))
    }

    @ViewBuilder private var value: some View {
        if database, let p = endpoint.parsed {
            Text(verbatim: p.databaseText).textSelection(.enabled)
        } else if let url = URL(string: endpoint.value), ["http", "https"].contains(url.scheme ?? "") {
            Link(endpoint.value, destination: url)
        } else {
            Text(verbatim: endpoint.value).textSelection(.enabled)
        }
    }
}

extension EndpointPlacement {
    var tint: Color {
        switch self {
        case .local: .green
        case .sameHost, .lan: .orange
        case .external: .blue
        case .unknown: .secondary
        }
    }
}

enum ArtifactText {
    /// "Actualizado hace 25 min · 23 nov 2026, 15:02"
    static func change(_ a: BuildArtifact) -> String {
        let relative = a.modified.formatted(.relative(presentation: .named))
        let absolute = a.modified.formatted(date: .abbreviated, time: .shortened)
        return "\(a.change.label) \(relative) · \(absolute)"
    }
}
