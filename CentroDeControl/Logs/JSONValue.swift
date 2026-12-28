import AppKit

/// Minimal order-preserving JSON parser/printer (Foundation's loses key order).
indirect enum JSONValue {
    case object([(String, JSONValue)])
    case array([JSONValue])
    case string(String)
    case number(String)
    case literal(String)
    /// The log cut the document here (e.g. the pocket proxy keeps 20000 chars).
    case truncated(String)

    /// Finds a JSON object/array that runs to the end of the line ("body ⇢ {...}", "Response: [...]").
    static func trailing(in line: String) -> (String, JSONValue)? {
        guard line.count >= 2, line.count < 200_000 else { return nil }
        var line = line.trimmingCharacters(in: .whitespaces)
        var note: String?
        // "…(+6438 caracteres)" style cut: parse what is there, leniently
        if let r = line.range(of: #"\s?…\s?\(\+?\d+ (caracteres|chars|bytes)\)$"#, options: .regularExpression) {
            note = String(line[r]).trimmingCharacters(in: .whitespaces)
            line = String(line[..<r.lowerBound])
        }
        guard let last = line.last, note != nil || last == "}" || last == "]" else { return nil }
        var idx = line.startIndex
        while let i = line[idx...].firstIndex(where: { $0 == "{" || $0 == "[" }) {
            var p = Parser(text: Substring(line[i...]), lenient: note != nil, note: note ?? "")
            if let v = p.value(), p.atEnd() {
                if case .array(let a) = v, a.isEmpty { return nil }
                if case .object(let o) = v, o.isEmpty { return nil }
                return (String(line[..<i]).trimmingCharacters(in: .whitespaces), v)
            }
            idx = line.index(after: i)
        }
        return nil
    }

    func pretty() -> NSAttributedString {
        let out = NSMutableAttributedString()
        func put(_ s: String, _ c: NSColor) {
            out.append(NSAttributedString(string: s, attributes: [.font: LogStyle.font, .foregroundColor: c, .paragraphStyle: LogStyle.block]))
        }
        func pad(_ n: Int) { put(String(repeating: "  ", count: n), LogStyle.punct) }
        func emit(_ v: JSONValue, _ depth: Int) {
            switch v {
            case .object(let pairs):
                if pairs.isEmpty { put("{}", LogStyle.punct); return }
                put("{\n", LogStyle.punct)
                for (i, (k, val)) in pairs.enumerated() {
                    pad(depth + 1)
                    put("\"\(k)\"", LogStyle.key)
                    put(": ", LogStyle.punct)
                    emit(val, depth + 1)
                    put(i < pairs.count - 1 ? ",\n" : "\n", LogStyle.punct)
                }
                pad(depth); put("}", LogStyle.punct)
            case .array(let items):
                if items.isEmpty { put("[]", LogStyle.punct); return }
                // short arrays of scalars stay on one line
                if items.count <= 8, items.allSatisfy({ if case .object = $0 { false } else if case .array = $0 { false } else { true } }) {
                    put("[", LogStyle.punct)
                    for (i, it) in items.enumerated() { emit(it, depth); if i < items.count - 1 { put(", ", LogStyle.punct) } }
                    put("]", LogStyle.punct)
                    return
                }
                put("[\n", LogStyle.punct)
                for (i, it) in items.enumerated() {
                    pad(depth + 1)
                    emit(it, depth + 1)
                    put(i < items.count - 1 ? ",\n" : "\n", LogStyle.punct)
                }
                pad(depth); put("]", LogStyle.punct)
            case .string(let s):
                // JWTs are noise and secrets: show only their start
                let masked = s.count > 40 && s.hasPrefix("ey") ? String(s.prefix(16)) + "…" : s
                put("\"\(masked)\"", LogStyle.string)
            case .number(let n): put(n, LogStyle.number)
            case .literal(let l): put(l, LogStyle.literal)
            case .truncated(let note): put(String(localized: "… cortado en el log \(note)"), LogStyle.time)
            }
        }
        emit(self, 0)
        put("\n", LogStyle.punct)
        return out
    }

    struct Parser {
        var text: Substring
        var lenient = false
        var note = ""
        /// In lenient mode, running out of text closes every open container with a marker.
        private var cut: Bool { lenient && text.isEmpty }
        mutating func ws() { text = text.drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" } }
        mutating func atEnd() -> Bool { ws(); return text.isEmpty }

        mutating func value() -> JSONValue? {
            ws()
            guard let c = text.first else { return nil }
            switch c {
            case "{": return object()
            case "[": return array()
            case "\"": return string()
            default:
                let token = text.prefix { !",]} \t\r\n".contains($0) }
                guard !token.isEmpty else { return nil }
                text.removeFirst(token.count)
                if ["true", "false", "null"].contains(String(token)) { return .literal(String(token)) }
                guard Double(token) != nil else { return nil }
                return .number(String(token))
            }
        }

        private mutating func object() -> JSONValue? {
            text.removeFirst()
            var pairs: [(String, JSONValue)] = []
            ws()
            if text.first == "}" { text.removeFirst(); return .object([]) }
            while true {
                ws()
                if cut { return .object(pairs + [("…", .truncated(note))]) }
                guard case .string(let k)? = string() else { return cut ? .object(pairs + [("…", .truncated(note))]) : nil }
                ws()
                if cut { return .object(pairs + [(k, .truncated(note))]) }
                guard text.first == ":" else { return nil }
                text.removeFirst()
                guard let v = value() else { return cut ? .object(pairs + [(k, .truncated(note))]) : nil }
                pairs.append((k, v))
                ws()
                if cut { return .object(pairs) }
                if text.first == "," { text.removeFirst(); continue }
                if text.first == "}" { text.removeFirst(); return .object(pairs) }
                return nil
            }
        }

        private mutating func array() -> JSONValue? {
            text.removeFirst()
            var items: [JSONValue] = []
            ws()
            if text.first == "]" { text.removeFirst(); return .array([]) }
            while true {
                ws()
                if cut { return .array(items + [.truncated(note)]) }
                guard let v = value() else { return cut ? .array(items + [.truncated(note)]) : nil }
                items.append(v)
                ws()
                if cut { return .array(items) }
                if text.first == "," { text.removeFirst(); continue }
                if text.first == "]" { text.removeFirst(); return .array(items) }
                return nil
            }
        }

        mutating func string() -> JSONValue? {
            guard text.first == "\"" else { return nil }
            text.removeFirst()
            var out = ""
            var escaped = false
            while let c = text.first {
                text.removeFirst()
                if escaped {
                    // keep escapes visible so the value stays on one line
                    out.append(c == "\"" || c == "\\" || c == "/" ? String(c) : "\\" + String(c))
                    escaped = false
                    continue
                }
                if c == "\\" { escaped = true; continue }
                if c == "\"" { return .string(out) }
                out.append(c)
            }
            return lenient ? .string(out + "…") : nil
        }
    }
}
