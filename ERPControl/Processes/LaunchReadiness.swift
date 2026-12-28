import Foundation

/// S49 c: a launched server whose process is up but that only serves once its log says so (Mule: DEPLOYED).
nonisolated enum LaunchPhase: Equatable, Sendable {
    case starting
    case ready
    case failed(cause: String?)
}

nonisolated enum LaunchReadiness {
    /// A failure line wins (Mule also prints its `default` domain as DEPLOYED next to a FAILED app); a listening port
    /// also means it serves. The cause is the root exception the server logged before the failure line.
    static func evaluate(_ lines: [String], rule: Recipe.Ready, ports: [Int]) -> LaunchPhase {
        let clean = lines.map { stripANSI($0).trimmingCharacters(in: .whitespaces) }
        if let failed = rule.failed.flatMap(regex), let i = clean.lastIndex(where: { matches(failed, $0) }) {
            let before = clean[..<i]
            let cause = before.last { $0.range(of: #"^(Root Exception was:|Caused by:)"#, options: .regularExpression) != nil }
                ?? before.last { l in
                    if BlockingRule.match(l) != nil { return true }
                    if case .error = LineKind.of(l) { return true }
                    return false
                }
            return .failed(cause: cause)
        }
        if !ports.isEmpty { return .ready }
        if let ready = regex(rule.log), clean.contains(where: { matches(ready, $0) }) { return .ready }
        return .starting
    }

    private static func regex(_ p: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: p, options: [.caseInsensitive])
    }

    private static func matches(_ re: NSRegularExpression, _ line: String) -> Bool {
        re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }
}
