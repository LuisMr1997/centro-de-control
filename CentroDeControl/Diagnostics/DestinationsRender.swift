import AppKit
import SwiftUI

/// `--render-destinos <repo> <bar|configurar[-servicios|-entornos|-destinos]|compilar> <out.png> [--confirmado-con-cambios]`:
/// draws the destinations UI of a repo into a PNG without showing any window (an off-screen, transparent window),
/// so screenshots need no Documents permission prompt and never touch the user's screen. Read-only: the store is
/// a scratch folder; `--confirmado-con-cambios` saves there a confirmed setup with one value changed to show the diff.
@MainActor enum DestinationsRender {
    static func run(_ args: [String]) -> Int32 {
        guard args.count >= 3 else { print("uso: --render-destinos <repo> <vista> <out.png>"); return 2 }
        let repo = (args[0] as NSString).standardizingPath, view = args[1], out = args[2]
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let c = DestinationsDiagnostics.scanContext(repo, verbose: false)
        defer { try? FileManager.default.removeItem(atPath: c.storeFolder) }
        if CommandLine.arguments.contains("--confirmado-con-cambios") {
            var first = DestinationScan.load(root: repo, context: c)
            first.store.destinations = first.store.destinations.map { d in
                var x = d
                x.confirmed = true
                // pretend the user confirmed an older API URL, so re-detect shows a change
                if x.environment == "produccion", let k = x.values.keys.first(where: { $0.hasPrefix("apiBase") }) { x.values[k] = "https://api-anterior.example.net" }
                return x
            }
            first.store.confirmedAt = Date()
            first.store.bindings = first.bindings.map { var b = $0; b.confirmed = true; return b }
            try? DestinationStore.save(first.store, folder: c.storeFolder)
        }
        let profile = DestinationScan.load(root: repo, context: c)
        let ws = Workspace(stack: StackModel())
        ws.destinations.show(profile)
        let project = Project(path: repo, name: (repo as NSString).lastPathComponent, env: (repo as NSString).deletingLastPathComponent,
                              group: "", branch: nil, lastActivity: nil, runnables: [])
        let content: AnyView
        var size = NSSize(width: 980, height: 660)
        switch view {
        case "bar":
            size = NSSize(width: 1000, height: 44)
            content = AnyView(DestinationBar(project: project).padding(.horizontal, 16).padding(.vertical, 10))
        case "compilar":
            size = NSSize(width: 700, height: 580)
            content = AnyView(CompileForSheet(project: project, initial: nil))
        default:
            content = AnyView(ConfigureDestinationsSheet(project: project, initialSegment: view.hasPrefix("configurar-") ? String(view.dropFirst("configurar-".count)) : nil))
        }
        let host = NSHostingView(rootView: content.environment(ws).frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 1 }
        host.cacheDisplay(in: host.bounds, to: rep)
        window.orderOut(nil)
        guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        do { try png.write(to: URL(fileURLWithPath: out)) } catch { print(error); return 1 }
        print(out)
        return 0
    }
}
