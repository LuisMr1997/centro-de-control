import Foundation
import Testing
@testable import Centro_de_Control

/// S48: a repo start script that drives several services (run-services.sh) through its read-only `json` catalog.
struct ServiceLauncherTests {
    static let repo = "/r/back"
    /// Shape of `bash run-services.sh json` (two services kept), after the banner lines a script may print.
    static let output = """
    ╔══ banner ══╗
    {"v":1,"kind":"services","script":"/r/back/run-services.sh","logDir":"/r/back/logs","mandatory":["ConfigProvider"],\
    "preselect":["ConfigProvider","Users","Gone"],"start":{"args":["{services}"],"env":{"NO_LOG_WINDOW":"1"}},\
    "stop":{"args":["exit","{services}"],"env":{}},"services":[\
    {"name":"ConfigProvider","dir":"src/Services/ConfigProvider","port":8763,"log":"/r/back/logs/configprovider.out",\
    "buildLog":"/r/back/logs/configprovider.out.build","match":"/Services/ConfigProvider/target"},\
    {"name":"Users","dir":"src/Services/Users","port":8002,"log":"/r/back/logs/users.out",\
    "buildLog":"/r/back/logs/users.out.build","match":"/Services/Users/target"},\
    {"name":"Cms","dir":"src/Services/Cms","port":null,"log":"/r/back/logs/cms.out","match":"/Services/Cms/target"}]}
    """

    var catalog: LauncherCatalog { ServiceLauncher.parse(Self.output) ?? LauncherCatalog(v: 0, services: []) }

    @Test("only a script with a `json)` branch in its case is asked for the catalog")
    func supportsJSON() {
        #expect(ServiceLauncher.supportsJSON("case \"${1:-}\" in\n  json) print_json; exit 0 ;;\nesac"))
        #expect(ServiceLauncher.supportsJSON("case $1 in\n  catalog|json) emit ;;\nesac"))
        #expect(!ServiceLauncher.supportsJSON("#!/bin/bash\necho json\nread -p 'Selección: ' x"))
        #expect(!ServiceLauncher.supportsJSON("case $1 in\n  jsonx) x ;;\nesac"))
    }

    @Test("the catalog is read after any banner line; services keep the script's order")
    func parse() {
        let c = catalog
        #expect(c.services.map(\.name) == ["ConfigProvider", "Users", "Cms"])
        guard c.services.count == 3 else { return }
        #expect(c.services[2].port == nil && c.services[2].buildLog == nil)
        #expect(c.mandatory == ["ConfigProvider"])
        #expect(ServiceLauncher.parse("Selección: ") == nil)
        #expect(ServiceLauncher.parse("{\"v\":1,\"services\":[]}") == nil)
    }

    @Test("selection: saved choice (known names, mandatory added) > preselect > mandatory")
    func selection() {
        #expect(ServiceLauncher.selection(saved: nil, catalog) == ["ConfigProvider", "Users"])
        #expect(ServiceLauncher.selection(saved: ["Cms", "Gone"], catalog) == ["ConfigProvider", "Cms"])
        var bare = catalog
        bare.preselect = nil
        #expect(ServiceLauncher.selection(saved: nil, bare) == ["ConfigProvider"])
    }

    @Test("start/stop args: {services} becomes the names in the script's order, one per argument")
    func commands() {
        #expect(ServiceLauncher.startArgs(catalog, ["Cms", "Users"]) == ["ConfigProvider", "Users", "Cms"])
        #expect(ServiceLauncher.stopArgs(catalog, ["Cms", "Users"]) == ["exit", "Users", "Cms"])
        #expect(ServiceLauncher.startEnv(catalog) == ["NO_LOG_WINDOW": "1"])
        var bare = catalog
        bare.start = nil
        bare.stop = nil
        // without a declared command: names alone to start, `exit <names>` to stop, always headless
        #expect(ServiceLauncher.startArgs(bare, ["Users"]) == ["ConfigProvider", "Users"])
        #expect(ServiceLauncher.stopArgs(bare, ["Users"]) == ["exit", "Users"])
        #expect(ServiceLauncher.startEnv(bare) == ["NO_LOG_WINDOW": "1"])
    }

    @Test("stop leaves no log behind: the script's stop, then each stopped service's log and build log emptied")
    func stopCommand() {
        let cmd = ServiceLauncher.stopCommand(script: "/r/back/run-services.sh", catalog, ["Users", "Cms"])
        #expect(cmd.hasPrefix("bash '/r/back/run-services.sh' 'exit' 'Users' 'Cms'"))
        #expect(cmd.contains(": > '/r/back/logs/users.out'"))
        #expect(cmd.contains(": > '/r/back/logs/users.out.build'"))
        #expect(cmd.contains(": > '/r/back/logs/cms.out'"))
        #expect(!cmd.contains("configprovider"))
    }

    @Test("state per service from real processes: argv match = corriendo (with ports), cwd in its folder = arrancando")
    func states() {
        var s = SystemState()
        func add(_ p: ProcInfo, ports: [Int] = []) {
            s.procs[p.pid] = p
            s.children[p.ppid, default: []].append(p.pid)
            if !ports.isEmpty { s.ports[p.pid] = ports }
        }
        add(ProcInfo(pid: 10, ppid: 1, name: "java", cwd: "/r/back/src/Services/ConfigProvider",
                     args: "java -cp /r/back/src/Services/ConfigProvider/target/classes:x.jar App"), ports: [8763])
        add(ProcInfo(pid: 11, ppid: 10, name: "java", cwd: "/", args: "helper"), ports: [41000])
        add(ProcInfo(pid: 20, ppid: 1, name: "bash", cwd: "/r/back/src/Services/Users"))
        let st = ServiceLauncher.states(catalog, root: Self.repo, s)
        #expect(st["ConfigProvider"] == .running(pids: [10, 11], ports: [8763, 41000]))
        #expect(st["Users"] == .starting(pids: [20]))
        #expect(st["Cms"] == .stopped)
        #expect(ServiceLauncher.overall(st) == .external(pids: [10, 11, 20], ports: [8763, 41000]))
    }

    @Test("regression: nothing of the catalog alive = detenido (a pid file alone never counts)")
    func nothingRuns() {
        var s = SystemState()
        s.procs[30] = ProcInfo(pid: 30, ppid: 1, name: "java", cwd: "/elsewhere", args: "java -jar other.jar")
        let st = ServiceLauncher.states(catalog, root: Self.repo, s)
        #expect(st.values.allSatisfy { $0 == .stopped })
        #expect(ServiceLauncher.overall(st) == .stopped)
    }
}
