import SwiftUI

/// Environment selector: every folder in DEV (plus the extra folders), "all", and "new".
/// Names are shown in capitals; each row carries its project count and how many are running.
struct EnvironmentPicker: View {
    @Environment(Workspace.self) private var ws
    @Binding var newEnv: Bool
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: ws.selectedEnv == nil ? "square.grid.2x2.fill" : "building.2.fill")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 0) {
                    Text("AMBIENTE").font(.caption2).foregroundStyle(.secondary)
                    Text((ws.currentEnv?.name ?? String(localized: "Todos")).uppercased()).font(.headline)
                }
                Spacer()
                NoticeBadge(count: ws.noticeCount(ws.selectedEnv), error: ws.noticeHasErrors(ws.selectedEnv))
                RunningBadge(count: ws.selectedEnv == nil ? ws.running.count : ws.currentEnv.map(ws.runningCount) ?? 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Elige el ambiente: cada carpeta dentro de \(ws.envHome.replacingOccurrences(of: NSHomeDirectory(), with: "~")) es uno")
        .opensForScreenshot("--show-envs", after: 4, isPresented: $open)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                row(icon: "square.grid.2x2", name: String(localized: "TODOS LOS AMBIENTES"), count: ws.projects.count,
                    running: ws.projects.filter(ws.isRunning).count, env: nil, selected: ws.selectedEnv == nil) { ws.selectedEnv = nil }
                Divider().padding(.vertical, 4)
                // a ScrollView with only maxHeight measures 0 inside a popover: it needs a fixed height
                if ws.environments.count > 14 {
                    ScrollView { envRows }.frame(height: 440)
                } else {
                    envRows
                }
                Divider().padding(.vertical, 4)
                action("Nuevo ambiente…", icon: "plus.circle") { newEnv = true }
                action("Abrir la carpeta de ambientes", icon: "folder") { NSWorkspace.shared.open(URL(fileURLWithPath: ws.envHome)) }
            }
            .padding(8)
            .frame(width: 320)
        }
    }

    private var envRows: some View {
        VStack(spacing: 2) {
            ForEach(ws.environments) { e in
                row(icon: "building.2", name: e.name.uppercased(), count: ws.projectCount(e),
                    running: ws.runningCount(e), env: e.path, selected: ws.selectedEnv == e.path) { ws.selectedEnv = e.path }
            }
        }
    }

    private func row(icon: String, name: String, count: Int, running: Int, env: String?, selected: Bool, _ pick: @escaping () -> Void) -> some View {
        Button {
            pick()
            open = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(selected ? .white : .secondary)
                Text(name).fontWeight(selected ? .semibold : .regular)
                Spacer()
                NoticeBadge(count: ws.noticeCount(env), error: ws.noticeHasErrors(env))
                RunningBadge(count: running)
                Text(String(count))
                    .font(.caption.monospacedDigit().bold())
                    .frame(minWidth: 22)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background((selected ? Color.white : Color.secondary).opacity(0.18), in: Capsule())
                    .help("Proyectos")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func action(_ title: LocalizedStringKey, icon: String, _ run: @escaping () -> Void) -> some View {
        Button {
            open = false
            run()
        } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
