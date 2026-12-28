import SwiftUI

nonisolated func quotaDate(_ d: Date) -> String {
    d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(.autoupdatingCurrent))
}

nonisolated func quotaAgo(_ d: Date) -> String {
    let s = Int(-d.timeIntervalSinceNow)
    return s < 60 ? String(localized: "ahora") : s < 3600 ? String(localized: "hace \(s / 60) min")
        : s < 86400 ? String(localized: "hace \(s / 3600) h") : String(localized: "hace \(s / 86400) d")
}

/// "3 h 53 min", "3 d 20 h".
nonisolated func quotaSpan(_ t: TimeInterval) -> String {
    if t < 3600 { return String(localized: "\(max(1, Int(t / 60))) min") }
    if t < 86400 { return String(localized: "\(Int(t / 3600)) h \(Int(t.truncatingRemainder(dividingBy: 3600) / 60)) min") }
    return String(localized: "\(Int(t / 86400)) d \(Int(t.truncatingRemainder(dividingBy: 86400) / 3600)) h")
}

func usedTint(_ used: Double) -> Color { used >= 90 ? .red : used >= 70 ? .orange : .accentColor }
