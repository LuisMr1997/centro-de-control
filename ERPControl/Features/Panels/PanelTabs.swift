import SwiftUI

/// S34: the tabs inside a panel (logs / activity / war): leading-aligned with the content and only as wide as
/// their labels, so a long label never pushes the control off the pane. Keep labels short; a job's full title is
/// shown by `ActivityView`, its tab is «Actividad».
struct PanelTabs<Tag: Hashable, Content: View>: View {
    @Binding var selection: Tag
    @ViewBuilder let content: Content

    var body: some View {
        Picker("", selection: $selection) { content }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
