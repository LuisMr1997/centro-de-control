import Foundation

/// "Creado" vs "Actualizado": the last mtime the app saw per artifact path, kept in UserDefaults.
/// A path seen for the first time is Creado unless the file itself was rewritten after its birth (APFS birthtime).
nonisolated enum ArtifactHistory {
    struct Record: Hashable, Sendable {
        var mtime: Double
        var change: ArtifactChange
    }

    static let defaultsKey = "artifactHistory"
    private static let lock = NSLock()

    /// Pure rule (covered by `ArtifactsTests`).
    static func next(_ previous: Record?, mtime: Double, birth: Double?) -> Record {
        guard let previous else {
            let rewritten = birth.map { mtime - $0 > 2 } ?? false
            return Record(mtime: mtime, change: rewritten ? .updated : .created)
        }
        if abs(previous.mtime - mtime) < 0.5 { return previous }
        return Record(mtime: mtime, change: .updated)
    }

    /// Reads, advances and stores the record of `path`. Unknown stored shapes are ignored (migrate-safe).
    static func change(path: String, mtime: Date, birth: Date?, defaults: UserDefaults = .standard) -> ArtifactChange {
        lock.lock(); defer { lock.unlock() }
        var all = defaults.dictionary(forKey: defaultsKey) as? [String: [String: Any]] ?? [:]
        let old = all[path].flatMap { d -> Record? in
            guard let m = d["m"] as? Double, let s = (d["s"] as? String).flatMap(ArtifactChange.init(rawValue:)) else { return nil }
            return Record(mtime: m, change: s)
        }
        let new = next(old, mtime: mtime.timeIntervalSince1970, birth: birth?.timeIntervalSince1970)
        if new != old {
            all[path] = ["m": new.mtime, "s": new.change.rawValue]
            if all.count > 800 { all = all.filter { FileManager.default.fileExists(atPath: $0.key) } }
            defaults.set(all, forKey: defaultsKey)
        }
        return new.change
    }
}

/// One pass over a project: every provider's candidates, stat'ed, tracked and inspected (cached).
nonisolated enum ArtifactScan {
    nonisolated(unsafe) private static var firstPartyCache: [String: (Date, Set<String>)] = [:]
    private static let lock = NSLock()

    static func run(root: String, recipeIDs: [String] = [], defaults: UserDefaults = .standard) -> [BuildArtifact] {
        let providers = ArtifactProviders.detect(root: root, recipeIDs: recipeIDs)
        var seen = Set<String>()
        var out: [BuildArtifact] = []
        let firstParty = providers.contains { $0 is JavaArtifactProvider } ? firstPartyModules(root) : []
        for p in providers {
            for c in p.locate() where seen.insert(c.path).inserted {
                if let a = artifact(c, provider: p.name, firstParty: firstParty, defaults: defaults) { out.append(a) }
            }
        }
        return out.sorted { $0.modified > $1.modified }
    }

    /// A single file (an ERP deployed copy): same inspection, same created/updated tracking.
    static func file(_ path: String, module: String, firstParty: Set<String>, defaults: UserDefaults = .standard) -> BuildArtifact? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let c = ArtifactCandidate(path: path, kind: ArtifactKind.of(path: path, isDirectory: ArtifactProviders.isDir(path)), module: module)
        return artifact(c, provider: "deployed", firstParty: firstParty, defaults: defaults)
    }

    static func firstPartyModules(_ root: String) -> Set<String> {
        lock.lock()
        if let (at, names) = firstPartyCache[root], Date().timeIntervalSince(at) < 120 { lock.unlock(); return names }
        lock.unlock()
        let names = JavaArtifactProvider.firstPartyModules(root: root)
        lock.lock(); firstPartyCache[root] = (Date(), names); lock.unlock()
        return names
    }

    private static func artifact(_ c: ArtifactCandidate, provider: String, firstParty: Set<String>, defaults: UserDefaults) -> BuildArtifact? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: c.path) else { return nil }
        let mtime = c.modified ?? (attrs[.modificationDate] as? Date) ?? .distantPast
        let size = c.size ?? (attrs[.size] as? NSNumber)?.int64Value ?? 0
        // a folder's birth says nothing about its files: track it by its newest file only
        let birth = c.kind == .bundle ? nil : attrs[.creationDate] as? Date
        let change = ArtifactHistory.change(path: c.path, mtime: mtime, birth: birth, defaults: defaults)
        let inspection = ArtifactInspector.inspect(path: c.path, kind: c.kind, mtime: mtime, size: size, firstParty: firstParty)
        return BuildArtifact(path: c.path, kind: c.kind, size: size, modified: mtime, change: change, module: c.module,
                             provider: provider, inspection: inspection)
    }
}
