import SwiftUI

struct QuotaDetail: View {
    @Environment(Workspace.self) private var ws
    let account: QuotaAccount

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(account.name).font(.system(size: 15, weight: .semibold))
                HStack {
                    Text(freshness).foregroundStyle(.secondary)
                    Spacer()
                    if let plan = account.plan { Text(plan).foregroundStyle(.secondary) }
                }
                .font(.callout)
                if let email = account.email {
                    Text(email).font(.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
            Divider().padding(.horizontal, 14)
            if account.windows.isEmpty && account.error == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Consultando…").foregroundStyle(.secondary)
                }
                .font(.callout).padding(16)
            } else if account.windows.isEmpty {
                notConnected
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(account.windows.enumerated()), id: \.offset) { _, w in LimitBlock(window: w) }
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                if account.usedBy.count > 1 {
                    Text("Cuenta compartida por \(account.usedBy.formatted(.list(type: .and)))")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
        }
    }

    private var freshness: String {
        if account.stale, let u = account.updated { return String(localized: "Último dato \(quotaAgo(u))") }
        if let u = account.updated { return String(localized: "Actualizado \(quotaAgo(u))") }
        return account.error == nil ? String(localized: "Consultando…") : String(localized: "Sin datos")
    }

    private var notConnected: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(account.notConnected ? "Esta cuenta aún no está conectada." : "No se pudo leer el uso.")
                .font(.callout.weight(.medium))
            if let e = account.error {
                Text(e).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let cmd = connectCommand {
                Button("Conectar \(account.name)…") {
                    ws.tools.open(NSHomeDirectory(), agent: CodingAgent(command: cmd, name: account.name, path: ""))
                }
                .controlSize(.small)
                Text("Se abre la terminal con `\(cmd)`; al terminar, pulsa Actualizar.")
                    .font(.caption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }

    /// One-time login for each provider, in a terminal (device flow / CLI login).
    private var connectCommand: String? {
        let env = account.env.map { "\($0.key)=\(ProcessManager.q($0.value)) " }.joined()
        switch account.provider {
        case "copilot": return "codexbar config login --provider copilot"
        case "gemini": return "gemini"
        case "codex": return env + "codex login"
        case "claude": return env + "claude"
        default: return account.notConnected ? "open -a CodexBar" : nil
        }
    }
}
