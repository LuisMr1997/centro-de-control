import Foundation

/// The S28 CLI contract of the ERP launcher (erp/docs_lm/levantar-local.sh): `compilar-para`, `compilados-json`,
/// `config-json`. The app never writes ERP config itself; local runs are never changed by a destination.
nonisolated enum StackDestinationLauncher {
    /// manifest.json of runtime/compilados/<destino>/ (also the `RESULT <json>` line).
    struct Manifest: Codable, Hashable, Sendable {
        struct Values: Codable, Hashable, Sendable {
            var rest: String?
            var notif: String?
            var modo: Bool?
            var tareasModo: Bool?
            var db: String?
        }

        struct War: Codable, Hashable, Sendable {
            let svc: String
            let archivo: String
            var bytes: Int?
            var sha256: String?
            var contexto: String?
            var verificado: [String: String]?
        }

        let destino: String
        var creado: String?
        var valores: Values
        var wars: [War]
    }

    struct Compiled: Codable, Sendable { let compilados: [Manifest] }

    struct ConfigFiles: Codable, Hashable, Sendable {
        struct File: Codable, Hashable, Sendable {
            let svc: String
            let archivo: String
            let claves: [String: String]
        }
        let archivos: [File]
    }

    /// Service keys of a group in the snapshot's order; the contract keys until the launcher answers.
    static func services(of group: StackGroup, known: [StackServiceIdentity]) -> [String] {
        known.isEmpty ? group.keys : known.filter { $0.group == group }.map(\.key)
    }

    /// Selection after the offered services changed (the first snapshot arrived): new ones start selected, gone ones
    /// leave, and what the user unticked stays unticked.
    static func reselect(_ selected: Set<String>, from old: [String], to new: [String]) -> Set<String> {
        selected.intersection(new).union(Set(new).subtracting(old))
    }

    /// `compilar-para <destino> <svcs> --rest <url> --notif <url> --modo <bool> [--db <DB_PROPS>]`; nil when a
    /// required value is missing (the sheet says which).
    static func arguments(destination d: Destination, services: [String], tareasModo: Bool? = nil) -> [String]? {
        guard !services.isEmpty, let rest = d.value(.backend), let notif = d.value(.notifications) else { return nil }
        let modo = (d.value(.production) ?? "false").lowercased() == "true"
        var args = ["compilar-para", d.id, services.joined(separator: ","), "--rest", rest, "--notif", notif, "--modo", modo ? "true" : "false"]
        if let t = tareasModo { args += ["--tareas-modo", t ? "true" : "false"] }
        if let db = d.value(.database) { args += ["--db", db] }
        return args
    }

    /// Missing values that block `compilar-para`.
    static func missing(_ d: Destination) -> [DestinationRole] {
        [.backend, .notifications].filter { d.value($0) == nil }
    }

    /// The last `RESULT <json>` line of the run.
    static func result(_ lines: [String]) -> Manifest? {
        guard let line = lines.last(where: { $0.hasPrefix("RESULT ") }) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: Data(line.dropFirst(7).utf8))
    }

    static func exitMessage(_ code: Int32) -> String {
        switch code {
        case 0: String(localized: "compilado y verificado por el launcher")
        case 2: String(localized: "argumentos inválidos para compilar-para")
        case 3: String(localized: "la compilación (Maven) falló")
        case 4: String(localized: "la verificación del launcher falló: algún war no apunta a lo pedido")
        case 5: String(localized: "hay otra compilación en curso (build lock ocupado)")
        default: String(localized: "el launcher terminó con código \(String(code))")
        }
    }

    static func compiled(_ data: Data) -> [Manifest]? { (try? JSONDecoder().decode(Compiled.self, from: data))?.compilados }
    static func config(_ data: Data) -> ConfigFiles? { try? JSONDecoder().decode(ConfigFiles.self, from: data) }

    /// runtime/compilados next to the launcher.
    static func compiledDir(script: String) -> String {
        ((script as NSString).deletingLastPathComponent as NSString).appendingPathComponent("runtime/compilados")
    }

    /// Same answer as `compilados-json`, read from the manifests on disk (launcher without the command, or offline).
    static func compiledOnDisk(script: String) -> [Manifest] {
        let dir = compiledDir(script: script)
        return ArtifactProviders.children(dir).compactMap { d in
            FileManager.default.contents(atPath: dir + "/" + d + "/manifest.json").flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
        }
    }

    /// Whether this launcher already implements the contract (its dispatcher names the command).
    static func supports(script: String) -> Bool {
        guard let text = try? String(contentsOfFile: script, encoding: .utf8) else { return false }
        return text.contains("compilar-para)")
    }

    /// Folder of the DB_PROPS profiles: the one the snapshot declares (`dbProfilesDir`), else the resources folder
    /// (`src/main/resources` or one inside it) with the most `database_*.properties` among the modules of the repo.
    static func profilesDir(declared: String?, stackRoot: String) -> String? {
        var isDir: ObjCBool = false
        if let declared, FileManager.default.fileExists(atPath: declared, isDirectory: &isDir), isDir.boolValue { return declared }
        var best: (dir: String, count: Int)?
        for module in [stackRoot] + ArtifactProviders.children(stackRoot).sorted().map({ stackRoot + "/" + $0 }) {
            let resources = module + "/src/main/resources"
            for dir in [resources] + ArtifactProviders.children(resources).sorted().map({ resources + "/" + $0 }) {
                let count = ArtifactProviders.children(dir).filter(isDBProfile).count
                if count > (best?.count ?? 0) { best = (dir, count) }
            }
        }
        return best?.dir
    }

    private static func isDBProfile(_ file: String) -> Bool { file.hasPrefix("database_") && file.hasSuffix(".properties") }

    /// DB_PROPS profile whose jdbc.url matches a war's database (host:port:sid), read from the profiles folder.
    static func dbProfile(matching endpoint: Endpoint, profilesDir dir: String) -> String? {
        for f in ArtifactProviders.children(dir) where isDBProfile(f) {
            guard let text = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8),
                  let url = ConfigText.properties(text).first(where: { $0.key == "jdbc.url" })?.value,
                  let e = Endpoint.parse(url) else { continue }
            if e.databaseText == endpoint.databaseText { return (f as NSString).deletingPathExtension }
        }
        return nil
    }

    /// jdbc.url of a DB_PROPS profile, masked (to compare it with what a war carries).
    static func jdbcURL(profile: String, profilesDir: String) -> String? {
        guard let text = try? String(contentsOfFile: profilesDir + "/\(profile).properties", encoding: .utf8) else { return nil }
        return ConfigText.properties(text).first { $0.key == "jdbc.url" }.map { ConfigText.mask($0.value) }
    }
}
