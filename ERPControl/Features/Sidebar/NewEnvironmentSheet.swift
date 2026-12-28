import SwiftUI

struct NewEnvironmentSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nuevo ambiente").font(.title2.bold())
            Text("Se crea la carpeta en \(ws.envHome.replacingOccurrences(of: NSHomeDirectory(), with: "~")). Clona ahí los proyectos de ese ambiente y aparecerán solos.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Nombre (ej. CLIENTE-NUEVO)", text: $name)
                .textFieldStyle(.roundedBorder)
                .onChange(of: name) { _, new in
                    let upper = new.uppercased()
                    if upper != new { name = upper }
                }
                .onSubmit(create)
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Crear", action: create).keyboardShortcut(.defaultAction).disabled(working)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func create() {
        working = true
        Task {
            error = await ws.createEnvironment(name)
            working = false
            if error == nil { dismiss() }
        }
    }
}
