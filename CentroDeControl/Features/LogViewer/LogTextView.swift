import SwiftUI
import AppKit

/// Native text view for logs: real scrolling, selection, copy and the system find bar (⌘F).
/// Follows the end only while you are already at the bottom, like a terminal, but without
/// losing your place when you scroll up.
struct LogTextView: NSViewRepresentable {
    let buffer: LineBuffer
    let version: Int
    let filter: String
    let errorsOnly: Bool
    let scrollToEndToken: Int
    var raw = false
    var compactTraces = true

    /// Last log view shown, so the Find menu works even if the text view has no focus.
    static weak var current: NSTextView?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.layoutManager?.allowsNonContiguousLayout = true
        tv.font = Coordinator.font
        context.coordinator.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        guard let tv = c.textView, let storage = tv.textStorage else { return }
        Self.current = tv
        let key = "\(filter)|\(errorsOnly)|\(raw)|\(compactTraces)"
        let renderer = LogRenderer(raw: raw, compactTraces: compactTraces)
        let id = ObjectIdentifier(buffer)
        let wasAtBottom = c.isAtBottom(scroll)

        if c.bufferID != id || c.generation != buffer.generation || c.filterKey != key {
            c.bufferID = id
            c.generation = buffer.generation
            c.filterKey = key
            // without a filter only the newest lines are drawn (fast); a filter searches everything
            let lines = filter.isEmpty && !errorsOnly ? buffer.lines.suffix(Coordinator.window) : buffer.lines[...]
            storage.setAttributedString(c.render(lines, renderer: renderer, filter: filter, errorsOnly: errorsOnly))
            c.renderedEnd = buffer.endAbsolute
            c.scrollToEnd(tv)
        } else if buffer.endAbsolute > c.renderedEnd {
            let from = max(0, c.renderedEnd - buffer.firstAbsolute)
            let chunk = c.render(buffer.lines[from...], renderer: renderer, filter: filter, errorsOnly: errorsOnly)
            c.renderedEnd = buffer.endAbsolute
            if chunk.length > 0 {
                storage.append(chunk)
                if wasAtBottom { c.scrollToEnd(tv) }
            }
        }
        if c.scrollToken != scrollToEndToken {
            c.scrollToken = scrollToEndToken
            c.scrollToEnd(tv)
        }
    }

    final class Coordinator {
        static let font = LogStyle.font
        static let window = 8_000
        weak var textView: NSTextView?
        var bufferID: ObjectIdentifier?
        var generation = -1
        var filterKey = ""
        var renderedEnd = 0
        var scrollToken = 0

        func isAtBottom(_ scroll: NSScrollView) -> Bool {
            guard let doc = scroll.documentView else { return true }
            let visible = scroll.contentView.documentVisibleRect
            return visible.maxY >= doc.bounds.height - 40
        }

        func scrollToEnd(_ tv: NSTextView) {
            // After SwiftUI finishes the layout pass; earlier the view has no final size.
            DispatchQueue.main.async { [weak tv] in
                guard let tv, let length = tv.textStorage?.length else { return }
                tv.scrollRangeToVisible(NSRange(location: length, length: 0))
            }
        }

        func render<C: Collection>(_ lines: C, renderer: LogRenderer, filter: String, errorsOnly: Bool) -> NSAttributedString where C.Element == String {
            let needle = filter.trimmingCharacters(in: .whitespaces)
            let text = renderer.render(lines) { line in
                if errorsOnly {
                    let kind = LineKind.of(line)
                    if kind != .error && kind != .trace { return false }
                }
                return needle.isEmpty || line.range(of: needle, options: .caseInsensitive) != nil
            }
            // URLs and localhost:port in the log open the browser on click
            let found = LogLinks.find(in: text.string)
            guard !found.isEmpty else { return text }
            let out = NSMutableAttributedString(attributedString: text)
            for (range, url) in found { out.addAttribute(.link, value: url, range: range) }
            return out
        }
    }
}
