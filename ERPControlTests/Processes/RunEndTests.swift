import Foundation
import Darwin
import Testing
@testable import Centro_de_Control

/// S47 b: a process launched by the app that ends is no longer «Corriendo»; its end keeps the exit code and the cause.
struct RunEndStateTests {
    let web = Runnable(path: "/r/web", name: "web", kind: .web(manager: "yarn", scripts: ["dev"]))

    private func resolve(_ record: LaunchRecord?, procs: [ProcInfo] = []) -> RunState {
        var s = SystemState()
        for p in procs { s.procs[p.pid] = p; s.children[p.ppid, default: []].append(p.pid) }
        return StateResolver.resolve([web], s, launched: { _ in record })[web.id] ?? .stopped
    }

    @Test("regression: a launched process that runs stays «Corriendo»")
    func runningStaysManaged() {
        let rec = LaunchRecord(pid: 50, exitCode: nil, alive: true)
        #expect(resolve(rec, procs: [ProcInfo(pid: 50, ppid: 1, name: "bash", cwd: "/r/web")]) == .managed(pid: 50, pids: [50], ports: []))
    }

    @Test("ended with an exit code -> detenido even if the pid still answers")
    func exitedIsStopped() {
        let rec = LaunchRecord(pid: 50, exitCode: 127, alive: true)
        #expect(resolve(rec, procs: [ProcInfo(pid: 50, ppid: 1, name: "bash", cwd: "/r/web")]) == .stopped)
    }
}

/// The pid/exit files the launch wrapper leaves in the run's log folder.
struct LaunchRecordTests {
    let scratch = ScratchFolder("launch-record")

    @Test("a pid reused by another process is not the launched one")
    func reusedPid() {
        // our own pid is alive, but it did not start at second 1 of 1970
        scratch.write("run/pid", "\(getpid())\n1\n")
        #expect(LaunchRecord.read(dir: scratch.path + "/run")?.isRunning == false)
    }

    @Test("regression: the launched pid with its start time is alive")
    func samePid() throws {
        let started = try #require(ProcessManager.startTime(getpid()))
        scratch.write("run/pid", "\(getpid())\n\(started)\n")
        #expect(LaunchRecord.read(dir: scratch.path + "/run")?.isRunning == true)
    }

    @Test("regression: pid files written before S47 (pid only) still work")
    func legacyPidFile() {
        scratch.write("run/pid", "\(getpid())\n")
        #expect(LaunchRecord.read(dir: scratch.path + "/run")?.isRunning == true)
    }

    private func waitEnd(_ dir: String) async -> LaunchRecord? {
        for _ in 0..<50 {
            if let r = LaunchRecord.read(dir: dir), !r.isRunning { return r }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return LaunchRecord.read(dir: dir)
    }

    @Test("the launch wrapper records the exit code of the command")
    func exitCodeRecorded() async throws {
        let dir = scratch.path + "/exit3"
        _ = try ProcessManager.launch(id: "s47-test", command: "echo hola; exit 3", cwd: scratch.path, dir: dir)
        let end = await waitEnd(dir)
        #expect(end?.exitCode == 3 && end?.isRunning == false)
    }

    @Test("regression: a long-lived command is running right after launch")
    func longLivedRunning() throws {
        let dir = scratch.path + "/sleep"
        let pid = try ProcessManager.launch(id: "s47-test", command: "exec sleep 20", cwd: scratch.path, dir: dir)
        defer { SystemProbe.killTree(pid, state: SystemProbe.snapshot(), grace: 1) }
        Thread.sleep(forTimeInterval: 0.3)
        #expect(LaunchRecord.read(dir: dir)?.isRunning == true)
    }
}

/// Why a run ended, read from its exit code and its log.
struct RunEndTests {
    // the real log of a Next.js project that pressed «Levantar» without node_modules (yarn 1 + Next.js)
    let nextWithoutModules = [
        "$ yarn run 'dev'", "node v24.15.0 · elegido por: engines.node >=22.15", "yarn run v1.22.22",
        "$ next dev -p 3100", "/bin/sh: next: command not found", "error Command failed with exit code 127.",
        "info Visit https://yarnpkg.com/en/docs/cli/run for documentation about this command.",
    ]

    @Test("command not found -> falta preparar, with the line that says what is missing")
    func commandNotFound() {
        let end = RunEnd.classify(exitCode: 1, lines: nextWithoutModules)
        #expect(end.needsSetup && end.cause == "/bin/sh: next: command not found" && end.exitCode == 1)
    }

    @Test("exit 127 alone -> falta preparar")
    func exit127() { #expect(RunEnd.classify(exitCode: 127, lines: ["$ foo"]).needsSetup) }

    @Test("port in use -> not a setup problem, cause = the error line")
    func portInUse() {
        let end = RunEnd.classify(exitCode: 1, lines: ["starting", "Error: listen EADDRINUSE: address already in use :::3000", "at Server.listen"])
        #expect(!end.needsSetup && end.cause == "Error: listen EADDRINUSE: address already in use :::3000")
    }
}

/// S47 b (verifier B1): exit 0 of a one-shot command is a normal end; only a long-lived run (a server) that ends, or a
/// non-zero exit, is «se detuvo solo».
struct RunExpectationTests {
    let scratch = ScratchFolder("run-expectation")
    private func recipe(_ id: String) -> Runnable { Runnable(path: "/r/x", name: "x", kind: .recipe(id: id)) }
    private func web(_ s: String) -> Runnable { Runnable(path: "/r/w", name: "w", kind: .web(manager: "yarn", scripts: [s])) }

    @Test("long-lived or one-shot, from the runnable kind and the recipe run metadata", arguments: [
        ("web dev", true), ("web start", true), ("web build", false), ("web lint", false), ("web test:unit", false),
        ("recipe xcode Abrir en Xcode", false), ("recipe java-maven compilar (package)", false),
        ("recipe go go run .", false), ("recipe rust cargo run", false),
        ("recipe python-django runserver", true), ("recipe java-spring-maven-module -", true),
        ("recipe java-spring-gradle bootRun", true), ("recipe rust cargo watch -x run", true),
    ] as [(String, Bool)])
    func expectation(_ spec: String, _ longLived: Bool) {
        let parts = spec.split(separator: " ", maxSplits: 2).map(String.init)
        if parts[0] == "web" {
            #expect(RunEnd.longLived(web(parts[1]), label: parts[1]) == longLived)
        } else {
            #expect(RunEnd.longLived(recipe(parts[1]), label: parts[2] == "-" ? nil : parts[2]) == longLived)
        }
    }

    @Test("Metro and repo scripts stay long-lived")
    func otherKinds() {
        #expect(RunEnd.longLived(Runnable(path: "/r/s", name: "s", kind: .script(path: "/r/s/run.sh")), label: nil))
    }

    @Test("exit 0 of a one-shot -> finished normally (no notice, no red badge)")
    func oneShotZero() {
        #expect(RunEnd.report(LaunchRecord(pid: 9, exitCode: 0, alive: false, oneShot: true), lines: ["Build succeeded"]) == nil)
    }

    @Test("exit 0 of a long-lived run -> se detuvo solo")
    func longLivedZero() {
        #expect(RunEnd.report(LaunchRecord(pid: 9, exitCode: 0, alive: false, oneShot: false), lines: ["bye"])?.exitCode == 0)
    }

    @Test("non-zero exit of a one-shot -> still an error")
    func oneShotFailure() {
        #expect(RunEnd.report(LaunchRecord(pid: 9, exitCode: 2, alive: false, oneShot: true), lines: ["error: x"])?.exitCode == 2)
    }

    @Test("the launch records whether the run is one-shot")
    func launchRecordsOneShot() throws {
        let dir = scratch.path + "/one"
        _ = try ProcessManager.launch(id: "s47-test", command: "exit 0", cwd: scratch.path, dir: dir, longLived: false)
        #expect(LaunchRecord.read(dir: dir)?.oneShot == true)
        _ = try ProcessManager.launch(id: "s47-test", command: "exit 0", cwd: scratch.path, dir: dir)
        #expect(LaunchRecord.read(dir: dir)?.oneShot == false)
    }
}
