import SwiftUI

struct CentroDeControlApp: App {
    @State private var model: StackModel
    @State private var workspace: Workspace

    init() {
        Diagnostics.runIfRequested()
        // macOS may ask for access to the old items, and waits for the answer: never on the main thread
        Task.detached { LegacyMigration.current.run([.keychain]) }
        let stack = StackModel()
        _model = State(initialValue: stack)
        _workspace = State(initialValue: Workspace(stack: stack))
    }

    var body: some Scene {
        Window("Centro de Control de Desarrollo", id: "main") {
            ContentView()
                .environment(workspace)
                .environment(model)
                .frame(minWidth: 1100, minHeight: 660)
        }
        .commands {
            CommandGroup(after: .textEditing) {
                Button("Buscar en el log…") { FindInLog.show() }
                    .keyboardShortcut("f")
            }
            // S39: jump to a project or an action
            CommandGroup(before: .sidebar) {
                Button("Ir a un proyecto o acción…") { workspace.paletteOpen = true }
                    .keyboardShortcut("k")
                Divider()
            }
        }

        MenuBarExtra {
            MenuBarContent().environment(workspace).environment(model)
        } label: {
            Image(systemName: menuSymbol)
                .task { workspace.start() }
        }

        Settings {
            SettingsView().environment(workspace).environment(model)
        }
    }

    private var menuSymbol: String {
        if model.summary == .someError { return "exclamationmark.triangle.fill" }
        return workspace.running.isEmpty ? "square.stack.3d.up" : "square.stack.3d.up.fill"
    }
}
