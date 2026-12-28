import SwiftUI

struct NoticeBell: View {
    @Environment(Workspace.self) private var ws
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: ws.notices.unread > 0 ? "bell.badge.fill" : "bell")
                    .symbolRenderingMode(ws.notices.unread > 0 ? .multicolor : .monochrome)
                    .font(.system(size: 15))
                if ws.notices.unread > 0 {
                    Text(ws.notices.unread > 99 ? "99+" : String(ws.notices.unread))
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(ws.notices.hasErrors ? Color.red : Color.orange, in: Capsule())
                        .offset(x: 9, y: -7)
                }
            }
            .frame(width: 30, height: 22)
        }
        .help("Notificaciones: errores que no te dejan avanzar en cada proyecto")
        .opensForScreenshot("--show-notices", after: 6, isPresented: $open)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            NoticeList(close: { open = false }).environment(ws)
        }
    }
}
