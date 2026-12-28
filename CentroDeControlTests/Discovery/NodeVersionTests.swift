import Testing
@testable import Centro_de_Control

/// engines ranges resolved against a fixed set of installed Node majors.
struct NodeVersionTests {
    @Test("engines range -> installed major", arguments: [
        (">=24 <25", "24"), ("^20 || ^22", "22"), ("18.x", "18"), (">=18", "24"), ("22", "22"), (">= 26", "26"), ("<17", "16"),
    ] as [(String, String?)])
    func engineVersion(_ range: String, _ want: String?) {
        #expect(NodeVersion.engineVersion(range, installed: [16, 18, 20, 22, 24]) == want)
    }
}
