import SwiftUI

struct RunStateView: View {
    let state: RunState
    /// The repo's launcher writes a log the app reads, so "external" is not a problem there.
    var ownsLog = false
    /// S47 b: how the last run launched by the app ended by itself (red, with its exit code).
    var end: RunEnd? = nil
    /// S49 c: the process runs but the server is still deploying, or its deployment failed.
    var phase: LaunchPhase? = nil

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
            ForEach(state.ports, id: \.self) { port in
                Link(":" + String(port), destination: URL(string: "http://localhost:" + String(port))!)
            }
        }
    }

    private var color: Color {
        switch state {
        case .stopped: end == nil ? .gray : .red
        case .managed:
            switch phase {
            case .starting: .orange
            case .failed: .red
            default: .green
            }
        case .external: ownsLog ? .green : .orange
        }
    }

    private var label: String {
        switch state {
        case .stopped:
            if let end { end.exitCode.map { String(localized: "Se detuvo solo · código \(String($0))") } ?? String(localized: "Se detuvo solo") }
            else { String(localized: "Detenido") }
        case .managed(let pid, _, _):
            switch phase {
            case .starting: String(localized: "Arrancando · pid \(String(pid))")
            case .failed: String(localized: "No se desplegó · pid \(String(pid))")
            default: String(localized: "Corriendo · pid \(String(pid))")
            }
        case .external(let pids, _):
            ownsLog ? String(localized: "Corriendo · pid \(String(pids.sorted().first ?? 0))")
                : String(localized: "Corriendo fuera del Centro de Control · pid \(String(pids.sorted().first ?? 0))")
        }
    }
}
