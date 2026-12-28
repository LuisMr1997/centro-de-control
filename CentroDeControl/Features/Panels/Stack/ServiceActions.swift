import SwiftUI

/// Start/stop/open actions of one service (row context menu and menu bar).
struct ServiceActions: View {
    @Environment(StackModel.self) private var model
    let service: ServiceInfo

    var body: some View {
        Button("Levantar (compila)") { model.start([service.key], build: true) }
        Button("Levantar sin compilar") { model.start([service.key], build: false) }
        Divider()
        Button("Detener") { model.stop([service.key]) }.disabled(service.state == .stopped)
        Divider()
        Button("Abrir en el navegador") { NSWorkspace.shared.open(service.url) }
        Button("Copiar URL") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(service.url.absoluteString, forType: .string)
        }
    }
}
