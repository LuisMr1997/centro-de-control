import Testing
@testable import Centro_de_Control

/// Ghostty opens like Cmd+D: a split of the focused terminal in the front window, a window only when none is open.
struct TerminalLaunchTests {
    @Test("Ghostty splits the focused terminal to the right, new window only without windows")
    func ghosttySplit() {
        let s = DevTools.ghosttyScript(dir: "/Users/u/DEV/web", command: nil)
        #expect(s.contains("tell application id \"com.mitchellh.ghostty\""))
        #expect(s.contains("set initial working directory of cfg to \"/Users/u/DEV/web\""))
        #expect(s.contains("if (count of windows) > 0 then"))
        #expect(s.contains("split (focused terminal of selected tab of front window) direction right with configuration cfg"))
        #expect(s.contains("new window with configuration cfg"))
        #expect(!s.contains("set command of cfg"))
    }

    @Test("Ghostty command and folder are escaped as AppleScript strings")
    func ghosttyEscaping() {
        let s = DevTools.ghosttyScript(dir: "/Users/u/My \"Dir\"", command: "/bin/zsh -lic 'echo \\a'")
        #expect(s.contains("set initial working directory of cfg to \"/Users/u/My \\\"Dir\\\"\""))
        #expect(s.contains("set command of cfg to \"/bin/zsh -lic 'echo \\\\a'\""))
    }
}
