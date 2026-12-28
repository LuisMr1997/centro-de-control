import Foundation
import Testing
@testable import Centro_de_Control

/// Proposed destinations: Android commented alternatives, ERP launcher + config + manifests, web names, Spring
/// profiles and env-file variants (S28, S29a).
struct DestinationSeederTests {
    let hints = DestinationFixtures.hints
    var ctx: LocalContext {
        var c = LocalContext()
        c.services = [38082: "app-movil local (levantar-local)"]
        return c
    }

    private var androidSeeds: [Destination] {
        let gradle = ConfigSource.parse(file: "gradle.properties", text: """
        #DEV_SERVER_IP=192.168.1.181
        DEV_SERVER_IP=192.168.1.84
        DEV_SERVER_PORT=8080
        #DEV_SERVER_IP=127.0.0.1
        #DEV_SERVER_PORT=38082
        PROD_SERVER_HOST=appmovil.example.com
        """)
        let bindings = RoleDetector.detect([gradle], hints: hints)
        return DestinationSeeder.propose(DestinationSeeder.Input(bindings: bindings, sources: [gradle], ctx: ctx, hints: hints))
    }

    @Test("seed android: Local (127.0.0.1:38082) first")
    func androidLocalFirst() {
        let seeds = androidSeeds
        #expect(seeds.first?.name == "Local" && seeds.first?.value(.devServer) == "127.0.0.1:38082")
    }

    @Test("seed android: Pruebas 192.168.1.84 and the commented 192.168.1.181")
    func androidPruebas() {
        let names = androidSeeds.map(\.name)
        #expect(names.contains("Pruebas 192.168.1.84") && names.contains("Pruebas 192.168.1.181"), "\(names)")
    }

    @Test("seed android: commented host keeps the current port")
    func commentedHostPort() { #expect(androidSeeds.first { $0.name == "Pruebas 192.168.1.181" }?.value(.devServer) == "192.168.1.181:8080") }

    @Test("seed erp: Local from the launcher + Servidor from the config (8080/erp-back)")
    func stackLocalAndServer() {
        let seeds = DestinationSeeder.propose(DestinationSeeder.Input(
            bindings: DestinationFixtures.detected, sources: [DestinationFixtures.sources[0]],
            local: ["backend": "http://localhost:38080/app-rest", "notifications": "http://localhost:38081/app-notificacion", "production": "false", "database": "database_local"],
            ctx: ctx, hints: hints))
        #expect(seeds.map(\.name) == ["Local", "Servidor"] && seeds[1].value(.backend) == "http://localhost:8080/erp-back", "\(seeds)")
    }

    @Test("seed erp: manifest keeps its folder id, readable name; a switch alone is no new destination")
    func manifestKeepsId() throws {
        let tareas = ConfigSource.parse(file: "app-tareas/x/ERPTareasProgramadasConfig.properties",
                                        text: "modo.produccion=true\nurl.erp.rest=http://localhost:38080/app-rest\nurl.erp.notificacion=http://localhost:38081/app-notificacion\n")
        let seeds = DestinationSeeder.propose(DestinationSeeder.Input(
            bindings: RoleDetector.detect([tareas], hints: hints), sources: [tareas],
            local: ["backend": "http://localhost:38080/app-rest", "notifications": "http://localhost:38081/app-notificacion", "production": "false"],
            manifests: [try #require(DestinationFixtures.manifest)], ctx: ctx, hints: hints))
        #expect(seeds.map(\.id) == ["local", "servidor"] && seeds.map(\.name) == ["Local", "Servidor"], "\(seeds.map { "\($0.id)/\($0.name)" })")
    }

    @Test("seed web: localhost is Local for a web project")
    func webLocalhost() {
        #expect(DestinationSeeder.name(for: ["apiBase": "http://localhost:8762/"], ctx: ctx, loopbackIsLocal: true) == "Local")
    }

    @Test("seed web: public domain -> Producción, test label -> Pruebas")
    func webPublicDomain() {
        #expect(DestinationSeeder.name(for: ["apiBase": "https://api.example.com/v1"], ctx: ctx) == "Producción"
                && DestinationSeeder.name(for: ["apiBase": "https://dev.api.example.com"], ctx: ctx).hasPrefix("Pruebas"))
    }

    @Test("S8c seeds come only from what the project declares: no config, no destination; its hosts and nothing else")
    func seedsOnlyFromTheProject() {
        #expect(DestinationSeeder.propose(DestinationSeeder.Input(ctx: ctx, hints: hints)).isEmpty)
        #expect(Set(androidSeeds.flatMap(\.values.values)) == ["127.0.0.1:38082", "192.168.1.84:8080", "192.168.1.181:8080"])
    }

    @Test("match: config values vs destination")
    func configMatch() {
        #expect(DestinationScan.matches(current: ["backend": "http://localhost:8080/erp-back/"], DestinationFixtures.server)
                && !DestinationScan.matches(current: ["backend": "http://localhost:38080/app-rest"], DestinationFixtures.server))
    }

    @Test("Spring: one destination per profile file, base kept apart")
    func springProfiles() {
        let spring = [ConfigSource.parse(file: "api/src/main/resources/application.yml", text: "erp:\n  backend:\n    url: http://localhost:8080/app-rest\n"),
                      ConfigSource.parse(file: "api/src/main/resources/application-prod.yml", text: "erp:\n  backend:\n    url: https://erp.empresa.com/app-rest\n")]
        let sp = DestinationSeeder.propose(DestinationSeeder.Input(bindings: RoleDetector.detect(spring, hints: DetectionHints()), sources: spring, loopbackIsLocal: true))
        #expect(sp.map(\.name) == ["Local", "Producción"]
                && sp.last?.value(.backend) == "https://erp.empresa.com/app-rest" && sp.first?.value(.backend) == "http://localhost:8080/app-rest",
                "\(sp.map { "\($0.name)=\($0.values)" })")
    }

    /// Same values in two test variants; VITE_CDN changes between environments without a name hint.
    static let vite = [ConfigSource.parse(file: ".env.local", text: "VITE_SERVICE_URL=https://api.publico.com\nVITE_CDN=https://cdn-dev.x.com\n"),
                       ConfigSource.parse(file: ".env.test", text: "VITE_SERVICE_URL=http://localhost:8762/\nVITE_CDN=https://cdn-dev.x.com\n"),
                       ConfigSource.parse(file: ".env.e2e", text: "VITE_SERVICE_URL=http://localhost:8762/\nVITE_CDN=https://cdn-dev.x.com\n"),
                       ConfigSource.parse(file: ".env.production", text: "VITE_SERVICE_URL=https://api.publico.com\nVITE_CDN=https://cdn.x.com\n")]
    private var viteSeeds: [Destination] {
        DestinationSeeder.propose(DestinationSeeder.Input(bindings: RoleDetector.detect(Self.vite, hints: DetectionHints()), sources: Self.vite, loopbackIsLocal: true))
    }

    @Test("S29a(3) key without a name hint that changes between environments gets a role")
    func changingKeyGetsRole() {
        let vb = RoleDetector.detect(Self.vite, hints: DetectionHints())
        #expect(vb.first { $0.key == "VITE_CDN" }?.slot == DestinationSlot(role: .service, service: "cdn"))
    }

    @Test("identical test variants merge into one «Pruebas» with both files")
    func variantsMerge() {
        let vp = viteSeeds
        #expect(vp.map(\.name) == ["Local", "Pruebas", "Producción"] && vp[1].files?.sorted() == [".env.e2e", ".env.test"],
                "\(vp.map { "\($0.name) \($0.files ?? [])" })")
    }

    @Test("«Local» pointing to a public domain is said before confirming")
    func localPublicNote() { #expect(viteSeeds.first?.note?.contains("api.publico.com") == true) }
}
