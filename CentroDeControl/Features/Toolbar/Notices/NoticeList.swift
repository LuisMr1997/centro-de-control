import SwiftUI

struct NoticeList: View {
    @Environment(Workspace.self) private var ws
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Notificaciones").font(.headline)
                Spacer()
                Button("Marcar leídas") { ws.notices.markAllRead() }.disabled(ws.notices.unread == 0)
                Button("Limpiar") { ws.notices.clear() }.disabled(ws.notices.items.isEmpty)
            }
            .buttonStyle(.borderless)
            .padding(12)
            Divider()
            if ws.notices.items.isEmpty {
                ContentUnavailableView("Todo en orden", systemImage: "checkmark.seal",
                                       description: Text("Aquí aparece lo que bloquea un proyecto: un servicio que no arranca, un puerto ocupado, un crash de la app, un error de compilación o de Oracle."))
                    .frame(height: 220)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(ws.notices.items) { n in
                            NoticeRow(notice: n)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    ws.notices.markRead(n)
                                    if let p = n.projectID { ws.reveal(project: p) }
                                    if n.opensSetup, let p = ws.project(n.projectID) { ws.prepare(p) }
                                    close()
                                }
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 460)
            }
        }
        .frame(width: 440)
    }
}
