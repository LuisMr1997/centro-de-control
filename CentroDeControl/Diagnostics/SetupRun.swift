import Foundation

/// `--setup-run <repo>`: runs the setup plan's command steps and writes the .env defaults, without launching.
/// Refuses a project whose user recipe was not reviewed in the app (S13).
nonisolated enum SetupRun {
    /// Exit code of a refusal (sysexits EX_NOPERM).
    static let refused: Int32 = 77

    static func refuse(_ recipes: [Recipe]) -> Int32 {
        for r in recipes {
            let text = "RECETA SIN REVISAR «\(r.name)» (\(r.origin ?? "-")): no se ejecutó ninguno de sus comandos. "
                + "Abre el proyecto en la app, revisa la receta en «Preparar» o «Levantar» y vuelve a intentarlo.\n"
            FileHandle.standardError.write(Data(text.utf8))
        }
        return refused
    }

    static func run(_ repo: String) -> Int32 {
        let p = ProjectScanner.project(at: repo, env: (repo as NSString).deletingLastPathComponent, group: "-")
        let plan = SetupPlanner.plan(p)
        if !plan.unreviewed.isEmpty { return refuse(plan.unreviewed) }
        for s in plan.steps { print(s.satisfied ? "✓" : "•", s.title, "—", s.detail) }
        for s in plan.pending {
            if s.kind == .env, let need = plan.envs.first(where: { "env|" + $0.target == s.id }) {
                do { try EnvFile.write(need, values: [:]); print("ENV escrito", need.target) } catch { print("ENV falló", error); return 1 }
                continue
            }
            guard let cmd = s.command else { continue }
            print("RUN", s.title)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = ["-c", cmd]
            proc.currentDirectoryURL = URL(fileURLWithPath: s.dir)
            proc.environment = Shell.environment
            proc.standardInput = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
            print("EXIT", proc.terminationStatus)
            if proc.terminationStatus != 0 && s.kind != .after { return proc.terminationStatus }
        }
        let after = SetupPlanner.plan(p)
        print("PENDIENTE después:", after.pending.map(\.title))
        return 0
    }
}
