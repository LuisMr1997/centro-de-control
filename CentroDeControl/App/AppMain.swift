import AppKit
import SwiftUI

/// Entry point. Under `xcodebuild test` the app is only the host of `CentroDeControlTests`: it starts no scene, no
/// poller and no window (the user works on this Mac while tests run), and stays out of the Dock.
@main
enum AppMain {
    static func main() {
        if TestHost.isActive {
            atexit { try? FileManager.default.removeItem(atPath: AppLocations.testHome) }
            TestHostApp.main()
        } else {
            // before anything reads a setting or a log, diagnostics included; the Keychain waits for the interface
            LegacyMigration.current.run([.preferences, .logs, .applicationSupport, .caches])
            CentroDeControlApp.main()
        }
    }
}

nonisolated enum TestHost {
    /// Xcode's test runner launches the host with these set (and XCTest injected before `main`).
    static var isActive: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil || env["XCTestSessionIdentifier"] != nil
            || NSClassFromString("XCTestCase") != nil
    }
}

/// The app as a test host: an empty settings scene, no Dock icon, no menu bar extra.
private struct TestHostApp: App {
    @NSApplicationDelegateAdaptor(TestHostDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

private final class TestHostDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.prohibited)
    }
}
