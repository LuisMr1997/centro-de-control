import Testing
@testable import Centro_de_Control

/// S28: key -> role by VALUE first (context root, launcher port, jdbc:, switch), NAME second, placeholders third;
/// ambiguous keys are asked once and the user's choice wins.
struct RoleDetectorTests {
    private func role(_ key: String, _ value: String) -> KeyBinding? { DestinationFixtures.role(key, value) }

    @Test("value -> role", arguments: [
        ("url.erp.rest", "http://localhost:8080/erp-back", .backend),
        ("cualquier.cosa", "http://srv:8080/app-rest/", .backend),
        ("otro.nombre", "http://localhost:8080/app-notificacion", .notifications),
        ("svc.local", "http://localhost:38080/", .backend),
        ("datos", "jdbc:oracle:thin:@192.168.1.79:1521:erpdb", .database),
        ("modo.produccion", "false", .production),
        ("APP_PRODUCTION", "true", .production),
        ("url.tarjetas", "http://192.168.1.72:5000/api", nil),
    ] as [(String, String, DestinationRole?)])
    func byValue(_ key: String, _ value: String, _ want: DestinationRole?) {
        let b = role(key, value)
        #expect(b?.role == want && b?.isAmbiguous != true, "\(String(describing: b?.role)) \(b?.reason ?? "nil")")
    }

    @Test("value: reason names the context root")
    func reasonNamesContextRoot() { #expect(role("x", "http://h/erp-back")?.reason.contains("/erp-back") == true) }

    @Test("value: secret key is never listed")
    func secretNeverListed() { #expect(role("clave.encriptacion", "qwer") == nil) }

    @Test("value: empty value skipped")
    func emptySkipped() { #expect(role("url.esb", "") == nil) }

    @Test("name: DEV_SERVER_IP -> devServer.host")
    func devServerIP() {
        let dev = role("DEV_SERVER_IP", "192.168.1.84")
        #expect(dev?.role == .devServer && dev?.part == .host)
    }

    @Test("name: DEV_SERVER_PORT -> devServer.port")
    func devServerPort() {
        let port = role("DEV_SERVER_PORT", "8080")
        #expect(port?.role == .devServer && port?.part == .port)
    }

    @Test("name: PROD_SERVER_HOST has no role (fixed in the apk)")
    func prodServerHost() { #expect(role("PROD_SERVER_HOST", "appmovil.example.com")?.role == nil) }

    @Test("name: VITE_API_URL -> apiBase")
    func viteApiURL() { #expect(role("VITE_API_URL", "http://localhost:3000")?.role == .apiBase) }

    @Test("name: spring.datasource.password -> database.password (masked)")
    func springPassword() {
        #expect(role("spring.datasource.password", "s3cret")?.part == .password && role("spring.datasource.password", "s3cret")?.current == "***")
    }

    @Test("name: VITE_SERVICE_URL -> apiBase")
    func viteServiceURL() { #expect(role("VITE_SERVICE_URL", "http://localhost:8762/")?.role == .apiBase) }

    private func bound(_ key: String) -> KeyBinding? { DestinationFixtures.detected.first { $0.key == key } }

    @Test("names: different keys in different files -> backend", arguments: ["url.erp.rest", "erp.backend.url", "backend.url", "REST_API"])
    func namesBackend(_ key: String) { #expect(bound(key)?.role == .backend, "\(String(describing: bound(key)))") }

    @Test("placeholder: ${backend.url} resolved through pom")
    func placeholderThroughPom() { #expect(bound("erp.backend.url")?.reason.contains("pom.xml") == true) }

    @Test("placeholder: ${NOTIF_URL:default} by its default")
    func placeholderDefault() { #expect(bound("notif.endpoint")?.role == .notifications) }

    @Test("pom profile property -> production")
    func pomProfile() { #expect(bound("servidor:modo.prod")?.role == .production) }

    @Test("ambiguous: value and name disagree")
    func ambiguous() {
        let amb = DestinationFixtures.ambiguous
        #expect(amb.isAmbiguous == true && amb.candidates == [.backend, .notifications])
    }

    @Test("merge: the user's choice wins")
    func userChoiceWins() {
        let merged = RoleDetector.merge(detected: [DestinationFixtures.ambiguous], stored: [DestinationFixtures.chosen])
        #expect(merged.first?.role == .notifications && merged.first?.isAmbiguous == false)
    }
}
