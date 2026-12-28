import Foundation
import Testing
@testable import Centro_de_Control

/// S12: a launcher `json` without the optional fields (`role`, `dbProfilesDir`, `mobileBuildLog`, `outboundLog`), with
/// names of its own and a frontend whose context is not its name, still drives groups, «Apunta a», URL and war path.
struct StackSnapshotShapeTests {
    @MainActor private func snapshot() throws -> Snapshot {
        func service(_ key: String, _ name: String, _ port: Int, context: String? = nil, pointing: Bool = false) -> String {
            let apunta = pointing ? #","apunta":{"rest":"","notif":""}"# : ""
            return #"{"key":"\#(key)","name":"\#(name)","port":\#(port),"context":"\#(context ?? name)","debugPort":\#(port + 1),"#
                + #""state":"parado","pid":null,"errors":0,"log":"/r/instances/\#(key)/logs/catalina.out","accessLog":""\#(apunta)}"#
        }
        let services = [service("rest", "app-api", 48081), service("notif", "app-push", 48083),
                        service("movil", "app-pocket", 48085, pointing: true),
                        service("web", "app-front", 48080, context: "app", pointing: true),
                        service("tareas", "app-jobs", 48087, pointing: true)]
        let json = """
        {"script":"/s","db":"database_local","services":[\(services.joined(separator: ","))],
         "deps":{"oracleHost":"h","oraclePort":1521,"mongoHost":"m","mailSmtp":1025,"mailUI":8025,"proxyPort":38090,
                 "proxyUp":false,"requestsLog":"","mailLog":"","buildLog":"/r/build.log"}}
        """
        return try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
    }

    @Test("groups: the mobile service alone, the rest in the launcher's order")
    @MainActor func groups() throws {
        let s = try snapshot()
        #expect(s.services.filter { $0.identity.group == .main }.map(\.name) == ["app-api", "app-push", "app-front", "app-jobs"])
        #expect(s.services.filter { $0.identity.group == .movil }.map(\.name) == ["app-pocket"])
        #expect(s.dbProfilesDir == nil && s.deps.mobileBuildLog == nil && s.services.allSatisfy { $0.role == nil && $0.outboundLog == nil })
    }

    @Test("«Apunta a» only on the services that report it")
    @MainActor func pointing() throws {
        #expect(try snapshot().services.filter { $0.apunta != nil }.map(\.name) == ["app-pocket", "app-front", "app-jobs"])
    }

    @Test("frontend: URL and deployed war use its context, not its name")
    @MainActor func frontend() throws {
        let front = try #require(try snapshot().services.first { $0.identity.role == .frontend })
        #expect(front.url.absoluteString == "http://localhost:48080/app")
        #expect(StackArtifacts.deployedPath(StackArtifacts.service(front)) == "/r/instances/web/webapps/app.war")
    }
}
