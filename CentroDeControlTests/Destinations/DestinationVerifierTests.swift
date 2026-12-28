import Foundation
import Testing
@testable import Centro_de_Control

/// What a build really points to, read from inside it, against a destination.
struct DestinationVerifierTests {
    let hints = DestinationFixtures.hints
    let server = DestinationFixtures.server

    private var war: ArtifactInspection {
        var w = ArtifactInspection()
        w.endpoints = [RawEndpoint(key: "url.erp.rest", value: "http://localhost:38080/app-rest", source: "app-persistencia.jar › ERPConfig.properties"),
                       RawEndpoint(key: "url.erp.notificacion", value: "http://localhost:8080/app-notificacion/", source: "x"),
                       RawEndpoint(key: "url.tarjetas", value: "http://192.168.1.72:5000/api", source: "x")]
        w.facts.switches = ["modo.produccion": "true"]
        return w
    }

    private func verify(_ w: ArtifactInspection) -> DestinationVerification {
        DestinationVerifier.check(w, destination: server, bindings: [], hints: hints, required: DestinationScan.stackRequired)
    }

    @Test("verify: rest mismatch found, notif (trailing /) and modo OK")
    func restMismatch() {
        let v = verify(war)
        #expect(v.mismatches.map(\.key) == ["url.erp.rest"] && v.checked == 3, "\(v)")
    }

    @Test("verify: everything matches")
    func everythingMatches() {
        var w = war
        w.endpoints[0] = RawEndpoint(key: "url.erp.rest", value: "http://localhost:8080/erp-back", source: "x")
        #expect(verify(w).ok)
    }

    @Test("verify: required key missing -> mismatch")
    func requiredMissing() {
        var w = war
        w.endpoints[0] = RawEndpoint(key: "url.erp.rest", value: "http://localhost:8080/erp-back", source: "x")
        w.endpoints.removeFirst()
        let v = verify(w)
        #expect(v.mismatches.first?.found == nil && v.mismatches.first?.key == "url.erp.rest", "\(v)")
    }

    private var apk: ArtifactInspection {
        var a = ArtifactInspection()
        a.endpoints = [RawEndpoint(key: "DEV_BASE_URL", value: "http://192.168.1.181:8080/app-movil/", source: "BuildConfig", flavor: "DEV"),
                       RawEndpoint(key: "PROD_BASE_URL", value: "https://appmovil.example.com/app-movil/", source: "BuildConfig", flavor: "PROD")]
        return a
    }
    let pruebas = Destination(id: "pruebas", name: "Pruebas", values: ["devServer": "192.168.1.84:8080"])
    let devBindings = [KeyBinding(file: "gradle.properties", key: "DEV_SERVER_IP", role: .devServer, part: .host, reason: "")]

    @Test("verify apk: DEV_* URL host:port vs dev server")
    func apkMismatch() {
        let v = DestinationVerifier.check(apk, destination: pruebas, bindings: devBindings, hints: hints)
        #expect(v.mismatches.map(\.key) == ["DEV_BASE_URL"] && v.checked == 1, "\(v)")
    }

    @Test("verify apk: matches")
    func apkMatches() {
        var a = apk
        a.endpoints[0] = RawEndpoint(key: "DEV_BASE_URL", value: "http://192.168.1.84:8080/app-movil/", source: "BuildConfig", flavor: "DEV")
        #expect(DestinationVerifier.check(a, destination: pruebas, bindings: devBindings, hints: hints).ok)
    }

    @Test("verify: DB profile name without its jdbc is not compared")
    func dbProfileNotCompared() {
        #expect(DestinationVerifier.check(ArtifactInspection(endpoints: [RawEndpoint(key: "jdbc.url", value: "jdbc:oracle:thin:***@1.2.3.4:1521:x", source: "s", role: .database)]),
                                          destination: server, bindings: [KeyBinding(file: "", key: "jdbc.url", role: .database, reason: "")]).checked == 0)
    }
}
