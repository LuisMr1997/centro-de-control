import Foundation

/// What blocks work, extracted from every log the app follows. Only specific patterns: the
/// generic "ERROR" lines of a Java app are noise here (the log viewer is the place for those).
nonisolated enum BlockingRule {
    struct Hit: Sendable {
        let title: String
        let severity: NoticeSeverity
        /// S47 b: a tool, runtime or dependency the project needs is not installed: the setup modal fixes it.
        var needsSetup: Bool { title == BlockingRule.needsSetupTitle }
    }

    static let needsSetupTitle = String(localized: "Falta preparar el proyecto")

    // Words are anchored: an unanchored `SyntaxError` also matched `SQLSyntaxErrorException`.
    private static let rules: [(NSRegularExpression, String, NoticeSeverity)] = {
        func r(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
        return [
            // first: «next: command not found» must not read as a generic failure of the process
            (r(#"\b(?:ba|z|da)?sh: (?:line \d+: |l[ií]nea \d+: |\d+: )?[\w.@+/-]+: (?:command )?not found\b|\bcommand not found\b|orden no encontrada|\bModuleNotFoundError: No module named\b|Unable to locate a Java Runtime|JAVA_HOME is not (?:set|defined)|\bmise no pudo preparar\b|exit code 127\b"#),
             needsSetupTitle, .error),
            (r(#"EADDRINUSE|address already in use|port \d+ is already in use|Puerto \d+ (ocupado|en uso)"#), String(localized: "Puerto ocupado: no pudo arrancar"), .error),
            (r(#"FATAL EXCEPTION"#), String(localized: "La app se cerró (crash)"), .error),
            (r(#"Context initialization failed|startup failed|threw load\(\) exception|SEVERE: Error listenerStart|^\*\s+\S+\s+\*\s+(?:\S+\s+\*\s+)?FAILED\s+\*"#), String(localized: "El servicio no arrancó"), .error),
            (r(#"Failed to compile|Module not found|Cannot find module|error TS\d+|\bSyntaxError\b|Build failed|BUILD FAILED|BUILD FAILURE|Compilation failed|What went wrong"#), String(localized: "No compila"), .error),
            (r(#"ORA-(00942|00904|01017|12541|12514|12170|01843|01722|00001)\b"#), String(localized: "Error de Oracle"), .error),
            (r(#"Cannot connect to the Docker daemon|ECONNREFUSED|Connection refused|Communications link failure|UnknownHostException"#), String(localized: "No conecta con una dependencia"), .warning),
            (r(#"JavaScript heap out of memory|OutOfMemoryError"#), String(localized: "Sin memoria"), .error),
            (r(#"npm ERR!|error Command failed with exit code|ELIFECYCLE"#), String(localized: "El proceso terminó con error"), .error),
            (r(#"(?<!\w)Unhandled(Promise)?Rejection|Uncaught (Error|TypeError|ReferenceError)"#), String(localized: "Error no controlado"), .warning),
        ]
    }()

    static func match(_ line: String) -> Hit? {
        let range = NSRange(line.startIndex..., in: line)
        for (rx, title, sev) in rules where rx.firstMatch(in: line, range: range) != nil {
            return Hit(title: title, severity: sev)
        }
        return nil
    }
}
