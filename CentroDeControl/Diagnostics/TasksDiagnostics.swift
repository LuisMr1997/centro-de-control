import Foundation

/// `--tasks-scan <repo>`: the task provider chosen for a real repo and what it lists (read-only; ERP only reads
/// `tareas-json`). The parsing and scanner rules are covered by `CentroDeControlTests` (Tasks suites).
nonisolated enum TasksDiagnostics {
    /// `--tasks-scan <repo>`: provider chosen for a real repo and its task count. ERP only reads `tareas-json`.
    static func scan(_ path: String) -> Int32 {
        let script = path + "/docs_lm/levantar-local.sh"
        let stack = FileManager.default.fileExists(atPath: script) && StackGroup.of(repo: path) == .main ? script : nil
        guard let provider = TaskProviders.detect(path: path, stackScript: stack) else {
            print("PROVIDER none"); return 1
        }
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<TaskSnapshot, Error>?
        Task.detached {
            do { result = .success(try await provider.load()) } catch { result = .failure(error) }
            sem.signal()
        }
        sem.wait()
        switch result {
        case .success(let snap)?:
            print("PROVIDER \(provider.kind.rawValue) · \(snap.tasks.count) tareas · \(snap.tasks.filter(\.active).count) activas"
                  + (snap.runner.map { " · runner :\($0.port) up=\($0.up)" } ?? ""))
            for t in snap.tasks {
                print("  \(t.active ? "[x]" : "[ ]") \(t.id) · \(t.schedule.text) · \(t.lastRun.map { "\($0.status.rawValue) \($0.at.map { "\($0)" } ?? "")" } ?? "—")")
            }
            return 0
        case .failure(let e)?:
            print("PROVIDER \(provider.kind.rawValue) ERROR \(e.localizedDescription)"); return 1
        case nil:
            return 1
        }
    }
}
