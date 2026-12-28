import Foundation

nonisolated enum TaskProviderKind: String, Sendable {
    case stack = "erp", spring, nest

    var label: String {
        switch self {
        case .stack: String(localized: "Tareas programadas")
        case .spring: "Spring @Scheduled"
        case .nest: "NestJS @Cron"
        }
    }
}

nonisolated struct TaskCapabilities: Hashable, Sendable {
    var canToggle: Bool
    var canRunNow: Bool
}

nonisolated enum TaskError: LocalizedError {
    case unsupported
    case launcherOutdated
    case command(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: String(localized: "Este tipo de proyecto todavía no permite esta acción.")
        case .launcherOutdated: String(localized: "El lanzador no responde a «tareas-json» todavía (actualiza docs_lm/levantar-local.sh).")
        case .command(let message): message
        }
    }
}

/// Where a project's scheduled tasks come from. Static scanners only list; the ERP launcher also toggles and runs.
nonisolated protocol TaskProvider: Sendable {
    var kind: TaskProviderKind { get }
    var capabilities: TaskCapabilities { get }
    func load() async throws -> TaskSnapshot
    /// Writes which tasks run (does not restart anything).
    func select(_ ids: [String], all: Bool) async throws
    func runNow(_ id: String) async throws
}

extension TaskProvider {
    func select(_ ids: [String], all: Bool) async throws { throw TaskError.unsupported }
    func runNow(_ id: String) async throws { throw TaskError.unsupported }
}

/// Picks the provider of a project: ERP repo with its launcher > Spring @Scheduled > NestJS @nestjs/schedule.
nonisolated enum TaskProviders {
    static func detect(path: String, stackScript: String?) -> (any TaskProvider)? {
        if let stackScript, FileManager.default.isReadableFile(atPath: stackScript) { return StackTaskProvider(script: stackScript) }
        if SpringScheduledProvider.applies(to: path) { return SpringScheduledProvider(root: path) }
        if NestCronProvider.applies(to: path) { return NestCronProvider(root: path) }
        return nil
    }
}
