import Foundation

/// S43: where one ERP service points on local runs (`levantar-local.sh json` -> `apunta`; empty = local).
nonisolated struct ServicePointing: Codable, Hashable, Sendable {
    var rest: String
    var notif: String

    func value(_ key: StackPointing.Key) -> String { key == .rest ? rest : notif }

    /// «Local» or the URL without its scheme («192.168.1.109:8081/erp-back»).
    func label(_ key: StackPointing.Key) -> String {
        let v = value(key)
        return v.isEmpty ? String(localized: "Local") : StackPointing.short(v)
    }
}

/// Menu options and launcher arguments of «Apunta a» per ERP service (`apunta-set`). The launcher keeps the
/// choice in docs_lm/apunta.env and writes it into that service's config on every local build.
nonisolated enum StackPointing {
    enum Key: String, CaseIterable, Sendable {
        case rest, notif

        /// Config key the launcher writes.
        var property: String { self == .rest ? "url.erp.rest" : "url.erp.notificacion" }
        var role: DestinationRole { self == .rest ? .backend : .notifications }
    }

    struct Option: Hashable, Identifiable, Sendable {
        let title: String
        /// `local` or the URL passed to `apunta-set`.
        let value: String
        let selected: Bool
        var id: String { value }
    }

    /// Local first, then each destination whose value this Mac can reach (a loopback value of a server
    /// destination means that server itself), then the current custom URL when no destination holds it.
    static func options(_ key: Key, current: ServicePointing, destinations: [Destination]) -> [Option] {
        let now = current.value(key)
        var out = [Option(title: String(localized: "Local (esta Mac)"), value: "local", selected: now.isEmpty)]
        for d in destinations {
            guard let v = d.value(key.role), isValid(v), !isLoopback(v), !out.contains(where: { $0.value == v }) else { continue }
            out.append(Option(title: "\(d.name) · \(short(v))", value: v, selected: v == now))
        }
        if !now.isEmpty, !out.contains(where: { $0.value == now }) {
            out.append(Option(title: short(now), value: now, selected: true))
        }
        return out
    }

    /// `apunta-set <svc> <rest|notif> <url|local>`; `--levantar` rebuilds and redeploys only that service.
    static func arguments(service: String, key: Key, value: String, running: Bool) -> [String] {
        ["apunta-set", service, key.rawValue, value] + (running ? ["--levantar"] : [])
    }

    /// Same rule as the launcher: http(s)://something, no spaces, no `#` (comment in .properties).
    static func isValid(_ url: String) -> Bool {
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else { return false }
        let rest = url.drop(while: { $0 != ":" }).dropFirst(3)
        return !rest.isEmpty && !url.contains(where: { $0.isWhitespace || $0 == "#" })
    }

    static func short(_ url: String) -> String {
        url.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
    }

    private static func isLoopback(_ url: String) -> Bool {
        let host = URLComponents(string: url)?.host?.lowercased() ?? ""
        return host == "localhost" || host.hasPrefix("127.") || host == "0.0.0.0" || host == "::1"
    }
}
