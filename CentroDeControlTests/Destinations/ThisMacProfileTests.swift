import Foundation
import Testing
@testable import Centro_de_Control

/// S41: «Esta Mac <IP>» twins live in `DestinationProfile.thisMac`, outside the stored setup, and are merged only
/// for what the app offers. (Regression cases added with the model change; not ported from a diagnostic.)
struct ThisMacProfileTests {
    @Test("S41 profile: twins listed after the stored destinations, a stored id wins")
    func mergedList() {
        var store = ProjectDestinations(project: "/app")
        let stored = Destination(id: "esta-mac-192-168-1-119", name: "Mía", values: ["devServer": "192.168.1.119:38082"])
        store.destinations = [AndroidDestinationTests.local33, stored]
        var p = DestinationProfile(root: "/app", mode: .gradle, store: store)
        p.thisMac = [Destination(id: "esta-mac-192-168-1-119", name: "Esta Mac 192.168.1.119"),
                     Destination(id: "esta-mac-192-168-1-185", name: "Esta Mac 192.168.1.185")]
        #expect(p.destinations.map(\.name) == ["Local", "Mía", "Esta Mac 192.168.1.185"])
        #expect(p.destination("esta-mac-192-168-1-185")?.name == "Esta Mac 192.168.1.185")
        #expect(p.store.destinations.count == 2)
    }

    @Test("S41 load: a Gradle app offers «Esta Mac <IP>» for its loopback destination, the store keeps only its own")
    func loadComputesTwins() {
        let scratch = ScratchFolder("this-mac")
        scratch.write("app/app/build.gradle", "android {}\n")
        scratch.write("app/gradle.properties", "DEV_SERVER_IP=127.0.0.1\nDEV_SERVER_PORT=38082\n")
        var c = DestinationContext()
        c.storeFolder = scratch.path + "/store"
        c.lanAddresses = ["192.168.1.55"]
        let p = DestinationScan.load(root: scratch.path + "/app", context: c)
        #expect(p.thisMac.map { $0.values["devServer"] ?? "" } == ["192.168.1.55:38082"])
        #expect(p.destinations.contains { $0.name == "Esta Mac 192.168.1.55" })
        #expect(!p.store.destinations.contains { $0.name.hasPrefix("Esta Mac") })
    }
}
