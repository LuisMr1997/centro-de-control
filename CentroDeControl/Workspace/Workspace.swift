import SwiftUI
import Observation

/// Every local project, what is running, and the actions on them. Split by concern into the
/// `Workspace+*.swift` extensions; this file holds the state and the polling loops that refresh it.
@Observable
final class Workspace {
    let stack: StackModel

    /// Folder whose subfolders are the environments (~/Developer).
    var envHome: String {
        didSet { UserDefaults.standard.set(envHome, forKey: "envHome"); Task { await rescan() } }
    }
    /// Extra folders, each one an environment as a whole (~/Work/ACME).
    var extraEnvs: [String] {
        didSet { UserDefaults.standard.set(extraEnvs, forKey: "extraEnvs"); Task { await rescan() } }
    }
    /// nil = all environments.
    var selectedEnv: String? {
        didSet {
            UserDefaults.standard.set(selectedEnv, forKey: "selectedEnv")
            if let p = project(selectedProject), let e = selectedEnv, p.env != e { selectedProject = recent.first?.id }
        }
    }
    private(set) var environments: [DevEnvironment] = []
    var selectedProject: String? {
        didSet { UserDefaults.standard.set(selectedProject, forKey: "selectedProject") }
    }
    var search = ""

    private(set) var projects: [Project] = []
    private(set) var scanning = false
    private(set) var states: [String: RunState] = [:]
    /// S48: runnable id -> catalog of its multi-service start script (`<script> json`), and each service's state.
    private(set) var launchers: [String: LauncherCatalog] = [:]
    private(set) var serviceStates: [String: [String: ServiceRunState]] = [:]
    /// S39: ⌘K open, and the sheet it asked a project header to open.
    var paletteOpen = false
    var paletteRequest: PaletteRequest?
    /// Config files of running compose stacks; nil = Docker daemon not running.
    private(set) var composeRunning: Set<String>?
    /// runnable id -> its last action (build, install, compose...).
    var jobs: [String: Job] = [:]
    /// project id -> RAM/CPU of what it has running on this Mac.
    private(set) var usage: [String: Usage] = [:]
    private(set) var freeMemory: UInt64 = 0
    private let sampler = UsageSampler()
    private(set) var pinned: Set<String>
    private(set) var lastUsed: [String: Date]

    /// Projects that appeared in an environment and wait for the setup modal (S17); the first one is shown.
    var setupQueue: [String] = []
    @ObservationIgnored var knownProjects = Set(UserDefaults.standard.stringArray(forKey: "knownProjects") ?? [])
    /// S47 a: launches held back by the readiness gate, per project (run by the setup modal's last step).
    @ObservationIgnored var setupFocus: [String: SetupFocus] = [:]
    /// S47 b: runnable id -> how its last run ended by itself (shown in its panel until the next launch or stop).
    var ended: [String: RunEnd] = [:]
    /// S49 c: runnable id -> whether its running server already serves (recipes with a `ready` rule, e.g. Mule DEPLOYED).
    var launchPhases: [String: LaunchPhase] = [:]
    /// Pid whose phase is settled (ready/failed): its log is not read again until another launch.
    @ObservationIgnored var settledPhase: [String: Int32] = [:]

    let notices = NoticeCenter()
    let tools = DevTools()
    let quotas = AgentQuotas()
    let tasks = TaskCenter()
    let artifacts = ArtifactCenter()
    let destinations = DestinationCenter()
    let devices = DeviceCenter()

    @ObservationIgnored var lastServiceStates: [String: ServiceState] = [:]
    @ObservationIgnored var lastOracle: Bool?
    @ObservationIgnored var notifiedJobs: Set<UUID> = []
    @ObservationIgnored var system = SystemState()
    @ObservationIgnored private var started = false

    init(stack: StackModel) {
        self.stack = stack
        (envHome, extraEnvs) = EnvironmentSettings.load()
        selectedEnv = UserDefaults.standard.string(forKey: "selectedEnv")
        selectedProject = UserDefaults.standard.string(forKey: "selectedProject")
        pinned = Set(UserDefaults.standard.stringArray(forKey: "pinned") ?? [])
        let used = UserDefaults.standard.dictionary(forKey: "lastUsed") as? [String: Double] ?? [:]
        lastUsed = used.mapValues { Date(timeIntervalSince1970: $0) }
    }

    func togglePin(_ p: Project) {
        if pinned.contains(p.id) { pinned.remove(p.id) } else { pinned.insert(p.id) }
        UserDefaults.standard.set(Array(pinned), forKey: "pinned")
    }

    func touch(_ r: Runnable) {
        guard let p = projects.first(where: { $0.runnables.contains(r) }) else { return }
        lastUsed[p.id] = Date()
        UserDefaults.standard.set(lastUsed.mapValues { $0.timeIntervalSince1970 }, forKey: "lastUsed")
    }

    // MARK: Polling
    // Pollers assign only on change: the MenuBarExtra rebuilds its menu (closing open submenus) on every set.

    func start() {
        guard !started else { return }
        started = true
        stack.startPolling()
        Task {   // agents (re-detected: new installs show up alone), then their accounts' usage; every 5 minutes
            while !Task.isCancelled {
                await tools.detectAgents()
                await quotas.refresh(agents: tools.agents)
                try? await Task.sleep(for: .seconds(300))
            }
        }
        Task {
            await rescan()
            if LaunchHooks.stopEnvTest { await runStopEnvTest() }
            while true {
                await refreshStates()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        Task {   // new projects (clone/copy into an environment) show up alone
            while true {
                try? await Task.sleep(for: .seconds(20))
                await rescan()
            }
        }
        Task {
            while true {
                await devices.refresh()
                await devices.ensurePocketTunnels(stack)
                await devices.refreshInstalledApps(packages: androidPackages)
                await refreshOnNetworkChange()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func rescan() async {
        scanning = true
        let home = envHome, extras = extraEnvs
        let (envs, found) = await Task.detached {
            let envs = ProjectScanner.environments(home: home, extras: extras)
            return (envs, ProjectScanner.scan(envs: envs))
        }.value
        if envs != environments { environments = envs }
        if found != projects { projects = found }
        // S48: catalogs of multi-service start scripts (cached per script mtime: a rescan runs nothing new)
        let scripts = found.flatMap(\.runnables).compactMap { r -> (String, String)? in
            if case .script(let p) = r.kind { (r.id, p) } else { nil }
        }
        let catalogs = await Task.detached {
            Dictionary(scripts.compactMap { id, p in LauncherCatalogLoader.catalog(script: p).map { (id, $0) } }) { a, _ in a }
        }.value
        if catalogs != launchers { launchers = catalogs }
        detectNew(found)
        // the ERP launcher comes from the scan, not from a path fixed to one Mac
        if !stack.scriptExists, let script = found.lazy.flatMap(\.runnables).compactMap({ r -> String? in
            if case .stack(let s, _) = r.kind { return s } else { return nil } }).first {
            stack.scriptPath = script
        }
        if let e = selectedEnv, !envs.contains(where: { $0.path == e }) { selectedEnv = nil }
        scanning = false
        if selectedProject == nil { selectedProject = recent.first?.id }
        await refreshStates()
    }

    func refreshStates() async {
        let snapshot = await Task.detached { SystemProbe.snapshot() }.value
        system = snapshot
        // launched from here and ended without a stop from here (S47 b: exit code written by the launch wrapper, or the
        // pid gone/reused): never «Corriendo» again; the cause stays in the panel and the notice, the log goes
        for r in allRunnables {
            guard let rec = ProcessManager.record(for: r.id), !rec.isRunning else { continue }
            guard let end = RunEnd.report(rec, lines: RunEnd.tail(of: logPath(r), bytes: 400_000)) else {
                // a one-shot command that finished well: no notice, no red badge; its log stays readable
                if ended[r.id] != nil { ended[r.id] = nil }
                ProcessManager.clearPid(for: r.id)
                continue
            }
            let cause = end.cause.flatMap(BlockingRule.match).map { " · " + $0.title } ?? (end.needsSetup ? " · " + BlockingRule.needsSetupTitle : "")
            let why = end.cause ?? String(localized: "Revisa su log.")
            notices.post(key: r.id + "|died", project: owner(r), title: String(localized: "\(r.name): se detuvo solo\(cause)"),
                         detail: rec.exitCode.map { String(localized: "\(why) · código \(String($0))") } ?? why,
                         severity: .error, opensSetup: end.needsSetup)
            if ended[r.id] != end { ended[r.id] = end }
            ProcessManager.clearPid(for: r.id)
            // S49: the failed output stays readable (output.prev.log, «Ver salida del fallo» in the panel)
            ProcessManager.keepFailedLog(for: r.id)
            finished(r, keepFailure: true)
        }
        var next = StateResolver.resolve(allRunnables, snapshot)
        // S48: a multi-service script starts its services itself: their state comes from their own processes
        var services: [String: [String: ServiceRunState]] = [:]
        for r in allRunnables {
            guard case .script(let script) = r.kind, let c = launchers[r.id] else { continue }
            let st = ServiceLauncher.states(c, root: (script as NSString).deletingLastPathComponent, snapshot)
            services[r.id] = st
            next[r.id] = ServiceLauncher.overall(st)
        }
        if services != serviceStates { serviceStates = services }
        if next != states { states = next }
        refreshLaunchPhases()
        let roots = usageRoots()
        let sampler = sampler
        let (u, free) = await Task.detached { (sampler.measure(roots, state: snapshot), freeMemoryBytes()) }.value
        if u != usage { usage = u }
        freeMemory = free
        watchNotices()
        let hasCompose = allRunnables.contains { if case .compose = $0.kind { true } else { false } }
        if hasCompose {
            let compose = await Task.detached { Compose.running() }.value
            if compose != composeRunning { composeRunning = compose }
            // a stack that went down takes its `compose logs -f` follower with it: clear that log too
            for r in allRunnables {
                guard case .compose(let f) = r.kind, compose?.contains(f) != true,
                      ProcessManager.diedUnexpectedly(r.id + "#logs") else { continue }
                ProcessManager.clearPid(for: r.id + "#logs")
                ProcessManager.clearLog(for: r.id + "#logs")
            }
        }

        await devices.refreshAppPids(allRunnables.compactMap { r in r.androidPackage.map { (id: r.id, package: $0) } })
    }
}
