import Foundation
import Testing
@testable import Centro_de_Control

/// The destinations JSON per project (choice A): round trip, only the user's decisions, never a secret.
struct DestinationStoreTests {
    let scratch = ScratchFolder("destinations-store")
    let store: ProjectDestinations
    let back: ProjectDestinations?

    init() throws {
        var store = ProjectDestinations(project: "/tmp/demo-repo")
        store.destinations = [Destination(id: "local", name: "Local", values: ["backend": "http://localhost:38080/app-rest"])]
        store.bindings = [DestinationFixtures.chosen, DestinationFixtures.ambiguous]
        try DestinationStore.save(store, folder: scratch.path)
        self.store = store
        back = DestinationStore.load("/tmp/demo-repo", folder: scratch.path)
    }

    @Test("store: destinations round trip")
    func roundTrip() { #expect(back?.destinations == store.destinations) }

    @Test("store: only confirmed bindings are stored")
    func onlyConfirmedBindings() { #expect(back?.bindings.count == 1 && back?.bindings.first?.role == .notifications) }

    @Test("store: no secrets in JSON")
    func noSecrets() {
        let text = (try? String(contentsOfFile: DestinationStore.file("/tmp/demo-repo", folder: scratch.path), encoding: .utf8)) ?? ""
        #expect(!text.contains("password") && !text.contains("s3cret"))
    }

    @Test("store: slug readable + unique")
    func slug() {
        #expect(DestinationStore.slug("/a/app-movil-android").hasPrefix("app-movil-android-") && DestinationStore.slug("/a/x") != DestinationStore.slug("/b/x"))
    }
}

/// Applying a destination keeps the file's format (comments, spacing, export, quotes) and never invents keys.
struct ConfigWriterTests {
    @Test("write props: comments kept, spacing kept")
    func propsFormatKept() {
        let p1 = ConfigWriter.rewrite(Self.props, format: .properties, changes: Self.propsChanges)
        #expect(p1.text.contains("# GENERADO\nmodo.produccion=true\n# rest\nurl.erp.rest = http://localhost:8080/erp-back\nurl.tarjetas=http://x"), "\(p1.text)")
    }

    @Test("write props: missing key appended")
    func propsMissingAppended() {
        let p1 = ConfigWriter.rewrite(Self.props, format: .properties, changes: Self.propsChanges)
        #expect(p1.text.hasSuffix("nueva.clave=1\n") && p1.missing.isEmpty)
    }

    static let props = "# GENERADO\nmodo.produccion=false\n# rest\nurl.erp.rest = http://localhost:38080/app-rest\nurl.tarjetas=http://x\n"
    static let propsChanges = ["url.erp.rest": "http://localhost:8080/erp-back", "modo.produccion": "true", "nueva.clave": "1"]
    static let yml = "spring:\n  # base\n  backend:\n    url: http://a/app-rest   # local\n    timeout: 5\nother: x\n"

    @Test("write yml: nested value, inline comment kept")
    func ymlNested() {
        let p2 = ConfigWriter.rewrite(Self.yml, format: .yaml, changes: ["spring.backend.url": "http://b/erp-back", "no.existe": "1"])
        #expect(p2.text == "spring:\n  # base\n  backend:\n    url: http://b/erp-back   # local\n    timeout: 5\nother: x\n")
    }

    @Test("write yml: missing key reported, not invented")
    func ymlMissing() {
        let p2 = ConfigWriter.rewrite(Self.yml, format: .yaml, changes: ["spring.backend.url": "http://b/erp-back", "no.existe": "1"])
        #expect(p2.missing == ["no.existe"])
    }

    @Test("write env: export + quotes + inline comment kept")
    func envFormatKept() {
        let env = "# API\nexport VITE_API_URL=\"http://localhost:3000\"\nOTHER=1 # keep\nPORT=5173\n"
        let p3 = ConfigWriter.rewrite(env, format: .env, changes: ["VITE_API_URL": "https://api.x.com", "OTHER": "2"])
        #expect(p3.text == "# API\nexport VITE_API_URL=\"https://api.x.com\"\nOTHER=2 # keep\nPORT=5173\n")
    }

    /// API base, dev server host + port, database password from the Keychain.
    static var plan: [ConfigWriter.Change] {
        ConfigWriter.plan([KeyBinding(file: "a.env", key: "API", role: .apiBase, reason: ""),
                           KeyBinding(file: "gradle.properties", key: "DEV_SERVER_IP", role: .devServer, part: .host, reason: ""),
                           KeyBinding(file: "gradle.properties", key: "DEV_SERVER_PORT", role: .devServer, part: .port, reason: ""),
                           KeyBinding(file: "a.env", key: "DB_PASSWORD", role: .database, part: .password, reason: "")],
                          destination: Destination(id: "p", name: "P", values: ["apiBase": "https://api.x.com", "devServer": "192.168.1.84:8080"]),
                          secrets: [.password: "pw"])
    }

    @Test("plan: parts split host:port")
    func partsSplit() {
        #expect(Self.plan.contains { $0.key == "DEV_SERVER_IP" && $0.value == "192.168.1.84" }
                && Self.plan.contains { $0.key == "DEV_SERVER_PORT" && $0.value == "8080" })
    }

    @Test("plan: secret from Keychain, shown masked")
    func secretMasked() { #expect(Self.plan.first { $0.key == "DB_PASSWORD" }?.shownValue == "••••") }
}
