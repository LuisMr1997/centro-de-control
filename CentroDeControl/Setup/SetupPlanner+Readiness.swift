import Foundation

/// S47 a: what must be ready before a runnable launches (the same plan the setup modal shows). The app never installs
/// on its own: when this is not empty, the setup modal opens with these steps instead of launching.
extension SetupPlanner {
    /// Folders a build writes (not dependencies someone must install).
    nonisolated static let buildOutputs: Set<String> = ["target", "build", "obj", "bin", "out", "dist", ".build"]

    nonisolated static func blocking(_ p: Project, _ r: Runnable, dockerUp: Bool? = nil) -> [SetupStep] {
        if case .stack = r.kind { return [] }   // its own levantar-local.sh prepares and builds
        let plan = plan(p, only: r, dockerUp: dockerUp)
        let fm = FileManager.default
        // the env templates of a folder are alternatives/layers (.env, .env.local, .env.development.local…):
        // the project counts as configured as soon as one of them exists
        let configured = plan.envs.contains { !$0.fromConfig && fm.fileExists(atPath: $0.target) }
        // S47 A3: a recipe whose «installed» marker is a build output (target, build, obj…) resolves its dependencies
        // in the launch itself (mvn package, cargo run, dotnet run…): a fresh clone is not missing anything
        let depsByLaunch: Bool = if case .recipe(let id) = r.kind, let marks = RecipeCatalog.shared.recipe(id)?.installed, !marks.isEmpty {
            marks.allSatisfy(buildOutputs.contains)
        } else { false }
        return plan.steps.filter { s in
            guard !s.satisfied else { return false }
            switch s.kind {
            case .deps:
                return !depsByLaunch
            case .review, .node, .runtime, .tool, .docker:
                return true
            case .env:
                guard let need = plan.envs.first(where: { "env|" + $0.target == s.id }), !fm.fileExists(atPath: need.target) else { return false }
                return need.fromConfig || !configured
            case .manager, .after, .launch:
                // yarn/pnpm for the chosen Node is put in place by the launch itself (WebCommand.ensure)
                return false
            }
        }
    }
}
