import Foundation

/// A file or folder a provider found; the scan stats it, tracks created/updated and inspects it.
nonisolated struct ArtifactCandidate: Hashable, Sendable {
    let path: String
    let kind: ArtifactKind
    /// Producing module relative to the repo ("backend", "app", ".").
    let module: String
    /// Folders: newest file inside and total size (files: nil, the scan stats them).
    var modified: Date? = nil
    var size: Int64? = nil
}

/// Where a stack leaves its build outputs. One provider per stack, chosen per project, as the task providers.
nonisolated protocol ArtifactProvider: Sendable {
    var name: String { get }
    func locate() -> [ArtifactCandidate]
}

nonisolated enum ArtifactProviders {
    static func detect(root: String, recipeIDs: [String] = []) -> [any ArtifactProvider] {
        var out: [any ArtifactProvider] = []
        let java = JavaArtifactProvider(root: root)
        if java.applies { out.append(java) }
        out.append(AndroidArtifactProvider(root: root))
        let web = WebArtifactProvider(root: root)
        if !web.projectDirs.isEmpty { out.append(web) }
        let ids = recipeIDs.isEmpty ? [RecipeCatalog.shared.match(root)?.id].compactMap { $0 } : recipeIDs
        for id in ids {
            if let r = RecipeCatalog.shared.recipe(id), let globs = r.artifacts, !globs.isEmpty {
                out.append(RecipeArtifactProvider(root: root, recipe: r.name, globs: globs))
            }
        }
        return out
    }

    // MARK: Shared file helpers

    static func isDir(_ p: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }

    static func children(_ p: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: p)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    static func relative(_ path: String, to root: String) -> String {
        path == root ? "." : path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }

    /// Newest mtime and total size of a folder, bounded so a huge .next does not stall the poll.
    static func folderStats(_ dir: String, limit: Int = 6000) -> (Date, Int64)? {
        guard let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: dir),
                                                          includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
                                                          options: [.skipsPackageDescendants]) else { return nil }
        var newest = Date.distantPast, total: Int64 = 0, n = 0
        for case let url as URL in walker {
            if url.lastPathComponent == "cache" || url.lastPathComponent == "node_modules" { walker.skipDescendants(); continue }
            guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            if let m = v.contentModificationDate, m > newest { newest = m }
            total += Int64(v.fileSize ?? 0)
            n += 1
            if n >= limit { break }
        }
        return n == 0 ? nil : (newest, total)
    }

    /// `a/*/b/**/*.apk`-style globs relative to root (`**` = any depth up to 4), files and folders.
    static func glob(_ pattern: String, root: String) -> [String] {
        var current = [root]
        let parts = pattern.split(separator: "/").map(String.init)
        for (i, part) in parts.enumerated() {
            var next: [String] = []
            for base in current {
                if part == "**" {
                    var level = [base]
                    next.append(base)
                    for _ in 0..<4 {
                        level = level.flatMap { b in children(b).map { b + "/" + $0 }.filter(isDir) }
                        next += level
                    }
                } else if part.contains("*") || part.contains("?") || part.contains("[") {
                    next += children(base).filter { fnmatch(part, $0, 0) == 0 }.map { base + "/" + $0 }
                } else {
                    let p = base + "/" + part
                    if FileManager.default.fileExists(atPath: p) { next.append(p) }
                }
            }
            // intermediate parts must be folders
            current = i == parts.count - 1 ? next : next.filter(isDir)
            if current.count > 500 { current = Array(current.prefix(500)) }
        }
        return Array(Set(current)).sorted()
    }
}

// MARK: Java: Maven target/ and Gradle build/libs/

nonisolated struct JavaArtifactProvider: ArtifactProvider {
    let root: String
    var name: String { "Java" }

    private static let buildFiles = ["pom.xml", "build.gradle", "build.gradle.kts"]

    var applies: Bool { !modules.isEmpty }

    /// Folders with a build file: the root and modules up to two levels down.
    var modules: [String] {
        var out: [String] = []
        func isModule(_ d: String) -> Bool { Self.buildFiles.contains { FileManager.default.fileExists(atPath: d + "/" + $0) } }
        if isModule(root) { out.append(root) }
        for c in ArtifactProviders.children(root) where !["node_modules", "src", "target", "build", "docs", "docs_lm"].contains(c) {
            let d = root + "/" + c
            guard ArtifactProviders.isDir(d) else { continue }
            if isModule(d) { out.append(d) }
            for g in ArtifactProviders.children(d) where !["node_modules", "src", "target", "build"].contains(g) {
                let dd = d + "/" + g
                if ArtifactProviders.isDir(dd), isModule(dd) { out.append(dd) }
            }
        }
        return out
    }

    /// Module names of this repo and of its sibling Java repos: nested jars with those names are first-party.
    static func firstPartyModules(root: String) -> Set<String> {
        let parent = (root as NSString).deletingLastPathComponent
        var names = Set<String>()
        for repo in [root] + ArtifactProviders.children(parent).map({ parent + "/" + $0 }).filter({ $0 != root }) {
            let p = JavaArtifactProvider(root: repo)
            guard repo == root || buildFiles.contains(where: { FileManager.default.fileExists(atPath: repo + "/" + $0) }) else { continue }
            for m in p.modules { names.insert((m as NSString).lastPathComponent) }
        }
        return names
    }

    func locate() -> [ArtifactCandidate] {
        var wars: [ArtifactCandidate] = [], jars: [ArtifactCandidate] = []
        for m in modules {
            for out in [m + "/target", m + "/build/libs"] where ArtifactProviders.isDir(out) {
                for f in ArtifactProviders.children(out) {
                    let lower = f.lowercased()
                    guard lower.hasSuffix(".war") || lower.hasSuffix(".ear") || lower.hasSuffix(".jar") else { continue }
                    if ["-sources.jar", "-javadoc.jar", "-tests.jar", "-test-sources.jar", "-plain.jar"].contains(where: { lower.hasSuffix($0) })
                        || lower.hasPrefix("original-") { continue }
                    let c = ArtifactCandidate(path: out + "/" + f, kind: ArtifactKind.of(path: f, isDirectory: false),
                                              module: ArtifactProviders.relative(m, to: root))
                    if c.kind == .jar { jars.append(c) } else { wars.append(c) }
                }
            }
        }
        // in a repo that ships wars, module jars are the libraries those wars carry: not deliverables
        return wars.isEmpty ? Array(jars.prefix(12)) : wars
    }
}

// MARK: Android: <module>/build/outputs/apk|bundle

nonisolated struct AndroidArtifactProvider: ArtifactProvider {
    let root: String
    var name: String { "Android" }

    func locate() -> [ArtifactCandidate] {
        var out: [ArtifactCandidate] = []
        let modules = ArtifactProviders.glob("*/build/outputs", root: root) + ArtifactProviders.glob("*/*/build/outputs", root: root)
        for outputs in modules {
            let module = ((outputs as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            for f in ArtifactProviders.glob("apk/**/*.apk", root: outputs) + ArtifactProviders.glob("bundle/**/*.aab", root: outputs) {
                out.append(ArtifactCandidate(path: f, kind: ArtifactKind.of(path: f, isDirectory: false),
                                             module: ArtifactProviders.relative(module, to: root)))
            }
        }
        return out
    }
}

// MARK: Web: dist/, build/, .next/, out/ of every package.json app

nonisolated struct WebArtifactProvider: ArtifactProvider {
    let root: String
    var name: String { "Web" }

    var projectDirs: [String] {
        var dirs: [String] = []
        let fm = FileManager.default
        if fm.fileExists(atPath: root + "/package.json") { dirs.append(root) }
        for group in ["apps", "packages", "frontend", "web", "client"] {
            let g = root + "/" + group
            if fm.fileExists(atPath: g + "/package.json") { dirs.append(g); continue }
            for c in ArtifactProviders.children(g) where fm.fileExists(atPath: g + "/" + c + "/package.json") { dirs.append(g + "/" + c) }
        }
        return dirs
    }

    private static let outputs = ["dist", "build", ".next", "out", ".output", "www", "storybook-static"]

    func locate() -> [ArtifactCandidate] {
        var out: [ArtifactCandidate] = []
        let fm = FileManager.default
        for dir in projectDirs {
            for o in Self.outputs {
                let p = dir + "/" + o
                guard ArtifactProviders.isDir(p) else { continue }
                // "build" is also Gradle's folder: only a web build if it looks like one
                if o == "build", !["index.html", "asset-manifest.json", "static", "assets", "server"].contains(where: { fm.fileExists(atPath: p + "/" + $0) }) { continue }
                if o == ".next", !fm.fileExists(atPath: p + "/BUILD_ID") { continue }
                guard let (m, s) = ArtifactProviders.folderStats(p) else { continue }
                out.append(ArtifactCandidate(path: p, kind: .bundle, module: ArtifactProviders.relative(dir, to: root), modified: m, size: s))
            }
        }
        return out
    }
}

// MARK: Any stack: the recipe's `artifacts` globs

nonisolated struct RecipeArtifactProvider: ArtifactProvider {
    let root: String
    let recipe: String
    let globs: [String]
    var name: String { recipe }

    func locate() -> [ArtifactCandidate] {
        var out: [ArtifactCandidate] = []
        for g in globs {
            for p in ArtifactProviders.glob(g, root: root).prefix(20) {
                let dir = ArtifactProviders.isDir(p)
                let name = (p as NSString).lastPathComponent
                // build by-products next to binaries (Rust .d, .rlib, incremental folders) are not deliverables
                if !dir, [".d", ".rlib", ".rmeta", ".o", ".pdb", ".dSYM", ".log", ".lock"].contains(where: { name.hasSuffix($0) }) { continue }
                if dir, ["deps", "build", "incremental", "examples", ".fingerprint"].contains(name) { continue }
                var c = ArtifactCandidate(path: p, kind: ArtifactKind.of(path: p, isDirectory: dir), module: ".")
                if dir {
                    guard let (m, s) = ArtifactProviders.folderStats(p) else { continue }
                    c.modified = m; c.size = s
                }
                out.append(c)
            }
        }
        return out
    }
}
