import SwiftUI
import AppKit

/// S45: triage of a project's outgoing calls (ERP proxy, Node hook, Android OkHttp): a table with one row per call
/// and, for the selected one, its request and response side by side (headers + body, JSON formatted).
struct OutboundView: View {
    let tailer: LogTailer
    var missingHint: String? = nil
    @State private var filter = ""
    @State private var errorsOnly = false
    @State private var selection: Int?
    @State private var cache = OutboundCache()

    struct Row: Identifiable {
        let id: Int
        let record: OutboundRecord
    }

    private var rows: [Row] {
        _ = tailer.buffer.version
        let all = cache.rows(of: tailer.buffer)
        return all.filter { (!errorsOnly || $0.record.isError) && $0.record.matches(filter) }.reversed()
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 0) {
            toolbar(count: rows.count).padding(.horizontal, 12).padding(.vertical, 8)
            if tailer.missing || cache.total == 0 {
                ContentUnavailableView("Sin llamadas salientes todavía", systemImage: "arrow.up.right.circle",
                                       description: Text(missingHint ?? String(localized: "Cada llamada que haga a otro servicio aparecerá aquí con su URL, cabeceras y bodies.")))
                    .frame(maxHeight: .infinity)
            } else {
                VSplitView {
                    table(rows).frame(maxWidth: .infinity, minHeight: 140, maxHeight: .infinity)
                    detail(rows.first { $0.id == selection }?.record)
                        .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
                }
            }
            HStack {
                Text(verbatim: tailer.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(tailer.path)
                Spacer(minLength: 0)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
    }

    private func toolbar(count: Int) -> some View {
        HStack(spacing: 10) {
            TextField("Filtrar por método, URL, estado o body…", text: $filter)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 360)
            Toggle("Solo errores", isOn: $errorsOnly).toggleStyle(.checkbox)
                .help("Estado 400 o más, o sin respuesta")
            Spacer()
            Text("^[\(count) llamada](inflect: true)").monospacedDigit().foregroundStyle(.secondary).fixedSize()
            Button { tailer.clearView(); cache = OutboundCache(); selection = nil } label: { Image(systemName: "eraser") }
                .help("Vaciar la vista (el archivo no se toca)")
        }
    }

    private func table(_ rows: [Row]) -> some View {
        Table(rows, selection: $selection) {
            TableColumn("Hora") { r in Text(verbatim: r.record.timeLabel).font(.callout.monospaced()).foregroundStyle(.secondary) }
                .width(min: 90, ideal: 96, max: 110)
            TableColumn("Método") { r in
                Text(verbatim: r.record.method).font(.callout.monospaced().bold())
                    .foregroundStyle(Color(nsColor: LogStyle.method(r.record.method)))
            }
            .width(min: 50, ideal: 60, max: 80)
            TableColumn("Estado") { r in
                Text(verbatim: r.record.statusLabel).font(.callout.monospaced().bold()).lineLimit(1)
                    .foregroundStyle(r.record.status.map { Color(nsColor: LogStyle.status($0)) } ?? .red)
                    .help(r.record.error ?? "")
            }
            .width(min: 50, ideal: 60, max: 160)
            TableColumn("Duración") { r in
                Text(verbatim: r.record.ms.map { "\($0) ms" } ?? "—").font(.callout.monospaced()).foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 70, max: 90)
            TableColumn("URL") { r in
                Text(verbatim: r.record.url).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).help(r.record.url)
            }
        }
    }

    @ViewBuilder private func detail(_ r: OutboundRecord?) -> some View {
        if let r {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(verbatim: r.method).font(.callout.monospaced().bold()).foregroundStyle(Color(nsColor: LogStyle.method(r.method)))
                    Text(verbatim: r.url).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: "→ " + r.statusLabel + (r.ms.map { " · \($0) ms" } ?? "")).font(.callout.monospaced().bold())
                        .foregroundStyle(r.status.map { Color(nsColor: LogStyle.status($0)) } ?? .red).fixedSize()
                    Spacer(minLength: 8)
                    Menu("Copiar") {
                        Button("URL") { copy(r.url) }
                        Button("Como cURL") { copy(r.curl) }
                        Button("Body de la petición") { copy(r.reqBody ?? "") }.disabled(r.reqBody == nil)
                        Button("Body de la respuesta") { copy(r.resBody ?? "") }.disabled(r.resBody == nil)
                    }
                    .fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                Divider()
                HSplitView {
                    side("Petición", headers: r.reqHeaders, body: r.reqBody, bytes: r.reqBodyBytes, truncated: r.truncated == true)
                        .frame(minWidth: 200, maxWidth: .infinity, maxHeight: .infinity)
                    side("Respuesta", headers: r.resHeaders, body: r.resBody, bytes: r.resBodyBytes, truncated: r.truncated == true,
                         error: r.error)
                        .frame(minWidth: 200, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ContentUnavailableView("Elige una llamada", systemImage: "cursorarrow.click",
                                   description: Text("Verás la petición y la respuesta: cabeceras y body."))
        }
    }

    private func side(_ title: LocalizedStringKey, headers: [String: String]?, body: String?, bytes: Int?, truncated: Bool,
                      error: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.headline)
                if let bytes, bytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)).font(.caption).foregroundStyle(.secondary)
                }
                if truncated { Text("body recortado").font(.caption).foregroundStyle(.orange) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            AttributedTextView(text: OutboundDetail.render(headers: headers, body: body, error: error))
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// Decoded rows keyed by absolute line index, so each JSONL line is parsed once.
final class OutboundCache {
    private var decoded: [Int: OutboundRecord] = [:]
    private var generation = -1
    private(set) var total = 0

    func rows(of buffer: LineBuffer) -> [OutboundView.Row] {
        if buffer.generation != generation { decoded = [:]; generation = buffer.generation }
        let start = max(buffer.firstAbsolute, buffer.endAbsolute - 2000)   // the last 2000 calls
        var out: [OutboundView.Row] = []
        for abs in start..<buffer.endAbsolute {
            if let r = decoded[abs] { out.append(.init(id: abs, record: r)); continue }
            guard let r = OutboundRecord.decode(buffer.lines[abs - buffer.firstAbsolute]) else { continue }
            decoded[abs] = r
            out.append(.init(id: abs, record: r))
        }
        decoded = decoded.filter { $0.key >= start }
        total = out.count
        return out
    }
}

/// Headers (key coloured) then the body: JSON pretty-printed vertically, any other text as it is.
enum OutboundDetail {
    static func render(headers: [String: String]?, body: String?, error: String?) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func put(_ s: String, _ c: NSColor, _ f: NSFont = LogStyle.font) {
            out.append(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c]))
        }
        if let error { put("✗ " + error + "\n\n", .systemRed, LogStyle.bold) }
        for (k, v) in (headers ?? [:]).sorted(by: { $0.key.lowercased() < $1.key.lowercased() }) {
            put(k, LogStyle.key); put(": ", LogStyle.punct); put(v + "\n", LogStyle.text)
        }
        if !(headers ?? [:]).isEmpty { put("\n", LogStyle.text) }
        guard let body, !body.isEmpty else {
            put(String(localized: "(sin body)"), LogStyle.dim)
            return out
        }
        if let (prefix, json) = JSONValue.trailing(in: body), prefix.isEmpty {
            out.append(json.pretty())
        } else {
            put(body, LogStyle.text)
        }
        return out
    }
}

/// Read-only, selectable text with its own scrolling (bodies of several thousand lines).
struct AttributedTextView: NSViewRepresentable {
    let text: NSAttributedString

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.isSelectable = true
        tv.usesFindBar = true
        tv.textContainerInset = NSSize(width: 8, height: 6)
        tv.backgroundColor = .textBackgroundColor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView, tv.textStorage?.isEqual(to: text) != true else { return }
        tv.textStorage?.setAttributedString(text)
        tv.scrollToBeginningOfDocument(nil)
    }
}
