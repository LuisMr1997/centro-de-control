import Foundation
import Testing
@testable import Centro_de_Control

/// S28 contract with `levantar-local.sh`: RESULT / manifest, `compilados-json`, `config-json`, `compilar-para` arguments.
struct StackLauncherContractTests {
    @Test("contract: RESULT line parsed")
    func resultParsed() {
        let m = DestinationFixtures.manifest
        #expect(m?.destino == "servidor" && m?.valores.modo == true && m?.wars.first?.contexto == "/erp-back")
    }

    @Test("contract: no RESULT -> nil")
    func noResult() { #expect(StackDestinationLauncher.result(["x"]) == nil) }

    @Test("contract: compilados-json")
    func compiled() {
        #expect(StackDestinationLauncher.compiled(Data(#"{"compilados":[\#(DestinationFixtures.manifestJSON)]}"#.utf8))?.count == 1)
    }

    @Test("contract: compilados-json empty list")
    func compiledEmpty() { #expect(StackDestinationLauncher.compiled(Data(#"{"compilados":[]}"#.utf8))?.isEmpty == true) }

    @Test("contract: config-json")
    func configJSON() {
        let cfg = StackDestinationLauncher.config(Data(#"{"archivos":[{"svc":"rest","archivo":"app-persistencia/src/main/resources/properties/ERPConfig.properties","claves":{"url.erp.rest":"http://localhost:38080/app-rest","url.erp.notificacion":"http://localhost:38081/app-notificacion","modo.produccion":"false"}}]}"#.utf8))
        #expect(cfg?.archivos.first?.claves["url.erp.rest"] == "http://localhost:38080/app-rest")
    }

    @Test("contract: compilar-para arguments")
    func arguments() {
        let args = StackDestinationLauncher.arguments(destination: DestinationFixtures.server, services: ["rest", "web"]) ?? []
        #expect(args == ["compilar-para", "servidor", "rest,web", "--rest", "http://localhost:8080/erp-back",
                         "--notif", "http://localhost:8080/app-notificacion", "--modo", "true", "--db", "database_local"])
    }

    @Test("contract: rest/notif required")
    func restNotifRequired() { #expect(StackDestinationLauncher.arguments(destination: Destination(id: "x", name: "x"), services: ["rest"]) == nil) }

    @Test("contract: exit codes named")
    func exitCodes() {
        #expect([0, 2, 3, 4, 5].allSatisfy { !StackDestinationLauncher.exitMessage($0).contains("código") } && StackDestinationLauncher.exitMessage(9).contains("9"))
    }
}
