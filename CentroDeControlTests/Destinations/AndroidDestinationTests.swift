import Foundation
import Testing
@testable import Centro_de_Control

/// Device apps (S31-S37): Gradle -P flags per destination, install choices, the apk installed on a device, «Esta Mac
/// <IP>» twins, the proxy port and what a device reaches, network_security_config.
struct AndroidDestinationTests {
    // MARK: S31 build and install for a destination

    @Test("gradle: -P flags only for gradle.properties")
    func gradleFlags() {
        #expect(AndroidDestinationBuild.flags(ConfigWriterTests.plan) == ["-PDEV_SERVER_IP=192.168.1.84", "-PDEV_SERVER_PORT=8080"])
    }

    @Test("S31 install: destination flags + :app:installDebug")
    func installWithFlags() {
        let install = AndroidDestinationBuild.installCommand(root: "/r", legacy: false, flags: AndroidDestinationBuild.flags(ConfigWriterTests.plan))
        #expect(install.contains("'-PDEV_SERVER_IP=192.168.1.84'") && install.contains("'-PDEV_SERVER_PORT=8080'") && install.hasSuffix(" :app:installDebug")
                && install.hasPrefix("bash gradlew "), "\(install)")
    }

    @Test("S31 install: no flags = as the code is")
    func installWithoutFlags() {
        #expect(AndroidDestinationBuild.installCommand(root: "/r", legacy: false, flags: []).hasSuffix("\"$JAVA_HOME\" :app:installDebug"))
    }

    private static var store31: ProjectDestinations {
        var s = ProjectDestinations(project: "app")
        s.destinations = [Destination(id: "local", name: "Local", confirmed: true), Destination(id: "pruebas", name: "Pruebas", confirmed: true),
                          Destination(id: "prod", name: "Producción", confirmed: true), Destination(id: "guess", name: "Sin revisar")]
        s.lastUsed = "pruebas"
        return s
    }

    private func choices(_ s: ProjectDestinations, _ configMatch: String) -> [String] {
        AndroidDestinationBuild.installChoices(s.destinations, store: s, configMatch: configMatch).map(\.id)
    }

    @Test("S31 choices: setup not confirmed = none (build as the code is)")
    func choicesUnconfirmed() { #expect(choices(Self.store31, "local").isEmpty) }

    @Test("S31 choices: last used, then the code's, then the rest; unconfirmed out")
    func choicesOrder() {
        var s = Self.store31
        s.confirmedAt = Date()
        #expect(choices(s, "local") == ["pruebas", "local", "prod"])
    }

    @Test("S31 choices: without last used the code's goes first")
    func choicesWithoutLastUsed() {
        var s = Self.store31
        s.confirmedAt = Date()
        s.lastUsed = nil
        #expect(choices(s, "prod") == ["prod", "local", "pruebas"])
    }

    // MARK: S46 «Apunta a» picks the run destination; «Ejecutar» honours it

    private static var confirmed31: ProjectDestinations {
        var s = store31
        s.confirmedAt = Date()
        return s
    }

    @Test("S46 run destination: the one picked in «Apunta a» (last used)")
    func runDestinationPicked() {
        let s = Self.confirmed31
        #expect(AndroidDestinationBuild.runDestination(s.destinations, store: s)?.id == "pruebas")
    }

    @Test("S46 run destination: none picked or setup unconfirmed = as the code is")
    func runDestinationNone() {
        var s = Self.confirmed31
        s.lastUsed = nil
        #expect(AndroidDestinationBuild.runDestination(s.destinations, store: s) == nil)
        #expect(AndroidDestinationBuild.runDestination(Self.store31.destinations, store: Self.store31) == nil)
    }

    @Test("S46 ejecutar: installed for the run destination = open")
    func runOpensMatching() {
        let local = Destination(id: "local", name: "Local", confirmed: true)
        #expect(AndroidDestinationBuild.runAction(run: local, installed: true, installedFor: local) == .open)
        #expect(AndroidDestinationBuild.runAction(run: nil, installed: true, installedFor: nil) == .open)
    }

    @Test("S46 ejecutar: installed for another destination = install the picked one (confirmed by the user)")
    func runSwitches() {
        let local = Destination(id: "local", name: "Local", confirmed: true)
        let pruebas = Destination(id: "pruebas", name: "Pruebas", confirmed: true)
        #expect(AndroidDestinationBuild.runAction(run: local, installed: true, installedFor: pruebas) == .switchTo(local))
        #expect(AndroidDestinationBuild.runAction(run: local, installed: true, installedFor: nil) == .switchTo(local))
    }

    @Test("S46 ejecutar: not installed = build for the run destination and open (as before)")
    func runInstallsMissing() {
        let local = Destination(id: "local", name: "Local", confirmed: true)
        #expect(AndroidDestinationBuild.runAction(run: local, installed: false, installedFor: nil) == .install(local))
        #expect(AndroidDestinationBuild.runAction(run: nil, installed: false, installedFor: nil) == .install(nil))
    }

    // MARK: S32 the apk installed on a device

    @Test("S32 parse: path, mtime, size, first version and update time")
    func parseFingerprint() {
        let fp = InstalledApks.parse("/data/app/~~x==/com.a.b-y==/base.apk|1795709538|15692461\n    versionName=2.23.0\n    lastUpdateTime=2026-11-26 11:12:23\n    versionName=1.0\n")
        #expect(fp == InstalledApks.Fingerprint(devicePath: "/data/app/~~x==/com.a.b-y==/base.apk", mtime: 1795709538, size: 15692461,
                                                version: "2.23.0", updated: "2026-11-26 11:12:23"))
    }

    @Test("S32 parse: not installed = nil")
    func parseNotInstalled() {
        #expect(InstalledApks.parse("") == nil && InstalledApks.parse("Failed to write while dumping service package: Broken pipe\n") == nil)
    }

    private static var profile32: DestinationProfile {
        var s = ProjectDestinations(project: "app")
        s.destinations = [Destination(id: "local", name: "Local", values: ["devServer": "127.0.0.1:38082"]),
                          Destination(id: "pruebas", name: "Pruebas 192.168.1.84", values: ["devServer": "192.168.1.84:8080"])]
        return DestinationProfile(root: "/app", mode: .gradle, store: s)
    }

    private func apk(_ url: String) -> ArtifactInspection {
        var i = ArtifactInspection()
        i.endpoints = [RawEndpoint(key: "DEV_BASE_URL", value: url, source: "classes.dex › BuildConfig", flavor: "DEV")]
        return i
    }

    @Test("S32 installed: pruebas apk -> Pruebas")
    func installedPruebas() {
        let t = DestinationScan.installedTarget(apk("http://192.168.1.84:8080/app-movil/"), profile: Self.profile32)
        #expect(t.destination?.id == "pruebas" && t.comparable)
    }

    @Test("S32 installed: local apk -> Local")
    func installedLocal() {
        let t = DestinationScan.installedTarget(apk("http://127.0.0.1:38082/app-movil/"), profile: Self.profile32)
        #expect(t.destination?.id == "local" && t.comparable)
    }

    @Test("S32 installed: other host = comparable, no destination")
    func installedOtherHost() {
        let t = DestinationScan.installedTarget(apk("http://10.0.0.9:9000/app-movil/"), profile: Self.profile32)
        #expect(t.destination == nil && t.comparable)
    }

    @Test("S32 installed: nothing inside = not comparable")
    func installedNothingInside() {
        let t = DestinationScan.installedTarget(ArtifactInspection(), profile: Self.profile32)
        #expect(t.destination == nil && !t.comparable)
    }

    // MARK: S33 «Esta Mac <IP actual>»

    static let local33 = Destination(id: "local", name: "Local", values: ["devServer": "127.0.0.1:38082"], confirmed: true)
    static let server33 = Destination(id: "pruebas", name: "Pruebas 192.168.1.84", values: ["devServer": "192.168.1.84:8080"], confirmed: true)
    static let stored33 = Destination(id: "esta-mac-192-168-1-93", name: "Esta Mac 192.168.1.93", values: ["devServer": "192.168.1.93:38082"], confirmed: true)
    static var twins: [Destination] {
        AndroidDestinationBuild.thisMacDestinations([local33, server33, stored33], lan: ["192.168.1.119", "192.168.1.185", "192.168.1.93"])
    }

    /// A device app whose twins were computed on load (`thisMac`), last used = one twin.
    private static var profile33: DestinationProfile {
        var s = ProjectDestinations(project: "/tmp/s33-app")
        s.confirmedAt = Date()
        s.destinations = [local33]
        s.lastUsed = "esta-mac-192-168-1-185"
        var p = DestinationProfile(root: "/tmp/s33-app", mode: .gradle, store: s)
        p.thisMac = twins
        return p
    }

    /// Twins are computed, never stored: since S41 that is the model itself (`DestinationProfile.thisMac`, outside the
    /// store) instead of a `dynamic` flag on the destination.
    @Test("S33 twins: one per LAN IP of the loopback destination, port kept, confirmed like it")
    func twinsPerIP() {
        let twins = Self.twins
        #expect(twins.map(\.name) == ["Esta Mac 192.168.1.119", "Esta Mac 192.168.1.185"]
                && twins.map { $0.values["devServer"] ?? "" } == ["192.168.1.119:38082", "192.168.1.185:38082"]
                && twins.allSatisfy(\.isConfirmed) && twins.map(\.id) == ["esta-mac-192-168-1-119", "esta-mac-192-168-1-185"],
                "\(twins.map { "\($0.id)=\($0.values)" })")
    }

    @Test("S33 twins: unconfirmed loopback -> unconfirmed twin")
    func twinUnconfirmed() {
        #expect(AndroidDestinationBuild.thisMacDestinations([Destination(id: "local", name: "Local", values: ["devServer": "localhost:38082"])], lan: ["192.168.1.185"])
            .map { "\($0.values["devServer"] ?? "")|\($0.isConfirmed)" } == ["192.168.1.185:38082|false"])
    }

    @Test("S33 twins: no loopback destination = none")
    func noLoopback() { #expect(AndroidDestinationBuild.thisMacDestinations([Self.server33], lan: ["192.168.1.185"]).isEmpty) }

    @Test("S33 choices: twin offered, last used first")
    func twinOffered() {
        let p = Self.profile33
        #expect(AndroidDestinationBuild.installChoices(p.destinations, store: p.store, configMatch: "local").map(\.id)
                == ["esta-mac-192-168-1-185", "local", "esta-mac-192-168-1-119"])
    }

    @Test("S33 store: twins never saved, last used kept")
    func twinsNeverSaved() throws {
        let scratch = ScratchFolder("s33-store")
        try DestinationStore.save(Self.profile33.store, folder: scratch.path)
        let back = DestinationStore.load("/tmp/s33-app", folder: scratch.path)
        #expect(back?.destinations.map(\.id) == ["local"] && back?.lastUsed == "esta-mac-192-168-1-185")
    }

    @Test("S33 lan: this Mac has at least one LAN IPv4, no VPN/loopback", .tags(.readsThisMac))
    func lanIPv4() {
        let l = HostNetwork.lanIPv4()
        #expect(!l.isEmpty && l.allSatisfy { !$0.hasPrefix("127.") && !$0.contains(":") }, "\(l)")
    }

    // MARK: S37 the device reaches the proxy

    @Test("S37 twin: device port mapped to the reverse target")
    func proxyPort() {
        let viaProxy = AndroidDestinationBuild.thisMacDestinations([Self.local33], lan: ["192.168.1.119"], portMap: [38082: 38182])
        #expect(viaProxy.map { $0.values["devServer"] ?? "" } == ["192.168.1.119:38182"])
    }

    @Test("S37 reverse list parse")
    func reverseList() {
        #expect(Adb.reverseMap("UsbFfs tcp:38082 tcp:38182\nUsbFfs tcp:8081 tcp:8081\n") == [38082: 38182, 8081: 8081])
    }

    @Test("S37 LAN listener: * or an IP yes, loopback no")
    func lanListener() {
        #expect(HostNetwork.listensOnLAN(lsof: "python3 1 dev 3u IPv4 0x1 0t0 TCP *:38182 (LISTEN)\n", port: 38182)
                && !HostNetwork.listensOnLAN(lsof: "python3 1 dev 3u IPv4 0x1 0t0 TCP 127.0.0.1:38182 (LISTEN)\n", port: 38182)
                && HostNetwork.listensOnLAN(lsof: "java 1 dev 55u IPv6 0x1 0t0 TCP [::]:38182 (LISTEN)\n", port: 38182))
    }

    // MARK: S35 what a device reaches

    @Test("S35 command: one job per safe target, unsafe dropped, waits")
    func reachCommand() {
        let cmd = DeviceReach.command(["192.168.1.185:38082", "127.0.0.1:38082", "bad;rm -rf /:1"])
        #expect(cmd.components(separatedBy: "toybox nc").count == 3 && !cmd.contains("rm -rf") && cmd.hasSuffix(" wait"), "\(cmd)")
    }

    @Test("S35 parse: answer = reachable, empty = not, noise ignored")
    func reachParse() {
        let reach = DeviceReach.parse("T 192.168.1.119:38082 HTTP/1.1 404\nT 192.168.1.185:38082 \nT 127.0.0.1:38082 HTTP/1.1 404\ngarbage\n")
        #expect(reach == ["192.168.1.119:38082": true, "192.168.1.185:38082": false, "127.0.0.1:38082": true])
    }

    // MARK: network_security_config

    private static func networkConfigRepo() -> ScratchFolder {
        let scratch = ScratchFolder("network-config")
        scratch.write("android/" + AndroidDestinationBuild.networkConfig,
                      "<network-security-config><domain-config><!-- <domain>10.9.9.9</domain> --><domain includeSubdomains=\"false\">192.168.1.84</domain></domain-config></network-security-config>")
        return scratch
    }

    @Test("android: IP present in network_security_config")
    func ipPresent() {
        let s = Self.networkConfigRepo()
        #expect(AndroidDestinationBuild.cleartextMissing(root: s.path + "/android", host: "192.168.1.84") == false)
    }

    @Test("android: IP only in a comment = missing")
    func ipInComment() {
        let s = Self.networkConfigRepo()
        #expect(AndroidDestinationBuild.cleartextMissing(root: s.path + "/android", host: "10.9.9.9") == true)
    }

    @Test("android: no config file = nothing to check")
    func noConfigFile() {
        let s = Self.networkConfigRepo()
        #expect(AndroidDestinationBuild.cleartextMissing(root: s.path, host: "1.2.3.4") == nil)
    }
}
