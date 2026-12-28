import Foundation

/// What a build produced: a war/jar, an apk, a web bundle folder or any file a recipe declares (S27).
nonisolated enum ArtifactKind: String, Hashable, Sendable, Codable {
    case war, ear, jar, apk, aab, bundle, binary

    var label: String {
        switch self {
        case .war: "WAR"
        case .ear: "EAR"
        case .jar: "JAR"
        case .apk: "APK"
        case .aab: "AAB"
        case .bundle: String(localized: "Bundle web")
        case .binary: String(localized: "Binario")
        }
    }

    var icon: String {
        switch self {
        case .war, .ear, .jar: "shippingbox"
        case .apk, .aab: "apps.iphone"
        case .bundle: "globe"
        case .binary: "doc.zipper"
        }
    }

    static func of(path: String, isDirectory: Bool) -> ArtifactKind {
        if isDirectory { return .bundle }
        switch (path as NSString).pathExtension.lowercased() {
        case "war": return .war
        case "ear": return .ear
        case "jar": return .jar
        case "apk": return .apk
        case "aab": return .aab
        default: return .binary
        }
    }
}

/// Created = first time this path was written as far as the app knows; updated = rewritten since it was first seen.
nonisolated enum ArtifactChange: String, Hashable, Sendable, Codable {
    case created, updated

    var label: String { self == .created ? String(localized: "Creado") : String(localized: "Actualizado") }
}

/// What an endpoint is used for: databases are shown apart from the services an artifact calls.
nonisolated enum EndpointRole: String, Hashable, Sendable, Codable {
    case service, database
}

/// A place an artifact points to, as read from INSIDE the artifact (credentials already masked).
nonisolated struct RawEndpoint: Hashable, Sendable, Codable {
    /// Property key, BuildConfig field or "bundle" for URLs found in built code.
    let key: String
    let value: String
    /// Where it was read: "data-5.1.jar › properties/ERPConfig.properties".
    let source: String
    var role: EndpointRole = .service
    /// DEV / PROD when the key says so (Android BuildConfig fields, .env names).
    var flavor: String? = nil
}

/// Facts read from inside the artifact besides endpoints.
nonisolated struct ArtifactFacts: Hashable, Sendable, Codable {
    /// WildFly/JBoss context root (jboss-web.xml) or Tomcat context path (META-INF/context.xml).
    var contextRoot: String?
    /// modo.produccion / spring.profiles.active / NODE_ENV and similar switches, key -> value.
    var switches: [String: String] = [:]
    var versionName: String?
    var versionCode: String?
    var applicationId: String?
    var buildType: String?
    /// Maven coordinates of a Java archive (META-INF/maven/<group>/<artifact>).
    var mavenArtifact: String?
    /// Digest of the endpoint values: two copies with the same digest point to the same places.
    var configDigest: String = ""
    /// Files scanned inside (for the "where" tooltip and diagnostics).
    var scanned: Int = 0
}

/// The raw result of reading an artifact, cached by path + mtime + size.
nonisolated struct ArtifactInspection: Hashable, Sendable, Codable {
    var endpoints: [RawEndpoint] = []
    var facts = ArtifactFacts()
    /// Nested first-party archives read (jar names inside a war).
    var nested: [String] = []
    var note: String?
}

nonisolated struct BuildArtifact: Identifiable, Hashable, Sendable {
    let path: String
    let kind: ArtifactKind
    let size: Int64
    let modified: Date
    let change: ArtifactChange
    /// Folder of the project that produced it, relative to the repo ("backend", "app", "." for the root).
    let module: String
    /// Which provider found it (Java, Android, Web, recipe id).
    let provider: String
    var inspection: ArtifactInspection

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}
