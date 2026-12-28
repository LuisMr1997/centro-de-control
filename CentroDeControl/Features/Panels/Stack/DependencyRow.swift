import SwiftUI

struct DependencyRow: View {
    let name: LocalizedStringKey
    let detail: String
    let up: Bool?
    /// Endpoint opened in the browser when the detail is clicked.
    var url: URL? = nil

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(up == nil ? .gray : (up! ? .green : .red)).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                if let url {
                    Link(detail, destination: url).font(.caption).lineLimit(1).truncationMode(.middle)
                        .help("Abrir \(url.absoluteString) en el navegador")
                } else {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .selectionDisabled()
    }
}
