import SwiftUI

struct ServiceRow: View {
    @Environment(StackModel.self) private var model
    let service: ServiceInfo

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(service.tint).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(service.name).fontWeight(.medium)
                HStack(spacing: 0) {
                    Link(":" + String(service.port), destination: service.url)   // S34: no thousands separator.help("Abrir \(service.url.absoluteString) en el navegador")
                    let memory = model.memoryText(service.key)
                    if memory != "—" { Text(verbatim: " · " + memory).foregroundStyle(.secondary) }
                }
                .font(.caption)
            }
            Spacer()
            if service.errors > 0 && service.state != .stopped {
                Text("\(service.errors)")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.red.opacity(0.15), in: Capsule())
                    .foregroundStyle(.red)
                    .help("Líneas SEVERE / ERROR en catalina.out")
            }
            StateBadge(state: service.state, activity: model.activity(for: service.key))
        }
        .padding(.vertical, 2)
    }
}
