import Foundation
import Testing

extension Tag {
    /// Reads this Mac (network interfaces, Keychain…): the result depends on the machine the tests run on.
    @Tag static var readsThisMac: Self
}

/// A scratch folder under the temporary directory, removed when the owner goes away.
final class ScratchFolder {
    let path: String

    init(_ name: String) {
        path = NSTemporaryDirectory() + "centrodecontrol-tests-\(name)-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }

    /// Writes `text` at `rel` (intermediate folders created) and returns the absolute path.
    @discardableResult
    func write(_ rel: String, _ text: String) -> String {
        let p = path + "/" + rel
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: p, atomically: true, encoding: .utf8)
        return p
    }

    func write(_ files: [String: String], under base: String = "") {
        for (rel, text) in files { write(base.isEmpty ? rel : base + "/" + rel, text) }
    }

    func mkdir(_ rel: String) {
        try? FileManager.default.createDirectory(atPath: path + "/" + rel, withIntermediateDirectories: true)
    }
}
