import AppKit

/// "Buscar en el log…" (⌘F): opens the system find bar of the last log view shown.
enum FindInLog {
    static func show() {
        guard let tv = LogTextView.current else { return }
        tv.window?.makeFirstResponder(tv)
        let item = NSMenuItem()
        item.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        tv.performTextFinderAction(item)
    }
}
