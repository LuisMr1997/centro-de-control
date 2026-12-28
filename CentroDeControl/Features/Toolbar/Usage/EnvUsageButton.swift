import SwiftUI

struct EnvUsageButton: View {
    @Environment(Workspace.self) private var ws
    @State private var open = false

    var body: some View {
        let total = ws.envUsage
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Label(total.memoryText, systemImage: "memorychip").labelStyle(.titleAndIcon)
                Label(total.cpuText, systemImage: "cpu").labelStyle(.titleAndIcon)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(total.processes == 0 ? .secondary : .primary)
            .padding(.horizontal, 4)
        }
        .help("Consumo de lo levantado en \(ws.envLabel)")
        .opensForScreenshot("--show-usage", after: 8, isPresented: $open)
        .popover(isPresented: $open, arrowEdge: .bottom) { EnvUsageList().environment(ws) }
    }
}
