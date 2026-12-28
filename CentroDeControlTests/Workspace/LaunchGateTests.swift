import Foundation
import Testing
@testable import Centro_de_Control

/// S13: a panel can still show a runnable whose project left the list; its launch must not skip the recipe review.
@MainActor struct LaunchGateTests {
    let scratch = ScratchFolder("launch-gate")

    /// Whether `whenReady` runs the launch of a recipe runnable no project of the list owns, and the notice it posts.
    private func launches(_ id: String, _ catalog: RecipeCatalog) -> (ran: Bool, notices: [String]) {
        RecipeCatalog.$scoped.withValue(catalog) {
            let ws = Workspace(stack: StackModel())
            let r = Runnable(path: scratch.path, name: "gone", kind: .recipe(id: id))
            #expect(ws.owner(r) == nil)
            var ran = false
            ws.whenReady(r) { ran = true }
            return (ran, ws.notices.items.map(\.detail))
        }
    }

    @Test("project gone from the list: an unreviewed user recipe, or one no longer in the catalog, does not launch")
    func refuses() {
        let id = "s13-gone-\(UUID().uuidString)"
        scratch.write("user/r.json", #"{"id":"\#(id)","name":"Gone","language":"X","detect":{"files":["x"]},"run":[{"run":"true"}]}"#)
        let catalog = RecipeCatalog.load(bundled: Data("[]".utf8), userDir: scratch.path + "/user")
        #expect(catalog.recipe(id)?.isTrusted == false)
        for missing in [id, "s13-no-such-recipe"] {
            let r = launches(missing, catalog)
            #expect(!r.ran && r.notices == [String(localized: "Revisa los comandos de la receta externa y márcala como confiable")], "\(missing)")
        }
    }

    @Test("project gone from the list: bundled recipes and other projects launch as before")
    func launchesTrusted() {
        #expect(launches("go", .shared).ran)
        var ran = false
        Workspace(stack: StackModel()).whenReady(Runnable(path: scratch.path, name: "web", kind: .web(manager: "npm", scripts: ["dev"]))) { ran = true }
        #expect(ran)
    }
}
