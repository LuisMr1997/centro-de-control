import AppKit

nonisolated struct EditorApp: Identifiable, Hashable, Sendable {
    let bundleID: String
    let name: String
    let url: URL
    var id: String { bundleID }

    /// Known editors in default order (the first installed one is "Automático").
    static let known: [(String, String)] = [
        ("com.microsoft.VSCode", "Visual Studio Code"), ("com.todesktop.230313mxl4ia5", "Cursor"),
        ("com.exafunction.windsurf", "Windsurf"), ("dev.zed.Zed", "Zed"), ("com.microsoft.VSCodeInsiders", "VS Code Insiders"),
        ("com.vscodium", "VSCodium"), ("com.sublimetext.4", "Sublime Text"), ("com.panic.Nova", "Nova"),
        ("com.jetbrains.intellij", "IntelliJ IDEA"), ("com.jetbrains.intellij.ce", "IntelliJ IDEA CE"),
        ("com.jetbrains.WebStorm", "WebStorm"), ("com.jetbrains.pycharm", "PyCharm"), ("com.jetbrains.pycharm.ce", "PyCharm CE"),
        ("com.jetbrains.goland", "GoLand"), ("com.jetbrains.PhpStorm", "PhpStorm"), ("com.jetbrains.rider", "Rider"),
        ("com.jetbrains.rubymine", "RubyMine"), ("com.jetbrains.rustrover", "RustRover"), ("com.jetbrains.fleet", "Fleet"),
        ("com.google.android.studio", "Android Studio"), ("com.apple.dt.Xcode", "Xcode"), ("com.barebones.bbedit", "BBEdit"),
    ]

    static func installed() -> [EditorApp] {
        known.compactMap { id, name in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { EditorApp(bundleID: id, name: name, url: $0) }
        }
    }

    /// The editor that fits a project best when the user keeps "Automático": Xcode for Apple projects,
    /// Android Studio for native Android, otherwise the first installed general editor.
    static func best(for p: Project, among list: [EditorApp]) -> EditorApp? {
        func has(_ id: String) -> EditorApp? { list.first { $0.bundleID == id } }
        if p.runnables.contains(where: { if case .recipe(let r) = $0.kind { r == "xcode" || r == "swift-package" } else { false } }),
           let x = has("com.apple.dt.Xcode") { return x }
        if !p.runnables.isEmpty, p.runnables.allSatisfy({ if case .android = $0.kind { true } else { false } }),
           let a = has("com.google.android.studio") { return a }
        return list.first { !["com.apple.dt.Xcode", "com.google.android.studio"].contains($0.bundleID) } ?? list.first
    }
}
