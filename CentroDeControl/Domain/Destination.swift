import Foundation

/// What a config value is FOR, whatever its key is called in each file (S28). A destination holds one value per
/// role; each project binds its own keys (url.erp.rest, erp.backend.url, VITE_API_URL…) to these roles.
nonisolated enum DestinationRole: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case backend, notifications, database, production, apiBase, devServer, frontend, service

    var id: String { rawValue }

    enum ValueKind: Sendable { case url, bool, database, hostPort }

    var kind: ValueKind {
        switch self {
        case .backend, .notifications, .apiBase, .frontend, .service: .url
        case .database: .database
        case .production: .bool
        case .devServer: .hostPort
        }
    }

    var label: String {
        switch self {
        case .backend: String(localized: "Backend REST")
        case .notifications: String(localized: "Notificaciones")
        case .database: String(localized: "Base de datos")
        case .production: String(localized: "Modo producción")
        case .apiBase: String(localized: "URL base del API")
        case .devServer: String(localized: "Servidor de desarrollo")
        case .frontend: String(localized: "Front web")
        case .service: String(localized: "Servicio externo")
        }
    }

    var placeholder: String {
        switch self {
        case .backend: "http://host:8080/erp-back"
        case .notifications: "http://host:8080/notificaciones"
        case .database: "database_local · jdbc:… · host:puerto/sid"
        case .production: "true / false"
        case .apiBase: "https://api.dominio.com"
        case .devServer: "192.168.1.84:8080"
        case .frontend: "http://localhost:3000"
        case .service: "https://proyecto.supabase.co"
        }
    }
}

/// One value a destination holds: a role, split per SERVICE when a project talks to several of the same kind
/// (S29a: SUPABASE_URL and API_URL never share «URL base del API»). Stored as `role` or `role/service`.
nonisolated struct DestinationSlot: Hashable, Sendable, Identifiable, Comparable {
    let role: DestinationRole
    var service: String? = nil

    var id: String { key }
    var key: String { service.map { role.rawValue + "/" + $0 } ?? role.rawValue }

    init(role: DestinationRole, service: String? = nil) {
        self.role = role
        self.service = service.flatMap { $0.isEmpty ? nil : $0 }
    }

    init?(key: String) {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard let first = parts.first, let role = DestinationRole(rawValue: first) else { return nil }
        self.init(role: role, service: parts.count > 1 ? parts[1] : nil)
    }

    /// «Supabase», «URL base del API · internal», «Base de datos».
    var label: String {
        guard let service else { return role.label }
        if let vendor = ServiceDetector.vendor(service) { return role == .service ? vendor.label : "\(role.label) · \(vendor.label)" }
        return role == .service ? service : "\(role.label) · \(service)"
    }

    static func < (a: Self, b: Self) -> Bool {
        let ia = DestinationRole.allCases.firstIndex(of: a.role) ?? 0, ib = DestinationRole.allCases.firstIndex(of: b.role) ?? 0
        return ia != ib ? ia < ib : (a.service ?? "") < (b.service ?? "")
    }
}

/// Which piece of a role value a key holds: DEV_SERVER_IP is the host of the dev server, DEV_SERVER_PORT its port.
nonisolated enum BindingPart: String, Codable, Hashable, Sendable {
    case whole, host, port, user, password

    var label: String {
        switch self {
        case .whole: ""
        case .host: String(localized: "host")
        case .port: String(localized: "puerto")
        case .user: String(localized: "usuario")
        case .password: String(localized: "contraseña")
        }
    }

    /// Credentials live in the Keychain, never in the destinations JSON.
    var isSecret: Bool { self == .user || self == .password }
}

/// A named set of role values («Local», «Servidor», «Pruebas 192.168.1.84»). Secrets are not stored here.
nonisolated struct Destination: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// role raw value -> value.
    var values: [String: String] = [:]
    /// Why it was proposed ("gradle.properties: DEV_SERVER_IP"), nil when the user created it.
    var origin: String? = nil
    /// Environment it was read from (S29a): "local", "pruebas", "produccion" or the profile/file suffix.
    var environment: String? = nil
    /// Config files of that environment (".env.local", "application-prod.yml"…).
    var files: [String]? = nil
    /// Something the user should know before confirming («Local» that points to a public domain…).
    var note: String? = nil
    /// Reviewed in «Configurar destinos» (S29b). Older stores decode as nil = not confirmed.
    var confirmed: Bool? = nil

    var isConfirmed: Bool { confirmed == true }

    func value(_ role: DestinationRole) -> String? { value(DestinationSlot(role: role)) }

    func value(_ slot: DestinationSlot) -> String? {
        values[slot.key].flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    /// The piece of a role value a key holds ("192.168.1.84:8080" -> host "192.168.1.84", port "8080").
    func value(_ role: DestinationRole, part: BindingPart) -> String? { value(DestinationSlot(role: role), part: part) }

    func value(_ slot: DestinationSlot, part: BindingPart) -> String? {
        guard let v = value(slot) else { return nil }
        switch part {
        case .whole: return v
        case .host, .port:
            let e = Endpoint.parse(v)
            if part == .host { return e?.host ?? v.split(separator: ":").first.map(String.init) }
            return (e?.port).map(String.init) ?? (v.split(separator: ":").count > 1 ? String(v.split(separator: ":")[1]) : nil)
        case .user, .password: return nil
        }
    }

    static func slug(_ name: String) -> String {
        let s = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return s.isEmpty ? "destino" : s
    }
}

/// One config key of the project bound to a role. Detected automatically; `confirmed` = chosen by the user,
/// detection never changes it again.
nonisolated struct KeyBinding: Codable, Hashable, Sendable, Identifiable {
    /// Relative to the repo; "gradle.properties", "data/src/main/resources/properties/ERPConfig.properties".
    var file: String
    var key: String
    var role: DestinationRole?
    /// Which service of that role (S29a): "supabase", "internal"…; nil = the project's main one.
    var service: String? = nil
    var part: BindingPart = .whole
    /// Why: "ruta /erp-back", "puerto 38080 = api local", "nombre DEV_SERVER_IP", "placeholder ${x}".
    var reason: String
    /// Value in the file now (masked); not persisted as truth, refreshed by every detection.
    var current: String = ""
    /// Roles the value and the name disagree on: asked once in «Editar destinos…».
    var candidates: [DestinationRole] = []
    var confirmed = false

    var id: String { file + "|" + key }
    var isAmbiguous: Bool { !confirmed && candidates.count > 1 }
    var slot: DestinationSlot? { role.map { DestinationSlot(role: $0, service: service) } }
}

/// Everything stored for one project: ~/Library/Application Support/Centro de Control/destinos/<slug>.json.
nonisolated struct ProjectDestinations: Codable, Hashable, Sendable {
    /// 1 = S28 (no confirmation), 2 = S29b. A v1 file loads as not confirmed: its values were guessed.
    var version = 2
    var project: String
    var destinations: [Destination] = []
    /// Only user decisions are authoritative; detected ones are refreshed on every load.
    var bindings: [KeyBinding] = []
    /// Last destination used in «Compilar para…».
    var lastUsed: String?
    /// When the user confirmed the setup in «Configurar destinos»; nil = nothing may be written yet.
    var confirmedAt: Date? = nil
    /// File -> environment chosen by the user when the file name did not say it right.
    var fileEnvironments: [String: String]? = nil
    /// S38: changes since the confirmation the user chose to keep as they were (`DestinationDiff.Item.id`).
    var ignoredChanges: [String]? = nil

    var isConfirmed: Bool { confirmedAt != nil }

    func destination(_ id: String?) -> Destination? { destinations.first { $0.id == id } }
}
