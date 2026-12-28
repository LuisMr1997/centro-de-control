import Foundation

/// Which SERVICE a config key talks to (S29a), so a project with Supabase + its own API + a web front gets one
/// value per service instead of a single «URL base del API». By host family first (supabase.co, firebaseio.com…),
/// then by the key-name stem without framework prefixes (NEXT_PUBLIC_, EXPO_PUBLIC_, VITE_, REACT_APP_). Pure.
nonisolated enum ServiceDetector {
    struct Vendor: Sendable {
        let id: String
        let label: String
        let hosts: [String]
        let names: [String]
    }

    static let vendors: [Vendor] = [
        Vendor(id: "supabase", label: "Supabase", hosts: ["supabase.co", "supabase.in", "supabase.com"], names: ["supabase"]),
        Vendor(id: "firebase", label: "Firebase", hosts: ["firebaseio.com", "firebaseapp.com", "firebasestorage.app"], names: ["firebase"]),
        Vendor(id: "stripe", label: "Stripe", hosts: ["stripe.com"], names: ["stripe"]),
        Vendor(id: "sentry", label: "Sentry", hosts: ["sentry.io"], names: ["sentry"]),
        Vendor(id: "auth0", label: "Auth0", hosts: ["auth0.com"], names: ["auth0"]),
        Vendor(id: "clerk", label: "Clerk", hosts: ["clerk.com", "clerk.accounts.dev"], names: ["clerk"]),
        Vendor(id: "algolia", label: "Algolia", hosts: ["algolia.net", "algolianet.com"], names: ["algolia"]),
        Vendor(id: "cloudinary", label: "Cloudinary", hosts: ["cloudinary.com"], names: ["cloudinary"]),
        Vendor(id: "mapbox", label: "Mapbox", hosts: ["mapbox.com"], names: ["mapbox"]),
        Vendor(id: "posthog", label: "PostHog", hosts: ["posthog.com"], names: ["posthog"]),
        Vendor(id: "pusher", label: "Pusher", hosts: ["pusher.com", "pusherapp.com"], names: ["pusher"]),
        Vendor(id: "upstash", label: "Upstash", hosts: ["upstash.io"], names: ["upstash"]),
        Vendor(id: "openai", label: "OpenAI", hosts: ["openai.com"], names: ["openai"]),
        Vendor(id: "twilio", label: "Twilio", hosts: ["twilio.com"], names: ["twilio"]),
        Vendor(id: "sendgrid", label: "SendGrid", hosts: ["sendgrid.com", "sendgrid.net"], names: ["sendgrid"]),
        Vendor(id: "mailgun", label: "Mailgun", hosts: ["mailgun.net", "mailgun.org"], names: ["mailgun"]),
        Vendor(id: "aws", label: "AWS", hosts: ["amazonaws.com"], names: ["aws", "s3"]),
    ]

    static func vendor(_ id: String) -> Vendor? { vendors.first { $0.id == id } }

    /// Vendor of a host ("abc.supabase.co" -> supabase).
    static func vendor(host: String) -> Vendor? {
        let h = host.lowercased()
        return vendors.first { v in v.hosts.contains { h == $0 || h.hasSuffix("." + $0) } }
    }

    /// Vendor named in the key (SUPABASE_URL, EXPO_PUBLIC_SUPABASE_URL).
    static func vendor(words: [String]) -> Vendor? {
        vendors.first { v in v.names.contains { words.contains($0) } }
    }

    /// Framework prefixes that only expose a variable to the client bundle.
    static let prefixes: [[String]] = [["next", "public"], ["expo", "public"], ["react", "app"], ["vite"], ["nuxt", "public"],
                                       ["public"], ["gatsby"], ["vue", "app"], ["ng"]]
    /// Words that say "this is an address", not which service.
    static let addressWords: Set<String> = ["url", "uri", "urls", "host", "hostname", "endpoint", "address", "addr", "link", "origin", "origins", "domain"]

    /// Key words without the framework prefix: NEXT_PUBLIC_API_URL -> [api, url].
    static func words(_ key: String) -> [String] {
        let bare = key.split(separator: ":").last.map(String.init) ?? key
        var w = RoleDetector.words(bare)
        for p in prefixes where w.count > p.count && Array(w.prefix(p.count)) == p {
            w.removeFirst(p.count)
            break
        }
        return w
    }

    /// The stem that names the service: words minus address words (API_INTERNAL_URL -> [api, internal]).
    static func stem(_ key: String) -> [String] { words(key).filter { !addressWords.contains($0) } }

    private static let frontWords: Set<String> = ["frontend", "front", "cors", "app", "site", "web", "client", "nextauth", "allowed", "public", "home", "base"]
    private static let frontCore: Set<String> = ["frontend", "front", "cors", "app", "site", "web", "client", "nextauth"]

    /// The project's own web front: FRONTEND_URL, CORS_ORIGIN, NEXT_PUBLIC_APP_URL, VITE_URL_FRONT, NEXTAUTH_URL.
    /// Only when the stem is ONLY front words: VITE_URL_FRONT_TH (another site) is not the front.
    static func isFrontend(_ key: String) -> Bool {
        let s = Set(stem(key))
        let w = Set(words(key))
        if s == ["cors"] || (s.isEmpty && w.contains("origin")) { return true }
        guard !s.isEmpty, s.isSubset(of: frontWords), !s.isDisjoint(with: frontCore) else { return false }
        // APP_HOST=0.0.0.0 / SITE_NAME: an address word must be there
        return !w.isDisjoint(with: addressWords)
    }

    /// apiBase qualifier: what is left of the stem after the API words (API_INTERNAL_URL -> "internal",
    /// PAYMENTS_API_URL -> "payments", NEXT_PUBLIC_API_URL -> nil).
    static func apiQualifier(_ key: String) -> String? {
        let generic: Set<String> = ["api", "apis", "base", "service", "services", "gateway", "graphql", "server", "backend", "rest",
                                    "root", "default", "main"]
        let rest = stem(key).filter { !generic.contains($0) && Int($0) == nil }
        // DEV_/PROD_ flavours are environments, not services
        let flavours: Set<String> = ["dev", "prod", "production", "staging", "test", "local", "qa"]
        let q = rest.filter { !flavours.contains($0) }
        return q.isEmpty ? nil : q.joined(separator: "-")
    }

    /// Database URL schemes; the family names the service when it is not the main SQL database (redis, amqp).
    static func databaseService(scheme: String) -> (isDatabase: Bool, service: String?) {
        switch scheme.lowercased() {
        case "postgres", "postgresql", "mysql", "mariadb", "sqlserver", "mssql", "mongodb", "mongodb+srv", "cockroachdb":
            return (true, nil)
        case "redis", "rediss": return (true, "redis")
        case "amqp", "amqps": return (true, "amqp")
        default: return (false, nil)
        }
    }
}
