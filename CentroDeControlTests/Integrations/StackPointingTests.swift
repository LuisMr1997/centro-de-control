import Foundation
import Testing
@testable import Centro_de_Control

/// S43: «Apunta a» per ERP service (launcher `apunta-set`, `json` key `apunta`).
struct StackPointingTests {
    @MainActor private func snapshot(_ services: String) throws -> Snapshot {
        let json = """
        {"script":"/s","db":"database_local","services":[\(services)],
         "deps":{"oracleHost":"h","oraclePort":1521,"mongoHost":"m","mailSmtp":1025,"mailUI":8025,"proxyPort":38182,
                 "proxyUp":false,"requestsLog":"","mailLog":"","buildLog":""}}
        """
        return try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
    }

    private let base = #""name":"erp-x","port":1,"context":"x","debugPort":2,"state":"arriba","pid":null,"errors":0,"log":"","accessLog":"""#

    @Test("json: apunta decodes per service; services without it (or older launchers) give nil")
    @MainActor func decode() throws {
        let s = try snapshot(#"{"key":"web",\#(base),"apunta":{"rest":"http://192.168.1.109:8081/erp-back","notif":""}},{"key":"rest",\#(base)}"#)
        #expect(s.services[0].apunta == ServicePointing(rest: "http://192.168.1.109:8081/erp-back", notif: ""))
        #expect(s.services[1].apunta == nil)
    }

    @Test("label: Local when empty, host:port/context otherwise")
    func label() {
        #expect(ServicePointing(rest: "", notif: "").label(.rest) == "Local")
        #expect(ServicePointing(rest: "http://192.168.1.109:8081/erp-back", notif: "").label(.rest) == "192.168.1.109:8081/erp-back")
        #expect(ServicePointing(rest: "http://192.168.1.109:8081/erp-back", notif: "").label(.notif) == "Local")
    }

    @Test("menu: Local first, then server destinations with a reachable value; loopback server values and the local one are skipped")
    func options() {
        let local = Destination(id: "local", name: "Local", values: ["backend": "http://localhost:38080/app-rest"], confirmed: true)
        let wildflyHere = Destination(id: "p84", name: "Pruebas 1.84", values: ["backend": "http://localhost:8080/erp-back"], confirmed: true)
        let lan = Destination(id: "p109", name: "Pruebas 109", values: ["backend": "http://192.168.1.109:8081/erp-back",
                                                                        "notifications": "http://192.168.1.109:8081/app-notificacion"], confirmed: true)
        let current = ServicePointing(rest: "http://10.0.0.5:8080/erp-back", notif: "")
        let rest = StackPointing.options(.rest, current: current, destinations: [local, wildflyHere, lan])
        #expect(rest.map(\.title) == ["Local (esta Mac)", "Pruebas 109 · 192.168.1.109:8081/erp-back", "10.0.0.5:8080/erp-back"])
        #expect(rest.map(\.value) == ["local", "http://192.168.1.109:8081/erp-back", "http://10.0.0.5:8080/erp-back"])
        #expect(rest.map(\.selected) == [false, false, true])
        let notif = StackPointing.options(.notif, current: current, destinations: [local, lan])
        #expect(notif.map(\.value) == ["local", "http://192.168.1.109:8081/app-notificacion"])
        #expect(notif.map(\.selected) == [true, false])
    }

    @Test("arguments: apunta-set, with --levantar only when the service runs")
    func arguments() {
        #expect(StackPointing.arguments(service: "web", key: .rest, value: "http://h:1/erp-back", running: true)
                == ["apunta-set", "web", "rest", "http://h:1/erp-back", "--levantar"])
        #expect(StackPointing.arguments(service: "tareas", key: .notif, value: "local", running: false)
                == ["apunta-set", "tareas", "notif", "local"])
    }

    @Test("URL typed by hand: same rule as the launcher")
    func validURL() {
        #expect(StackPointing.isValid("http://192.168.1.109:8081/erp-back"))
        #expect(StackPointing.isValid("https://h/erp"))
        #expect(!StackPointing.isValid("192.168.1.109:8081"))
        #expect(!StackPointing.isValid("http://"))
        #expect(!StackPointing.isValid("http://h /x"))
        #expect(!StackPointing.isValid("http://h/#x"))
    }

    @Test("apunta-set --levantar shows the reload steps on its service; without it, nothing")
    func activity() {
        let args = ["/erp/docs_lm/levantar-local.sh", "apunta-set", "web", "rest", "http://h:1/erp-back", "--levantar"]
        #expect(ServiceActivity.of(key: "web", args: args, lines: ["== Compilando: app-web"]) == .compiling)
        #expect(ServiceActivity.of(key: "rest", args: args, lines: ["== Compilando: app-web"]) == nil)
        #expect(ServiceActivity.of(key: "web", args: Array(args.dropLast()), lines: []) == nil)
    }
}
