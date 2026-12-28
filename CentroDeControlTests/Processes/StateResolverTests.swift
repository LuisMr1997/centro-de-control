import Testing
@testable import Centro_de_Control

/// StateResolver on synthetic process tables (no real process is touched): only a tree that listens on a port and
/// is not a tool counts as «corriendo fuera».
struct StateResolverTests {
    let web = Runnable(path: "/r/web", name: "web", kind: .web(manager: "yarn", scripts: ["dev"]))
    let app = Runnable(path: "/r/app", name: "app", kind: .mobileJS(framework: "expo", package: nil, launcher: nil))

    private func state(_ procs: [ProcInfo], ports: [Int32: [Int]] = [:], _ r: Runnable) -> RunState {
        var s = SystemState()
        for p in procs { s.procs[p.pid] = p; s.children[p.ppid, default: []].append(p.pid) }
        s.ports = ports
        let got = StateResolver.resolve([web, app], s)[r.id] ?? .stopped
        if case .external(let pids, let ports) = got { return .external(pids: pids.sorted(), ports: ports) }
        return got
    }

    @Test("agent kernel in the repo -> detenido")
    func agentKernel() {
        let kernel = ProcInfo(pid: 10, ppid: 1, name: "python3", cwd: "/r/web", args: "/Users/x/.hermes/tools/python3 -I -c import os")
        #expect(state([kernel], web) == .stopped)
    }

    @Test("node script without a port -> detenido")
    func scriptWithoutPort() {
        let script = ProcInfo(pid: 11, ppid: 1, name: "node", cwd: "/r/web/src", args: "node tools/gen.js")
        #expect(state([script], web) == .stopped)
    }

    @Test("dev server listening -> corriendo fuera")
    func devServerListening() {
        let vite = ProcInfo(pid: 20, ppid: 1, name: "node", cwd: "/r/web", args: "node /r/web/node_modules/.bin/vite")
        #expect(state([vite], ports: [20: [5173]], web) == .external(pids: [20], ports: [5173]))
    }

    @Test("Metro child listening -> corriendo fuera")
    func metroChildListening() {
        let npx = ProcInfo(pid: 30, ppid: 1, name: "node", cwd: "/r/app", args: "node npx expo start")
        let metro = ProcInfo(pid: 31, ppid: 30, name: "node", cwd: "/r/app", args: "node expo start --port 8081")
        #expect(state([npx, metro], ports: [31: [8081]], app) == .external(pids: [30, 31], ports: [8081]))
    }

    @Test("Gradle daemon with its port -> detenido")
    func gradleDaemon() {
        let gradle = ProcInfo(pid: 40, ppid: 1, name: "java", cwd: "/r/app",
                              args: "java -cp gradle.jar org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.10")
        #expect(state([gradle], ports: [40: [52011]], app) == .stopped)
    }
}
