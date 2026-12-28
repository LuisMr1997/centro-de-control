import Foundation

/// CodexBar's `usage --format json` answer for one provider.
nonisolated enum CodexBarParsing {
    static func parse(_ data: Data, into acc: QuotaAccount) -> QuotaAccount {
        var a = acc
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], let o = list.first else {
            a.error = data.isEmpty ? nil : String(localized: "Respuesta de CodexBar no reconocida")
            return a
        }
        if let e = o["error"] as? [String: Any] {
            let msg = (e["message"] as? String) ?? String(localized: "Error de CodexBar")
            a.error = msg
            a.notConnected = isNotConnected(msg)
            return a
        }
        let usage = o["usage"] as? [String: Any] ?? [:]
        let labels = o["rateWindowLabels"] as? [String: Any] ?? [:]
        a.email = usage["accountEmail"] as? String ?? (usage["identity"] as? [String: Any])?["accountEmail"] as? String
        a.plan = usage["loginMethod"] as? String
        a.updated = date(usage["updatedAt"]) ?? Date()
        a.windows = ["primary", "secondary", "tertiary"].compactMap { key in
            guard let w = usage[key] as? [String: Any] else { return nil }
            let minutes = (w["windowMinutes"] as? NSNumber)?.doubleValue
            return QuotaWindow(title: label(labels[key] as? String, minutes: minutes),
                               used: (w["usedPercent"] as? NSNumber)?.doubleValue ?? 0,
                               resetsAt: date(w["resetsAt"]), duration: minutes.map { $0 * 60 })
        }
        a.error = nil
        a.notConnected = false
        return a
    }

    /// Title of the 5-hour session window (also how the view recognizes it).
    static var session: String { String(localized: "Sesión") }

    /// Spanish names for the usual windows; anything else keeps the provider's own label.
    static func label(_ s: String?, minutes: Double?) -> String {
        switch s?.lowercased() {
        case "session", "5-hour", "5h": return session
        case "weekly", "week": return String(localized: "Semana")
        case "monthly", "month": return String(localized: "Mes")
        case "daily", "day": return String(localized: "Día")
        case .some(let other) where !other.isEmpty: return s!
        default:
            switch Int(minutes ?? 0) {
            case 300: return session
            case 1440: return String(localized: "Día")
            case 10080: return String(localized: "Semana")
            case 43200...44640: return String(localized: "Mes")
            default: return String(localized: "Límite")
            }
        }
    }

    /// Missing login / credentials / cookies: the account needs a one-time connect, not a retry.
    static func isNotConnected(_ message: String) -> Bool {
        let m = message.lowercased()
        return ["not logged in", "not found", "no available fetch strategy", "sign in", "signing in", "authenticate",
                "no session", "cookies", "unauthorized", "401", "credentials", "api key", "token"].contains { m.contains($0) }
    }

    static func date(_ v: Any?) -> Date? {
        guard var s = v as? String else { return nil }
        s = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: s)
    }
}
