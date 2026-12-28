import Foundation

/// Which task store and log belong to a project (S25).
extension Workspace {
    /// The ERP project (main group), whose launcher owns the scheduled-jobs service.
    var stackProject: Project? {
        projects.first { p in p.runnables.contains { if case .stack(_, .main) = $0.kind { true } else { false } } }
    }

    func isStack(_ project: Project) -> Bool {
        project.runnables.contains { if case .stack(_, .main) = $0.kind { true } else { false } }
    }

    /// Store of a non-ERP project (Spring / Nest scans); the ERP one lives in its panel.
    func taskStore(for project: Project) -> ProjectTasks { tasks.store(project.path) }

    /// Log where a task's lines appear: the jobs service's catalina.out for the ERP, else the process log of the
    /// runnable that contains the task's source file.
    func taskLogPath(_ task: ScheduledTask, store: ProjectTasks, project: Project?) -> String? {
        if store.kind == .stack { return stack.service(role: .jobs)?.log }
        guard let project else { return nil }
        let file = task.source?.file ?? ""
        let owner = project.runnables.filter { file.hasPrefix($0.path + "/") }.max { $0.path.count < $1.path.count }
        return (owner ?? project.runnables.first).map(logPath)
    }

    /// Failed task actions go to the bell like any other failed action.
    func postTaskFailure(_ title: String, _ error: Error, project: Project?) {
        notices.post(key: "tasks|\(project?.id ?? "")|\(title)", project: project, title: title,
                     detail: error.localizedDescription, severity: .error)
    }
}
