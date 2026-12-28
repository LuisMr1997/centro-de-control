import Foundation
import Testing
@testable import Centro_de_Control

/// A synthetic copy of the real monorepo's SHAPE (apps/api, apps/mobile, apps/web, packages/database) with
/// made-up values: no real secret is used.
enum MonorepoFixture {
    static let files: [String: String] = [
        "apps/api/.env": """
        SUPABASE_URL=https://fixtureproj.supabase.co
        SUPABASE_SERVICE_ROLE_KEY=fake-service-role
        SUPABASE_ANON_KEY=fake-anon
        DATABASE_URL="postgresql://demo:pw123@localhost:5432/app"
        DIRECT_URL="postgresql://demo:pw123@localhost:5432/app"
        PORT=3001
        CORS_ORIGIN=http://localhost:3000
        FRONTEND_URL=http://localhost:3000
        """,
        "apps/api/.env.example": "SUPABASE_URL=your-supabase-url\nDATABASE_URL=postgresql://postgres:[password]@[host]:5432/postgres\n",
        "apps/mobile/.env": "EXPO_PUBLIC_SUPABASE_URL=https://fixtureproj.supabase.co\nEXPO_PUBLIC_SUPABASE_ANON_KEY=fake-anon\nEXPO_PUBLIC_API_URL=http://localhost:3001\n",
        "apps/web/.env": "",
        "apps/web/.env.local": """
        NEXT_PUBLIC_SUPABASE_URL=https://fixtureproj.supabase.co
        NEXT_PUBLIC_SUPABASE_ANON_KEY=fake-anon
        # API
        NEXT_PUBLIC_API_URL=http://localhost:3001
        DATABASE_URL="postgresql://demo:pw123@localhost:5432/app"
        DIRECT_URL="postgresql://demo:pw123@localhost:5432/app"
        """,
        "apps/web/.env.production": """
        NEXT_PUBLIC_SUPABASE_URL=https://fixtureproj.supabase.co
        NEXT_PUBLIC_API_URL=https://app.fixture-domain.com
        NODE_ENV=production
        API_INTERNAL_URL=http://localhost:3001
        NEXT_PUBLIC_APP_URL=https://app.fixture-domain.com
        """,
        "packages/database/.env": "DATABASE_URL=\"postgresql://demo:pw123@localhost:5432/app\"\nDIRECT_URL=\"postgresql://demo:pw123@localhost:5432/app\"\n",
    ]

    /// Writes the monorepo into `scratch` and returns its root.
    static func make(in scratch: ScratchFolder) -> String {
        scratch.write(files, under: "monorepo")
        return scratch.path + "/monorepo"
    }
}

/// S29a: one role per distinct SERVICE, one destination per environment FILE, keys whose value changes between
/// environments, credentials never shown or stored.
struct ServiceDetectionTests {
    let scratch = ScratchFolder("services")
    let d: DestinationDetection

    init() { d = DestinationScan.detect(root: MonorepoFixture.make(in: scratch)) }

    private func b(_ file: String, _ key: String) -> KeyBinding? { d.binding(file: file, key: key) }
    private var local: Destination? { d.proposals.first { $0.id == "local" } }
    private var prod: Destination? { d.proposals.first { $0.id == "produccion" } }

    @Test("S29a(1) SUPABASE_URL -> its own service")
    func supabaseService() { #expect(b("apps/api/.env", "SUPABASE_URL")?.slot == DestinationSlot(role: .service, service: "supabase")) }

    @Test("S29a(1) EXPO_PUBLIC_API_URL -> apiBase")
    func expoApiBase() { #expect(b("apps/mobile/.env", "EXPO_PUBLIC_API_URL")?.slot == DestinationSlot(role: .apiBase)) }

    @Test("S29a(1) Supabase and the own API never share a role")
    func neverShare() {
        #expect(Set(d.bindings.filter { $0.key.hasSuffix("SUPABASE_URL") }.compactMap(\.slot))
            .isDisjoint(with: d.bindings.filter { $0.key.hasSuffix("_API_URL") }.compactMap(\.slot)))
    }

    @Test("S29a(1) API_INTERNAL_URL -> another apiBase service")
    func internalApi() { #expect(b("apps/web/.env.production", "API_INTERNAL_URL")?.slot == DestinationSlot(role: .apiBase, service: "internal")) }

    @Test("S29a(1) services listed with their keys")
    func servicesListed() {
        #expect(d.services.map(\.slot.key).sorted() == ["apiBase", "apiBase/internal", "database", "frontend", "service/supabase"])
    }

    @Test("S29a(3) CORS_ORIGIN / FRONTEND_URL / NEXT_PUBLIC_APP_URL -> frontend")
    func frontend() {
        #expect([b("apps/api/.env", "CORS_ORIGIN"), b("apps/api/.env", "FRONTEND_URL"), b("apps/web/.env.production", "NEXT_PUBLIC_APP_URL")]
            .allSatisfy { $0?.role == .frontend })
    }

    @Test("S29a(3) DIRECT_URL = same service as DATABASE_URL")
    func directURL() {
        #expect(b("apps/api/.env", "DIRECT_URL")?.slot == b("apps/api/.env", "DATABASE_URL")?.slot && b("apps/api/.env", "DIRECT_URL")?.role == .database)
    }

    @Test("secret keys never listed")
    func secretKeys() { #expect(!d.bindings.contains { $0.key.contains("ANON_KEY") || $0.key.contains("SERVICE_ROLE") }) }

    @Test(".env.example is a template, not an environment")
    func exampleIsTemplate() { #expect(!d.sources.contains { $0.file.hasSuffix(".example") }) }

    @Test("S29a(2) environments with their files")
    func environments() {
        #expect(d.environments.map(\.id) == ["local", "produccion"]
                && d.environments.last?.files == ["apps/web/.env.production"] && d.environments.first?.files.contains("apps/web/.env.local") == true)
    }

    @Test("S29a(2) one destination per environment: Local + Producción")
    func onePerEnvironment() { #expect(d.proposals.map(\.name) == ["Local", "Producción"]) }

    @Test("S29a(2) Producción has only .env.production values (no local DB mixed in)")
    func productionOnly() {
        #expect(prod?.value(.database) == nil && prod?.value(.apiBase) == "https://app.fixture-domain.com"
                && prod?.value(DestinationSlot(role: .apiBase, service: "internal")) == "http://localhost:3001" && prod?.files == ["apps/web/.env.production"])
    }

    @Test("S29a(2) Local = the local files")
    func localFiles() {
        #expect(local?.value(.apiBase) == "http://localhost:3001" && local?.value(.frontend) == "http://localhost:3000"
                && local?.value(DestinationSlot(role: .service, service: "supabase")) == "https://fixtureproj.supabase.co")
    }

    @Test("S29a(4) no user/password in any destination value")
    func noCredentialsStored() {
        let stored = d.proposals.flatMap { $0.values.values }
        #expect(!stored.contains { $0.contains("demo") || $0.contains("pw123") }, "\(stored)")
    }

    @Test("S29a(4) database stored without credentials")
    func databaseWithoutCredentials() { #expect(local?.value(.database) == "postgresql://localhost:5432/app") }

    @Test("S29a(4) key values shown masked")
    func valuesMasked() { #expect(!d.bindings.contains { $0.current.contains("pw123") || $0.current.contains("demo") }) }
}

/// Credentials are stripped from stored values and put back on write, from the file or the Keychain.
struct CredentialsTests {
    @Test("credentials: strip")
    func strip() {
        #expect(ConfigText.stripCredentials("postgresql://u:p@h:5432/db?sslmode=require&password=x") == "postgresql://h:5432/db?sslmode=require"
                && ConfigText.stripCredentials("jdbc:oracle:thin:USR/PW@1.2.3.4:1521:x") == "jdbc:oracle:thin:@1.2.3.4:1521:x")
    }

    @Test("credentials: kept from the file on write")
    func keptFromFile() {
        #expect(ConfigText.withCredentials(of: "postgresql://demo:pw123@localhost:5432/app", into: "postgresql://db.prod:5432/app")
                == "postgresql://demo:pw123@db.prod:5432/app")
    }

    @Test("credentials: apply merges the old user/password")
    func applyMerges() {
        let keep = ConfigWriter.keepingCredentials([ConfigWriter.Change(file: ".env", key: "DATABASE_URL", value: "postgresql://db.prod:5432/app", role: .database)],
                                                   in: "DATABASE_URL=\"postgresql://demo:pw123@localhost:5432/app\"\n", file: ".env")
        #expect(keep["DATABASE_URL"] == "postgresql://demo:pw123@db.prod:5432/app")
    }

    @Test("credentials: Keychain user/password go into the URL, shown masked")
    func keychainIntoURL() {
        let plan = ConfigWriter.plan([KeyBinding(file: ".env", key: "DATABASE_URL", role: .database, reason: "")],
                                     destination: Destination(id: "p", name: "P", values: ["database": "postgresql://db.prod:5432/app"]),
                                     secrets: [.user: "kc", .password: "kcpw"])
        #expect(plan.first?.value == "postgresql://kc:kcpw@db.prod:5432/app" && plan.first?.shownValue == "postgresql://***@db.prod:5432/app")
    }

    /// Writes, reads and deletes a scratch item in the login Keychain. Off by default (it may prompt): run with
    /// `TEST_RUNNER_CENTRODECONTROL_KEYCHAIN_TESTS=1 xcodebuild test …` (the old `--destinos-check --with-keychain`).
    @Test("keychain: write/read/delete", .tags(.readsThisMac),
          .enabled(if: ProcessInfo.processInfo.environment["CENTRODECONTROL_KEYCHAIN_TESTS"] == "1"))
    func keychainRoundTrip() {
        let account = "destinos-check/\(UUID().uuidString)"
        let service = DestinationSecrets.service + ".check"
        let wrote = DestinationSecrets.write("pw-1", account: account, service: service)
        let read = DestinationSecrets.read(account, service: service)
        DestinationSecrets.write("", account: account, service: service)
        #expect(wrote && read == "pw-1" && DestinationSecrets.read(account, service: service) == nil)
    }
}

/// Environment of a config file name for every stack, and which one wins in a folder.
struct EnvironmentClassifierTests {
    @Test("environment of a file", arguments: [
        (".env", "local"), (".env.development.local", "local"), (".env.staging", "pruebas-staging"), (".env.prod", "produccion"),
        (".env.production.local", "produccion"), ("src/main/resources/application-prod.yml", "produccion"),
        ("src/main/resources/application-qa.properties", "pruebas-qa"), ("src/main/resources/application.yml", nil),
        (".env.demo", "otro-demo"), ("gradle.properties", nil),
    ] as [(String, String?)])
    func environment(_ file: String, _ want: String?) {
        #expect(EnvironmentClassifier.environment(file: file)?.id == want)
    }

    @Test("environment of a Maven profile property")
    func mavenProfile() { #expect(EnvironmentClassifier.environment(key: "prod:backend.url", file: "pom.xml")?.id == "produccion") }

    @Test("precedence .env.development.local > .env.local > .env.development > .env")
    func precedence() {
        #expect([".env", ".env.development", ".env.local", ".env.development.local"].sorted { EnvironmentClassifier.precedence($0) < EnvironmentClassifier.precedence($1) }
                == [".env.development.local", ".env.local", ".env.development", ".env"])
    }
}

/// S29b: v1 stores load unconfirmed, nothing is writable until confirmed, re-detect reports a diff.
struct ConfirmationTests {
    let scratch = ScratchFolder("confirmation")
    let root: String
    let context: DestinationContext

    init() throws {
        root = MonorepoFixture.make(in: scratch)
        let storeFolder = scratch.path + "/store"
        let v1 = #"{"version":1,"project":"\#(root)","destinations":[{"id":"local","name":"Local","values":{"apiBase":"http://localhost:3001"}}],"bindings":[]}"#
        scratch.mkdir("store")
        try v1.write(toFile: DestinationStore.file(root, folder: storeFolder), atomically: true, encoding: .utf8)
        var c = DestinationContext()
        c.storeFolder = storeFolder
        context = c
    }

    private var before: DestinationProfile { DestinationScan.load(root: root, context: context) }

    /// The user confirms everything detection proposed.
    private func confirmAll() throws -> DestinationProfile {
        let b = before
        var confirmed = b.store
        confirmed.destinations = b.detection?.proposals ?? []
        confirmed.confirmedAt = Date()
        confirmed.destinations = confirmed.destinations.map { var x = $0; x.confirmed = true; return x }
        confirmed.bindings = b.bindings.map { var x = $0; x.confirmed = true; return x }
        try DestinationStore.save(confirmed, folder: context.storeFolder)
        return DestinationScan.load(root: root, context: context)
    }

    /// After the confirmation the production file changes: one value, one new key, one key gone.
    private func changedAfterConfirming() throws -> DestinationProfile {
        _ = try confirmAll()
        scratch.write("monorepo/apps/web/.env.production",
                      "NEXT_PUBLIC_SUPABASE_URL=https://fixtureproj.supabase.co\nNEXT_PUBLIC_API_URL=https://api2.fixture-domain.com\nPAYMENTS_API_URL=https://pay.fixture-domain.com\n")
        return DestinationScan.load(root: root, context: context)
    }

    @Test("S29b v1 store (S28) loads as NOT confirmed, destinations kept")
    func v1Unconfirmed() {
        let b = before
        #expect(!b.isConfirmed && b.store.destinations.map(\.id) == ["local"] && b.store.destinations.first?.isConfirmed == false)
    }

    @Test("S29b nothing writable while unconfirmed")
    func nothingWritable() { #expect(before.writableBindings.isEmpty) }

    @Test("S29b confirmed store round trip")
    func confirmedRoundTrip() throws {
        let after = try confirmAll()
        #expect(after.isConfirmed && after.store.destinations.allSatisfy(\.isConfirmed) && after.store.version == 2)
    }

    @Test("S29b writable = confirmed keys")
    func writableConfirmed() throws {
        let after = try confirmAll()
        #expect(after.writableBindings.count == after.bindings.filter(\.confirmed).count && !after.writableBindings.isEmpty)
    }

    @Test("S29b re-detect with nothing changed = no diff")
    func noDiff() throws { #expect(try confirmAll().diff?.isEmpty == true) }

    @Test("S29b «Apunta a» writes only the local environment files")
    func devFiles() throws {
        let after = try confirmAll()
        #expect(!after.devFiles.contains("apps/web/.env.production") && after.devFiles.contains("apps/web/.env.local"), "\(after.devFiles.sorted())")
    }

    @Test("S29b diff: changed value per environment")
    func changedValue() throws {
        let diff = try changedAfterConfirming().diff ?? DestinationDiff()
        #expect(diff.values.contains { $0.slot == DestinationSlot(role: .apiBase) && $0.detected == "https://api2.fixture-domain.com" })
    }

    @Test("S29b diff: new key, keys gone")
    func newAndGoneKeys() throws {
        let diff = try changedAfterConfirming().diff ?? DestinationDiff()
        #expect(diff.newKeys.contains { $0.key == "PAYMENTS_API_URL" && $0.slot == DestinationSlot(role: .apiBase, service: "payments") }
                && diff.goneKeys.contains { $0.key == "API_INTERNAL_URL" })
    }

    @Test("S29b confirmed choices are kept after re-detect")
    func choicesKept() throws {
        let changed = try changedAfterConfirming()
        #expect(changed.bindings.first { $0.key == "SUPABASE_URL" }?.confirmed == true
                && changed.bindings.first { $0.key == "PAYMENTS_API_URL" }?.confirmed == false)
    }
}
