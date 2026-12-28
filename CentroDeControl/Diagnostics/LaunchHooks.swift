import SwiftUI

/// Launch arguments that drive the running UI for tests and screenshots without clicking on the user's screen.
/// A hook never bypasses a gate the user faces (e.g. the external-recipe review).
enum LaunchHooks {
    /// `--auto-setup`: the setup modal presses "Instalar y levantar" by itself.
    static var autoSetup: Bool { CommandLine.arguments.contains("--auto-setup") }
    /// `--stop-env-test`: stops what runs in the selected environment, prints before/after, exits.
    static var stopEnvTest: Bool { CommandLine.arguments.contains("--stop-env-test") }
    /// `--show-artifacts`: the project detail opens on "Compilados" and the ERP service detail on its war.
    static var showArtifacts: Bool { CommandLine.arguments.contains("--show-artifacts") }
    /// S44: opens «Peticiones HTTP › Salientes» of the selected ERP service (screenshots without clicking).
    static var showOutbound: Bool { CommandLine.arguments.contains("--show-salientes") }
    /// `--show-destinos configurar-<servicios|entornos|destinos>`: «Configurar destinos» opens on that segment.
    static var destinationsSegment: String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--show-destinos"), i + 1 < a.count, a[i + 1].hasPrefix("configurar-") else { return nil }
        return String(a[i + 1].dropFirst("configurar-".count))
    }
}

extension View {
    /// `--show-envs`, `--show-notices`, `--show-usage`, `--show-stop`, `--show-quota`: opens the popover once the
    /// data has loaded.
    func opensForScreenshot(_ flag: String, after seconds: Int, isPresented: Binding<Bool>) -> some View {
        task {
            if CommandLine.arguments.contains(flag) { try? await Task.sleep(for: .seconds(seconds)); isPresented.wrappedValue = true }
        }
    }
}

extension Workspace {
    /// `--show-setup <repo>`: opens the setup modal for that project once it is scanned.
    func openSetupFromLaunchArguments() async {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--show-setup"), i + 1 < a.count {
            for _ in 0..<40 where project(a[i + 1]) == nil { try? await Task.sleep(for: .milliseconds(500)) }
            if let p = project(a[i + 1]) { prepare(p) }
        }
    }

    /// Only reached from `open … --args --stop-env-test`: running the binary directly never calls `start()`.
    func runStopEnvTest() async -> Never {
        await refreshStates(); try? await Task.sleep(for: .seconds(4)); await refreshStates()
        let list = envProjects.filter(isRunning)
        print("STOP-TEST antes:", list.map(\.name), envUsage.memoryText, envUsage.cpuText); fflush(stdout)
        stopEverything(in: list)
        try? await Task.sleep(for: .seconds(7)); await refreshStates()
        print("STOP-TEST después:", envProjects.filter(isRunning).map(\.name)); fflush(stdout)
        exit(0)
    }
}
