import SwiftUI

/// One limit: title, a thin bar of what was used, "N % usado" and when it resets, then the pace.
struct LimitBlock: View {
    let window: QuotaWindow

    var body: some View {
        let pace = QuotaPace.of(window)
        VStack(alignment: .leading, spacing: 6) {
            Text(window.title).font(.system(size: 13, weight: .semibold))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.1))
                    Capsule().fill(usedTint(window.used))
                        .frame(width: window.used > 0 ? max(5, g.size.width * min(1, window.used / 100)) : 0)
                    if let e = pace.elapsed, pace.status != .exhausted {   // where an even pace would be
                        Capsule().fill(.primary.opacity(0.35)).frame(width: 2, height: 9)
                            .offset(x: min(g.size.width - 2, g.size.width * e))
                    }
                }
            }
            .frame(height: 5)
            HStack {
                Text("\(Int(window.used.rounded())) % usado").monospacedDigit()
                Spacer()
                Text(resetText).foregroundStyle(.secondary)
            }
            .font(.callout)
            if let p = paceText(pace) {
                Text(p).font(.caption).foregroundStyle(pace.status == .fast || pace.status == .exhausted ? Color.orange : Color.secondary)
            }
        }
    }

    private var resetText: String {
        guard let r = window.resetsAt else { return window.title == CodexBarParsing.session ? String(localized: "Sin sesión abierta") : "" }
        let left = r.timeIntervalSinceNow
        return left <= 0 ? String(localized: "Ya se reinició") : String(localized: "Se reinicia en \(quotaSpan(left))")
    }

    private func paceText(_ p: QuotaPace) -> String? {
        switch p.status {
        case .exhausted:
            return window.resetsAt.map { String(localized: "Agotado · vuelve \(quotaDate($0))") } ?? String(localized: "Agotado")
        case .idle: return nil
        default:
            guard let d = p.delta else { return nil }
            let side = abs(d) < 3 ? String(localized: "Ritmo parejo") : d > 0 ? String(localized: "Ritmo: \(Int(d.rounded())) % por encima")
                : String(localized: "Ritmo: \(Int((-d).rounded())) % por debajo")
            let end = p.runsOutAt.map { String(localized: " · se acaba en \(quotaSpan($0.timeIntervalSinceNow))") } ?? String(localized: " · alcanza hasta el reinicio")
            return side + end
        }
    }
}
