import Testing
@testable import Centro_de_Control

/// The state badge of a service follows the launcher job that is acting on it.
struct ServiceActivityTests {
    let script = "/erp/docs_lm/levantar-local.sh"

    private func activity(_ key: String, _ args: [String], _ lines: [String]) -> ServiceActivity? {
        ServiceActivity.of(key: key, args: [script] + args, lines: lines)
    }

    @Test("levantar shows each launcher step of the target service")
    func levantarSteps() {
        let args = ["levantar", "web"]
        #expect(activity("web", args, ["$ /bin/bash …", "", "== Servicios: web", "== Herramientas"]) == .preparing)
        #expect(activity("web", args, ["== Herramientas", "\u{1B}[1m== Compilando: app-web\u{1B}[0m", "log: build.log"]) == .compiling)
        #expect(activity("web", args, ["== Compilando: app-web", "== Deteniendo"]) == .stopping)
        #expect(activity("web", args, ["== Deteniendo", "== Desplegando: web"]) == .deploying)
        #expect(activity("web", args, ["== Desplegando: web", "== Arrancando"]) == .starting)
        #expect(activity("web", args, ["== Arrancando", "== Esperando despliegues", "  web ..."]) == .starting)
    }

    @Test("several services and --sin-build")
    func csvAndFlags() {
        let args = ["levantar", "rest,notif,web,tareas", "--sin-build"]
        #expect(activity("notif", args, ["== Desplegando: rest notif web tareas"]) == .deploying)
        #expect(activity("movil", args, ["== Desplegando: rest notif web tareas"]) == nil)
    }

    @Test("stop shows Deteniendo only on its services")
    func stop() {
        #expect(activity("rest", ["stop", "rest,notif"], []) == .stopping)
        #expect(activity("web", ["stop", "rest,notif"], []) == nil)
    }

    @Test("other launcher commands do not change the badge")
    func otherCommands() {
        #expect(activity("web", ["compilar-para", "pruebas", "web"], ["== Compilando para pruebas: app-web"]) == nil)
        #expect(activity("web", ["json"], []) == nil)
    }

    @Test("labels")
    func labels() {
        #expect(ServiceActivity.compiling.label == "Compilando")
        #expect(ServiceActivity.stopping.label == "Deteniendo")
    }
}
