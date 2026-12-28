import SwiftUI

struct MenuRow: View {
    let title: LocalizedStringKey
    let icon: String
    let trailing: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16)
                Text(title)
                Spacer()
                if let trailing { Text(trailing).foregroundStyle(hover ? Color.white.opacity(0.8) : Color.secondary) }
            }
            .font(.callout)
            .foregroundStyle(hover ? Color.white : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(hover ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .onHover { hover = $0 }
    }
}
