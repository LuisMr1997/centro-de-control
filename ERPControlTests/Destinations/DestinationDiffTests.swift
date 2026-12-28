import Foundation
import Testing
@testable import Centro_de_Control

/// S38: each change since the confirmation is accepted or discarded on its own.
struct DestinationDiffTests {
    let store: ProjectDestinations
    let detected = [KeyBinding(file: "gradle.properties", key: "DEV_SERVER_IP", role: .devServer, part: .host, reason: "")]
    let proposals = [Destination(id: "local", name: "Local", values: ["devServer": "127.0.0.1:38182"]),
                     Destination(id: "qa", name: "QA", values: ["devServer": "10.0.0.5:8080"])]

    init() {
        var s = ProjectDestinations(project: "/r")
        s.confirmedAt = Date()
        s.destinations = [Destination(id: "local", name: "Local", values: ["devServer": "127.0.0.1:38082"], confirmed: true)]
        s.bindings = [KeyBinding(file: "gradle.properties", key: "OLD_HOST", role: .devServer, reason: "", confirmed: true)]
        store = s
    }

    private var diff: DestinationDiff { DestinationDiff.compute(store: store, detected: detected, proposals: proposals) }

    private var allIgnored: ProjectDestinations {
        var s = store
        for item in diff.items { s.ignore(item) }
        return s
    }

    @Test("S38 items: value, new key, gone key, new destination")
    func items() { #expect(diff.items.count == 4 && Set(diff.items.map(\.id)).count == 4, "\(diff.items.map(\.id))") }

    @Test("S38 accept all: nothing left, value and destination taken")
    func acceptAll() {
        var accepted = store
        for item in diff.items { accepted.accept(item) }
        let after = DestinationDiff.compute(store: accepted, detected: detected, proposals: proposals)
        #expect(after.isEmpty && accepted.destination("local")?.values["devServer"] == "127.0.0.1:38182" && accepted.destination("qa")?.isConfirmed == true
                && accepted.bindings.map(\.key) == ["DEV_SERVER_IP"], "\(after.items.map(\.id))")
    }

    @Test("S38 discard all: nothing counted, setup unchanged")
    func discardAll() {
        let ignored = allIgnored
        let after = DestinationDiff.compute(store: ignored, detected: detected, proposals: proposals)
        #expect(after.isEmpty && ignored.destinations == store.destinations && ignored.bindings == store.bindings, "\(after.items.map(\.id))")
    }

    @Test("S38 discarded value changes again = asked again")
    func askedAgain() {
        let newer = [Destination(id: "local", name: "Local", values: ["devServer": "127.0.0.1:39999"])]
        #expect(DestinationDiff.compute(store: allIgnored, detected: detected, proposals: newer).values.count == 1)
    }
}
