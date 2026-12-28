import SwiftUI

/// State reported by `levantar-local.sh json` (Spanish raw values come from the script).
enum ServiceState: String, Codable {
    case up = "arriba"
    case starting = "arrancando"
    case error = "error"
    case stopped = "parado"

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ServiceState(rawValue: raw) ?? .stopped
    }

    var label: String {
        switch self {
        case .up: String(localized: "Arriba")
        case .starting: String(localized: "Arrancando")
        case .error: String(localized: "Con error")
        case .stopped: String(localized: "Parado")
        }
    }

    var color: Color {
        switch self {
        case .up: .green
        case .starting: .yellow
        case .error: .red
        case .stopped: .gray
        }
    }
}

struct ServiceInfo: Codable, Identifiable, Hashable {
    let key: String
    let name: String
    let port: Int
    let context: String
    let debugPort: Int
    let state: ServiceState
    let pid: Int32?
    let errors: Int
    let log: String
    let accessLog: String
    /// S43: only services that admit «Apunta a» (web, tareas, movil) and launchers that report it.
    var apunta: ServicePointing? = nil
    /// S44: outgoing calls of the service (launcher log4j2 file), nil when the launcher does not write one.
    var outboundLog: String? = nil
    /// Optional: what the service does (`StackServiceRole`), for launchers whose keys are not the contract's.
    var role: String? = nil

    var id: String { key }
    nonisolated var identity: StackServiceIdentity { StackServiceIdentity(key: key, name: name, role: role) }
    var url: URL { URL(string: "http://localhost:\(port)/\(context)")! }

    /// Same palette as the terminal control panel (256-color codes 33, 170, 44, 214, 112).
    var tint: Color {
        switch identity.role {
        case .backend: Color(red: 0.0, green: 0.53, blue: 1.0)
        case .notifications: Color(red: 0.84, green: 0.37, blue: 0.84)
        case .mobile: Color(red: 0.0, green: 0.84, blue: 0.84)
        case .frontend: Color(red: 1.0, green: 0.68, blue: 0.0)
        case .jobs: Color(red: 0.53, green: 0.84, blue: 0.0)
        case nil: .secondary
        }
    }
}

struct Dependencies: Codable, Hashable {
    let oracleHost: String
    let oraclePort: Int
    let mongoHost: String
    let mailSmtp: Int
    let mailUI: Int
    let proxyPort: Int
    let proxyUp: Bool
    let requestsLog: String
    let mailLog: String
    let buildLog: String
    /// Optional: build log of the mobile backend, when it is not `build-movil.log` next to `buildLog`.
    var mobileBuildLog: String? = nil
}

/// The whole answer of `levantar-local.sh json`.
struct Snapshot: Codable, Equatable {
    let script: String
    let db: String
    let services: [ServiceInfo]
    let deps: Dependencies
    /// Optional: absolute path of the folder with the `database_*.properties` profiles.
    var dbProfilesDir: String? = nil
}
