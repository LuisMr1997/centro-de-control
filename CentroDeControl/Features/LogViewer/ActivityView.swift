import SwiftUI

struct ActivityView: View {
    let job: Job
    @State private var scrollToken = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if job.running { ProgressView().controlSize(.small) }
                Text(job.title).font(.title3.bold()).lineLimit(1).truncationMode(.middle).help(job.title)
                Spacer()
                // S34: state with its icon, like the service and run states
                if job.running {
                    Text("En curso desde \(job.started.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary)
                } else if job.succeeded {
                    Label("Terminado", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Falló (código \(String(job.exitCode ?? -1)))", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                }
            }
            .padding(12)
            LogTextView(buffer: job.buffer, version: job.buffer.version, filter: "", errorsOnly: false,
                        scrollToEndToken: scrollToken)
        }
    }
}
