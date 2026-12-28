import Foundation

/// Removes ANSI escape sequences (colors, cursor moves, window titles).
nonisolated func stripANSI(_ s: String) -> String {
    guard s.contains("\u{1B}") else { return s }
    var out = String.UnicodeScalarView()
    var it = s.unicodeScalars.makeIterator()
    while let c = it.next() {
        guard c == "\u{1B}" else { out.append(c); continue }
        guard let n = it.next() else { break }
        if n == "[" {
            while let x = it.next(), !(0x40...0x7E).contains(x.value) {}
        } else if n == "]" {
            while let x = it.next(), x != "\u{07}", x != "\u{1B}" {}
        }
    }
    return String(out)
}
