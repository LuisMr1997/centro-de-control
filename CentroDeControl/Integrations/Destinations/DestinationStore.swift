import Foundation
import CryptoKit
import Security

/// Destinations of each project, stored by the app (the user's choice): one JSON per project under
/// ~/Library/Application Support/Centro de Control/destinos; credentials only in the Keychain.
nonisolated enum DestinationStore {
    static let folder = NSString(string: "~/Library/Application Support/Centro de Control/destinos").expandingTildeInPath

    /// "tienda-android-3f9a1c": readable, unique per path.
    static func slug(_ projectPath: String) -> String {
        let name = Destination.slug((projectPath as NSString).lastPathComponent)
        let hash = SHA256.hash(data: Data(projectPath.utf8)).prefix(3).map { String(format: "%02x", $0) }.joined()
        return name + "-" + hash
    }

    static func file(_ projectPath: String, folder: String = folder) -> String { folder + "/" + slug(projectPath) + ".json" }

    static func load(_ projectPath: String, folder: String = folder) -> ProjectDestinations? {
        guard let data = FileManager.default.contents(atPath: file(projectPath, folder: folder)) else { return nil }
        return try? JSONDecoder().decode(ProjectDestinations.self, from: data)
    }

    static func save(_ value: ProjectDestinations, folder: String = folder) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // only the user's decisions are stored as bindings: detection is recomputed on every load
        var stored = value
        stored.version = 2   // the format written now; `confirmedAt` alone says whether it was confirmed
        stored.bindings = value.bindings.filter(\.confirmed).map { b in var c = b; c.current = ""; c.candidates = []; return c }
        try enc.encode(stored).write(to: URL(fileURLWithPath: file(value.project, folder: folder)), options: .atomic)
    }

    /// Where «Compilar para…» leaves the builds it copies (Android apks): compilados/<project>/<destino>/.
    static func buildsFolder(_ projectPath: String) -> String {
        NSString(string: "~/Library/Application Support/Centro de Control/compilados").expandingTildeInPath + "/" + slug(projectPath)
    }
}

/// Database user/password of a destination in the login Keychain (generic passwords).
nonisolated enum DestinationSecrets {
    static let service = "com.luismarin.CentroDeControl.destinos"

    static func account(project: String, destination: String, part: BindingPart) -> String {
        DestinationStore.slug(project) + "/" + destination + "/" + part.rawValue
    }

    static func read(_ account: String, service: String = service) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Empty value = delete.
    @discardableResult
    static func write(_ value: String, account: String, service: String = service) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        if value.isEmpty { return [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(base as CFDictionary)) }
        let data = Data(value.utf8)
        if SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess { return true }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "Centro de Control · destino"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func secrets(project: String, destination: String) -> [BindingPart: String] {
        var out: [BindingPart: String] = [:]
        for p in [BindingPart.user, .password] {
            if let v = read(account(project: project, destination: destination, part: p)) { out[p] = v }
        }
        return out
    }
}
