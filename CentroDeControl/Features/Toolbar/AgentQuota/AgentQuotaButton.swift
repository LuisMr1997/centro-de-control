import SwiftUI

/// Header capsule: how much each account used of its tightest limit; tap for the detail.
struct AgentQuotaButton: View {
    @Environment(Workspace.self) private var ws
    @State private var open = false

    var body: some View {
        let shown = ws.quotas.accounts.filter { $0.tightest != nil }
        Button { open.toggle() } label: {
            HStack(spacing: 10) {
                if shown.isEmpty {
                    Label("Uso IA", systemImage: "gauge.with.dots.needle.33percent").labelStyle(.titleAndIcon)
                } else {
                    ForEach(shown.prefix(4)) { a in
                        HStack(spacing: 4) {
                            ProviderGlyph(provider: a.provider, size: 13)
                            Text("\(Int(a.tightest!.used.rounded())) %")
                                .foregroundStyle(a.tightest!.used >= 90 ? Color.red : Color.primary)
                        }
                    }
                }
            }
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 4)
        }
        .help(ws.quotas.accounts.compactMap { a in a.tightest.map { String(localized: "\(a.name): \(Int($0.used.rounded())) % usado (\($0.title.lowercased()))") } }
                .joined(separator: "\n").nonEmpty ?? String(localized: "Uso de tus agentes de IA"))
        .opensForScreenshot("--show-quota", after: 8, isPresented: $open)
        .popover(isPresented: $open, arrowEdge: .bottom) { AgentQuotaList().environment(ws) }
    }
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }
