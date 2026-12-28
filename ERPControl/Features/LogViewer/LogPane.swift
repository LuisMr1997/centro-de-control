import SwiftUI

struct LogPane: View {
    let tailer: LogTailer
    var missingHint: String? = nil
    @State private var filter = ""
    @State private var errorsOnly = false
    @State private var scrollToken = 0
    @AppStorage("logRaw") private var raw = false
    @AppStorage("logCompactTraces") private var compactTraces = true

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 12).padding(.vertical, 8)
            if tailer.missing {
                ContentUnavailableView("Todavía no hay log", systemImage: "doc.questionmark",
                                       description: Text(missingHint ?? tailer.path))
                    .frame(maxHeight: .infinity)
            } else {
                LogTextView(buffer: tailer.buffer, version: tailer.buffer.version, filter: filter,
                            errorsOnly: errorsOnly, scrollToEndToken: scrollToken, raw: raw, compactTraces: compactTraces)
                    .overlay {
                        // S34: an empty log says so instead of a blank pane (a finished run leaves it empty)
                        if tailer.buffer.lines.isEmpty {
                            ContentUnavailableView("Sin salida por ahora", systemImage: "text.alignleft",
                                                   description: Text(missingHint ?? String(localized: "Las líneas nuevas aparecerán aquí en cuanto se escriban.")))
                                .allowsHitTesting(false)
                        }
                    }
            }
            HStack(spacing: 12) {
                Text("^[\(tailer.buffer.lines.count) línea leída](inflect: true)").monospacedDigit().fixedSize()
                Spacer(minLength: 0)
                // S34: ~/… and cut in the middle, so both the folder and the file name stay readable
                Text(verbatim: tailer.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    .help(tailer.path)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            TextField("Filtrar líneas…", text: $filter)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
            Toggle("Solo errores", isOn: $errorsOnly).toggleStyle(.checkbox)
            Toggle("Compactar trazas", isOn: $compactTraces).toggleStyle(.checkbox)
                .help("Agrupa los frames de librerías y del runtime; los de tu código se ven siempre")
                .disabled(raw)
            Picker("", selection: $raw) {
                Text("Legible").tag(false)
                Text("Crudo").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Legible: colores por elemento y JSON vertical. Crudo: el texto tal cual.")
            Spacer()
            Button { FindInLog.show() } label: { Image(systemName: "magnifyingglass") }
                .help("Buscar en el log (⌘F)")
            Button { scrollToken += 1 } label: { Image(systemName: "arrow.down.to.line") }
                .help("Ir al final y seguir en vivo")
            Button { tailer.clearView() } label: { Image(systemName: "eraser") }
                .help("Limpiar la vista (el archivo no se toca)")
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: tailer.path)]) } label: {
                Image(systemName: "folder")
            }
            .help("Mostrar el archivo en Finder")
        }
    }
}
