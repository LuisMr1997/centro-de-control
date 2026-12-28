import SwiftUI

struct StopPicker: View {
    @Environment(Workspace.self) private var ws
    let running: [Project]
    let close: () -> Void
    @State private var selected: Set<String> = []
    @State private var confirm = false

    private var allOn: Binding<Bool> {
        Binding(get: { !running.isEmpty && selected.count == running.count },
                set: { selected = $0 ? Set(running.map(\.id)) : [] })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Detener en \(ws.envLabel)").font(.headline)
            Toggle(isOn: allOn) { Text("Todos (\(running.count))").bold() }
                .toggleStyle(.checkbox)
            Divider()
            ForEach(running) { p in
                Toggle(isOn: Binding(get: { selected.contains(p.id) },
                                     set: { if $0 { selected.insert(p.id) } else { selected.remove(p.id) } })) {
                    HStack {
                        Text(p.name)
                        Spacer()
                        if let u = ws.usage[p.id], u.processes > 0 {
                            Text(u.memoryText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                .toggleStyle(.checkbox)
            }
            Divider()
            HStack {
                Button("Cancelar", action: close).keyboardShortcut(.cancelAction)
                Spacer()
                Button(role: .destructive) { confirm = true } label: {
                    Label("Detener \(selected.count)", systemImage: "stop.fill")
                }
                .disabled(selected.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 340)
        .onAppear { selected = Set(running.map(\.id)) }
        .confirmationDialog(confirmTitle, isPresented: $confirm) {
            Button("Detener", role: .destructive) {
                ws.stopEverything(in: running.filter { selected.contains($0.id) })
                close()
            }
        } message: {
            Text(String(localized: "\(running.filter { selected.contains($0.id) }.map(\.name).joined(separator: ", ")).\nTambién se detiene lo que levantaste desde otra terminal. Los stacks de Docker se detienen sin borrar contenedores."))
        }
    }

    private var confirmTitle: String {
        selected.count == running.count ? String(localized: "¿Detener todo lo levantado en \(ws.envLabel)?")
            : String(localized: "¿Detener \(selected.count) proyectos?")
    }
}
