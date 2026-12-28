import Darwin
import Foundation
import Security
import os

/// The app was called ERPControl. The first launch under its new name brings over what the old one stored: settings,
/// logs (with the pid files of projects that may still be running), device backups, caches and Keychain items.
///
/// Each step is recorded on its own once it worked; one that failed left the old data as it was and runs again on
/// the next launch. Values already stored under the new name always win.
nonisolated struct LegacyMigration {
    enum Step: String, CaseIterable, Sendable { case preferences, logs, applicationSupport, caches, keychain }

    static let oldService = "com.luismarin.ERPControl.destinos"

    var oldDomain: String
    var newDomain: String
    var home: String
    /// Settings of `newDomain`; they also keep the record of the steps done.
    var defaults: UserDefaults
    var credentials: any CredentialStore

    /// The migration of this Mac.
    static var current: LegacyMigration {
        LegacyMigration(oldDomain: "com.luismarin.ERPControl", newDomain: Bundle.main.bundleIdentifier ?? "com.luismarin.CentroDeControl",
                        home: NSHomeDirectory(), defaults: .standard, credentials: KeychainStore())
    }

    private func key(_ step: Step) -> String { "migratedFromERPControl." + step.rawValue }

    func isDone(_ step: Step) -> Bool { defaults.bool(forKey: key(step)) }

    /// Runs the pending `steps` and returns the ones that failed.
    @discardableResult
    func run(_ steps: [Step] = Step.allCases) -> [Step] {
        // two launches at once (menu bar + window, a diagnostic) must not exchange the same folders together
        // in the user's temporary folder, shared by every process of the user, so a new install creates no folder
        let lock = open(NSTemporaryDirectory() + newDomain + ".migration.lock", O_CREAT | O_RDWR, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { flock(lock, LOCK_UN); close(lock) } }
        defaults.synchronize()   // another launch may have finished steps while this one waited
        return steps.filter { step in
            guard !isDone(step) else { return false }
            do {
                try perform(step)
                defaults.set(true, forKey: key(step))
                return false
            } catch {
                Logger(subsystem: newDomain, category: "migration")
                    .error("\(step.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return true
            }
        }
    }

    private func perform(_ step: Step) throws {
        switch step {
        case .preferences: try copyPreferences()
        // depth 1: a run (pid, exit and output) is one unit, never mixed with another launch of the same project
        case .logs: try relocate("Library/Logs/ERPControl", to: AppLocations.logsFolder, merging: 1)
        case .applicationSupport: try relocate("Library/Application Support/ERPControl", to: AppLocations.supportFolder, merging: 2)
        case .caches:
            // only what the app stores there: the rest is the system's URL cache, whose files cannot be mixed
            try inOrder(["corpus", "installed-apks"]) {
                try relocate("Library/Caches/com.luismarin.ERPControl/" + $0, to: AppLocations.cachesFolder + "/" + $0, merging: 1)
            }
        case .keychain: try copyCredentials()
        }
    }

    // MARK: preferences

    private func copyPreferences() throws {
        // the domains themselves, without the settings of the whole Mac that every UserDefaults also answers with
        guard let old = defaults.persistentDomain(forName: oldDomain), !old.isEmpty else {
            let file = home + "/Library/Preferences/" + oldDomain + ".plist"
            if FileManager.default.fileExists(atPath: file) { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: file]) }
            return
        }
        let new = defaults.persistentDomain(forName: newDomain) ?? [:]
        for (k, v) in old where new[k] == nil { defaults.set(v, forKey: k) }
    }

    // MARK: folders

    /// Moves `old` to `new` and leaves a link at the old path, in one atomic exchange: open files keep being written,
    /// and a running project still finds its folder by the old path (its launcher writes the exit code there).
    /// When both exist, the children missing in the new one are moved the same way, `depth` levels down; what is in
    /// both places stays in both.
    private func relocate(_ old: String, to new: String, merging depth: Int) throws {
        let fm = FileManager.default
        let from = home + "/" + old, to = home + "/" + new
        guard let type = Self.type(from), type != .typeSymbolicLink else { return }   // nothing there, or already moved
        // the link of an exchange that was interrupted
        if (try? fm.destinationOfSymbolicLink(atPath: to)) == to { try Self.removeLink(to) }
        if Self.type(to) == nil {
            try fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            // the link is created at the new path, pointing to itself, and then swapped with the folder
            try fm.createSymbolicLink(atPath: to, withDestinationPath: to)
            guard renamex_np(from, to, UInt32(RENAME_SWAP)) == 0 else {
                let code = errno
                try? Self.removeLink(to)
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        } else if depth > 0, type == .typeDirectory, Self.isDirectory(to) {
            try inOrder(fm.contentsOfDirectory(atPath: from)) { try relocate(old + "/" + $0, to: new + "/" + $0, merging: depth - 1) }
        }
    }

    /// Removes the link at `path`. Another launch may have swapped a real folder in meanwhile: that is never removed.
    static func removeLink(_ path: String) throws {
        // unlink(2) removes a link or a file and refuses a directory, unlike removeItem, which deletes recursively
        guard unlink(path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Type of the item itself (a link is not followed); nil = nothing there.
    private static func type(_ path: String) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
    }

    private static func isDirectory(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    // MARK: keychain

    /// Reading an item of the old app makes macOS ask the user, so the ones already copied are not read again.
    private func copyCredentials() throws {
        let saved = Set(try credentials.accounts(service: DestinationSecrets.service))
        try inOrder(credentials.accounts(service: Self.oldService).filter { !saved.contains($0) }) {
            try credentials.add(credentials.item(account: $0, service: Self.oldService), service: DestinationSecrets.service)
        }
    }

    /// One item that fails does not stop the others; the first error is thrown at the end.
    private func inOrder(_ items: [String], _ body: (String) throws -> Void) throws {
        var first: (any Error)?
        for i in items { do { try body(i) } catch { first = first ?? error } }
        if let first { throw first }
    }
}

/// A generic password with what the user sees of it in Keychain Access.
nonisolated struct StoredCredential: Equatable, Sendable {
    var account: String
    var data: Data
    var label: String?
    var comment: String?
}

nonisolated protocol CredentialStore {
    func accounts(service: String) throws -> [String]
    func item(account: String, service: String) throws -> StoredCredential
    /// Keeps the item already there, if any.
    func add(_ item: StoredCredential, service: String) throws
}

/// The login Keychain.
nonisolated struct KeychainStore: CredentialStore {
    /// Attributes only: macOS does not ask for access.
    func accounts(service: String) throws -> [String] {
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query(service, [kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]), &out)
        if status == errSecItemNotFound { return [] }
        try check(status)
        return (out as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String }
    }

    func item(account: String, service: String) throws -> StoredCredential {
        var out: CFTypeRef?
        try check(SecItemCopyMatching(query(service, [kSecAttrAccount: account, kSecReturnAttributes: true, kSecReturnData: true,
                                                      kSecMatchLimit: kSecMatchLimitOne]), &out))
        guard let found = out as? [String: Any], let data = found[kSecValueData as String] as? Data else { throw CocoaError(.coderReadCorrupt) }
        return StoredCredential(account: account, data: data, label: found[kSecAttrLabel as String] as? String,
                                comment: found[kSecAttrComment as String] as? String)
    }

    func add(_ item: StoredCredential, service: String) throws {
        var more: [CFString: Any] = [kSecAttrAccount: item.account, kSecValueData: item.data]
        more[kSecAttrLabel] = item.label
        more[kSecAttrComment] = item.comment
        let status = SecItemAdd(query(service, more), nil)
        if status != errSecDuplicateItem { try check(status) }
    }

    private func query(_ service: String, _ more: [CFString: Any]) -> CFDictionary {
        ([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as [CFString: Any]).merging(more) { $1 } as CFDictionary
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
