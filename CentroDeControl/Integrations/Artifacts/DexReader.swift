import Foundation

/// Reads the constants of an Android `BuildConfig` class straight from a classes.dex (string, type, field and
/// class tables + the class's static values), so an APK says which URLs it was compiled with without aapt.
nonisolated enum DexReader {
    struct Constant: Hashable, Sendable {
        let name: String
        let value: String
    }

    /// Static String/int/boolean fields of every class named `.../BuildConfig` (the app's first when `package` is given).
    static func buildConfig(_ data: Data, package: String?) -> (constants: [Constant], exact: Bool)? {
        guard data.count > 0x70, data.prefix(4) == Data("dex\n".utf8) else { return nil }
        return data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> (constants: [Constant], exact: Bool)? in
            let d = Dex(buf)
            guard let types = d.typeDescriptors() else { return nil }
            let wanted = package.map { "L" + $0.replacingOccurrences(of: ".", with: "/") + "/BuildConfig;" }
            let classes = d.u32(0x60), classOff = Int(d.u32(0x64))
            var best: [Constant]?
            for i in 0..<Int(classes) {
                let off = classOff + i * 32
                guard off + 32 <= buf.count else { break }
                let typeIdx = Int(d.u32(off))
                guard typeIdx < types.count, types[typeIdx].hasSuffix("/BuildConfig;") else { continue }
                let consts = d.staticConstants(classDef: off, types: types)
                if types[typeIdx] == wanted { return (consts, true) }
                if best == nil || consts.count > best!.count { best = consts }
            }
            return best.map { ($0, false) }
        }
    }

    /// Every string of the dex that starts with a URL scheme, bounded (for apps without a BuildConfig).
    static func urlStrings(_ data: Data, limit: Int = 400) -> [String] {
        guard data.count > 0x70, data.prefix(4) == Data("dex\n".utf8) else { return [] }
        return data.withUnsafeBytes { buf in
            let d = Dex(buf)
            var out: [String] = []
            for i in 0..<Int(d.u32(0x38)) where out.count < limit {
                guard let s = d.string(i), s.hasPrefix("http://") || s.hasPrefix("https://") || s.hasPrefix("ws") else { continue }
                if ConfigText.looksLikeURL(s) { out.append(s) }
            }
            return out
        }
    }

    private struct Dex {
        let b: UnsafeRawBufferPointer
        init(_ b: UnsafeRawBufferPointer) { self.b = b }

        func u32(_ o: Int) -> UInt32 {
            guard o >= 0, o + 4 <= b.count else { return 0 }
            return UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
        }
        func u16(_ o: Int) -> Int { o + 2 <= b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }

        func uleb(_ o: inout Int) -> Int {
            var result = 0, shift = 0
            while o < b.count, shift < 35 {
                let byte = Int(b[o]); o += 1
                result |= (byte & 0x7f) << shift
                if byte & 0x80 == 0 { break }
                shift += 7
            }
            return result
        }

        func string(_ idx: Int) -> String? {
            let n = Int(u32(0x38))
            guard idx < n else { return nil }
            var o = Int(u32(Int(u32(0x3C)) + idx * 4))
            guard o > 0, o < b.count else { return nil }
            _ = uleb(&o)
            var end = o
            while end < b.count, b[end] != 0 { end += 1 }
            return String(decoding: UnsafeRawBufferPointer(rebasing: b[o..<end]), as: UTF8.self)
        }

        func typeDescriptors() -> [String]? {
            let n = Int(u32(0x40)), off = Int(u32(0x44))
            guard off + n * 4 <= b.count else { return nil }
            return (0..<n).map { string(Int(u32(off + $0 * 4))) ?? "" }
        }

        /// class_data static fields zipped with the encoded_array of static values.
        func staticConstants(classDef off: Int, types: [String]) -> [Constant] {
            let dataOff = Int(u32(off + 24)), valuesOff = Int(u32(off + 28))
            guard dataOff > 0, valuesOff > 0, dataOff < b.count, valuesOff < b.count else { return [] }
            var o = dataOff
            let staticCount = uleb(&o)
            _ = uleb(&o); _ = uleb(&o); _ = uleb(&o)
            var fieldIdx = 0
            var names: [String] = []
            let fieldsOff = Int(u32(0x54))
            for _ in 0..<staticCount {
                fieldIdx += uleb(&o)
                _ = uleb(&o)
                let f = fieldsOff + fieldIdx * 8
                names.append(string(Int(u32(f + 4))) ?? "")
            }
            var v = valuesOff
            let count = uleb(&v)
            var out: [Constant] = []
            for i in 0..<min(count, names.count) {
                guard v < b.count else { break }
                let header = Int(b[v]); v += 1
                let type = header & 0x1f, arg = header >> 5
                switch type {
                case 0x17: // string
                    var idx = 0
                    for k in 0...arg where v + k < b.count { idx |= Int(b[v + k]) << (8 * k) }
                    v += arg + 1
                    if let s = string(idx) { out.append(Constant(name: names[i], value: s)) }
                case 0x04, 0x02: // int, short
                    var n = 0
                    for k in 0...arg where v + k < b.count { n |= Int(b[v + k]) << (8 * k) }
                    v += arg + 1
                    out.append(Constant(name: names[i], value: String(n)))
                case 0x1f: // boolean, value in arg
                    out.append(Constant(name: names[i], value: arg == 1 ? "true" : "false"))
                case 0x1e: // null
                    continue
                case 0x1c, 0x1d: // array / annotation: not in BuildConfig, stop rather than misread
                    return out
                default:
                    v += arg + 1
                }
            }
            return out
        }
    }
}
