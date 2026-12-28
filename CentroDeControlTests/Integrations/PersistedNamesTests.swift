import Foundation
import Testing
@testable import Centro_de_Control

/// Names saved on disk or spoken with the launcher. They are older than the `Stack*` types: renaming a type, a case or a
/// property must never change them.
struct PersistedNamesTests {
    @Test("the full-stack runnable keeps the tag `erp` in its id")
    func runnableId() {
        let r = Runnable(path: "/p/x", name: "x", kind: .stack(script: "/p/x/s.sh", group: .main))
        #expect(r.kindTag == "erp" && r.id == "/p/x#erp")
    }

    @Test("raw values: group and task provider")
    func rawValues() {
        #expect(StackGroup.main.rawValue == "erp" && StackGroup.movil.rawValue == "movil")
        #expect(TaskProviderKind.stack.rawValue == "erp" && TaskProviderKind.spring.rawValue == "spring" && TaskProviderKind.nest.rawValue == "nest")
    }

    @Test("service roles: declared names and contract keys")
    func roles() {
        #expect(StackServiceRole.allCases.map(\.rawValue) == ["backend", "notifications", "frontend", "jobs", "mobile"])
        #expect(StackServiceRole.allCases.map(\.contractKey) == ["rest", "notif", "web", "tareas", "movil"])
    }

    @Test("«Apunta a»: launcher argument and config keys")
    func pointing() {
        #expect(StackPointing.Key.allCases.map(\.rawValue) == ["rest", "notif"])
        #expect(StackPointing.Key.allCases.map(\.property) == ["url.erp.rest", "url.erp.notificacion"])
    }

    /// Pure: writing through `selection` would touch the preferences of the app installed on this Mac.
    @Test("saved selection: its key and its values")
    @MainActor func selection() {
        #expect(StackModel.selectionKey == "erpSelection")
        let saved: [(Selection, String)] = [(.service("web"), "service\tweb"), (.file(title: "t", path: "/l"), "file\tt\t/l"), (.tasks, "tasks")]
        for (value, text) in saved {
            #expect(StackModel.encode(value) == text)
            #expect(StackModel.decode(text) == value)
        }
    }

    @Test("launcher snapshot: every JSON key, both ways")
    @MainActor func snapshotKeys() throws {
        let json = """
        {"script":"/s","db":"d","dbProfilesDir":"/p",
         "services":[{"key":"web","name":"n","port":1,"context":"c","debugPort":2,"state":"arriba","pid":3,"errors":0,"log":"l",
                      "accessLog":"a","apunta":{"rest":"r","notif":"n"},"outboundLog":"o","role":"frontend"}],
         "deps":{"oracleHost":"h","oraclePort":1,"mongoHost":"m","mailSmtp":2,"mailUI":3,"proxyPort":4,"proxyUp":true,
                 "requestsLog":"q","mailLog":"w","buildLog":"b","mobileBuildLog":"mb"}}
        """
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? NSDictionary
        let expected = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary
        #expect(written != nil && written == expected)
    }
}
