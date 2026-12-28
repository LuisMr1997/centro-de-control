import SwiftUI

/// "Compilados" of a project (S27): every build output its stack leaves (war/jar, apk, dist/.next…, recipe
/// globs), created or updated and when, and where each one points, read from inside it.
struct ArtifactsView: View {
    @Environment(Workspace.self) private var ws
    let project: Project

    private var artifacts: [BuildArtifact] { ws.artifacts.artifacts(project.path) }
    /// Builds «Compilar para…» kept per destination (S28).
    private var kept: [CompiledForDestination] { ws.destinations.profile(project.path)?.compiled ?? [] }

    var body: some View {
        let ctx = ws.artifactContext
        VStack(alignment: .leading, spacing: 0) {
            header.padding(12)
            Divider()
            if artifacts.isEmpty && kept.isEmpty {
                ContentUnavailableView("Sin compilados", systemImage: "shippingbox",
                                       description: Text("Cuando compiles este proyecto, su resultado (war, apk, dist…) aparece aquí con a dónde apunta."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(kept) { g in
                            DestinationCompiledSection(group: g)
                            Divider()
                        }
                        ForEach(artifacts) { a in
                            let endpoints = EndpointClassifier.classify(a.inspection.endpoints, ctx)
                            ArtifactSection(artifact: a, endpoints: endpoints,
                                            caption: a.module == "." ? nil : a.module,
                                            builtFor: a.kind == .war || a.kind == .jar || a.kind == .ear
                                                ? StackArtifacts.label(EndpointClassifier.target(endpoints)) : nil)
                            if a.id != artifacts.last?.id { Divider() }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: project.id) {
            while !Task.isCancelled {
                await ws.refreshArtifacts(project)
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Compilados").font(.title2.bold())
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                    GridRow {
                        info("Compilados", "\(artifacts.count)")
                        info("Último", artifacts.first.map { "\($0.name) · \($0.modified.formatted(.relative(presentation: .named)))" } ?? "—")
                    }
                }
                .font(.callout)
            }
            Spacer()
            Button { Task { await ws.refreshArtifacts(project) } } label: { Label("Actualizar", systemImage: "arrow.clockwise") }
                .help("Vuelve a buscar los compilados y a leer a dónde apuntan")
        }
    }

    private func info(_ k: LocalizedStringKey, _ v: String) -> some View {
        HStack(spacing: 4) {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled).monospacedDigit()
        }
    }
}
