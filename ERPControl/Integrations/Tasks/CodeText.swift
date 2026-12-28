import Foundation

/// Source text with comments and string contents masked, so annotations are found only in live code
/// while their arguments are still read from the original text (same indices in both).
nonisolated struct CodeText {
    let original: [Character]
    let masked: [Character]

    init(_ text: String) {
        original = Array(text)
        masked = Self.mask(original)
    }

    /// Comments become spaces (newlines kept for line numbers); string/char literal contents become spaces.
    private static func mask(_ c: [Character]) -> [Character] {
        var out = c
        var i = 0
        func blank(_ k: Int) { if out[k] != "\n" { out[k] = " " } }
        while i < c.count {
            let ch = c[i]
            let next: Character? = i + 1 < c.count ? c[i + 1] : nil
            if ch == "/" && next == "/" {
                while i < c.count && c[i] != "\n" { blank(i); i += 1 }
            } else if ch == "/" && next == "*" {
                blank(i); blank(i + 1); i += 2
                while i < c.count && !(c[i] == "*" && i + 1 < c.count && c[i + 1] == "/") { blank(i); i += 1 }
                if i < c.count { blank(i); blank(i + 1); i += 2 }
            } else if ch == "\"" || ch == "'" || ch == "`" {
                let quote = ch
                i += 1
                while i < c.count && c[i] != quote && !(quote != "`" && c[i] == "\n") {
                    if c[i] == "\\" && i + 1 < c.count { blank(i); i += 1 }
                    blank(i); i += 1
                }
                i += 1
            } else {
                i += 1
            }
        }
        return out
    }

    /// Indices where `@name` starts as a whole word in live code.
    func annotations(_ name: String) -> [Int] {
        let token = Array("@" + name)
        var hits: [Int] = []
        var i = 0
        while i + token.count <= masked.count {
            if masked[i] == "@", Array(masked[i..<(i + token.count)]) == token {
                let after = i + token.count < masked.count ? masked[i + token.count] : " "
                if !Self.isIdent(after) { hits.append(i) }
                i += token.count
            } else {
                i += 1
            }
        }
        return hits
    }

    /// The text between the parentheses that open at or after `from` (skipping whitespace), and the index after `)`.
    func arguments(after from: Int) -> (text: String, end: Int)? {
        var i = from
        while i < masked.count && masked[i].isWhitespace { i += 1 }
        guard i < masked.count, masked[i] == "(" else { return nil }
        guard let close = matching(i) else { return nil }
        return (String(original[(i + 1)..<close]), close + 1)
    }

    /// Name of the method/function declared after the annotation at `from`, skipping other annotations,
    /// modifiers and the return type: the identifier right before the first `(`.
    func declaredName(after from: Int) -> String? {
        var i = from
        while i < masked.count {
            while i < masked.count && masked[i].isWhitespace { i += 1 }
            guard i < masked.count else { return nil }
            if masked[i] == "@" {
                i += 1
                while i < masked.count && (Self.isIdent(masked[i]) || masked[i] == ".") { i += 1 }
                if let args = arguments(after: i) { i = args.end }
                continue
            }
            var j = i
            while j < masked.count && !"({;=".contains(masked[j]) { j += 1 }
            guard j < masked.count, masked[j] == "(" else { return nil }
            var k = j - 1
            while k >= i && masked[k].isWhitespace { k -= 1 }
            var start = k
            while start >= i && Self.isIdent(masked[start]) { start -= 1 }
            guard start < k else { return nil }
            return String(masked[(start + 1)...k])
        }
        return nil
    }

    /// Last `class X` declared before `index` (the class that owns a method).
    func enclosingClass(before index: Int) -> String? {
        let prefix = String(masked[..<index])
        guard let re = try? NSRegularExpression(pattern: "\\bclass\\s+([A-Za-z_$][\\w$]*)") else { return nil }
        let ns = prefix as NSString
        guard let m = re.matches(in: prefix, range: NSRange(location: 0, length: ns.length)).last else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    func line(of index: Int) -> Int { original[..<index].reduce(1) { $1 == "\n" ? $0 + 1 : $0 } }

    private func matching(_ open: Int) -> Int? {
        var depth = 0
        for k in open..<masked.count {
            if masked[k] == "(" { depth += 1 }
            if masked[k] == ")" { depth -= 1; if depth == 0 { return k } }
        }
        return nil
    }

    static func isIdent(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "$" }
}

/// Repository walking shared by the static task scanners: skips dependency and build output folders.
nonisolated enum SourceTree {
    static let skippedDirs: Set<String> = [
        "node_modules", "target", "build", "dist", "out", ".next", ".gradle", "Pods", "DerivedData",
        "vendor", "coverage", ".git", ".idea", ".turbo", "bin", "obj",
    ]

    /// Files with one of `extensions` under `root`, in a stable order.
    static func files(in root: String, extensions: Set<String>) -> [String] {
        let rootURL = URL(fileURLWithPath: root)
        guard let e = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [String] = []
        for case let url as URL in e {
            if skippedDirs.contains(url.lastPathComponent) {
                e.skipDescendants(); continue
            }
            if extensions.contains(url.pathExtension) { out.append(url.path) }
        }
        return out.sorted()
    }

    static func read(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path), data.count < 2_000_000 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
