import SwiftUI

/// Modal for a project that just appeared (or opened by hand): what it needs on this Mac and one button that
/// installs everything in order and launches it (S17). Only .env values without a usable default are asked.
struct SetupSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let project: Project

    enum Status { case running, ok, failed }

    @State private var plan: SetupPlan?
    @State private var values: [String: String] = [:]
    @State private var status: [String: Status] = [:]
    @State private var job: Job?
    @State private var running = false
    @State private var failure: String?
    @State private var showCommands = false
    @State private var reviewed = false

    /// Recipes of the shown plan that do not come with the app and were not reviewed in this exact version.
    private var untrusted: [Recipe] { (plan?.unreviewed ?? []).filter { !$0.isTrusted } }

    private var finished: Bool {
        guard let plan, !running else { return false }
        return plan.pending.allSatisfy { status[$0.id] == .ok || ($0.kind == .after && status[$0.id] == .failed) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let plan {
                if !untrusted.isEmpty { trustBanner }
                steps(plan)
                commands(plan)
                envFields(plan)
            } else {
                ProgressView("Revisando el proyecto…").frame(maxWidth: .infinity, minHeight: 120)
            }
            if let job {
                ActivityView(job: job)
                    .frame(height: 220)
                    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout)
            }
            footer
        }
        .padding(20)
        .frame(width: 660)
        .onDisappear { if !finished { ws.setupFocus[project.id] = nil } }
        .task {
            // S47 a: opened by the readiness gate -> the plan of the runnable the user tried to launch
            let p = project, only = ws.setupRunnable(project)
            plan = await Task.detached { SetupPlanner.plan(p, only: only) }.value
            // a test hook must respect the same gate as the user: never skips the external-recipe review
            if LaunchHooks.autoSetup && untrusted.isEmpty {
                try? await Task.sleep(for: .seconds(3))
                await runAll()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: project.icon).font(.system(size: 28)).foregroundStyle(.tint).frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text("Preparar \(project.name)").font(.title2.bold())
                Text([project.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"), project.branch].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Text(project.runnables.map { "\($0.name) · \($0.kindLabel)" }.joined(separator: "   "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func steps(_ plan: SetupPlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(plan.pending.count <= 1 ? "Ya tiene todo instalado en esta Mac." : "Esto es lo que necesita en esta Mac:")
                .font(.callout).foregroundStyle(.secondary).padding(.bottom, 6)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
                ForEach(plan.steps) { s in
                    GridRow {
                        icon(s).frame(width: 18)
                        Text(s.title).fontWeight(s.satisfied ? .regular : .medium)
                        Text(s.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    /// External recipe: who wrote it is unknown, so its commands are shown and must be reviewed once.
    private var trustBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Receta externa: no viene con la app", systemImage: "exclamationmark.shield.fill")
                .font(.callout.bold()).foregroundStyle(.orange)
            ForEach(untrusted) { r in
                Text("«\(r.name)» · \((r.origin ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~"))")
                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("Ejecuta comandos en tu Mac. Revisa abajo exactamente qué va a correr antes de continuar.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Revisé los comandos y confío en esta receta", isOn: $reviewed).font(.callout)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .onAppear { showCommands = true }
    }

    /// Exact commands of every pending step, in order (without the app's own PATH/nvm/mise prelude).
    private func commands(_ plan: SetupPlan) -> some View {
        DisclosureGroup(isExpanded: $showCommands) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.pending) { s in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title).font(.caption).foregroundStyle(.secondary)
                            Text(s.kind == .env ? envAction(s, plan) : (s.display ?? "—"))
                                .font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: min(CGFloat(plan.pending.count) * 36 + 16, 170))
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        } label: {
            Text("Comandos que se van a ejecutar (\(plan.pending.count))").font(.callout)
        }
    }

    /// What the app writes for an env step, naming the file and where its keys come from.
    private func envAction(_ s: SetupStep, _ plan: SetupPlan) -> String {
        let target = (String(s.id.dropFirst(4)) as NSString).lastPathComponent
        guard let need = plan.envs.first(where: { "env|" + $0.target == s.id }), need.fromConfig else {
            return String(localized: "Escribe \(target) a partir de su ejemplo")
        }
        return String(localized: "Escribe \(target) con las variables que pide \((need.example as NSString).lastPathComponent)")
    }

    @ViewBuilder private func icon(_ s: SetupStep) -> some View {
        switch status[s.id] {
        case .running: ProgressView().controlSize(.small)
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case nil:
            if s.kind == .review { Image(systemName: "exclamationmark.shield").foregroundStyle(.orange) }
            else if s.satisfied { Image(systemName: "checkmark.circle").foregroundStyle(.secondary) }
            else { Image(systemName: s.kind == .launch ? "play.circle" : "arrow.down.circle").foregroundStyle(.tint) }
        }
    }

    /// Only keys without a usable example value; the rest take the example's value.
    @ViewBuilder private func envFields(_ plan: SetupPlan) -> some View {
        let pending = Set(plan.pending.map(\.id))   // env files that will not be written ask nothing
        let asked = plan.envs.filter { pending.contains("env|" + $0.target) }.flatMap { need in need.missing.filter(\.needsInput).map { (need, $0) } }
        if !asked.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Valores que no puedo adivinar (puedes dejarlos vacíos y completarlos luego en el .env)")
                    .font(.callout).foregroundStyle(.secondary)
                ScrollView {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                        ForEach(asked, id: \.1.key) { need, k in
                            GridRow {
                                Text(k.key).font(.callout.monospaced())
                                TextField(k.comment ?? (k.value.isEmpty ? (need.target as NSString).lastPathComponent : k.value),
                                          text: Binding(get: { values[k.key] ?? "" }, set: { values[k.key] = $0 }))
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(running || finished)
                            }
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(height: min(CGFloat(asked.count) * 30 + 6, 160))
            }
        }
    }

    private var footer: some View {
        HStack {
            if running { Text("No cierres esta ventana: se está preparando el proyecto.").font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if finished {
                Button("Listo") { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Ahora no") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
                Button { Task { await runAll() } } label: {
                    Label(failure == nil ? "Instalar y levantar" : "Reintentar", systemImage: "bolt.fill")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(plan == nil || running || (!untrusted.isEmpty && !reviewed))
                .help(!untrusted.isEmpty && !reviewed ? "Revisa los comandos de la receta externa y márcala como confiable" : "")
            }
        }
    }

    /// Runs every pending step in order; stops at the first failure (Reintentar continues from there).
    private func runAll() async {
        guard let plan else { return }
        for r in untrusted { r.trust() }   // the user reviewed these exact recipes (checked toggle)
        running = true
        failure = nil
        for s in plan.pending where status[s.id] != .ok {
            status[s.id] = .running
            switch s.kind {
            case .env:
                do {
                    for need in plan.envs where "env|" + need.target == s.id {
                        try EnvFile.write(need, values: values.filter { !$0.value.isEmpty })
                    }
                } catch {
                    return fail(s, String(localized: "No pude escribir el .env: \(error.localizedDescription)"))
                }
            case .launch:
                // the catalog was reloaded meanwhile with a changed recipe: what would launch is not what was reviewed
                let p = project, only = ws.setupRunnable(project)
                let now = await Task.detached { SetupPlanner.plan(p, only: only) }.value
                if !now.unreviewed.isEmpty {
                    self.plan = now
                    status = [:]
                    reviewed = false
                    return fail(s, String(localized: "Revisa los comandos de la receta externa y márcala como confiable"))
                }
                ws.launchAfterSetup(project)
            default:
                guard let cmd = s.command else { break }
                let j = Job(title: s.title, executable: "/bin/bash", args: ["-c", cmd], directory: s.dir)
                j.displayCommand = s.title
                job = j
                j.start()
                while j.running { try? await Task.sleep(for: .milliseconds(300)) }
                if !j.succeeded && s.kind == .after {   // optional (migrations, seeds): note it and go on
                    status[s.id] = .failed
                    continue
                }
                if !j.succeeded {
                    let why = j.buffer.lines.reversed().first { BlockingRule.match($0) != nil || LineKind.of($0) == .error }
                    return fail(s, why.map { String(localized: "Falló «\(s.title)»: \($0)") } ?? String(localized: "Falló «\(s.title)» (código \(j.exitCode ?? -1))"))
                }
            }
            status[s.id] = .ok
        }
        running = false
    }

    private func fail(_ s: SetupStep, _ text: String) {
        status[s.id] = .failed
        failure = text
        running = false
        ws.notices.post(key: "setup|\(project.id)", project: project, title: String(localized: "No se pudo preparar \(project.name)"),
                        detail: text, severity: .error)
    }
}
