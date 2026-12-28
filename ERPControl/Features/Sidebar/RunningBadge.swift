import SwiftUI

/// Green "▶ N" when something is running; nothing when N is 0.
struct RunningBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "play.fill").font(.system(size: 8))
                Text(String(count)).font(.caption.monospacedDigit().bold())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.green, in: Capsule())
            .help("\(count) levantados")
        }
    }
}
