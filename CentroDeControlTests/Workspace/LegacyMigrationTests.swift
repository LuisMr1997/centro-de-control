import Foundation
import Testing
@testable import Centro_de_Control

/// One-time migration of what the app stored as «com.luismarin.ERPControl», on scratch domains, folders and an
/// in-memory Keychain.
final class LegacyMigrationTests {
    private typealias Step = LegacyMigration.Step

    /// Items in memory; `denied` accounts fail as if the user refused the macOS prompt.
    private final class FakeKeychain: CredentialStore {
        struct Denied: Error {}
        var items: [String: [StoredCredential]] = [:]
        var denied: Set<String> = []
        var reads: [String] = []

        func accounts(service: String) throws -> [String] { (items[service] ?? []).map(\.account) }
        func item(account: String, service: String) throws -> StoredCredential {
            reads.append(account)
            guard !denied.contains(account), let i = items[service]?.first(where: { $0.account == account }) else { throw Denied() }
            return i
        }
        func add(_ item: StoredCredential, service: String) throws { items[service, default: []].append(item) }
    }

    private static let oldService = "com.luismarin.ERPControl.destinos"
    private let scratch = ScratchFolder("migration")
    private let keychain = FakeKeychain()
    private let old: UserDefaults
    private let new: UserDefaults
    private let migration: LegacyMigration

    /// Both domains are files inside the scratch folder: nothing is written to ~/Library/Preferences.
    init() throws {
        old = try #require(UserDefaults(suiteName: scratch.path + "/old"))
        new = try #require(UserDefaults(suiteName: scratch.path + "/new"))
        migration = LegacyMigration(oldDomain: scratch.path + "/old", newDomain: scratch.path + "/new",
                                    home: scratch.path + "/home", defaults: new, credentials: keychain)
    }

    private var home: String { scratch.path + "/home" }
    private func text(_ rel: String) -> String? { try? String(contentsOfFile: home + "/" + rel, encoding: .utf8) }
    private func put(_ rel: String, _ content: String) { scratch.write("home/" + rel, content) }
    private func exists(_ rel: String) -> Bool { (try? FileManager.default.attributesOfItem(atPath: home + "/" + rel)) != nil }
    private func link(_ rel: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: home + "/" + rel) }
    private func setMode(_ mode: Int, _ rel: String) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: home + "/" + rel)
    }

    // MARK: preferences

    @Test("preferences: every old key is copied, a value already set in the new domain wins, the old domain stays")
    func preferences() {
        old.set(["/p/a", "/p/b"], forKey: "knownProjects")
        old.set(["mine": "abc"], forKey: "trustedRecipes")
        old.set("/old/home", forKey: "envHome")
        old.set(["en"], forKey: "AppleLanguages")   // also set for the whole Mac: only the app's own domain counts
        new.set("/new/home", forKey: "envHome")
        #expect(migration.run([.preferences]) == [])
        #expect(new.stringArray(forKey: "knownProjects") == ["/p/a", "/p/b"])
        #expect(new.dictionary(forKey: "trustedRecipes") as? [String: String] == ["mine": "abc"])
        #expect(new.persistentDomain(forName: scratch.path + "/new")?["AppleLanguages"] as? [String] == ["en"])
        #expect(new.string(forKey: "envHome") == "/new/home")
        #expect(old.string(forKey: "envHome") == "/old/home" && old.stringArray(forKey: "knownProjects") == ["/p/a", "/p/b"])
        #expect(migration.isDone(.preferences) && !migration.isDone(.logs))
    }

    @Test("preferences: an old file that reads as empty is a failure, not an empty domain")
    func unreadablePreferences() {
        let m = LegacyMigration(oldDomain: "scratch.\(UUID().uuidString)", newDomain: scratch.path + "/new", home: home,
                                defaults: new, credentials: keychain)
        put("Library/Preferences/\(m.oldDomain).plist", "damaged")
        #expect(m.run([.preferences]) == [.preferences])
        #expect(!m.isDone(.preferences))
    }

    // MARK: keychain

    @Test("keychain: items are copied with their attributes; one already saved is neither read nor overwritten")
    func keychainCopy() {
        let a = StoredCredential(account: "p/prod/user", data: Data("u".utf8), label: "Etiqueta", comment: "nota")
        let b = StoredCredential(account: "p/prod/password", data: Data("old".utf8))
        let newer = StoredCredential(account: b.account, data: Data("new".utf8))
        keychain.items = [Self.oldService: [a, b], DestinationSecrets.service: [newer]]
        #expect(migration.run([.keychain]) == [])
        #expect(keychain.items[DestinationSecrets.service] == [newer, a])
        #expect(keychain.items[Self.oldService] == [a, b])
        #expect(keychain.reads == [a.account])
        #expect(migration.isDone(.keychain))
    }

    @Test("keychain: a service without items is empty, not an error", .tags(.readsThisMac))
    func realKeychainEmptyService() throws {
        #expect(try KeychainStore().accounts(service: "centrodecontrol-tests-\(UUID().uuidString)") == [])
    }

    /// Off by default like `keychainRoundTrip` (it may prompt): scratch items in the login Keychain, removed at the end.
    @Test("keychain: the real store lists, copies and keeps the item already there", .tags(.readsThisMac),
          .enabled(if: ProcessInfo.processInfo.environment["CENTRODECONTROL_KEYCHAIN_TESTS"] == "1"))
    func realKeychain() throws {
        let service = "centrodecontrol-tests-\(UUID().uuidString)", store = KeychainStore()
        defer { DestinationSecrets.write("", account: "a", service: service) }
        let a = StoredCredential(account: "a", data: Data("1".utf8), label: "Etiqueta", comment: "nota")
        try store.add(a, service: service)
        try store.add(StoredCredential(account: "a", data: Data("2".utf8)), service: service)
        #expect(try store.accounts(service: service) == ["a"])
        #expect(try store.item(account: "a", service: service) == a)
    }

    @Test("keychain: a refused item stays, the others are copied, and the next launch asks only for that one")
    func keychainDenied() {
        let a = StoredCredential(account: "a", data: Data("1".utf8)), b = StoredCredential(account: "b", data: Data("2".utf8))
        keychain.items = [Self.oldService: [a, b]]
        keychain.denied = ["a"]
        #expect(migration.run([.keychain]) == [.keychain])
        #expect(!migration.isDone(.keychain))
        #expect(keychain.items == [Self.oldService: [a, b], DestinationSecrets.service: [b]])
        keychain.denied = []
        keychain.reads = []
        #expect(migration.run([.keychain]) == [])
        #expect(keychain.reads == ["a"] && keychain.items[DestinationSecrets.service] == [b, a])
        #expect(migration.isDone(.keychain))
    }

    // MARK: logs

    @Test("logs: a project launched by the old app is still running, and its later output and exit code are seen")
    func runningProject() async throws {
        let oldRun = home + "/Library/Logs/ERPControl/run", newRun = home + "/Library/Logs/CentroDeControl/run"
        let pid = try ProcessManager.launch(id: "migration-test", command: "sleep 2; echo tarde; exit 3", cwd: scratch.path, dir: oldRun)
        #expect(migration.run([.logs]) == [])
        let rec = LaunchRecord.read(dir: newRun)
        #expect(rec?.pid == pid && rec?.isRunning == true)
        for _ in 0..<100 where LaunchRecord.read(dir: oldRun)?.exitCode == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(LaunchRecord.read(dir: newRun)?.exitCode == 3)   // written by the launcher with the old absolute path
        #expect(text("Library/Logs/CentroDeControl/run/output.log")?.contains("tarde") == true)
        #expect(link("Library/Logs/ERPControl") == home + "/Library/Logs/CentroDeControl")
        #expect(migration.isDone(.logs))
    }

    @Test("logs: with both folders, the runs missing in the new one are brought over and the repeated ones are left alone")
    func bothLogFolders() {
        put("Library/Logs/ERPControl/only-old/pid", "111\n")
        put("Library/Logs/ERPControl/both/pid", "222\n")
        put("Library/Logs/ERPControl/both/output.prev.log", "old")
        put("Library/Logs/CentroDeControl/both/pid", "333\n")
        #expect(migration.run([.logs]) == [])
        #expect(text("Library/Logs/CentroDeControl/only-old/pid") == "111\n")
        #expect(text("Library/Logs/ERPControl/only-old/pid") == "111\n")
        #expect(text("Library/Logs/CentroDeControl/both/pid") == "333\n" && !exists("Library/Logs/CentroDeControl/both/output.prev.log"))
        #expect(text("Library/Logs/ERPControl/both/pid") == "222\n" && text("Library/Logs/ERPControl/both/output.prev.log") == "old")
        #expect(migration.isDone(.logs))
    }

    @Test("logs: a launch interrupted before the exchange is finished by the next one")
    func interrupted() throws {
        put("Library/Logs/ERPControl/run/pid", "111\n")
        let target = home + "/Library/Logs/CentroDeControl"
        try FileManager.default.createSymbolicLink(atPath: target, withDestinationPath: target)
        #expect(migration.run([.logs]) == [])
        #expect(text("Library/Logs/CentroDeControl/run/pid") == "111\n" && link("Library/Logs/ERPControl") == target)
    }

    // MARK: caches and Application Support

    @Test("caches: the app's folders move, the system's URL cache does not; both paths keep working")
    func caches() {
        let o = "Library/Caches/com.luismarin.ERPControl/", n = "Library/Caches/com.luismarin.CentroDeControl/"
        put(o + "corpus/repo/file", "c")
        put(o + "installed-apks/a.apk", "old a")
        put(o + "installed-apks/b.apk", "old b")
        put(o + "Cache.db-wal", "wal")
        put(n + "installed-apks/a.apk", "new a")
        put(n + "Cache.db", "db")
        #expect(migration.run([.caches]) == [])
        #expect(text(n + "corpus/repo/file") == "c" && text(o + "corpus/repo/file") == "c")
        #expect(text(n + "installed-apks/a.apk") == "new a" && text(o + "installed-apks/a.apk") == "old a")
        #expect(text(n + "installed-apks/b.apk") == "old b" && text(o + "installed-apks/b.apk") == "old b")
        #expect(!exists(n + "Cache.db-wal") && text(o + "Cache.db-wal") == "wal")
        #expect(migration.isDone(.caches))
    }

    @Test("Application Support: the device backups are kept, also next to newer ones", arguments: [false, true])
    func applicationSupport(bothExist: Bool) {
        let o = "Library/Application Support/ERPControl/device-backups/", n = "Library/Application Support/CentroDeControl/device-backups/"
        put(o + "app.tar", "old")
        if bothExist { put(n + "app2.tar", "new") }
        #expect(migration.run([.applicationSupport]) == [])
        #expect(text(n + "app.tar") == "old" && text(o + "app.tar") == "old")
        #expect(text(n + "app2.tar") == (bothExist ? "new" : nil))
        #expect(migration.isDone(.applicationSupport))
    }

    // MARK: every step

    @Test("a folder that cannot be moved keeps its data, does not stop the other steps and is retried")
    func failureThenRetry() throws {
        let o = "Library/Caches/com.luismarin.ERPControl", n = "Library/Caches/com.luismarin.CentroDeControl"
        put(o + "/corpus/file", "c")
        put("Library/Logs/ERPControl/run/pid", "111\n")
        old.set("x", forKey: "selectedEnv")
        try setMode(0o555, o)
        let failed = migration.run()
        try setMode(0o755, o)
        #expect(failed == [.caches])
        #expect(!migration.isDone(.caches) && migration.isDone(.preferences) && migration.isDone(.logs))
        #expect(text(o + "/corpus/file") == "c" && link(o + "/corpus") == nil)
        #expect(!exists(n + "/corpus"))   // the app can create it and work until the next try
        #expect(migration.run() == [])
        #expect(text(n + "/corpus/file") == "c" && migration.isDone(.caches))
    }

    @Test("a second launch does nothing: later changes of the user are not undone")
    func runsOnce() {
        old.set("x", forKey: "selectedEnv")
        put("Library/Logs/ERPControl/run/pid", "111\n")
        keychain.items = [Self.oldService: [StoredCredential(account: "a", data: Data("1".utf8))]]
        #expect(migration.run() == [] && Step.allCases.allSatisfy { migration.isDone($0) })
        #expect(new.string(forKey: "selectedEnv") == "x")
        new.removeObject(forKey: "selectedEnv")
        keychain.items[DestinationSecrets.service] = []
        try? FileManager.default.removeItem(atPath: home + "/Library/Logs/CentroDeControl/run")
        #expect(migration.run() == [])
        #expect(new.string(forKey: "selectedEnv") == nil && keychain.items[DestinationSecrets.service] == [])
        #expect(!exists("Library/Logs/CentroDeControl/run"))
    }

    @Test("new install: nothing to copy, no folder is created and every step is recorded")
    func newInstall() {
        #expect(migration.run() == [])
        #expect(Step.allCases.allSatisfy { migration.isDone($0) })
        #expect(!exists("Library") && keychain.items.isEmpty)
    }

    @Test("the app under test keeps its own folders out of the user's Library")
    func testHostFolders() {
        for p in [AppLocations.logs, AppLocations.caches, AppLocations.support, ProcessManager.baseDir, InstalledApks.cacheDir] {
            #expect(p.hasPrefix(NSTemporaryDirectory()))
        }
        #expect(ProcessManager.baseDir.hasSuffix("/Library/Logs/CentroDeControl"))
        #expect(DestinationSecrets.service == "com.luismarin.CentroDeControl.destinos")
        #expect(Bundle.main.bundleIdentifier == "com.luismarin.CentroDeControl")
    }

    @Test("folders: removing the link of an exchange never deletes a real folder another launch swapped in")
    func removeLinkKeepsFolders() throws {
        let dir = NSTemporaryDirectory() + "centrodecontrol-tests-link-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir + "/logs", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "123".write(toFile: dir + "/logs/pid", atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) { try LegacyMigration.removeLink(dir + "/logs") }
        #expect(FileManager.default.fileExists(atPath: dir + "/logs/pid"))
        try FileManager.default.createSymbolicLink(atPath: dir + "/link", withDestinationPath: dir + "/link")
        try LegacyMigration.removeLink(dir + "/link")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: dir + "/link")) == nil)
    }
}
