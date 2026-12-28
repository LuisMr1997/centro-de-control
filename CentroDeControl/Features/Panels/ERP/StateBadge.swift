import SwiftUI

struct StateBadge: View {
    let state: ServiceState
    /// A launcher job acting on the service right now wins over the polled state.
    var activity: ServiceActivity? = nil

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(activity == nil ? state.color : .yellow).frame(width: 7, height: 7)
            Text(activity?.label ?? state.label).font(.caption)
        }
        .foregroundStyle(activity == nil && state == .stopped ? .secondary : .primary)
    }
}
