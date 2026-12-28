import SwiftUI

/// S39: ⌘K — type part of a project or an action («tienda», «compilar android») and Return.
struct CommandPalette: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private var results: [PaletteItem] { Array(PaletteIndex.rank(query, ws.paletteItems()).prefix(12)) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Ir a un proyecto o acción…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit(runSelected)
            }
            .padding(14)
            Divider()
            if results.isEmpty {
                Text("Nada coincide con «\(query)»").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { i, item in
                                row(item, isSelected: i == selected)
                                    .id(i)
                                    .contentShape(Rectangle())
                                    .onTapGesture { run(item) }
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: min(CGFloat(results.count) * 40 + 12, 380))
                    .onChange(of: selected) { _, i in proxy.scrollTo(i) }
                }
            }
            Divider()
            HStack(spacing: 14) {
                hint("↑↓", "elegir"); hint("↩", "abrir"); hint("esc", "cerrar")
                Spacer()
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .frame(width: 560)
        .onAppear {
            focused = true
            if let i = CommandLine.arguments.firstIndex(of: "--show-palette"), i + 1 < CommandLine.arguments.count { query = CommandLine.arguments[i + 1] }
        }
        .onChange(of: query) { selected = 0 }
        .onKeyPress(.downArrow) { selected = min(selected + 1, max(results.count - 1, 0)); return .handled }
        .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
        .onExitCommand { dismiss() }
    }

    private func row(_ item: PaletteItem, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon(item.action)).frame(width: 18)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.title).lineLimit(1)
                Text(verbatim: item.detail).font(.caption).lineLimit(1)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            Spacer()
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6))
    }

    private func hint(_ key: String, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: key).font(.caption.monospaced())
            Text(text)
        }
    }

    private func icon(_ a: PaletteItem.Action) -> String {
        switch a {
        case .open: "arrow.right.circle"
        case .compileFor: "hammer"
        case .prepare: "wand.and.stars"
        case .finder: "folder"
        case .pin: "pin"
        }
    }

    private func runSelected() {
        guard results.indices.contains(selected) else { return }
        run(results[selected])
    }

    private func run(_ item: PaletteItem) {
        dismiss()
        ws.runPalette(item)
    }
}
