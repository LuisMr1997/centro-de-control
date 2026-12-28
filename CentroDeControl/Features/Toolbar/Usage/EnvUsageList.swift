import SwiftUI

struct EnvUsageList: View {
    @Environment(Workspace.self) private var ws

    var body: some View {
        let rows = ws.envProjects.filter(ws.isRunning)
            .map { ($0, ws.usage[$0.id] ?? Usage()) }
            .sorted { $0.1.memory > $1.1.memory }
        let total = ws.envUsage
        VStack(alignment: .leading, spacing: 10) {
            Text("Rendimiento · \(ws.envLabel)").font(.headline)
            HStack(spacing: 18) {
                metric("RAM", total.memoryText, "memorychip")
                metric("CPU", total.cpuText, "cpu")
                metric("Procesos", String(total.processes), "square.stack.3d.up")
                metric("Mac libre", ws.freeMemoryText, "internaldrive")
            }
            Divider()
            if rows.isEmpty {
                Text("No hay nada levantado en este ambiente.").foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        Text("Proyecto"); Text("RAM").gridColumnAlignment(.trailing)
                        Text("CPU").gridColumnAlignment(.trailing); Text("Proc.").gridColumnAlignment(.trailing)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(rows, id: \.0.id) { p, u in
                        GridRow {
                            Button(p.name) { ws.reveal(project: p.id) }.buttonStyle(.link)
                            Text(u.processes == 0 ? "—" : u.memoryText)
                            Text(u.processes == 0 ? "—" : u.cpuText)
                            Text(u.processes == 0 ? "—" : String(u.processes))
                        }
                        .font(.callout.monospacedDigit())
                    }
                }
                Text("Docker y las apps del celular no se cuentan: corren fuera de esta Mac (o en la VM de Docker).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 440)
    }

    private func metric(_ title: LocalizedStringKey, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.monospacedDigit().bold())
        }
    }
}
