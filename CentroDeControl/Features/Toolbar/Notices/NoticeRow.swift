import SwiftUI

struct NoticeRow: View {
    let notice: Notice

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 15)).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(notice.projectName).font(.caption.bold()).foregroundStyle(.secondary)
                    if notice.count > 1 {
                        Text("×" + String(notice.count)).font(.caption2.bold())
                            .padding(.horizontal, 4).background(color.opacity(0.18), in: Capsule())
                    }
                    Spacer()
                    Text(notice.date, style: .relative).font(.caption2).foregroundStyle(.tertiary)
                }
                Text(notice.title).font(.callout.weight(notice.read ? .regular : .semibold))
                if !notice.detail.isEmpty {
                    Text(notice.detail).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            if !notice.read { Circle().fill(.blue).frame(width: 7, height: 7).padding(.top, 5) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(notice.read ? Color.clear : color.opacity(0.06))
    }

    private var icon: String {
        switch notice.severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }

    private var color: Color {
        switch notice.severity {
        case .error: .red
        case .warning: .orange
        case .info: .blue
        }
    }
}
