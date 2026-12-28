import SwiftUI

/// Popover modeled on CodexBar's menu: account switcher, the selected account's limits, and actions.
struct AgentQuotaList: View {
    @Environment(Workspace.self) private var ws
    @AppStorage("quotaSelected") private var selected = ""
    @State private var installJob: Job?

    var body: some View {
        let accounts = ws.quotas.accounts
        let current = accounts.first { $0.id == selected } ?? accounts.first
        VStack(alignment: .leading, spacing: 0) {
            if QuotaLoader.cli == nil {
                missingCodexBar
            } else if accounts.isEmpty {
                Text(ws.quotas.loading ? "Consultando tus agentes…" : "No encontré agentes con límites de uso.")
                    .foregroundStyle(.secondary).padding(16)
            } else {
                switcher(accounts, current: current)
                Divider().padding(.horizontal, 14)
                if let a = current { QuotaDetail(account: a) }
            }
            Divider().padding(.horizontal, 14)
            footer
        }
        .frame(width: 340)
        .task {   // fresh numbers when the panel opens (at most every 2 minutes)
            if (ws.quotas.lastRefresh.map { Date().timeIntervalSince($0) > 120 } ?? true) {
                await ws.quotas.refresh(agents: ws.tools.agents)
            }
        }
    }

    private func switcher(_ accounts: [QuotaAccount], current: QuotaAccount?) -> some View {
        // up to 6 tabs share the width; more than that scroll
        let fits = accounts.count <= 6
        let tabs = HStack(spacing: 2) {
            ForEach(accounts) { a in tab(a, on: a.id == current?.id, flexible: fits) }
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
        return Group {
            if fits { tabs } else { ScrollView(.horizontal, showsIndicators: false) { tabs } }
        }
    }

    private func tab(_ a: QuotaAccount, on: Bool, flexible: Bool) -> some View {
        Button { selected = a.id } label: {
            VStack(spacing: 3) {
                ProviderGlyph(provider: a.provider, size: 17)
                Text(a.name.components(separatedBy: " · ").last ?? a.name)
                    .font(.system(size: 10.5, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                Capsule().fill(.primary.opacity(on ? 0.25 : 0.12))
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(on ? Color.white : usedTint(a.tightest?.used ?? 0))
                                .frame(width: g.size.width * min(1, (a.tightest?.used ?? 0) / 100))
                        }
                    }
                    .frame(width: 36, height: 3)
                    .opacity(a.tightest == nil ? 0 : 1)
            }
            .foregroundStyle(on ? Color.white : Color.primary.opacity(a.windows.isEmpty ? 0.45 : 0.85))
            .frame(maxWidth: flexible ? .infinity : nil)
            .frame(width: flexible ? nil : 58, height: 50)
            .background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(a.usedBy.joined(separator: ", "))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuRow(title: ws.quotas.loading ? "Actualizando…" : "Actualizar", icon: "arrow.clockwise",
                    trailing: ws.quotas.lastRefresh.map { quotaAgo($0) }) {
                Task { await ws.quotas.refresh(agents: ws.tools.agents) }
            }
            .disabled(ws.quotas.loading)
            MenuRow(title: "Abrir CodexBar", icon: "gauge.with.dots.needle.67percent", trailing: nil) {
                NSWorkspace.shared.open(URL(fileURLWithPath: QuotaLoader.appPath))
            }
        }
        .padding(.vertical, 6)
    }

    private var missingCodexBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Falta CodexBar").font(.headline)
            Text("El uso de cada agente se lee con CodexBar (gratis, open source, MIT). Se descarga su versión de línea de comandos desde GitHub, se verifica su firma SHA-256 y queda dentro de la carpeta de la app; no necesita Homebrew.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let job = installJob {
                HStack(spacing: 6) {
                    if job.running { ProgressView().controlSize(.small) }
                    Text(job.running ? String(localized: "Instalando…") : job.succeeded ? String(localized: "Instalado")
                         : (job.buffer.lines.last(where: { !$0.isEmpty && !$0.hasPrefix("✘") }) ?? String(localized: "Falló")))
                        .font(.callout).foregroundStyle(job.running ? Color.secondary : job.succeeded ? Color.green : Color.red)
                }
                .onChange(of: job.running) { _, running in
                    if !running && job.succeeded { Task { await ws.quotas.refresh(agents: ws.tools.agents) } }
                }
            }
            Button {
                let j = Job(title: String(localized: "Instalar CodexBar"), executable: "/bin/bash", args: ["-c", ToolLocator.codexbarInstall], directory: nil)
                installJob = j
                j.start()
            } label: { Label("Instalar CodexBar", systemImage: "arrow.down.circle") }
            .disabled(installJob?.running == true)
        }
        .padding(16)
    }
}
