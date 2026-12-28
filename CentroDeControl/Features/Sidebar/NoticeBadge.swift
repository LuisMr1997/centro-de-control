import SwiftUI

/// Red (errors) / orange (warnings) "🔔 N" with unread notifications; nothing when N is 0.
struct NoticeBadge: View {
    let count: Int
    let error: Bool

    var body: some View {
        if count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "bell.fill").font(.system(size: 8))
                Text(count > 99 ? "99+" : String(count)).font(.caption.monospacedDigit().bold())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(error ? Color.red : Color.orange, in: Capsule())
            .help("\(count) notificaciones sin leer")
        }
    }
}
