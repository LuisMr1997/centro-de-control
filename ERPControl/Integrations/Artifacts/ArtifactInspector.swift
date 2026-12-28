import Foundation
import CryptoKit

/// Reads what an artifact points to from INSIDE it. Off the main thread; results cached by path + mtime + size,
/// so polling a folder only re-reads an artifact after it was rebuilt.
nonisolated enum ArtifactInspector {
    /// Per-archive and per-entry bounds: big configs or bundles are skipped rather than slowing the poll.
    static let maxEntryBytes = 512 * 1024
    static let maxConfigEntries = 80
    static let maxNestedJars = 16
    static let maxNestedJarBytes = 40 * 1024 * 1024
    static let maxBundleBytes = 24 * 1024 * 1024
    static let maxDexBytes = 96 * 1024 * 1024

    private struct Key: Hashable { let path: String; let mtime: Double; let size: Int64 }
    nonisolated(unsafe) private static var cache: [Key: ArtifactInspection] = [:]
    private static let lock = NSLock()

    static func inspect(path: String, kind: ArtifactKind, mtime: Date, size: Int64, firstParty: Set<String>) -> ArtifactInspection {
        let key = Key(path: path, mtime: mtime.timeIntervalSince1970, size: size)
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        var result: ArtifactInspection
        switch kind {
        case .war, .ear, .jar: result = java(path, firstParty: firstParty)
        case .apk, .aab: result = android(path)
        case .bundle: result = bundle(path)
        case .binary: result = ArtifactInspection()
        }
        result.facts.configDigest = digest(result)
        lock.lock()
        cache = cache.filter { $0.key.path != path }
        cache[key] = result
        lock.unlock()
        return result
    }

    static func digest(_ i: ArtifactInspection) -> String {
        let text = (i.endpoints.map { "\($0.key)=\($0.value)" } + i.facts.switches.map { "\($0.key)=\($0.value)" }).sorted().joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Java (war / ear / jar)

    static func java(_ archive: String, firstParty: Set<String>) -> ArtifactInspection {
        var out = ArtifactInspection()
        let entries = ArchiveReader.list(archive)
        guard !entries.isEmpty else { out.note = String(localized: "no se pudo leer el archivo"); return out }
        let dir = ArchiveReader.scratchDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let names = Set(entries.map(\.name))
        out.facts.mavenArtifact = entries.lazy.map(\.name).first { $0.hasPrefix("META-INF/maven/") && $0.hasSuffix("/pom.properties") }
            .map { $0.split(separator: "/").dropFirst(2).first.map(String.init) ?? "" }
        if names.contains("WEB-INF/jboss-web.xml"), let xml = ArchiveReader.text(archive, "WEB-INF/jboss-web.xml") {
            out.facts.contextRoot = tag("context-root", in: xml)
        } else if names.contains("META-INF/context.xml"), let xml = ArchiveReader.text(archive, "META-INF/context.xml"),
                  let path = attribute("path", in: xml) {
            out.facts.contextRoot = path
        }
        read(archive: archive, label: nil, entries: entries, into: &out, dir: dir + "/root")
        // first-party libraries inside (data-5.1.jar…) carry the config of the modules they come from
        let nested = entries.filter { e in
            e.name.hasSuffix(".jar") && (e.name.hasPrefix("WEB-INF/lib/") || e.name.hasPrefix("BOOT-INF/lib/") || e.name.hasPrefix("lib/"))
                && e.size <= maxNestedJarBytes && firstParty.contains(moduleName(ofJar: e.name))
        }.prefix(maxNestedJars)
        let jars = ArchiveReader.extract(archive, entries: nested.map(\.name), to: dir + "/nested")
        for e in nested {
            guard let file = jars[e.name] else { continue }
            let jarEntries = ArchiveReader.list(file)
            let before = out.endpoints.count + out.facts.switches.count
            read(archive: file, label: (e.name as NSString).lastPathComponent, entries: jarEntries, into: &out,
                 dir: dir + "/n-" + (e.name as NSString).lastPathComponent)
            if out.endpoints.count + out.facts.switches.count > before { out.nested.append((e.name as NSString).lastPathComponent) }
        }
        out.endpoints = dedupe(out.endpoints)
        return out
    }

    /// "WEB-INF/lib/data-5.1.jar" -> "data"
    static func moduleName(ofJar entry: String) -> String {
        let base = ((entry as NSString).lastPathComponent as NSString).deletingPathExtension
        return base.replacingOccurrences(of: #"-\d[\w.\-]*$"#, with: "", options: .regularExpression)
    }

    private static func read(archive: String, label: String?, entries: [ArchiveReader.Entry], into out: inout ArtifactInspection, dir: String) {
        let configs = entries.filter { $0.size <= maxEntryBytes && ConfigText.isConfigCandidate($0.name) }.map(\.name)
        let xmls = entries.filter { e in
            e.size <= maxEntryBytes && e.name.hasSuffix(".xml") && !e.name.hasPrefix("META-INF/maven/") && !e.name.hasPrefix("META-INF/resources/")
                && !e.name.lowercased().contains("log4j") && !e.name.lowercased().contains("logback")
        }.map(\.name).prefix(60)
        let files = ArchiveReader.extract(archive, entries: Array(configs.prefix(maxConfigEntries)) + Array(xmls), to: dir)
        var order: [String] = []
        for x in xmls {
            guard let p = files[x], let t = try? String(contentsOfFile: p, encoding: .utf8) else { continue }
            for name in ConfigText.referencedProperties(xml: t) where !order.contains(name) { order.append(name) }
        }
        // unreferenced files first, then in the XML's load order, so a later file's value wins below
        let rank = { (f: String) in order.firstIndex(of: (f as NSString).lastPathComponent) ?? -1 }
        let active = ConfigText.activeConfigs(Array(configs.prefix(maxConfigEntries)), referenced: Set(order)).sorted { rank($0) < rank($1) }
        var found: [RawEndpoint] = []
        defer {
            var last: [String: Int] = [:]
            for (i, e) in found.enumerated() { last[e.key] = i }
            out.endpoints += found.enumerated().filter { last[$0.element.key] == $0.offset }.map(\.element)
        }
        for entry in active {
            guard let p = files[entry], let text = (try? String(contentsOfFile: p, encoding: .utf8)) ?? (try? String(contentsOfFile: p, encoding: .isoLatin1)) else { continue }
            out.facts.scanned += 1
            let source = [label, entry].compactMap { $0 }.joined(separator: " › ")
            for (k, v) in ConfigText.pairs(file: entry, text: text) {
                if ConfigText.switchKeys.contains(k.lowercased()), !v.isEmpty, out.facts.switches[k] == nil { out.facts.switches[k] = v }
                if let e = ConfigText.endpoint(key: k, value: v, source: source) { found.append(e) }
            }
        }
    }

    private static func dedupe(_ list: [RawEndpoint]) -> [RawEndpoint] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.key + "=" + $0.value).inserted }
    }

    static func tag(_ name: String, in xml: String) -> String? {
        guard let r = xml.range(of: "<\(name)>\\s*([^<]+?)\\s*</\(name)>", options: .regularExpression) else { return nil }
        return String(xml[r]).replacingOccurrences(of: "</?\(name)>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func attribute(_ name: String, in xml: String) -> String? {
        guard let r = xml.range(of: "\\b\(name)\\s*=\\s*\"([^\"]*)\"", options: .regularExpression) else { return nil }
        return String(xml[r]).split(separator: "\"").dropFirst().first.map(String.init)
    }

    // MARK: Android (apk / aab)

    static func android(_ archive: String) -> ArtifactInspection {
        var out = ArtifactInspection()
        // AGP writes output-metadata.json next to every apk: id, version, variant
        let meta = ((archive as NSString).deletingLastPathComponent as NSString).appendingPathComponent("output-metadata.json")
        if let data = FileManager.default.contents(atPath: meta),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            out.facts.applicationId = json["applicationId"] as? String
            out.facts.buildType = json["variantName"] as? String
            let file = (archive as NSString).lastPathComponent
            let elements = json["elements"] as? [[String: Any]] ?? []
            if let el = elements.first(where: { ($0["outputFile"] as? String) == file }) ?? elements.first {
                out.facts.versionName = el["versionName"] as? String
                out.facts.versionCode = (el["versionCode"] as? Int).map(String.init)
            }
        }
        let entries = ArchiveReader.list(archive)
        let dexes = entries.filter { e in
            let n = e.name; return n.hasSuffix(".dex") && (n.hasPrefix("classes") || n.hasPrefix("base/dex/classes"))
        }
        var budget = maxDexBytes
        let picked = dexes.filter { e in budget -= e.size; return budget >= 0 }.map(\.name)
        let dir = ArchiveReader.scratchDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let files = ArchiveReader.extract(archive, entries: picked, to: dir)
        var constants: [DexReader.Constant] = []
        var exact = false
        var urls: [String] = []
        for name in picked {
            guard let p = files[name], let data = FileManager.default.contents(atPath: p) else { continue }
            out.facts.scanned += 1
            // the app's own BuildConfig wins over a library's, whichever dex holds it
            if !exact, let c = DexReader.buildConfig(data, package: out.facts.applicationId), !c.constants.isEmpty,
               c.exact || constants.count < c.constants.count {
                constants = c.constants
                exact = c.exact
            }
            if urls.count < 200 { urls += DexReader.urlStrings(data, limit: 200 - urls.count) }
        }
        let source = "BuildConfig"
        for c in constants {
            switch c.name {
            case "VERSION_NAME": out.facts.versionName = out.facts.versionName ?? c.value
            case "VERSION_CODE": out.facts.versionCode = out.facts.versionCode ?? c.value
            case "APPLICATION_ID", "LIBRARY_PACKAGE_NAME": out.facts.applicationId = out.facts.applicationId ?? c.value
            case "BUILD_TYPE": out.facts.buildType = c.value
            case "DEBUG": break   // Boolean.parseBoolean(...) in <clinit>: the static value is only a default
            default:
                if let e = ConfigText.endpoint(key: c.name, value: c.value, source: source) { out.endpoints.append(e) }
            }
        }
        if out.endpoints.isEmpty {
            // no BuildConfig URLs: the app's own strings, minus libraries' documentation links
            for u in Set(urls).sorted() {
                guard let e = Endpoint.parse(u), !ConfigText.isSchemaHost(e.host),
                      !(EndpointClassifier.isLoopback(e.host) && e.port == nil) else { continue }
                out.endpoints.append(RawEndpoint(key: "dex", value: ConfigText.mask(u), source: "classes.dex"))
            }
        }
        out.endpoints = dedupe(out.endpoints)
        return out
    }

    // MARK: Web bundles (dist/, build/, .next/, out/…)

    static func bundle(_ dir: String) -> ArtifactInspection {
        var out = ArtifactInspection()
        let env = envValues(projectOf: dir)
        var found: [String: RawEndpoint] = [:]
        var budget = maxBundleBytes
        let fm = FileManager.default
        // what the browser downloads first (Next: .next/static), then the server chunks, within the byte budget
        let start = fm.fileExists(atPath: dir + "/static") && fm.fileExists(atPath: dir + "/BUILD_ID") ? [dir + "/static", dir + "/server"] : [dir]
        let skip: Set<String> = ["cache", "node_modules", "trace", "types"]
        for base in start where budget > 0 {
            guard let walker = fm.enumerator(at: URL(fileURLWithPath: base), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            guard let re = try? NSRegularExpression(pattern: #"(?:https?|wss?)://[A-Za-z0-9._~%\-]+(?::\d{1,5})?(?:/[A-Za-z0-9._~%/\-]*)?"#) else { return out }
            for case let url as URL in walker {
                if skip.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
                let ext = url.pathExtension.lowercased()
                guard ["js", "mjs", "cjs", "html", "json"].contains(ext), !url.lastPathComponent.hasSuffix(".map"),
                      let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4 * 1024 * 1024 else { continue }
                budget -= size
                if budget < 0 { out.note = String(localized: "bundle grande: revisado en parte"); break }
                guard let data = fm.contents(atPath: url.path) else { continue }
                out.facts.scanned += 1
                let text = String(decoding: data, as: UTF8.self)
                for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let r = Range(m.range, in: text) else { continue }
                    let u = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: "./"))
                    guard let e = Endpoint.parse(u), !ConfigText.isSchemaHost(e.host), e.host.contains(".") || EndpointClassifier.isLoopback(e.host),
                          !(EndpointClassifier.isLoopback(e.host) && e.port == nil), e.host.rangeOfCharacter(from: .letters) != nil || e.host.split(separator: ".").count == 4 else { continue }
                    let origin = "\(e.scheme ?? "")://\(e.hostPort)"
                    // a URL the project's .env declares keeps its name and declared value
                    let declared = env.first { $0.key != "NODE_ENV" && (u.hasPrefix($0.value) || $0.value.hasPrefix(origin)) }
                    guard declared != nil || looksLikeService(u, e) else { continue }
                    let key = declared?.key ?? "bundle"
                    let value = declared?.value ?? (u.count > 120 ? origin : u)
                    let rel = url.path.replacingOccurrences(of: dir + "/", with: "")
                    if found[origin] == nil || (found[origin]?.key == "bundle" && key != "bundle") {
                        found[origin] = RawEndpoint(key: key, value: ConfigText.mask(value), source: rel, flavor: ConfigText.flavor(of: key))
                    }
                    if found.count > 40 { break }
                }
            }
        }
        // what the project's .env declares first, then the rest of the bundle
        out.endpoints = found.values.sorted { a, b in
            if (a.key == "bundle") != (b.key == "bundle") { return a.key != "bundle" }
            return a.value < b.value
        }.prefix(12).map { $0 }
        if let env = env["NODE_ENV"] { out.facts.switches["NODE_ENV"] = env }
        return out
    }

    /// A URL in built code is an endpoint only when it looks like one: this Mac / internal network, an explicit
    /// port, or an API-ish host or path. Links (social, docs, images) and placeholder domains are not.
    static func looksLikeService(_ url: String, _ e: Endpoint) -> Bool {
        let host = e.host
        let labels = host.split(separator: ".").map(String.init)
        guard let tld = labels.last, labels.count == 4 || (tld.count >= 2 && tld.count <= 6 && tld.allSatisfy(\.isLetter)) || EndpointClassifier.isLoopback(host) else { return false }
        if EndpointClassifier.isLoopback(host) || EndpointClassifier.isPrivate(host) { return true }
        let placeholders = ["brand", "marca", "ejemplo", "example", "tudominio", "yourdomain", "domain", "dominio", "foo", "bar", "test", "sitio", "website", "mysite"]
        if labels.count >= 2, placeholders.contains(labels[labels.count - 2]) { return false }
        let links = ["youtube.com", "youtu.be", "whatsapp.com", "wa.me", "facebook.com", "instagram.com", "twitter.com", "x.com",
                     "linkedin.com", "tiktok.com", "pinterest.com", "huggingface.co", "wikipedia.org", "apple.com", "maps.google.com"]
        if links.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return false }
        let path = e.path.lowercased()
        if path.contains("/docs") || path.contains("/guide") || path.contains("/blog") { return false }
        if e.port != nil || e.scheme == "ws" || e.scheme == "wss" { return true }
        let first = labels.first ?? ""
        if ["api", "apis", "backend", "gateway", "gw", "ws", "socket", "graphql", "auth", "sso", "services", "service", "rest"].contains(first)
            || first.hasPrefix("api") { return true }
        return path.range(of: #"/(api|graphql|rest|v\d+|services?|ws|erp-[a-z]+|auth|oauth)(/|$)"#, options: .regularExpression) != nil
    }

    /// URL values of the .env files of the project that built the bundle (dir's parent).
    static func envValues(projectOf dir: String) -> [String: String] {
        let root = (dir as NSString).deletingLastPathComponent
        var out: [String: String] = [:]
        for f in [".env", ".env.local", ".env.production", ".env.production.local"] {
            guard let text = try? String(contentsOfFile: root + "/" + f, encoding: .utf8) else { continue }
            for (k, v) in ConfigText.properties(text) where ConfigText.looksLikeURL(v) || k == "NODE_ENV" { out[k] = v }
        }
        return out
    }
}
