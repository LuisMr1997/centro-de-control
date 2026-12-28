import Foundation
import Testing
@testable import Centro_de_Control

/// Folding of stack traces: the user's frames stay, whatever their package; libraries and runtimes fold (S8b).
@MainActor struct LogRendererTests {
    /// The frame stays visible in a compact trace (not replaced by the «… N líneas de framework» line).
    private func shown(_ frame: String) -> Bool {
        LogRenderer().render([frame], keep: { _ in true }).string.contains(frame.trimmingCharacters(in: .whitespaces))
    }

    @Test("S8b frames of any project stay", arguments: [
        "\tat com.acme.shop.OrderService.save(OrderService.java:42)",
        "\tat org.example.billing.Invoice.total(Invoice.kt:7) ~[classes/:na]",
        "\tat app//io.startup.api.Handler.run(Handler.java:3)",
        "\tat com.acme.shop.OrderService$$Lambda$12/0x0000000800c0.run(Unknown Source)",
        "    at handler (/srv/shop/lib/server.js:12:5)",
        "    at async /srv/shop/lib/server.js:12:5",
        "    at main (index.js:3:1)",
        "   at Acme.Shop.Orders.Save(Int32 id) in /build/Orders.cs:line 12",
    ])
    func anyProjectStays(frame: String) { #expect(shown(frame)) }

    @Test("frames with a source path stay", arguments: [
        "    at Home (http://localhost:5173/src/Home.tsx:10:3)",
        "    at webpack-internal:///(app-pages-browser)/./src/page.tsx:8:1",
        "    at Object.<anonymous> (/app/server.js:1:1)",
    ])
    func sourcePathStays(frame: String) { #expect(shown(frame)) }

    @Test("library and runtime frames fold", arguments: [
        "\tat org.springframework.web.servlet.DispatcherServlet.doGet(DispatcherServlet.java:10)",
        "\tat java.base/java.lang.Thread.run(Thread.java:840)",
        "\tat java.base@17.0.2/java.util.ArrayList.get(ArrayList.java:1)",
        "\tat jdk.proxy2/jdk.proxy2.$Proxy123.find(Unknown Source)",
        "\tat org.springframework.aop.Foo$$Lambda$14/0x0000000800c0.apply(Unknown Source)",
        "\tat org.hibernate.internal.SessionImpl.flush(SessionImpl.java:5)",
        "\tat org.mule.module.launcher.Deployer.deploy(Deployer.java:5)",
        "\tat oracle.jdbc.driver.T4CConnection.logon(T4CConnection.java:5)",
        "\tat android.os.Handler.dispatchMessage(Handler.java:106)",
        "\tat androidx.fragment.app.Fragment.onCreate(Fragment.java:1)",
        "\tat kotlinx.coroutines.DispatchedTask.run(DispatchedTask.kt:1)",
        "    at Layer.handle (/srv/shop/node_modules/express/lib/router/layer.js:95:5)",
        "    at Dep (http://localhost:5173/node_modules/.vite/deps/react.js:1:1)",
        "    at process.processTicksAndRejections (node:internal/process/task_queues:95:5)",
        "    at node:internal/main/run_main_module:23:47",
        "    at Module._compile (internal/modules/cjs/loader.js:1063:30)",
        "    at new Promise (<anonymous>)",
        "    at async Promise.all (index 0)",
        "    at apply (native)",
        "    at View",
        "   at Microsoft.AspNetCore.Mvc.Controller.Run(Object o)",
        "   at System.Threading.Tasks.Task.Execute() in /_/lib/Task.cs:line 1",
        "\t... 23 more",
        "\t... 23 common frames omitted",
    ])
    func librariesFold(frame: String) { #expect(!shown(frame)) }

    @Test("a mixed trace keeps its message and own frame, and counts what it folds")
    func mixedTrace() {
        let own = "at com.example.erp.Orders.save(Orders.java:9)"
        let text = LogRenderer().render(["java.lang.IllegalStateException: boom", "\tat java.util.List.of(List.java:1)", "\tat java.util.Map.of(Map.java:1)",
                                         "\t" + own, "\t... 3 more"], keep: { _ in true }).string
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.count == 4 && lines[0] == "java.lang.IllegalStateException: boom" && lines[1].contains("2") && lines[2] == own && lines[3].contains("1"), "\(lines)")
    }

    @Test("raw view and non-compact traces fold nothing")
    func noFolding() {
        let frame = "\tat java.lang.Thread.run(Thread.java:840)"
        for r in [LogRenderer(raw: true), LogRenderer(compactTraces: false)] {
            #expect(r.render([frame], keep: { _ in true }).string.contains("java.lang.Thread.run"))
        }
    }
}
