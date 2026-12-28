import Foundation
import Testing
@testable import Centro_de_Control

/// S47 c: every env template of a folder (`<name>.example|.sample|.template|.dist`) produces `<name>`, not always `.env`.
struct EnvTemplateTests {
    let scratch = ScratchFolder("env-templates")
    var dir: String { scratch.path + "/app" }

    private func targets() -> [String] { EnvFile.needs(in: dir).map { ($0.target as NSString).lastPathComponent }.sorted() }

    @Test(".env.development.local.example -> .env.development.local")
    func developmentLocal() {
        scratch.write("app/.env.development.local.example", "API=http://localhost:4000\nSECRET=\n")
        #expect(targets() == [".env.development.local"])
    }

    @Test("every template of the folder, each with its own target")
    func severalTemplates() {
        scratch.write("app/.env.example", "A=1\n")
        scratch.write("app/.env.development.local.example", "B=2\n")
        scratch.write("app/.env.local.sample", "C=3\n")
        #expect(targets() == [".env", ".env.development.local", ".env.local"])
    }

    @Test("regression: .env from .env.example")
    func plainExample() {
        scratch.write("app/.env.example", "A=1\n")
        #expect(targets() == [".env"])
    }

    @Test("templates of other modes are not dev setup (production, test…)")
    func otherModesIgnored() {
        scratch.write("app/.env.production.example", "A=1\n")
        scratch.write("app/.env.test.dist", "A=1\n")
        #expect(targets().isEmpty)
    }

    @Test("every non-local environment word of EnvironmentClassifier is ignored",
          arguments: ["uat", "preprod", "pre", "prd", "stg", "sandbox", "release", "live", "produccion", "pruebas"])
    func classifierModesIgnored(_ mode: String) {
        scratch.write("app/.env.\(mode).example", "A=1\n")
        #expect(targets().isEmpty)
    }

    @Test("regression: local-like modes are dev setup", arguments: ["local", "development", "dev", "desarrollo"])
    func localModesKept(_ mode: String) {
        scratch.write("app/.env.\(mode).example", "A=1\n")
        #expect(targets() == [".env.\(mode)"])
    }

    @Test("existing target: only the missing keys are appended")
    func appendOnlyMissing() throws {
        scratch.write("app/.env.development.local.example", "A=1\nB=2\n")
        scratch.write("app/.env.development.local", "A=mine\n")
        let need = try #require(EnvFile.needs(in: dir).first)
        #expect(need.missing.map(\.key) == ["B"])
        try EnvFile.write(need, values: [:])
        let text = try String(contentsOfFile: dir + "/.env.development.local", encoding: .utf8)
        #expect(text.hasPrefix("A=mine\n") && text.hasSuffix("B=2\n"))
    }
}
