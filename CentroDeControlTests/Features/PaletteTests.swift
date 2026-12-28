import Testing
@testable import Centro_de_Control

/// S39: ⌘K matching and ranking.
struct PaletteTests {
    private static func item(_ name: String, _ action: PaletteItem.Action, _ tech: String) -> PaletteItem {
        let title = action == .open ? name : (action == .compileFor ? "Compilar para… \(name)" : "\(action.rawValue) \(name)")
        return PaletteItem(project: "/p/" + name, projectName: name, action: action, title: title, detail: "\(tech) · ACME")
    }

    let items = [item("erp", .open, "Java"), item("web-front-tienda", .open, "React"), item("app-movil-android", .open, "Kotlin Android"),
                 item("app-movil-android", .compileFor, "Kotlin Android"), item("web-front-tienda", .compileFor, "React"),
                 item("app-movil-tiendas", .prepare, "Expo")]

    @Test("S39 «tienda»: the project first")
    func projectFirst() {
        #expect(PaletteIndex.rank("tienda", items).first?.id == "open|/p/web-front-tienda")
    }

    @Test("S39 «compilar android»: only the Android build action")
    func onlyAndroidBuild() {
        #expect(PaletteIndex.rank("compilar android", items).map(\.id) == ["compileFor|/p/app-movil-android"])
    }

    @Test("S39 accents and case ignored")
    func accentsAndCase() {
        #expect(PaletteIndex.rank("PREPARAR Expó", items).map(\.id) == ["prepare|/p/app-movil-tiendas"])
    }

    @Test("S39 empty query: only projects")
    func emptyQuery() {
        #expect(PaletteIndex.rank("", items).allSatisfy { $0.action == .open })
    }

    @Test("S39 exact name beats longer names")
    func exactName() {
        #expect(PaletteIndex.rank("erp", items).first?.id == "open|/p/erp")
    }
}
