import Foundation

/// Clickable endpoints in log text: http(s) URLs and bare localhost / 127.0.0.1 / 0.0.0.0 with a port.
nonisolated enum LogLinks {
    private static let pattern = try! NSRegularExpression(
        pattern: #"https?://[^\s"'<>()\[\]{},]+|\b(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::\]):\d{2,5}(?:/[^\s"'<>()\[\]{},]*)?"#)

    static func find(in s: String) -> [(NSRange, URL)] {
        let ns = s as NSString
        return pattern.matches(in: s, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            var range = m.range
            var text = ns.substring(with: range)
            while let last = text.last, ".:;".contains(last) { text.removeLast(); range.length -= 1 }   // sentence end
            if !text.hasPrefix("http") {
                text = "http://" + text.replacingOccurrences(of: "0.0.0.0", with: "localhost")
                    .replacingOccurrences(of: "[::]", with: "localhost")
            }
            return URL(string: text).map { (range, $0) }
        }
    }
}
