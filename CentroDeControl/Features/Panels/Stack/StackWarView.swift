import SwiftUI

/// "Compilado (war)" of an ERP service: warnings, the war in target/ and the copy deployed in this Mac.
struct StackWarView: View {
    let report: StackWarReport
    /// runtime/compilados/<destino> groups holding this service's war (S28).
    var kept: [CompiledForDestination] = []
    var service: String? = nil

    private var keptHere: [CompiledForDestination] { kept.filter { g in g.items.contains { $0.service == service } } }

    var body: some View {
        if report.target == nil && report.deployed == nil && keptHere.isEmpty && report.loading {
            ProgressView("Leyendo los war…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if report.target == nil && report.deployed == nil && keptHere.isEmpty {
            ContentUnavailableView("Sin war compilado", systemImage: "shippingbox",
                                   description: Text("Compílalo con «Levantar» o con Maven: el war de target/ aparece aquí con a dónde apunta."))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !report.warnings.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(report.warnings, id: \.self) { w in
                                Label(w, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .font(.callout)
                        Divider()
                    }
                    if let t = report.target {
                        ArtifactSection(artifact: t, endpoints: report.endpoints, caption: "target/",
                                        builtFor: StackArtifacts.label(report.builtFor))
                    }
                    if let d = report.deployed {
                        if report.target != nil { Divider() }
                        ArtifactSection(artifact: d, endpoints: report.deployedEndpoints,
                                        caption: String(localized: "copia desplegada en esta Mac"),
                                        builtFor: StackArtifacts.label(EndpointClassifier.target(report.deployedEndpoints)))
                    }
                    ForEach(keptHere) { g in
                        Divider()
                        DestinationCompiledSection(group: g, service: service)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
