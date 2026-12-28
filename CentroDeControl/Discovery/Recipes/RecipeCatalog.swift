import Foundation

nonisolated struct RecipeCatalog: Sendable {
    let recipes: [Recipe]
    /// Bad user files, shown in Settings.
    let errors: [String]

    static let userFolder = NSString(string: "~/Library/Application Support/Centro de Control/recipes").expandingTildeInPath

    nonisolated(unsafe) private static var cached: RecipeCatalog?
    private static let lock = NSLock()

    /// Replaces `shared` for the code running inside `$scoped.withValue` (tests with their own recipes folder).
    @TaskLocal static var scoped: RecipeCatalog?

    static var shared: RecipeCatalog {
        if let scoped { return scoped }
        lock.lock(); defer { lock.unlock() }
        if let c = cached { return c }
        let c = load()
        cached = c
        return c
    }

    /// Re-reads the bundled catalog and the user folder (Settings > Recetas > Recargar).
    static func reload() {
        lock.lock(); cached = nil; lock.unlock()
        _ = shared
    }

    static func load(bundled: Data? = nil, userDir: String = userFolder) -> RecipeCatalog {
        var byID: [String: Recipe] = [:]
        var order: [String] = []
        var errors: [String] = []
        func add(_ list: [Recipe]) {
            for r in list {
                if byID[r.id] == nil { order.append(r.id) }
                byID[r.id] = r
            }
        }
        let data = bundled ?? Bundle.main.url(forResource: "recipes", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        if let data {
            do { add(try JSONDecoder().decode([Recipe].self, from: data)) } catch { errors.append("recipes.json: \(error)") }
        }
        for f in ((try? FileManager.default.contentsOfDirectory(atPath: userDir)) ?? []).sorted() where f.hasSuffix(".json") {
            guard let d = FileManager.default.contents(atPath: userDir + "/" + f) else { continue }
            let path = userDir + "/" + f
            func mark(_ list: [Recipe]) -> [Recipe] { list.map { var r = $0; r.origin = path; return r } }
            if let list = try? JSONDecoder().decode([Recipe].self, from: d) { add(mark(list)) }
            else if let one = try? JSONDecoder().decode(Recipe.self, from: d) { add(mark([one])) }
            else { errors.append(String(localized: "\(f): no es una receta válida")) }
        }
        let recipes = order.compactMap { byID[$0] }.enumerated()
            .sorted { ($0.element.priority ?? 0, -$0.offset) > ($1.element.priority ?? 0, -$1.offset) }.map(\.element)
        return RecipeCatalog(recipes: recipes, errors: errors)
    }

    func recipe(_ id: String) -> Recipe? { recipes.first { $0.id == id } }

    func match(_ dir: String) -> Recipe? {
        recipes.first { $0.nested != true && RecipeEngine.matches($0.detect, dir) }
    }

    var processNames: Set<String> { Set(recipes.flatMap { $0.processes ?? [] }) }
}
