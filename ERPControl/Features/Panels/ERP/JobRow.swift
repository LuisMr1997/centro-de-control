import SwiftUI

struct JobRow: View {
    let job: Job
    var body: some View {
        HStack {
            if job.running { ProgressView().controlSize(.small) }
            else { Image(systemName: job.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(job.succeeded ? .green : .red) }
            Text(job.title).lineLimit(1)
        }
    }
}
