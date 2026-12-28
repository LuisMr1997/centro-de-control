import Foundation

/// Why a run launched by the app ended (S47 b): exit code, the log line that explains it, and whether the fix is
/// preparing the project (something it needs is not installed).
nonisolated struct RunEnd: Equatable, Sendable {
    let exitCode: Int32?
    let cause: String?
    let needsSetup: Bool

    /// The first «falta preparar» line wins (yarn prints `next: command not found` and then a generic «Command failed»);
    /// otherwise the last line that looks like an error. Exit 127 is the shell's «command not found».
    static func classify(exitCode: Int32?, lines: [String]) -> RunEnd {
        let clean = lines.map { stripANSI($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !isBoilerplate($0) }
        let setupLine = clean.first { BlockingRule.match($0)?.needsSetup == true }
        let cause = setupLine ?? buildCause(clean) ?? clean.last { l in
            if BlockingRule.match(l) != nil { return true }
            if case .error = LineKind.of(l) { return true }
            return false
        }
        return RunEnd(exitCode: exitCode, cause: cause, needsSetup: setupLine != nil || exitCode == 127)
    }

    /// Maven's closing help (`-> [Help 1]`, «Re-run Maven…», the cwiki link) and empty `[ERROR]` lines: never a cause.
    static func isBoilerplate(_ l: String) -> Bool {
        l.range(of: #"^\[ERROR\]\s*$|\[Help \d+\]|To see the full stack trace|Re-run Maven using|For more information about the errors|cwiki\.apache\.org|^\[ERROR\] COMPILATION ERROR"#,
                options: .regularExpression) != nil
    }

    /// S49: a build tool's real error. The first `file:line` error (javac via Maven `File.java:[l,c] msg`, or
    /// `File.ext:l: error: msg`), else the first «Failed to execute goal»; then each other «package X does not exist»
    /// (one per package). «unmappable character» lines are skipped: javac inside Maven reports them without failing.
    static func buildCause(_ lines: [String]) -> String? {
        let errors: [String] = lines.compactMap { l in
            guard l.range(of: "unmappable character", options: .caseInsensitive) == nil else { return nil }
            let text = l.replacingOccurrences(of: #"^\[ERROR\]\s*"#, with: "", options: .regularExpression)
            return l.hasPrefix("[ERROR]") || text.contains(": error:") ? text : nil
        }
        let fileLine = #"^\S+\.\w+:(\[\d+,\d+\]|\d+(:\d+)?:)\s*\S"#
        guard let first = errors.first(where: { $0.range(of: fileLine, options: .regularExpression) != nil }).map(shortenPath)
                ?? errors.first(where: { $0.hasPrefix("Failed to execute goal") }) else { return nil }
        var out = [first], seen = Set<String>()
        for l in errors {
            guard let r = l.range(of: #"package \S+ does not exist"#, options: .regularExpression) else { continue }
            let msg = String(l[r])
            if seen.insert(msg).inserted, !first.contains(msg), out.count < 4 { out.append(msg) }
        }
        return out.joined(separator: "\n")
    }

    /// `/abs/path/to/ConexionDao.java:[5,24] msg` -> `ConexionDao.java:[5,24] msg`.
    private static func shortenPath(_ l: String) -> String {
        guard let colon = l.range(of: #"^\S+?\.\w+:"#, options: .regularExpression) else { return l }
        let path = String(l[colon].dropLast())
        return (path as NSString).lastPathComponent + ":" + l[colon.upperBound...]
    }

    /// S47 B1: whether the run launched for `r` (with that script/recipe label) is meant to keep running.
    /// Web scripts that build/check/test and recipe runs without a server (Abrir en Xcode, package, cargo/go run of a
    /// CLI) are one-shot; dev servers, watchers, Metro and repo scripts are long-lived.
    static func longLived(_ r: Runnable, label: String?) -> Bool {
        switch r.kind {
        case .web(_, let scripts):
            let script = (label ?? scripts.first ?? "dev").lowercased()
            return script.range(of: #"^(build|lint|test|typecheck|type-check|tsc|format|fmt|clean|generate|gen|codegen|export|deploy|release|install|postinstall|prepare|check|e2e|analyze|storybook:build)([:._-].*)?$"#,
                                options: .regularExpression) == nil
        case .recipe(let id):
            guard let recipe = RecipeCatalog.shared.recipe(id) else { return true }
            let holding = recipe.run.filter { RecipeEngine.holds($0.when, r.path) }
            let named = { (s: Recipe.Step) in (s.label ?? s.run) == label }
            guard let step = holding.first(where: named) ?? recipe.run.first(where: named) ?? holding.first ?? recipe.run.first else { return true }
            return step.longLived ?? step.run.contains("PORT")
        default:
            return true
        }
    }

    /// How a launched run that is no longer running ended; nil = a one-shot command that finished with exit 0 (normal).
    static func report(_ rec: LaunchRecord, lines: [String]) -> RunEnd? {
        if rec.exitCode == 0 && rec.oneShot { return nil }
        return classify(exitCode: rec.exitCode, lines: lines)
    }

    /// Last lines of a log (the end of a run is there).
    static func tail(of path: String, bytes: UInt64 = 20_000) -> [String] {
        guard let fh = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > bytes ? size - bytes : 0)
        return String(decoding: (try? fh.readToEnd()) ?? Data(), as: UTF8.self).split(separator: "\n").map(String.init)
    }
}
