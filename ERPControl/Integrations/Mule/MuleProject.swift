import Foundation

/// S49: a Mule 3 application (Anypoint Studio project): `mule-project.xml` + a pom that builds against Mule 3.x.
nonisolated struct MuleProject: Equatable, Sendable {
    let dir: String
    /// Mule runtime version the pom builds against ("3.9.0").
    let version: String
    /// Folder name of the exploded app inside the runtime's `apps/`.
    let appName: String

    static func detect(_ dir: String) -> MuleProject? {
        let fm = FileManager.default
        // Mule 4 apps carry mule-artifact.json (and may still name 3.x plugins/connectors): never Mule 3
        guard fm.fileExists(atPath: dir + "/mule-project.xml"), !fm.fileExists(atPath: dir + "/mule-artifact.json"),
              let pom = RecipeEngine.readText(dir + "/pom.xml") else { return nil }
        let studio = RecipeEngine.readText(dir + "/mule-project.xml") ?? ""
        guard let version = muleVersion(pom: pom, studio: studio), version.hasPrefix("3.") else { return nil }
        let folder = (dir as NSString).lastPathComponent
        return MuleProject(dir: dir, version: version, appName: safeName(first(#"<name>\s*([^<]+?)\s*</name>"#, in: studio)) ?? safeName(folder) ?? "app")
    }

    /// The runtime the app is built for: `<mule.version>` of the pom, else the Studio `runtimeId`
    /// (`org.mule.tooling.server.3.9.0`). Plugin and connector versions say nothing about the runtime.
    static func muleVersion(pom: String, studio: String) -> String? {
        first(#"<mule\.version>\s*([0-9]+\.[0-9]+\.[0-9]+)[^<]*</mule\.version>"#, in: pom)
            ?? first(#"runtimeId="org\.mule\.tooling\.server\.([0-9]+\.[0-9]+\.[0-9]+)"#, in: studio)
    }

    /// A folder name inside apps/: only letters, digits and `-_.`, never starting with a dot (`..`, `.`, hidden).
    static func safeName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let mapped = raw.map { $0.isLetter || $0.isNumber || "-_.".contains($0) ? String($0) : "-" }.joined()
        let name = String(mapped.drop { $0 == "." || $0 == "-" })
        return name.isEmpty ? nil : name
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}

/// The official Mule CE standalone runtimes, kept in the app's support folder (never inside a repo), and one Mule home
/// per project (Mule 3 reads apps/, domains/ and lib/ only from `mule.home`; `-Dmule.base` is ignored by 3.9).
nonisolated enum MuleRuntime {
    static let support = NSString(string: "~/Library/Application Support/Centro de Control").expandingTildeInPath

    /// The unpacked distribution, shared by every project on that version.
    static func home(_ version: String, support: String = support) -> String {
        support + "/runtimes/mule-standalone-" + version
    }

    /// This project's own Mule home: apps/, domains/, conf/ and logs/ of its own, lib/ linked to the shared runtime.
    static func instance(for dir: String, support: String = support) -> String {
        support + "/mule/" + (ProcessManager.dir(for: dir) as NSString).lastPathComponent
    }

    /// MuleSoft's public release repository (the CE distribution, with its .sha1 next to it).
    static func downloadURL(_ version: String) -> String {
        "https://repository.mulesoft.org/nexus/content/repositories/releases/org/mule/distributions/mule-standalone/\(version)/mule-standalone-\(version).tar.gz"
    }

    static func isInstalled(_ version: String, support: String = support) -> Bool {
        FileManager.default.fileExists(atPath: home(version, support: support) + "/lib/boot/mule-module-reboot-\(version).jar")
    }

    /// Download, SHA-1 check against the repository's checksum, unpack into a temp folder, then move into place (a cut
    /// download never leaves a half runtime behind).
    static func installCommand(_ version: String, support: String = support, url: String? = nil) -> String {
        let q = ProcessManager.q
        let url = url ?? downloadURL(version), dest = home(version, support: support), runtimes = support + "/runtimes"
        return "set -e; mkdir -p \(q(runtimes)); T=$(mktemp -d \(q(runtimes + "/.descarga-XXXXXX"))); trap 'rm -rf \"$T\"' EXIT; "
            + "echo 'Descargando Mule \(version) CE (unos 160 MB): \(url)'; "
            + "curl -fsSL --retry 2 -o \"$T/mule.tgz\" \(q(url)); "
            + "want=$(curl -fsSL \(q(url + ".sha1")) | cut -c1-40); got=$(shasum -a 1 \"$T/mule.tgz\" | cut -c1-40); "
            + "if [ \"$want\" != \"$got\" ]; then echo \"SHA-1 no coincide ($got, esperado $want)\"; rm -rf \"$T\"; exit 1; fi; "
            + "tar xzf \"$T/mule.tgz\" -C \"$T\"; rm -rf \(q(dest)); mv \"$T/mule-standalone-\(version)\" \(q(dest)); rm -rf \"$T\"; "
            + "echo 'Mule \(version) listo en \(dest.replacingOccurrences(of: NSHomeDirectory(), with: "~"))'"
    }
}
