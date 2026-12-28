import Foundation

/// `--readiness-scan <repo>`: read-only view of S47 for one repo: its runnables, what each one runs, what the readiness
/// gate would ask before launching it and the env files the setup modal would write. Installs and launches nothing.
nonisolated enum ReadinessScan {
    static func run(_ repo: String) -> Int32 {
        let p = ProjectScanner.project(at: repo, env: (repo as NSString).deletingLastPathComponent, group: "-")
        print("PROYECTO \(p.name) · \(p.branch ?? "-") · \(p.runnables.count) runnables")
        for r in p.runnables {
            let run: String? = if case .recipe(let id) = r.kind {
                RecipeCatalog.shared.recipe(id).flatMap { RecipeEngine.launchCommand($0, r.path)?.components(separatedBy: "\n").last }
            } else { SetupPlanner.launchDisplay(r) }
            print("RUNNABLE \(r.name)=\(r.kindLabel) [\(r.kindTag)]")
            print("  RUN \(run ?? "-")")
            // S49: where the Mule app is deployed and which runtime runs it (nothing is downloaded or written here)
            if case .recipe(let id) = r.kind, RecipeCatalog.shared.recipe(id)?.container == "mule3", let m = MuleProject.detect(r.path) {
                let tilde = { (s: String) in s.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
                print("  MULE app \(m.appName) · Mule \(m.version) CE \(MuleRuntime.isInstalled(m.version) ? "instalado" : "sin descargar") en \(tilde(MuleRuntime.home(m.version)))"
                      + " · despliega en \(tilde(MuleAssembly.plan(m, instance: MuleRuntime.instance(for: r.path)).appDir))"
                      + " · alias \(MavenAlias.needed(in: r.path).map { "\($0.declared)<-\($0.replacement)" })"
                      + " · drivers \(MuleDriver.needed(in: r.path, runtimeHome: MuleRuntime.home(m.version)).map { d in let repo = MavenAlias.localRepository(project: r.path); return "\(d.package)<-\(d.coordinates(repo: repo))\(d.isInstalled(repo: repo) ? "" : " (sin descargar)")" })")
            }
            let plan = SetupPlanner.plan(p, only: r)
            for need in plan.envs {
                let asked = need.missing.filter(\.needsInput).map(\.key)
                print("  ENV \(rel(need.target, repo)) <- \((need.example as NSString).lastPathComponent)\(need.fromConfig ? " (config)" : "")"
                      + " · existe=\(FileManager.default.fileExists(atPath: need.target)) · faltan \(need.missing.count) · pide \(asked)")
            }
            let gate = SetupPlanner.blocking(p, r)
            print("  GATE " + (gate.isEmpty ? "listo: levanta directo" : "abre «Preparar»: " + gate.map { "\($0.title) — \($0.detail)" }.joined(separator: " | ")))
            // S48: a multi-service start script: its catalog and the exact commands the app would run (nothing runs)
            if case .script(let script) = r.kind, let c = LauncherCatalogLoader.catalog(script: script) {
                let pick = ServiceLauncher.selection(saved: nil, c)
                let env = ServiceLauncher.startEnv(c).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
                print("  SERVICIOS \(c.services.count) · obligatorios \(c.mandatory ?? []) · preselección \(pick)")
                for s in c.services {
                    print("    SERVICIO \(s.name) :\(s.port.map(String.init) ?? "-") · log \(rel(s.log, repo)) · match \(s.match)")
                }
                print("  START \(env) bash " + ([script] + ServiceLauncher.startArgs(c, pick)).map(ProcessManager.q).joined(separator: " "))
                print("  STOP " + ServiceLauncher.stopCommand(script: script, c, pick))
                let st = ServiceLauncher.states(c, root: (script as NSString).deletingLastPathComponent, SystemProbe.snapshot())
                print("  ESTADO " + c.services.map { s -> String in
                    switch st[s.name] ?? .stopped {
                    case .stopped: "\(s.name)=detenido"
                    case .starting(let pids): "\(s.name)=arrancando\(pids)"
                    case .running(let pids, let ports): "\(s.name)=corriendo\(pids):\(ports)"
                    }
                }.joined(separator: " "))
            }
        }
        return 0
    }

    private static func rel(_ path: String, _ repo: String) -> String {
        path.hasPrefix(repo + "/") ? String(path.dropFirst(repo.count + 1)) : path
    }
}
