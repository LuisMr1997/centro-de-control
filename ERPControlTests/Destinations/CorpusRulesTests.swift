import Foundation
import Testing
@testable import Centro_de_Control

/// T30 (S29c): one synthetic case per general rule the corpus of public repos asked for (formats, key families,
/// env-file conventions, where config files live, writer safety). Made-up values.
final class CorpusRulesTests {
    let scratch: ScratchFolder
    let json: ConfigSource
    let net: [String: String]
    let dotenv: ConfigSource
    let e: [String: String]
    let values: [String: String]
    let yml: ConfigSource
    let y: [String: String]
    let f: String
    let planned: [String: String]
    let found: Set<String>
    let dd: DestinationDetection

    static let envs: [(String, String?)] = [("appsettings.json", nil), ("appsettings.Development.json", "local"), ("appsettings.Docker.json", "otro-docker"),
                                         ("appsettings.Production.json", "produccion"), (".env.stg.json", "pruebas-stg"), (".env.prd.json", "produccion"),
                                         ("env/.dev", "local"), (".staging", "pruebas-staging"), (".secret", nil), (".env.staging.sample", "pruebas-staging")]

    init() {
        let scratch = ScratchFolder("corpus-rules")
        self.scratch = scratch
        // formats and environment names
        json = ConfigSource.parse(file: "appsettings.Docker.json", text: #"{"ConnectionStrings": {"CatalogDb": "Server=sql,1433;Initial Catalog=Cat;User Id=sa;Password=x1;"}, // comment\#n "baseUrls": {"apiBase": "http://localhost:5200/api/", "webBase": "http://localhost:5106/"}, "Logging": {"LogLevel": {"Default": "Information"}}, "Flag": true,}"#)

        // .NET connection strings (even when the name ends in Db), web/api base URLs
        net = Self.slots([json, ConfigSource.parse(file: "appsettings.SQLite.json", text: #"{"ConnectionStrings": {"CleanArchitectureDb": "DataSource=app.db;Cache=Shared"}}"#)])

        // <FAMILY>_<PART> keys of databases and infrastructure
        dotenv = ConfigSource.parse(file: ".env", text: """
            DB_HOST=localhost
            DB_PORT=5432
            POSTGRES_USER=app
            POSTGRES_PASSWORD=pw
            DATABASE_URL=postgresql://${POSTGRES_USER}:${POSTGRES_PASSWORD}@${DB_HOST}:${DB_PORT}/app
            REDIS_HOST=127.0.0.1
            REDIS_PORT=6379
            REDIS_PASSWORD=null
            MAIL_HOST=maildev
            MAIL_PORT=1025
            MAIL_CLIENT_PORT=1080
            MAIL_FROM_ADDRESS=hello@fixture.test
            SMTP_HOST=localhost
            FRONTEND_DOMAIN=http://localhost:3000
            VUE_APP_BASE_API=/dev-api
            VITE_PUBLIC_PATH=/
            FIREBASE_AUTH_DOMAIN=fixture.firebaseapp.com
            FIREBASE_PROJECT_ID=fixture
            FIREBASE_STORAGE_BUCKET=fixture.appspot.com
            SUPABASE_ANON_KEY=eyJhbGci.eyJpc3Mi.c2lnbmF0dXJl
            """)
        e = Self.slots([dotenv])
        let db = RoleDetector.detect([dotenv], hints: DetectionHints())
        values = DestinationSeeder.values(of: dotenv.pairs, file: ".env", bindings: db)

        // Spring: nested families, placeholders that keep the credential, numbers computed from a placeholder
        yml = ConfigSource.parse(file: "src/main/resources/application-dev.yml", text: """
            spring:
              datasource:
                url: ${MYSQL_URL:jdbc:mysql://localhost/app}
                username: ${MYSQL_USER:app}
                druid:
                  stat-view-servlet:
                    url-pattern: /druid/*
              data:
                redis:
                  host: localhost
                  port: 6379
                  password: pw
            snail-job:
              server:
                host: 127.0.0.1
                port: 17888
              port: 2${server.port}
            """)
        y = Self.slots([yml])
        f = "src/main/resources/application-dev.yml:"

        // writing: never a value of another shape, never over a template, never over a sibling with another value
        let wb = RoleDetector.detect([dotenv, json], hints: DetectionHints())
        let plan = ConfigWriter.plan(wb, destination: Destination(id: "p", name: "P", values: ["database": "db.prod:5432", "service/firebase": "prod.firebaseapp.com"]))
        planned = Dictionary(plan.map { ($0.file + ":" + $0.key, $0.value) }, uniquingKeysWith: { a, _ in a })

        // where the files are: child projects, appsettings, Dockerfile COPY of a template, flutter_dotenv assets
        let root = scratch.path + "/corpus-rules"
        let files: [String: String] = [
            "frontend/package.json": "{}", "frontend/.env": "VITE_API_URL=http://localhost:8000\n",
            "src/Api/Api.csproj": "<Project/>", "src/Api/appsettings.Development.json": #"{"baseUrls": {"apiBase": "http://localhost:5200/api/"}}"#,
            ".env.staging.sample": "NEXT_PUBLIC_API_URL=https://api-staging.fixture.test\n", ".env.example": "NEXT_PUBLIC_API_URL=\n",
            "docker/staging/Dockerfile": "FROM node:20\nCOPY .env.staging.sample .env.production\n",
            "app/pubspec.yaml": "name: app\nflutter:\n  assets:\n    - assets/images/\n    - env/\n", "app/env/.dev": "API_URL=https://dev.fixture.test\n",
            "app/env/.env.example": "API_URL=\n",
        ]
        for (rel, text) in files {
            let path = root + "/" + rel
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        }
        found = Set(ConfigSources.collect(root: root).map(\.file))
        dd = DestinationScan.detect(root: root)
    }

    /// file:key -> slot (+ part) of what detection binds.
    static func slots(_ sources: [ConfigSource]) -> [String: String] {
        Dictionary(RoleDetector.detect(sources, hints: DetectionHints()).map { ($0.file + ":" + $0.key, ($0.slot?.key ?? "-") + ($0.part == .whole ? "" : "." + $0.part.rawValue)) },
                   uniquingKeysWith: { a, _ in a })
    }

    func slots(_ sources: [ConfigSource]) -> [String: String] { Self.slots(sources) }

    @Test("T30 JSON flattened to dotted keys (comments, trailing commas)")
    func jsonFlattenedToDottedKeysComments() {
        #expect(json.format == .json && json.pairs.map(\.key) == ["ConnectionStrings.CatalogDb", "Flag", "Logging.LogLevel.Default", "baseUrls.apiBase", "baseUrls.webBase"])
    }

    @Test("T30 environment of a file", arguments: CorpusRulesTests.envs)
    func environmentOfFile(_ f: String, _ want: String?) {
        #expect(EnvironmentClassifier.environment(file: f)?.id == want)
    }

    @Test("T30 ConnectionStrings.* -> database")
    func connectionstringsDatabase() {
        #expect(net["appsettings.Docker.json:ConnectionStrings.CatalogDb"] == "database"
              && net["appsettings.SQLite.json:ConnectionStrings.CleanArchitectureDb"] == "database")
    }

    @Test("T30 baseUrls.apiBase -> apiBase, baseUrls.webBase -> frontend")
    func baseurlsApibaseApibaseBaseurlsWebbaseFrontend() {
        #expect(net["appsettings.Docker.json:baseUrls.apiBase"] == "apiBase"
              && net["appsettings.Docker.json:baseUrls.webBase"] == "frontend" && net["appsettings.Docker.json:Logging.LogLevel.Default"] == nil)
    }

    @Test("T30 ADO.NET credentials masked and stripped")
    func adoNetCredentialsMaskedAndStripped() {
        #expect(ConfigText.mask("Server=sql,1433;User Id=sa;Password=x1;").contains("User Id=***")
              && !ConfigText.stripCredentials("Server=sql,1433;User Id=sa;Password=x1;").contains("x1")
              && !ConfigText.stripCredentials("Server=sql,1433;User Id=sa;Password=x1;").contains("sa;"))
    }

    @Test("T30 DB_HOST/DB_PORT/POSTGRES_USER/POSTGRES_PASSWORD -> database parts")
    func dbHostDbPortPostgresUser() {
        #expect(e[".env:DB_HOST"] == "database.host" && e[".env:DB_PORT"] == "database.port" && e[".env:POSTGRES_USER"] == "database.user"
              && e[".env:POSTGRES_PASSWORD"] == "database.password" && e[".env:DATABASE_URL"] == "database")
    }

    @Test("T30 REDIS_HOST/REDIS_PORT -> database/redis, `null` is no value")
    func redisHostRedisPortDatabaseRedis() {
        #expect(e[".env:REDIS_HOST"] == "database/redis.host"
              && e[".env:REDIS_PORT"] == "database/redis.port" && e[".env:REDIS_PASSWORD"] == nil)
    }

    @Test("T30 MAIL_HOST (compose service name) + MAIL_PORT -> service/mail; MAIL_CLIENT_PORT and MAIL_FROM_ADDRESS are not")
    func mailHostComposeServiceNameMail() {
        #expect(e[".env:MAIL_HOST"] == "service/mail.host" && e[".env:MAIL_PORT"] == "service/mail.port" && e[".env:MAIL_CLIENT_PORT"] == nil
              && e[".env:MAIL_FROM_ADDRESS"] == nil && e[".env:SMTP_HOST"] == "service/smtp.host")
    }

    @Test("T30 FRONTEND_DOMAIN -> frontend")
    func frontendDomainFrontend() {
        #expect(e[".env:FRONTEND_DOMAIN"] == "frontend")
    }

    @Test("T30 VUE_APP_BASE_API=/dev-api -> apiBase, VITE_PUBLIC_PATH=/ -> nothing")
    func vueAppBaseApiDevApi() {
        #expect(e[".env:VUE_APP_BASE_API"] == "apiBase" && e[".env:VITE_PUBLIC_PATH"] == nil)
    }

    @Test("T30 Firebase auth domain, project id and bucket -> service/firebase")
    func firebaseAuthDomainProjectIdAnd() {
        #expect(e[".env:FIREBASE_AUTH_DOMAIN"] == "service/firebase"
              && e[".env:FIREBASE_PROJECT_ID"] == "service/firebase" && e[".env:FIREBASE_STORAGE_BUCKET"] == "service/firebase")
    }

    @Test("T30 a vendor token (SUPABASE_ANON_KEY=eyJ…) is never an address")
    func aVendorTokenSupabaseAnonKey() {
        #expect(e[".env:SUPABASE_ANON_KEY"] == nil)
    }

    @Test("T30 host + port keys give the slot value host:port (per slot)")
    func hostPortKeysGiveTheSlot() {
        #expect(values["database"] == "localhost:5432" && values["database/redis"] == "127.0.0.1:6379"
              && values["service/mail"] == "maildev:1025")
    }

    @Test("T30 spring.data.redis.* -> database/redis parts")
    func springDataRedisDatabaseRedisParts() {
        #expect(y[f + "spring.data.redis.host"] == "database/redis.host"
              && y[f + "spring.data.redis.port"] == "database/redis.port" && y[f + "spring.data.redis.password"] == "database/redis.password")
    }

    @Test("T30 username=${MYSQL_USER:app} stays the database user")
    func usernameMysqlUserAppStaysThe() {
        #expect(y[f + "spring.datasource.username"] == "database.user")
    }

    @Test("T30 a URL pattern is not the database URL")
    func aUrlPatternIsNotThe() {
        #expect(y[f + "spring.datasource.druid.stat-view-servlet.url-pattern"] == nil)
    }

    @Test("T30 snail-job.server.* and port: 2${server.port} are not the dev server")
    func snailJobServerAndPort2() {
        #expect(y[f + "snail-job.server.host"]?.hasPrefix("devServer") != true
              && y[f + "snail-job.port"] == nil)
    }

    @Test("T30 DEV_SERVER_IP/PORT still the dev server")
    func devServerIpPortStillThe() {
        #expect(slots([ConfigSource.parse(file: "gradle.properties", text: "DEV_SERVER_IP=192.168.1.5\nDEV_SERVER_PORT=8080\n")])
              == ["gradle.properties:DEV_SERVER_IP": "devServer.host", "gradle.properties:DEV_SERVER_PORT": "devServer.port"])
    }

    @Test("T30 plan: DB_HOST/DB_PORT take the host/port, DATABASE_URL built from ${…} is left alone")
    func planDbHostDbPortTake() {
        #expect(planned[".env:DB_HOST"] == "db.prod"
              && planned[".env:DB_PORT"] == "5432" && planned[".env:DATABASE_URL"] == nil)
    }

    @Test("T30 plan: only the Firebase key holding the same kind of value is written (project id / bucket left alone)")
    func planOnlyTheFirebaseKeyHolding() {
        #expect(planned[".env:FIREBASE_AUTH_DOMAIN"] == "prod.firebaseapp.com" && planned[".env:FIREBASE_PROJECT_ID"] == nil
              && planned[".env:FIREBASE_STORAGE_BUCKET"] == nil)
    }

    @Test("T30 plan: a URL key never takes host:port")
    func planAUrlKeyNeverTakes() {
        #expect(ConfigWriter.plan([KeyBinding(file: ".env", key: "DATABASE_URL", role: .database, reason: "", current: "postgresql://h:5432/app")],
                                                                               destination: Destination(id: "p", name: "P", values: ["database": "db.prod:5432"])).isEmpty)
    }

    @Test("T30 child project env files and src/*/appsettings are read")
    func childProjectEnvFilesAndSrc() {
        #expect(found.contains("frontend/.env") && found.contains("src/Api/appsettings.Development.json"))
    }

    @Test("T30 a template a Dockerfile COPYs is read; other templates are not")
    func aTemplateADockerfileCopysIs() {
        #expect(found.contains(".env.staging.sample") && !found.contains(".env.example"))
    }

    @Test("T30 flutter_dotenv assets (env/.dev) are read, their templates are not")
    func flutterDotenvAssetsEnvDevAre() {
        #expect(found.contains("app/env/.dev") && !found.contains("app/env/.env.example"))
    }

    @Test("T30 detection over those files: environments by file")
    func detectionOverThoseFilesEnvironmentsBy() {
        #expect(Set(dd.environments.map(\.id)) == ["local", "pruebas-staging"])
    }
}
