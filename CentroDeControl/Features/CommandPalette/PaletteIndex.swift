import Foundation

/// S39: what ⌘K offers and how a query matches it. Pure: covered by `PaletteTests`.
nonisolated struct PaletteItem: Identifiable, Hashable, Sendable {
    enum Action: String, Sendable { case open, compileFor, prepare, finder, pin }

    let project: String
    let projectName: String
    let action: Action
    /// «tienda-android», «Compilar para… tienda-android».
    let title: String
    /// Technology and environment: searched too («android», «acme»).
    let detail: String

    var id: String { action.rawValue + "|" + project }
}

nonisolated enum PaletteIndex {
    /// Every word of the query must appear in the title or the detail (accents and case ignored).
    static func matches(_ query: String, _ item: PaletteItem) -> Bool {
        let words = fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return item.action == .open }
        let hay = fold(item.title + " " + item.detail + " " + verbs(item.action))
        return words.allSatisfy { hay.contains($0) }
    }

    /// Opening a project first, names that start with the query before names that only contain it, then the order given.
    static func rank(_ query: String, _ items: [PaletteItem]) -> [PaletteItem] {
        let q = fold(query)
        let found = items.enumerated().filter { matches(query, $0.element) }
        return found.sorted { a, b in
            let sa = score(q, a.element), sb = score(q, b.element)
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }

    private static func score(_ q: String, _ item: PaletteItem) -> Int {
        var s = item.action == .open ? 2 : 0
        let name = fold(item.projectName)
        if let first = q.split(separator: " ").first.map(String.init) {
            if name.hasPrefix(first) { s += 4 } else if name.contains(first) { s += 1 }
        }
        if name == q { s += 8 }
        return s
    }

    /// Synonyms the user may type for each action.
    private static func verbs(_ a: PaletteItem.Action) -> String {
        switch a {
        case .open: "ir abrir open go"
        case .compileFor: "compilar build destino apuntar"
        case .prepare: "preparar instalar setup dependencias"
        case .finder: "finder carpeta folder"
        case .pin: "fijar pin"
        }
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
