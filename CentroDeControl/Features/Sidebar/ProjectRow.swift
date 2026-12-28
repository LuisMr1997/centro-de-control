import SwiftUI

/// The project icon takes the colour of its main technology and the subtitle starts with its name,
/// like a Finder tag: no extra element in the row, and it follows the selection colour.
struct ProjectRow: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.colorScheme) private var scheme
    let project: Project
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: project.icon)
                .foregroundStyle(iconStyle)
                .frame(width: 18)
                .help(project.tech.map { String(localized: "Tecnología principal: \($0.name)") } ?? "")
            VStack(alignment: .leading, spacing: 1) {
                Text(project.name).lineLimit(1)
                if !compact { subtitle.font(.caption).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if ws.isRunning(project) { Circle().fill(.green).frame(width: 7, height: 7) }
        }
        .contextMenu {
            Button(ws.pinned.contains(project.id) ? "Quitar de fijados" : "Fijar arriba") { ws.togglePin(project) }
            Button("Preparar e instalar lo que falta…") { ws.prepare(project) }.disabled(project.runnables.isEmpty)
            Button("Mostrar en Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: project.path)) }
        }
    }

    /// The List does not report its selection to the row (backgroundProminence stays standard), so the row
    /// checks the workspace selection and drops the brand colour: the system label styles then turn white on
    /// the blue highlight and stay dark on the grey one (window or list not focused).
    private var selected: Bool { ws.selectedProject == project.id }

    private var iconStyle: AnyShapeStyle {
        if project.runnables.isEmpty { return AnyShapeStyle(.secondary) }
        if selected { return AnyShapeStyle(.primary) }
        return AnyShapeStyle(project.tech?.tint(in: scheme) ?? .primary)
    }

    private var subtitle: Text {
        var parts = [project.group]
        if let b = project.branch { parts.append(b) }
        parts.append(ws.activity(project).formatted(.relative(presentation: .named)))
        let rest = Text(parts.joined(separator: " · ")).foregroundStyle(.secondary)
        guard let tech = project.tech else { return rest }
        let name = Text(tech.name).fontWeight(.semibold)
            .foregroundStyle(selected ? AnyShapeStyle(.secondary) : AnyShapeStyle(tech.tint(in: scheme)))
        return Text("\(name) · \(rest)")
    }
}
