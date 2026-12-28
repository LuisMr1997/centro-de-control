import SwiftUI

struct DevicePicker: View {
    @Environment(Workspace.self) private var ws
    /// S50 b: a pick made in a project's panel is remembered for that project (nil = global only).
    var project: String? = nil

    var body: some View {
        let devices = ws.devices
        if devices.all.isEmpty {
            Label("Sin dispositivos (conecta la pocket por USB o abre un emulador)", systemImage: "cable.connector.slash")
                .foregroundStyle(.secondary)
        } else {
            Picker("Dispositivo", selection: Binding(get: { devices.selectedSerial },
                                                     set: { devices.select($0, project: project) })) {
                ForEach(devices.all) { d in Text(d.label).tag(Optional(d.serial)) }
            }
            .fixedSize()   // S34: a max-width frame centred it, off the panel's leading edge
        }
    }
}
