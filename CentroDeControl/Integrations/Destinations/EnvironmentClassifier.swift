import Foundation

/// Which environment a config file belongs to (S29a): `.env.local` -> Local, `.env.staging` -> Pruebas,
/// `.env.production` -> Producción, Spring `application-<profile>.yml`, Maven profile properties (`prod:key`).
/// Files without an environment (`application.yml`, `gradle.properties`, ERP*Config) return nil. Pure.
nonisolated struct ConfigEnvironment: Hashable, Sendable, Identifiable {
    enum Kind: String, Hashable, Sendable, Codable, CaseIterable { case local, pruebas, produccion, otro }

    /// "local", "produccion", "pruebas" or "pruebas-e2e" / "otro-demo" when a kind has several variants.
    let id: String
    let kind: Kind
    /// File suffix or profile ("test", "e2e", "prod"); "" for the kind itself.
    let variant: String

    var name: String {
        let base: String
        switch kind {
        case .local: base = String(localized: "Local")
        case .pruebas: base = String(localized: "Pruebas")
        case .produccion: base = String(localized: "Producción")
        case .otro: return variant.prefix(1).uppercased() + variant.dropFirst()
        }
        return variant.isEmpty ? base : "\(base) · \(variant)"
    }

    static func kind(of word: String) -> Kind? {
        switch word.lowercased() {
        case "local", "dev", "develop", "development", "desarrollo", "debug": .local
        case "test", "testing", "qa", "staging", "stage", "stg", "uat", "e2e", "preprod", "pre", "pruebas", "sandbox", "ci": .pruebas
        case "prod", "production", "produccion", "release", "live", "prd": .produccion
        default: nil
        }
    }

    static func make(kind: Kind, variant: String) -> ConfigEnvironment {
        ConfigEnvironment(id: variant.isEmpty ? kind.rawValue : kind.rawValue + "-" + Destination.slug(variant), kind: kind, variant: variant)
    }

    static func from(id: String) -> ConfigEnvironment? {
        let parts = id.split(separator: "-", maxSplits: 1).map(String.init)
        guard let first = parts.first, let kind = Kind(rawValue: first) else { return nil }
        return make(kind: kind, variant: parts.count > 1 ? parts[1] : "")
    }
}

nonisolated enum EnvironmentClassifier {
    /// The environment of a whole file, nil = shared by every environment / no environment.
    static func environment(file: String) -> ConfigEnvironment? {
        let name = (file as NSString).lastPathComponent.lowercased()
        if name == ".env" || name.hasPrefix(".env.") {
            // .env, .env.local, .env.development.local -> local; .env.production(.local) -> produccion
            let words = name.split(separator: ".").map(String.init).filter { !["env", "local", "json", "sample", "example", "template", "dist"].contains($0) }
            guard let w = words.first else { return .make(kind: .local, variant: "") }
            guard let kind = ConfigEnvironment.kind(of: w) else { return .make(kind: .otro, variant: w) }
            return .make(kind: kind, variant: variant(kind, w))
        }
        // .NET: appsettings.<Environment>.json (Development, Staging, Production, or a name of its own: Docker)
        if name.hasPrefix("appsettings."), name.hasSuffix(".json") {
            let parts = name.split(separator: ".").map(String.init)
            guard parts.count == 3 else { return nil }   // appsettings.json = every environment
            guard let kind = ConfigEnvironment.kind(of: parts[1]) else { return .make(kind: .otro, variant: parts[1]) }
            return .make(kind: kind, variant: variant(kind, parts[1]))
        }
        // flutter_dotenv files named by their mode alone: env/.dev, .staging, .prod (only known mode words)
        if name.hasPrefix("."), !name.dropFirst().contains("."), let kind = ConfigEnvironment.kind(of: String(name.dropFirst())) {
            return .make(kind: kind, variant: variant(kind, String(name.dropFirst())))
        }
        // Spring: application-<profile>.yml|yaml|properties, bootstrap-<profile>.yml
        for base in ["application-", "bootstrap-"] where name.hasPrefix(base) {
            let profile = (String(name.dropFirst(base.count)) as NSString).deletingPathExtension
            guard !profile.isEmpty else { return nil }
            guard let kind = ConfigEnvironment.kind(of: profile) else { return .make(kind: .otro, variant: profile) }
            return .make(kind: kind, variant: variant(kind, profile))
        }
        return nil
    }

    /// Maven profile properties carry the profile id as prefix: `prod:backend.url`.
    static func environment(key: String, file: String) -> ConfigEnvironment? {
        guard ConfigSource.format(of: file) == .pom, let colon = key.firstIndex(of: ":") else { return nil }
        let profile = String(key[..<colon])
        guard let kind = ConfigEnvironment.kind(of: profile) else { return .make(kind: .otro, variant: profile) }
        return .make(kind: kind, variant: variant(kind, profile))
    }

    /// Local and Producción have one variant each (development == local, prod == production); Pruebas keeps the
    /// suffix (test, e2e, staging are different modes).
    private static func variant(_ kind: ConfigEnvironment.Kind, _ word: String) -> String {
        switch kind {
        case .local, .produccion: ""
        case .pruebas, .otro: word.lowercased()
        }
    }

    /// Precedence inside one folder and environment, most specific first (dotenv / Next / Vite order):
    /// .env.development.local > .env.local > .env.development > .env.
    static func precedence(_ file: String) -> Int {
        let name = (file as NSString).lastPathComponent.lowercased()
        if name.hasPrefix(".env") {
            let parts = name.split(separator: ".").count
            return (name.hasSuffix(".local") ? 0 : 10) - parts
        }
        return 0
    }
}
