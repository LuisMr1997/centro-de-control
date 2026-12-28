import Foundation
import CryptoKit

/// «Compilar para…» of a native Android app (S28): Gradle with `-P<key>=<value>` for the keys bound in
/// gradle.properties (the file is never edited), the apk copied to a folder per destination with a manifest.
nonisolated enum AndroidDestinationBuild {
    enum Variant: String, CaseIterable, Identifiable, Sendable {
        case debug, release
        var id: String { rawValue }
        var task: String { self == .debug ? ":app:assembleDebug" : ":app:assembleRelease" }
        var label: String { self == .debug ? "Debug" : "Release" }
    }

    struct Manifest: Codable, Hashable, Sendable {
        struct APK: Codable, Hashable, Sendable {
            let archivo: String
            let bytes: Int
            let sha256: String
        }
        let destino: String
        let nombre: String
        let creado: String
        let variante: String
        let valores: [String: String]
        let apks: [APK]
    }

    /// `-PDEV_SERVER_IP=192.168.1.84 -PDEV_SERVER_PORT=8080`: only keys of gradle.properties.
    static func flags(_ changes: [ConfigWriter.Change]) -> [String] {
        changes.filter { ConfigSource.format(of: $0.file) == .gradle && !$0.secret }.map { "-P\($0.key)=\($0.value)" }
    }

    static func command(root: String, legacy: Bool, flags: [String], variant: Variant) -> String {
        gradle(root: root, legacy: legacy, flags: flags) + " " + variant.task
    }

    /// S31: «Compilar e instalar» of the pocket panel for a destination: same Gradle base and -P flags as
    /// [command], task `:app:installDebug`.
    static func installCommand(root: String, legacy: Bool, flags: [String]) -> String {
        gradle(root: root, legacy: legacy, flags: flags) + " :app:installDebug"
    }

    /// S33: for a device on the network, a twin of every destination that points to this Mac's loopback
    /// (127.0.0.1 / localhost) with this Mac's current LAN IP instead. Not stored: the IP changes with the network.
    /// - portMap: device port -> this Mac's port (adb reverse), applied only for ports that listen on the LAN (S37).
    static func thisMacDestinations(_ list: [Destination], lan: [String], portMap: [Int: Int] = [:]) -> [Destination] {
        let loopback: Set<String> = ["127.0.0.1", "localhost"]
        let sources = list.filter { $0.value(.devServer, part: .host).map { loopback.contains($0.lowercased()) } == true }
        // hosts some destination already points to (a stored «Esta Mac 192.168.1.93» is not duplicated)
        let taken = Set(list.compactMap { $0.value(.devServer, part: .host) })
        var out: [Destination] = []
        for src in sources {
            for ip in lan where !taken.contains(ip) {
                var d = src
                d.values = src.values.mapValues { v in
                    var s = v
                    for h in loopback { s = s.replacingOccurrences(of: h, with: ip) }
                    // S37: the port the device reaches through adb reverse (e.g. the request proxy) when it is on the LAN
                    for (device, mac) in portMap where device != mac { s = s.replacingOccurrences(of: "\(ip):\(device)", with: "\(ip):\(mac)") }
                    return s
                }
                let suffix = sources.count > 1 ? " (\(src.name))" : ""
                d.id = Destination.slug("esta-mac-\(ip)" + (sources.count > 1 ? "-\(src.id)" : ""))
                d.name = "Esta Mac \(ip)" + suffix
                d.origin = String(localized: "IP actual de esta Mac (desde «\(src.name)»)")
                d.environment = nil
                d.files = nil
                d.note = nil
                out.append(d)
            }
        }
        return out
    }

    /// S31: destinations the pocket panel offers to build and install for: confirmed ones, the last used first,
    /// then the one the code points to, then the rest in their order. Empty = setup not confirmed (build as the code is).
    /// - destinations: the profile's list (stored + «Esta Mac» twins); `store` says whether the setup is confirmed
    ///   and which one was used last.
    static func installChoices(_ destinations: [Destination], store: ProjectDestinations, configMatch: String?) -> [Destination] {
        guard store.isConfirmed else { return [] }
        let confirmed = destinations.filter(\.isConfirmed)
        let first = [store.lastUsed, configMatch].compactMap { id in confirmed.first { $0.id == id } }
        var seen = Set<String>()
        return (first + confirmed).filter { seen.insert($0.id).inserted }
    }

    /// S46: what «Ejecutar» does on the selected device.
    enum RunAction: Equatable {
        /// The installed apk already points to the run destination (or none was picked).
        case open
        /// Not installed: build for the run destination (nil = as the code is), install and open.
        case install(Destination?)
        /// Installed for another destination: needs the user's confirmation, then build, install and open.
        case switchTo(Destination)
    }

    /// S46: destination picked in «Apunta a» for a device app (stored as `lastUsed`); nil = as the code is.
    static func runDestination(_ destinations: [Destination], store: ProjectDestinations) -> Destination? {
        guard store.isConfirmed, let id = store.lastUsed else { return nil }
        return destinations.first { $0.id == id && $0.isConfirmed }
    }

    /// S46: installedFor = destination read from the installed apk (nil = unknown or values of its own).
    static func runAction(run: Destination?, installed: Bool, installedFor: Destination?) -> RunAction {
        guard installed else { return .install(run) }
        guard let run, run.id != installedFor?.id else { return .open }
        return .switchTo(run)
    }

    /// Gradle with the legacy init script when needed and the destination's -P flags.
    private static func gradle(root: String, legacy: Bool, flags: [String]) -> String {
        var cmd = #"bash gradlew -Dorg.gradle.java.home="$JAVA_HOME""#
        let initScript = (root as NSString).appendingPathComponent("../../docs/tools/init-repos.gradle")
        if legacy && FileManager.default.fileExists(atPath: initScript) {
            cmd += #" -I ../../docs/tools/init-repos.gradle -Pandroid.aapt2FromMavenOverride="$ANDROID_HOME/build-tools/34.0.0/aapt2""#
        }
        for f in flags { cmd += " " + ProcessManager.q(f) }
        return cmd
    }

    static let networkConfig = "app/src/main/res/xml/network_security_config.xml"

    /// The host is plain HTTP and the app's network_security_config does not allow cleartext to it: the apk would
    /// build but every call would fail. nil = no such file (nothing to check).
    static func cleartextMissing(root: String, host: String) -> Bool? {
        guard let xml = try? String(contentsOfFile: root + "/" + networkConfig, encoding: .utf8) else { return nil }
        let clean = xml.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        return clean.range(of: ">\\s*\(NSRegularExpression.escapedPattern(for: host))\\s*</domain>", options: .regularExpression) == nil
    }

    static func outputs(root: String, variant: Variant) -> [String] {
        let dir = root + "/app/build/outputs/apk/" + variant.rawValue
        return ArtifactProviders.children(dir).filter { $0.hasSuffix(".apk") }.map { dir + "/" + $0 }
    }

    /// Copies the variant's apks (and output-metadata.json, which the inspector reads) to
    /// compilados/<project>/<destino>/ and writes its manifest. Returns the copied apks.
    static func collect(root: String, variant: Variant, destination: Destination, into folder: String) throws -> [String] {
        let fm = FileManager.default
        let target = folder + "/" + destination.id
        let apks = outputs(root: root, variant: variant)
        guard !apks.isEmpty else { return [] }
        if fm.fileExists(atPath: target) {
            for old in ArtifactProviders.children(target) { try? fm.removeItem(atPath: target + "/" + old) }
        }
        try fm.createDirectory(atPath: target, withIntermediateDirectories: true)
        var list: [Manifest.APK] = []
        var copied: [String] = []
        for apk in apks {
            let dest = target + "/" + (apk as NSString).lastPathComponent
            try fm.copyItem(atPath: apk, toPath: dest)
            let data = fm.contents(atPath: dest) ?? Data()
            list.append(Manifest.APK(archivo: (apk as NSString).lastPathComponent, bytes: data.count,
                                     sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()))
            copied.append(dest)
        }
        let meta = (apks[0] as NSString).deletingLastPathComponent + "/output-metadata.json"
        if fm.fileExists(atPath: meta) { try? fm.copyItem(atPath: meta, toPath: target + "/output-metadata.json") }
        let manifest = Manifest(destino: destination.id, nombre: destination.name, creado: ISO8601DateFormatter().string(from: Date()),
                                variante: variant.rawValue, valores: destination.values, apks: list)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(manifest).write(to: URL(fileURLWithPath: target + "/manifest.json"))
        return copied
    }

    /// Every destination folder with a manifest: (folder, manifest).
    static func manifests(in folder: String) -> [(folder: String, manifest: Manifest)] {
        ArtifactProviders.children(folder).compactMap { d in
            let dir = folder + "/" + d
            guard let data = FileManager.default.contents(atPath: dir + "/manifest.json"),
                  let m = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
            return (dir, m)
        }
    }
}
