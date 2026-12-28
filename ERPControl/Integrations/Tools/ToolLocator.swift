import Foundation

/// External CLIs the app relies on (mise, CodexBar): found in the app bundle, the app's own tools folder or PATH,
/// and installed WITHOUT Homebrew when missing (S20).
nonisolated enum ToolLocator {
    /// Per-user installs done by the app.
    static let toolsDir = NSString(string: "~/Library/Application Support/Centro de Control/tools").expandingTildeInPath

    /// First executable named `name`: inside the app (Contents/Helpers, for a future bundled build), the tools
    /// folder, the user's bin folders, Homebrew.
    static func find(_ name: String, extra: [String] = []) -> String? {
        let h = NSHomeDirectory()
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers").path
        let dirs = [helpers, toolsDir + "/bin", h + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        return (dirs.map { $0 + "/" + name } + extra).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var mise: String? { find("mise") }

    /// Official installer (https://mise.run): a single binary into ~/.local/bin/mise, no Homebrew.
    static let miseBootstrap = #"curl -fsSL https://mise.run | MISE_INSTALL_PATH="$HOME/.local/bin/mise" sh"#

    static var codexbar: String? {
        find("codexbar", extra: ["/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI",
                                 NSHomeDirectory() + "/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI"])
    }

    /// Latest CodexBar CLI release for this CPU from GitHub, checked against its .sha256, into tools/codexbar/.
    static var codexbarInstall: String {
        let arch = machineArch == "arm64" ? "arm64" : "x86_64"
        let dir = ProcessManager.q(toolsDir)
        return """
        set -e; mkdir -p \(dir)/bin \(dir)/codexbar; cd \(dir)/codexbar
        V=$(curl -fsSL https://api.github.com/repos/steipete/CodexBar/releases/latest | sed -n 's/.*"tag_name": *"\\([^"]*\\)".*/\\1/p' | head -1)
        [ -n "$V" ] || { echo "No pude leer la última versión de CodexBar"; exit 1; }
        F="CodexBarCLI-$V-macos-\(arch).tar.gz"; echo "Descargando ${F}…"
        curl -fsSLO "https://github.com/steipete/CodexBar/releases/download/$V/$F"
        curl -fsSLO "https://github.com/steipete/CodexBar/releases/download/$V/$F.sha256"
        [ "$(shasum -a 256 "$F" | cut -d' ' -f1)" = "$(cut -d' ' -f1 "$F.sha256")" ] || { echo "La suma SHA-256 no coincide: descarga descartada"; rm -f "$F"; exit 1; }
        tar xzf "$F"; rm -f "$F" "$F.sha256"
        ln -sf \(dir)/codexbar/codexbar \(dir)/bin/codexbar
        \(dir)/bin/codexbar --version
        """
    }

    static var machineArch: String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.machine", &buf, &size, nil, 0)
        return String(cString: buf)
    }
}
