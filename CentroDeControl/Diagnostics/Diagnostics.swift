import Foundation

/// Developer harness run from launch arguments, before any UI exists; each entry prints and exits.
/// Only diagnostics that read this Mac, real repos or drive the UI live here; pure rules are unit tests in
/// `CentroDeControlTests` (`xcodebuild test -scheme CentroDeControl`). Never localized: logs and diagnostics stay as they are.
enum Diagnostics {
    /// Pure checks moved to `CentroDeControlTests` (S41). Still recognized so an old command line exits with a hint
    /// instead of falling through and opening the window.
    private static let retired = ["--destinos-check", "--palette-check", "--artifacts-check", "--state-check", "--links-check",
                                  "--setup-check", "--tasks-check", "--notice-check", "--recipes-check", "--node-check",
                                  "--agents-check", "--quota-check"]

    static func runIfRequested() {
        let a = CommandLine.arguments
        if let flag = a.first(where: retired.contains) {
            print("\(flag) ya no existe: sus casos son pruebas de CentroDeControlTests (xcodebuild test -scheme CentroDeControl)")
            exit(2)
        }
        if let file = value(after: "--render-check") { exit(RenderCheck.run(file)) }
        if a.contains("--agents-scan") { exit(AgentsDiagnostics.agents()) }
        if a.contains("--print-codexbar-install") {   // the installer script, to test it on a scratch folder
            print(ToolLocator.codexbarInstall); exit(0)
        }
        if a.contains("--paths-check") { exit(PathsCheck.run()) }
        if let repo = value(after: "--setup-run") { exit(SetupRun.run(repo)) }
        if a.contains("--quota-scan") { exit(AgentsDiagnostics.quota()) }
        if let i = a.firstIndex(of: "--open-terminal"), i + 2 < a.count {
            exit(OpenTerminalCheck.run(bundleID: a[i + 1], dir: a[i + 2], command: i + 3 < a.count ? a[i + 3] : nil))
        }
        if let repo = value(after: "--tasks-scan") { exit(TasksDiagnostics.scan(repo)) }
        if let repo = value(after: "--artifacts-scan") { exit(ArtifactsDiagnostics.scan(repo)) }
        if let repo = value(after: "--destinos-scan") { exit(DestinationsDiagnostics.scan(repo)) }
        if let repo = value(after: "--readiness-scan") { exit(ReadinessScan.run(repo)) }
        if let repo = value(after: "--installed-scan") { exit(DestinationsDiagnostics.installedScan(repo)) }
        if let i = a.firstIndex(of: "--emulator-scan") { exit(EmulatorScan.run(Array(a[(i + 1)...]))) }
        if let i = a.firstIndex(of: "--render-destinos") { exit(DestinationsRender.run(Array(a[(i + 1)...]))) }
        if let i = a.firstIndex(of: "--corpus-check") { exit(CorpusCheck.run(arguments: Array(a[(i + 1)...]))) }
        if a.contains("--selftest") { exit(SelfTest.run(Array(a.drop { $0 != "--selftest" }.dropFirst()))) }
    }

    private static func value(after flag: String) -> String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: flag), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
}
