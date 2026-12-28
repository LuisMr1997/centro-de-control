import Foundation
import Observation

/// Collects notices and follows log files incrementally (only new lines; history is not replayed).
@Observable
final class NoticeCenter {
    private(set) var items: [Notice] = []
    var unread: Int { items.filter { !$0.read }.count }
    var hasErrors: Bool { items.contains { !$0.read && $0.severity == .error } }

    @ObservationIgnored private var offsets: [String: UInt64] = [:]

    /// The same key within 10 minutes bumps the existing notice instead of adding another one.
    func post(key: String, project: Project?, title: String, detail: String, severity: NoticeSeverity, opensSetup: Bool = false) {
        let detail = String(detail.trimmingCharacters(in: .whitespaces).prefix(400))
        if let i = items.firstIndex(where: { $0.key == key && Date().timeIntervalSince($0.date) < 600 }) {
            items[i].count += 1
            items[i].date = Date()
            items[i].detail = detail
            items[i].read = false
            items[i].opensSetup = opensSetup
            let n = items.remove(at: i)
            items.insert(n, at: 0)
        } else {
            items.insert(Notice(key: key, projectID: project?.id, projectName: (project?.name ?? "").uppercased(),
                                title: title, detail: detail, severity: severity, date: Date(), opensSetup: opensSetup), at: 0)
            if items.count > 150 { items.removeLast(items.count - 150) }
        }
    }

    func markAllRead() { for i in items.indices { items[i].read = true } }
    func clear() { items.removeAll() }
    func markRead(_ n: Notice) { if let i = items.firstIndex(where: { $0.id == n.id }) { items[i].read = true } }

    /// Reads what the file gained since the last call and posts blocking lines.
    func scan(path: String, project: Project?, label: String) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value else { return }
        guard let last = offsets[path] else { offsets[path] = size; return }   // first sight: start at the end
        if size < last { offsets[path] = 0; return }                          // truncated (restart)
        guard size > last, let fh = FileHandle(forReadingAtPath: path) else { return }
        defer { try? fh.close() }
        try? fh.seek(toOffset: last)
        let data = (try? fh.read(upToCount: Int(min(size - last, 1_000_000)))) ?? Data()
        offsets[path] = last + UInt64(data.count)
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let text = stripANSI(String(line))
            guard let hit = BlockingRule.match(text) else { continue }
            post(key: "\(path)|\(hit.title)", project: project, title: "\(label): \(hit.title)", detail: text, severity: hit.severity)
        }
    }

    /// Last line of a log that looks like an error (to explain why something stopped).
    static func lastError(in path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 20_000 ? size - 20_000 : 0)
        let text = String(decoding: (try? fh.readToEnd()) ?? Data(), as: UTF8.self)
        return text.split(separator: "\n").reversed().map { stripANSI(String($0)) }
            .first { BlockingRule.match($0) != nil || LineKind.of($0) == .error }
    }
}
