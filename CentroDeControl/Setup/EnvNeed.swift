import Foundation

/// A .env the project expects (from its example file) and the keys still missing in it.
nonisolated struct EnvNeed: Hashable, Sendable {
    let example: String
    let target: String
    /// Missing keys in example order, with the example value (empty = must be asked).
    let missing: [EnvKey]
    /// S47 d: keys a framework config asks for (`${VAR}` of a Spring application.yml), not a copy of an example file.
    var fromConfig = false

    struct EnvKey: Hashable, Sendable {
        let key: String
        let value: String
        let comment: String?
        /// The project generates it (APP_KEY, SECRET_KEY_BASE): never asked, a random secret is written.
        var generated = false
        /// No usable default: the user is asked (may still leave it empty).
        var needsInput: Bool { !generated && EnvFile.isPlaceholder(value) }
    }
}
