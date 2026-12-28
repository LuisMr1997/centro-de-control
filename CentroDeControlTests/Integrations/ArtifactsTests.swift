import Foundation
import Testing
@testable import Centro_de_Control

/// What this Mac knows in the fixtures: launcher ports, a listening process, its own IP, a WildFly context.
enum ArtifactFixtures {
    static var context: LocalContext {
        var ctx = LocalContext()
        ctx.services = [38080: "app-rest local (levantar-local)", 38081: "app-notificacion local (levantar-local)"]
        ctx.listening = [5173: "node · tienda"]
        ctx.ownAddresses = ["192.168.1.93"]
        ctx.serverContexts = ["erp-back": "app-rest"]
        ctx.tomcatToServer = ["app-rest": "/erp-back"]
        return ctx
    }
}

/// S27: where an endpoint lands seen from this Mac (Local / Servidor / Externo) and why.
struct EndpointClassifierTests {
    @Test("place", arguments: [
        ("http://localhost:38080/app-rest", .local, "app-rest local"),
        ("http://127.0.0.1:5173/", .local, "node · tienda"),
        ("http://localhost:8080/erp-back", .sameHost, "app-rest en el servidor"),
        ("http://localhost:9999/x", .sameHost, "mismo servidor"),
        ("http://0.0.0.0:38081/app-notificacion", .local, "app-notificacion"),
        ("http://10.0.2.2:38081/", .local, "emulador"),
        ("http://192.168.1.93:38080/", .local, "esta Mac"),
        ("http://192.168.1.84:8080/app-movil/", .lan, "red interna"),
        ("jdbc:oracle:thin:@192.168.1.79:1521:erpdb", .lan, "192.168.1.79:1521"),
        ("http://172.20.1.5", .lan, "red interna"),
        ("https://appmovil.example.com/app-movil/", .external, "producción"),
        ("https://dev.appmovil.example.com/app-movil/", .external, "pruebas"),
        ("mongo-host", .lan, "red interna"),
    ] as [(String, EndpointPlacement, String)])
    func place(_ value: String, _ want: EndpointPlacement, _ reason: String) {
        let c = EndpointClassifier.classify(RawEndpoint(key: "k", value: value, source: "t"), ArtifactFixtures.context)
        #expect(c.placement == want && c.reason.contains(reason), "\(c.placement) '\(c.reason)'")
    }

    @Test("fold: same origin under the shortest")
    func fold() {
        let folded = EndpointClassifier.classify([
            RawEndpoint(key: "DEV_SECURITY_URL", value: "http://192.168.1.84:8080/app-movil/seg/", source: "", flavor: "DEV"),
            RawEndpoint(key: "DEV_BASE_URL", value: "http://192.168.1.84:8080/app-movil/", source: "", flavor: "DEV"),
            RawEndpoint(key: "PROD_BASE_URL", value: "https://appmovil.example.com/app-movil/", source: "", flavor: "PROD"),
        ], ArtifactFixtures.context)
        #expect(folded.count == 2 && folded[0].key == "DEV_BASE_URL" && folded[0].siblings.count == 1)
    }

    private var mixed: [ArtifactEndpoint] {
        EndpointClassifier.classify([RawEndpoint(key: "url.erp.rest", value: "http://localhost:8080/erp-back", source: ""),
                                     RawEndpoint(key: "url.erp.notificacion", value: "http://localhost:38081/app-notificacion", source: "")],
                                    ArtifactFixtures.context)
    }

    @Test("target: server + local -> mixed")
    func targetMixed() { #expect(EndpointClassifier.target(mixed) == .mixed) }

    @Test("target: only launcher ports -> local")
    func targetLocal() { #expect(EndpointClassifier.target([mixed[1]]) == .local) }
}

/// Credentials masked, JDBC URLs parsed, properties/YAML read, which keys are endpoints, which configs load.
struct ConfigTextTests {
    @Test("mask: oracle thin user/pass")
    func maskOracle() {
        #expect(ConfigText.mask("jdbc:oracle:thin:ERPX/secret@192.168.1.79:1521:erpdb") == "jdbc:oracle:thin:***@192.168.1.79:1521:erpdb")
    }

    @Test("mask: url userinfo")
    func maskUserinfo() { #expect(ConfigText.mask("https://bob:pw@api.x.com/v1") == "https://***@api.x.com/v1") }

    @Test("mask: query and ; params")
    func maskParams() {
        #expect(ConfigText.mask("jdbc:sqlserver://h:1433;databaseName=a;password=p?user=u&x=1")
                == "jdbc:sqlserver://h:1433;databaseName=a;password=***?user=***&x=1")
    }

    @Test("jdbc: oracle sid")
    func oracleSid() { #expect(Endpoint.parse("jdbc:oracle:thin:***@192.168.1.79:1521:erpdb")?.databaseText == "192.168.1.79:1521:erpdb") }

    @Test("jdbc: postgres db")
    func postgres() { #expect(Endpoint.parse("jdbc:postgresql://db.local:5432/app?ssl=true")?.databaseText == "db.local:5432/app") }

    @Test("jdbc: oracle service")
    func oracleService() {
        let svc = Endpoint.parse("jdbc:oracle:thin:@//10.1.1.1:1521/ORCL")
        #expect(svc?.host == "10.1.1.1" && svc?.database == "ORCL")
    }

    private var props: [String: String] {
        Dictionary(ConfigText.properties("""
        # comment
        ! other
        url.tarjetas = http://192.168.1.72:5000/api
        modo.produccion=false
        long.url=http://a.example.net/\\
          path
        key: value
        """).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    @Test("props: spaces around =")
    func propsSpaces() { #expect(props["url.tarjetas"] == "http://192.168.1.72:5000/api") }

    @Test("props: continuation")
    func propsContinuation() { #expect(props["long.url"] == "http://a.example.net/path") }

    @Test("props: colon separator")
    func propsColon() { #expect(props["key"] == "value" && props.count == 4) }

    @Test("yaml: nested keys")
    func yamlNested() {
        let yaml = Dictionary(ConfigText.yaml("""
        spring:
          datasource:
            url: jdbc:postgresql://localhost:5432/app   # local db
            password: "x"
          profiles:
            active: dev
        api:
          base-url: 'https://api.example.io'
        """).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        #expect(yaml["spring.datasource.url"] == "jdbc:postgresql://localhost:5432/app" && yaml["api.base-url"] == "https://api.example.io"
                && yaml["spring.profiles.active"] == "dev")
    }

    @Test("endpoint: secret key skipped")
    func secretSkipped() { #expect(ConfigText.endpoint(key: "clave.encriptacion", value: "qwer", source: "") == nil) }

    @Test("endpoint: password skipped")
    func passwordSkipped() { #expect(ConfigText.endpoint(key: "jdbc.password", value: "ERPX", source: "") == nil) }

    @Test("endpoint: empty skipped")
    func emptySkipped() { #expect(ConfigText.endpoint(key: "url.esb", value: "", source: "") == nil) }

    @Test("endpoint: placeholder skipped")
    func placeholderSkipped() { #expect(ConfigText.endpoint(key: "api.url", value: "${API_URL}", source: "") == nil) }

    @Test("endpoint: schema host skipped")
    func schemaSkipped() { #expect(ConfigText.endpoint(key: "xmlns", value: "http://www.w3.org/2001/XMLSchema", source: "") == nil) }

    @Test("endpoint: mongo.host -> database")
    func mongoHost() { #expect(ConfigText.endpoint(key: "mongo.host", value: "192.168.1.176", source: "")?.role == .database) }

    @Test("endpoint: jdbc.url -> database masked")
    func jdbcMasked() {
        #expect(ConfigText.endpoint(key: "jdbc.url", value: "jdbc:oracle:thin:U/P@h:1521:s", source: "")
            .map { $0.role == .database && $0.value == "jdbc:oracle:thin:***@h:1521:s" } == true)
    }

    @Test("endpoint: url -> service")
    func urlService() { #expect(ConfigText.endpoint(key: "url.erp.rest", value: "http://localhost:8080/erp-back", source: "")?.role == .service) }

    @Test("endpoint: free text not a host")
    func freeText() { #expect(ConfigText.endpoint(key: "server.name", value: "Servidor principal", source: "") == nil) }

    @Test("flavor: DEV_BASE_URL / PROD_BASE_URL")
    func flavor() { #expect(ConfigText.flavor(of: "DEV_BASE_URL") == "DEV" && ConfigText.flavor(of: "PROD_BASE_URL") == "PROD") }

    private let xml = """
    <!--<value>classpath:properties/database_test.properties</value>-->
    <value>classpath:properties/database_local.properties</value>
    """

    @Test("xml: referenced outside comments")
    func referenced() { #expect(ConfigText.referencedProperties(xml: xml) == ["database_local.properties"]) }

    @Test("configs: only the loaded database")
    func onlyLoadedDatabase() {
        let active = ConfigText.activeConfigs(["properties/database_test.properties", "properties/database_local.properties",
                                               "properties/database_produccion.properties", "properties/ERPConfig.properties"],
                                              referenced: Set(ConfigText.referencedProperties(xml: xml)))
        #expect(active == ["properties/database_local.properties", "properties/ERPConfig.properties"])
    }

    @Test("configs: unnamed package config dropped when XML names files")
    func unnamedPackageConfig() {
        let pkg = ConfigText.activeConfigs(["com/example/erp/persistencia/configuracion/Configuracion.properties", "properties/ERPConfig.properties"],
                                           referenced: ["ERPConfig.properties"])
        #expect(pkg == ["properties/ERPConfig.properties"])
    }

    @Test("configs: i18n / template / maven excluded")
    func excludedConfigs() {
        #expect(!ConfigText.isConfigCandidate("WEB-INF/classes/com/x/mensajes/idiomas/Menu_es_EC.properties")
                && !ConfigText.isConfigCandidate("properties/ERPConfig.properties.template")
                && !ConfigText.isConfigCandidate("META-INF/maven/com.example.erp/app-rest/pom.properties")
                && ConfigText.isConfigCandidate("BOOT-INF/classes/application-prod.yml"))
    }
}

/// «Creado» / «Actualizado» per artifact path (S27), first seen from birth time vs mtime.
struct ArtifactHistoryTests {
    @Test("history: first seen, written once -> created")
    func firstSeenCreated() { #expect(ArtifactHistory.next(nil, mtime: 100, birth: 99.5).change == .created) }

    @Test("history: first seen, rewritten in place -> updated")
    func firstSeenUpdated() { #expect(ArtifactHistory.next(nil, mtime: 500, birth: 100).change == .updated) }

    @Test("history: same mtime keeps state")
    func sameMtime() {
        let rec = ArtifactHistory.Record(mtime: 100, change: .created)
        #expect(ArtifactHistory.next(rec, mtime: 100.2, birth: 100) == rec)
    }

    @Test("history: newer mtime -> updated")
    func newerMtime() {
        #expect(ArtifactHistory.next(ArtifactHistory.Record(mtime: 100, change: .created), mtime: 200, birth: 200).change == .updated)
    }

    @Test("history: persisted created -> created -> updated, bad data ignored")
    func persisted() throws {
        let suite = "centrodecontrol-tests-artifacts-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = ArtifactHistory.change(path: "/x.war", mtime: Date(timeIntervalSince1970: 100), birth: Date(timeIntervalSince1970: 100), defaults: defaults)
        let again = ArtifactHistory.change(path: "/x.war", mtime: Date(timeIntervalSince1970: 100), birth: nil, defaults: defaults)
        let rebuilt = ArtifactHistory.change(path: "/x.war", mtime: Date(timeIntervalSince1970: 300), birth: Date(timeIntervalSince1970: 300), defaults: defaults)
        defaults.set("garbage", forKey: ArtifactHistory.defaultsKey)
        let migrated = ArtifactHistory.change(path: "/x.war", mtime: Date(timeIntervalSince1970: 300), birth: Date(timeIntervalSince1970: 300), defaults: defaults)
        #expect(first == .created && again == .created && rebuilt == .updated && migrated == .created)
    }
}

/// ERP wars per service: deployed copy vs target/, and the warnings of the «Compilado (war)» view.
struct StackArtifactsTests {
    let rest = StackArtifacts.Service(key: "rest", name: "app-rest", context: "app-rest", log: "/r/instances/rest/logs/catalina.out")

    private func war(_ path: String, module: String, mtime: Double, endpoints: [(String, String)], root: String? = "/erp-back") -> BuildArtifact {
        var i = ArtifactInspection(endpoints: endpoints.map { RawEndpoint(key: $0.0, value: $0.1, source: "ERPConfig.properties") })
        i.facts.contextRoot = root
        i.facts.configDigest = ArtifactInspector.digest(i)
        return BuildArtifact(path: path, kind: .war, size: 1, modified: Date(timeIntervalSince1970: mtime), change: .updated,
                             module: module, provider: "Java", inspection: i)
    }

    private var target: BuildArtifact {
        war("/erp/app-rest/target/app-rest-dev.war", module: "app-rest", mtime: 2000,
            endpoints: [("url.erp.rest", "http://localhost:8080/app-rest"), ("url.erp.notificacion", "http://localhost:38081/app-notificacion")])
    }

    private var deployed: BuildArtifact {
        war("/r/instances/rest/webapps/app-rest.war", module: "app-rest", mtime: 1000,
            endpoints: [("url.erp.rest", "http://localhost:38080/app-rest"), ("url.erp.notificacion", "http://localhost:38081/app-notificacion")])
    }

    private var report: StackWarReport {
        StackArtifacts.report(rest, target: target, deployed: deployed, ctx: ArtifactFixtures.context, others: [("app-movil", .server)])
    }

    private var warnings: String { report.warnings.joined(separator: " | ") }

    @Test("erp: deployed path")
    func deployedPath() { #expect(StackArtifacts.deployedPath(rest) == "/r/instances/rest/webapps/app-rest.war") }

    @Test("erp: target war by module")
    func targetWar() { #expect(StackArtifacts.targetWar(rest, in: [deployed, target])?.path == target.path) }

    @Test("erp: deployed differs")
    func deployedDiffers() { #expect(warnings.contains("no apunta igual") && warnings.contains("localhost:38080/app-rest ≠ localhost:8080/app-rest")) }

    @Test("erp: target newer than deployed")
    func targetNewer() { #expect(warnings.contains("más nuevo")) }

    @Test("erp: server war would fail here")
    func serverWarFails() { #expect(warnings.contains("donde aquí no escucha nada")) }

    @Test("erp: mixed destinations")
    func mixedDestinations() { #expect(report.builtFor == .mixed && warnings.contains("mezcla destinos")) }

    @Test("erp: /app-rest on the server vs jboss /erp-back")
    func jbossContext() { #expect(warnings.contains("/erp-back (jboss-web.xml)")) }

    @Test("erp: local war among server wars")
    func localAmongServer() {
        let localWar = war("/erp/app-web/target/app-web-dev.war", module: "app-web", mtime: 1, endpoints: [("url.erp.rest", "http://localhost:38080/app-rest")])
        let web = StackArtifacts.Service(key: "web", name: "app-web", context: "erp", log: "/r/instances/web/logs/catalina.out")
        let wr = StackArtifacts.report(web, target: localWar, deployed: nil, ctx: ArtifactFixtures.context,
                                     others: [("app-rest", .server), ("app-tareas", .mixed)])
        #expect(wr.warnings.contains { $0.contains("compilado para esta Mac") } && wr.warnings.contains { $0.contains("nunca desplegado") })
    }
}

/// Java and web inspectors on real archives built in a scratch folder (`zip` is part of macOS).
struct ArtifactInspectorTests {
    let scratch = ScratchFolder("artifacts")
    let zipped: Bool
    var root: String { scratch.path }

    init() {
        let s = scratch
        s.write("repo/pom.xml", "<project/>")
        s.write("repo/app/pom.xml", "<project/>")
        s.write("repo/mod-core/pom.xml", "<project/>")
        s.write("sibling/pom.xml", "<project/>")
        s.write("sibling/shared-lib/pom.xml", "<project/>")
        s.write("jar/properties/ERPConfig.properties", "url.erp.rest=http://localhost:8080/app-back\nclave.encriptacion=x\nmongo.host=10.0.0.9\n")
        s.write("jar/properties/database_local.properties", "jdbc.url=jdbc:oracle:thin:U/P@10.0.0.1:1521:db1\n")
        s.write("jar/properties/database_test.properties", "jdbc.url=jdbc:oracle:thin:U/P@10.0.0.2:1521:db2\njdbc.password=P\n")
        s.write("jar/META-INF/ctx.xml", "<!--<value>classpath:properties/database_local.properties</value>-->\n<value>classpath:properties/database_test.properties</value>\n<value>classpath:properties/mongo.properties</value>\n<value>classpath:properties/ERPConfig.properties</value>\n")
        s.write("jar/properties/mongo.properties", "mongo.host=localhost\n")
        s.write("jar/properties/ERPConfig.properties.template", "url.erp.rest=http://template\n")
        s.write("war/WEB-INF/classes/properties/App.properties", "modo.produccion=false\nurl.api=https://api.example.io/v1\n")
        s.write("war/WEB-INF/classes/i18n/Menu_es_EC.properties", "url.help=http://help.example.io\n")
        s.write("war/WEB-INF/jboss-web.xml", "<jboss-web><context-root>/app-back</context-root></jboss-web>")
        s.write("war/META-INF/maven/com.x/app/pom.properties", "version=1\n")
        s.mkdir("war/WEB-INF/lib")
        s.mkdir("repo/app/target")
        s.write("repo/mod-core/target/mod-core-1.0.jar", "not a real jar")
        s.write("repo/web/package.json", "{}")
        s.write("repo/web/.env", "VITE_API_URL=http://localhost:3000/api\n")
        s.write("repo/web/dist/index.html", "<html></html>")
        s.write("repo/web/dist/assets/index-abc.js", #"const a="http://localhost:3000/api/users";const n="http://www.w3.org/2000/svg";fetch("https://api.tienda.io/v2/items");const l="https://brand.com",y="https://img.youtube.com/vi",d="https://nodejs.org/api/stream.html""#)
        zipped = Self.zip(s.path, "jar", "war/WEB-INF/lib/mod-core-1.0.jar") && Self.zip(s.path, "war", "repo/app/target/app-dev.war")
    }

    private static func zip(_ root: String, _ dir: String, _ out: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = URL(fileURLWithPath: root + "/" + dir)
        p.arguments = ["-qr", root + "/" + out, "."]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private var firstParty: Set<String> { JavaArtifactProvider.firstPartyModules(root: root + "/repo") }
    private func inspectWar() throws -> ArtifactInspection {
        try #require(zipped)
        return ArtifactInspector.java(root + "/repo/app/target/app-dev.war", firstParty: firstParty)
    }

    @Test("fixtures: zip built the scratch war")
    func fixtures() { #expect(zipped) }

    @Test("locate: war shown, module jar hidden, web dist found")
    func locate() throws {
        try #require(zipped)
        let located = ArtifactProviders.detect(root: root + "/repo").flatMap { $0.locate() }.map { ($0.path as NSString).lastPathComponent }.sorted()
        #expect(located == ["app-dev.war", "dist"])
    }

    @Test("first-party modules: repo + siblings")
    func firstPartyModules() throws {
        try #require(zipped)
        #expect(firstParty.isSuperset(of: ["app", "mod-core", "shared-lib"]))
    }

    @Test("war: own + nested config read")
    func ownAndNested() throws { #expect(Set(try inspectWar().endpoints.map(\.key)) == ["url.api", "url.erp.rest", "jdbc.url", "mongo.host"]) }

    @Test("war: later Spring location wins (mongo.host)")
    func laterLocationWins() throws {
        #expect(try inspectWar().endpoints.filter { $0.key == "mongo.host" }.map(\.value) == ["10.0.0.9"])
    }

    @Test("war: only the loaded database (database_test)")
    func loadedDatabase() throws {
        #expect(try inspectWar().endpoints.first { $0.key == "jdbc.url" }?.value == "jdbc:oracle:thin:***@10.0.0.2:1521:db2")
    }

    @Test("war: context root + modo.produccion")
    func contextRoot() throws {
        let i = try inspectWar()
        #expect(i.facts.contextRoot == "/app-back" && i.facts.switches["modo.produccion"] == "false")
    }

    @Test("war: nested jar listed")
    func nestedJar() throws { #expect(try inspectWar().nested == ["mod-core-1.0.jar"]) }

    @Test("bundle: .env key named, noise dropped")
    func bundle() throws {
        try #require(zipped)
        let urls = ArtifactInspector.bundle(root + "/repo/web/dist").endpoints.map { "\($0.key)=\($0.value)" }
        #expect(urls.contains("VITE_API_URL=http://localhost:3000/api") && !urls.contains { $0.contains("w3.org") }
                && urls.contains("bundle=https://api.tienda.io/v2/items") && urls.count == 2)
    }

    @Test("glob: missing folder -> empty")
    func globMissing() { #expect(ArtifactProviders.glob("x/**/*.apk", root: root).isEmpty) }
}
