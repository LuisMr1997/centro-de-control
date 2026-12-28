import Foundation

/// `--render-check <log>`: counts the lines with a JSON body and how many the renderer pretty-prints.
enum RenderCheck {
    static func run(_ file: String) -> Int32 {
        let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        var bodies = 0, parsed = 0
        var failed: [String] = []
        for line in text.split(separator: "\n").suffix(5000) where line.contains("{") || line.contains("[") {
            let l = String(line)
            guard l.hasSuffix("}") || l.hasSuffix("]") else { continue }
            bodies += 1
            if JSONValue.trailing(in: l) != nil { parsed += 1 } else if failed.count < 3 { failed.append(String(l.prefix(160)) + " … " + String(l.suffix(80))) }
        }
        print("JSON lines \(bodies), pretty-printed \(parsed)")
        failed.forEach { print("  FAIL: \($0)") }
        return 0
    }
}
