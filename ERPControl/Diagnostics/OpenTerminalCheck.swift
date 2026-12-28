import AppKit

/// `--open-terminal <bundle-id> <dir> [command]`: exercises DevTools.launch without the UI.
enum OpenTerminalCheck {
    static func run(bundleID: String, dir: String, command: String?) -> Int32 {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { print("no instalada"); return 1 }
        let t = TerminalApp(bundleID: bundleID, name: bundleID, url: url)
        DevTools.launch(t, dir: dir, command: command)
        Thread.sleep(forTimeInterval: 1)
        return 0
    }
}
