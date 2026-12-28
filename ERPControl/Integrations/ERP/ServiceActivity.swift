import Foundation

/// What a running launcher job is doing to one service, shown in its state badge instead of the
/// last polled state (a reload keeps the service «Arriba» in `json` until Tomcat restarts it).
nonisolated enum ServiceActivity: Equatable {
    case preparing, compiling, stopping, deploying, starting

    var label: String {
        switch self {
        case .preparing: String(localized: "Preparando")
        case .compiling: String(localized: "Compilando")
        case .stopping: String(localized: "Deteniendo")
        case .deploying: String(localized: "Desplegando")
        case .starting: String(localized: "Arrancando")
        }
    }

    /// `args` = the job's arguments (`<script> levantar|stop <keys csv> [flags]`); `lines` = its output so far.
    /// Other commands (json, compilar-para…) never touch the running services, so they return nil.
    static func of(key: String, args: [String], lines: [String]) -> ServiceActivity? {
        // S43: `apunta-set <svc> … --levantar` reloads that service; without the flag it only writes a file
        let verbs: Set<String> = args.contains("--levantar") ? ["levantar", "stop", "apunta-set"] : ["levantar", "stop"]
        guard let i = args.firstIndex(where: { verbs.contains($0) }), i + 1 < args.count,
              args[i + 1].split(separator: ",").contains(Substring(key)) else { return nil }
        if args[i] == "stop" { return .stopping }
        for line in lines.reversed() {
            guard let r = line.range(of: "== ") else { continue }
            let step = line[r.upperBound...]
            if step.hasPrefix("Compilando") { return .compiling }
            if step.hasPrefix("Deteniendo") { return .stopping }
            if step.hasPrefix("Desplegando") { return .deploying }
            if step.hasPrefix("Arrancando") || step.hasPrefix("Esperando despliegues") { return .starting }
        }
        return .preparing
    }
}
