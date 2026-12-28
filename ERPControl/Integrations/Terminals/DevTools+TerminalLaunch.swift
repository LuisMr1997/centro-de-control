import Foundation

/// Opens a folder (and optionally a command) as a NEW TAB of the terminal's existing window where the terminal
/// has an API for it (Ghostty: a split, like Cmd+D); Terminal.app, kitty and Alacritty have none without
/// Accessibility and open a window.
extension DevTools {
    nonisolated static func launch(_ t: TerminalApp, dir: String, command: String?) {
        let q = ProcessManager.q
        let shell = userShell
        // runs the command in an interactive shell, then keeps a shell open in the folder
        let inner = command.map { "\($0); exec \(q(shell)) -l" }
        switch t.bundleID {
        case "dev.warp.Warp-Stable", "dev.warp.Warp-Preview":
            let scheme = t.bundleID.hasSuffix("Preview") ? "warppreview" : "warp"
            guard let command else {
                // new tab in the active Warp window (Warp opens a window only if none exists)
                openURL("\(scheme)://action/new_tab?path=\(dir.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? dir)")
                return
            }
            // Warp only runs startup commands from a Tab Config file
            let dirName = scheme == "warp" ? ".warp" : ".warp-preview"
            let folder = NSHomeDirectory() + "/\(dirName)/tab_configs"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            func toml(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
            let file = """
            # Written by Centro de Control de Desarrollo each time it opens an agent in Warp.
            name = "Centro de Control"
            title = \(toml((dir as NSString).lastPathComponent + " · " + command))

            [[panes]]
            id = "main"
            type = "terminal"
            is_focused = true
            directory = \(toml(dir))
            commands = [\(toml(command))]

            """
            try? file.write(toFile: folder + "/centro_de_control.toml", atomically: true, encoding: .utf8)
            openURL("\(scheme)://tab_config/centro_de_control")   // no new_window: a tab of the active window
        case "com.mitchellh.ghostty":
            // Ghostty 1.3+ AppleScript: split of the focused terminal (like Cmd+D); older versions open a window
            let cmd = inner.map { "\(q(shell)) -lic \(q($0))" }
            if run("/usr/bin/osascript", ["-e", ghosttyScript(dir: dir, command: cmd)], wait: true) != 0 {
                var args = ["-na", t.url.path, "--args", "--working-directory=\(dir)"]
                if let inner { args += ["-e", shell, "-lic", inner] }
                run("/usr/bin/open", args)
            }
        case "net.kovidgoyal.kitty":
            var args = ["--single-instance", "--directory", dir]
            if let inner { args += [shell, "-lic", inner] }
            run(t.url.path + "/Contents/MacOS/kitty", args)
        case "com.github.wez.wezterm":
            // `cli spawn` adds a tab to the running WezTerm; `start` only when it is not open
            let exe = t.url.path + "/Contents/MacOS/wezterm"
            var tail = ["--cwd", dir]
            if let inner { tail += ["--", shell, "-lic", inner] }
            if run(exe, ["cli", "spawn"] + tail, wait: true) != 0 { run(exe, ["start"] + tail) }
        case "com.googlecode.iterm2":
            // AppleScript: new tab in the front window (new window only if iTerm has none)
            guard let line = typedLine(dir: dir, inner: inner) else { run("/usr/bin/open", ["-a", t.url.path, dir]); return }
            let esc = line.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let script = """
            tell application id "com.googlecode.iterm2"
                activate
                if (count of windows) = 0 then
                    set w to (create window with default profile)
                else
                    tell current window to set w to (create tab with default profile)
                end if
                tell current session of current window to write text "\(esc)"
            end tell
            """
            run("/usr/bin/osascript", ["-e", script])
        case "org.alacritty":
            var args = ["--working-directory", dir]
            if let inner { args += ["-e", shell, "-lic", inner] }
            run(t.url.path + "/Contents/MacOS/alacritty", args)
        default:
            // Terminal (and Hyper/Tabby without commands): the folder, or an executable .command script
            guard let inner else {
                run("/usr/bin/open", ["-a", t.url.path, dir])
                return
            }
            let folder = NSTemporaryDirectory() + "centro-de-control"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let tag = (command ?? "shell").map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
            let script = folder + "/\((dir as NSString).lastPathComponent)-\(String(tag)).command"
            let body = "#!/bin/sh\n# Centro de Control de Desarrollo\ncd \(q(dir)) || exit 1\nclear\nexec \(q(shell)) -lic \(q(inner))\n"
            try? body.write(toFile: script, atomically: true, encoding: .utf8)
            chmod(script, 0o755)
            run("/usr/bin/open", ["-a", t.url.path, script])
        }
    }

    /// The line typed into an iTerm session; nil when the folder name has control characters: quotes do not stop a
    /// Ctrl-C or a Return that is typed (S15), so the folder opens without a line.
    nonisolated static func typedLine(dir: String, inner: String?) -> String? {
        guard !dir.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        return "cd \(ProcessManager.q(dir))" + (inner.map { " && \($0)" } ?? "")
    }

    /// Splits the focused terminal of Ghostty's front window to the right; a new window when none is open.
    /// `command` runs through Ghostty's shell (`sh -c`), so it must already be shell-quoted.
    nonisolated static func ghosttyScript(dir: String, command: String?) -> String {
        func str(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        return """
        tell application id "com.mitchellh.ghostty"
            set cfg to new surface configuration
            set initial working directory of cfg to \(str(dir))
        \(command.map { "    set command of cfg to \(str($0))\n" } ?? "")\
            if (count of windows) > 0 then
                split (focused terminal of selected tab of front window) direction right with configuration cfg
            else
                new window with configuration cfg
            end if
            activate
        end tell
        """
    }

    nonisolated private static func openURL(_ s: String) {
        run("/usr/bin/open", [s])
    }

    @discardableResult
    nonisolated private static func run(_ exe: String, _ args: [String], wait: Bool = false) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = Shell.environment
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        guard wait else { return 0 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
