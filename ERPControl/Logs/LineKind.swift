import AppKit

/// Severity of a log line, for colouring and the "Solo errores" filter.
enum LineKind {
    case normal, error, warning, trace, request

    nonisolated static func of(_ line: String) -> LineKind {
        if line.hasPrefix("\tat ") || line.hasPrefix("\t... ") || line.hasPrefix("    at ") { return .trace }
        if line.hasPrefix("Error") || line.hasPrefix("error ") || line.contains("Error:") || line.contains("ERR!")
            || line.contains("FATAL") || line.contains(" E/") || line.contains("✖") { return .error }
        // Tomcat access log: status right after the request line.
        if let r = line.range(of: " HTTP/1.1\" ") ?? line.range(of: " HTTP/1.0\" ") {
            switch line[r.upperBound...].first {
            case "5": return .error
            case "4": return .warning
            default: return .request
            }
        }
        if line.contains("SEVERE") || line.contains(" ERROR ") || line.hasPrefix("ERROR")
            || line.contains("[ERROR]") || line.contains("GRAVE") || line.hasPrefix("Caused by:")
            || line.hasPrefix("✘") || line.contains("Exception:") { return .error }
        if line.contains("WARN") || line.contains("ADVERTENCIA") || line.contains("[WARNING]")
            || line.hasPrefix("!") || line.contains(" W/") || line.hasPrefix("warning") || line.contains("Warning:") { return .warning }
        if line.hasPrefix("⇄") || line.contains("\"GET ") || line.contains("\"POST ") { return .request }
        return .normal
    }

    var color: NSColor {
        switch self {
        case .normal: .textColor
        case .error: .systemRed
        case .warning: .systemOrange
        case .trace: .secondaryLabelColor
        case .request: .systemBlue
        }
    }
}
