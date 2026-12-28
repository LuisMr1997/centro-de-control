import Foundation

/// `--paths-check`: JDK release parsing on fake JDKs, then what this Mac resolves (INFO lines).
nonisolated enum PathsCheck {
    static func run() -> Int32 {
        var fails = 0
        func expect(_ name: String, _ ok: Bool) { if !ok { fails += 1 }; print(ok ? "OK  " : "FAIL", name) }
        let tmp = NSTemporaryDirectory() + "paths-check-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        for (dir, v) in [("j17", "17.0.12"), ("j8", "1.8.0_402"), ("j21", "21")] {
            try? FileManager.default.createDirectory(atPath: tmp + "/" + dir, withIntermediateDirectories: true)
            try? "IMPLEMENTOR=\"x\"\nJAVA_VERSION=\"\(v)\"\n".write(toFile: tmp + "/\(dir)/release", atomically: true, encoding: .utf8)
        }
        expect("JAVA_VERSION 17.0.12 -> 17", MachinePaths.majorVersion(of: tmp + "/j17") == 17)
        expect("JAVA_VERSION 1.8.0_402 -> 8", MachinePaths.majorVersion(of: tmp + "/j8") == 8)
        expect("JAVA_VERSION 21 -> 21", MachinePaths.majorVersion(of: tmp + "/j21") == 21)
        expect("no release file -> nil", MachinePaths.majorVersion(of: tmp + "/none") == nil)
        let home = NSHomeDirectory()
        func short(_ s: String?) -> String { s?.replacingOccurrences(of: home, with: "~") ?? "—" }
        print("INFO Android SDK:", short(MachinePaths.androidSDK))
        for v in [8, 11, 17, 21] { print("INFO JDK \(v):", short(MachinePaths.jdk(v))) }
        print("INFO carpeta de proyectos detectada:", short(MachinePaths.detectProjectsHome()))
        print("INFO editores:", EditorApp.installed().map(\.name).joined(separator: ", "))
        print("INFO mise:", short(ToolLocator.mise), "· codexbar:", short(ToolLocator.codexbar))
        return fails == 0 ? 0 : 1
    }
}
