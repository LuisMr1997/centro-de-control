import SwiftUI
import Observation

/// The local ERP stack: polls levantar-local.sh, probes its dependencies and runs one script action at a time.
@Observable
final class StackModel {
    /// No fixed path: the scan sets it from the repo that has docs_lm/levantar-local.sh (Workspace.rescan).
    static let defaultScript = ""

    var scriptPath: String {
        didSet { UserDefaults.standard.set(scriptPath, forKey: "scriptPath"); Task { await refresh() } }
    }
    /// Saved preference: the name predates the type and must not change with it.
    static let selectionKey = "erpSelection"
    var selection: Selection? = .service(StackServiceRole.backend.contractKey) {
        didSet { UserDefaults.standard.set(selection.map(Self.encode), forKey: Self.selectionKey) }
    }

    static func encode(_ s: Selection) -> String {
        switch s {
        case .service(let k): "service\t" + k
        case .file(let t, let p): "file\t\(t)\t\(p)"
        case .activity: "service\trest"
        case .tasks: "tasks"
        }
    }

    static func decode(_ s: String?) -> Selection? {
        let parts = (s ?? "").components(separatedBy: "\t")
        switch parts.first {
        case "service" where parts.count == 2: return .service(parts[1])
        case "file" where parts.count == 3: return .file(title: parts[1], path: parts[2])
        case "tasks": return .tasks
        default: return nil
        }
    }

    private(set) var snapshot: Snapshot?
    private(set) var lastError: String?
    private(set) var lastRefresh: Date?
    private(set) var oracleUp: Bool?
    private(set) var mongoUp: Bool?
    private(set) var mailUp: Bool?
    private(set) var stats: [String: (memory: UInt64, started: Date)] = [:]
    private(set) var job: Job?

    @ObservationIgnored private var tailers: [String: LogTailer] = [:]
    @ObservationIgnored private var started = false

    init() {
        scriptPath = UserDefaults.standard.string(forKey: "scriptPath") ?? Self.defaultScript
        selection = Self.decode(UserDefaults.standard.string(forKey: Self.selectionKey)) ?? .service(StackServiceRole.backend.contractKey)
    }

    var services: [ServiceInfo] { snapshot?.services ?? [] }
    /// Keys, names and roles only: what the pure rules need, and it does not change with each poll.
    var identities: [StackServiceIdentity] { services.map(\.identity) }
    var scriptExists: Bool { FileManager.default.isReadableFile(atPath: scriptPath) }
    var isBusy: Bool { job?.running == true }

    var summary: Summary {
        guard let s = snapshot else { return .unknown }
        let states = s.services.map(\.state)
        if states.contains(.error) { return .someError }
        if states.contains(.starting) || isBusy { return .starting }
        if states.allSatisfy({ $0 == .up }) { return .allUp }
        if states.allSatisfy({ $0 == .stopped }) { return .allStopped }
        return .partial
    }

    func service(_ key: String) -> ServiceInfo? { services.first { $0.key == key } }
    func service(role: StackServiceRole) -> ServiceInfo? { services.first { $0.identity.role == role } }

    /// The step of the running job that acts on this service (nil when no job touches it).
    func activity(for key: String) -> ServiceActivity? {
        guard let j = job, j.running else { return nil }
        return ServiceActivity.of(key: key, args: j.args, lines: j.buffer.lines.suffix(400))
    }

    /// True while a levantar/stop job targets the service. Reads no job output, so the menu bar menu
    /// (rebuilt on every observed change) does not close its submenus at each log line.
    func isBeingChanged(_ key: String) -> Bool {
        guard let j = job, j.running else { return false }
        return ServiceActivity.of(key: key, args: j.args, lines: []) != nil
    }

    /// The script reports both repos together; each panel shows only its own group.
    func services(of group: StackGroup) -> [ServiceInfo] { services.filter { $0.identity.group == group } }
    func isRunning(_ group: StackGroup) -> Bool { services(of: group).contains { $0.state != .stopped } }

    // MARK: Polling

    func startPolling() {
        guard !started else { return }
        started = true
        Task {
            while true {
                await refresh()
                try? await Task.sleep(for: .seconds(isBusy ? 2 : 4))
            }
        }
        Task {
            while true {
                guard snapshot != nil else { try? await Task.sleep(for: .seconds(1)); continue }
                await probeDependencies()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    func refresh() async {
        guard scriptExists else {
            lastError = scriptPath.isEmpty ? nil : String(localized: "No encuentro el script en \(scriptPath) (Ajustes, ⌘,)")
            return
        }
        do {
            let data = try await Shell.capture(script: scriptPath, args: ["json"])
            let snap = try JSONDecoder().decode(Snapshot.self, from: data)
            // Assign only on change: every assignment re-renders the menu bar menu and closes open submenus.
            if snap != snapshot { snapshot = snap }
            lastError = nil
            lastRefresh = Date()
            var next: [String: (memory: UInt64, started: Date)] = [:]
            for s in snap.services {
                if let pid = s.pid, let st = processStats(pid: pid) { next[s.key] = st }
            }
            stats = next
        } catch {
            lastError = String(localized: "No pude leer el estado: \(error.localizedDescription)")
        }
    }

    func probeDependencies() async {
        guard let d = snapshot?.deps else { return }
        async let oracle = Shell.probe(host: d.oracleHost, port: d.oraclePort)
        async let mongo = Shell.probe(host: d.mongoHost, port: 27017)
        async let mail = Shell.probe(host: "127.0.0.1", port: d.mailSmtp)
        (oracleUp, mongoUp, mailUp) = await (oracle, mongo, mail)
    }

    // MARK: Actions (all go through the script)

    func start(_ keys: [String], build: Bool) {
        let list = keys.joined(separator: ",")
        run(title: build ? String(localized: "Levantar \(label(keys))") : String(localized: "Levantar sin compilar \(label(keys))"),
            args: ["levantar", list] + (build ? [] : ["--sin-build"]))
    }

    func stop(_ keys: [String]) {
        run(title: String(localized: "Detener \(label(keys))"), args: ["stop", keys.joined(separator: ",")])
    }

    /// Stops only the given projects' services; the other project keeps running.
    func stopAll(_ groups: [StackGroup]) {
        let keys = groups.flatMap { services(of: $0).map(\.key) }
        guard !keys.isEmpty else { return }
        run(title: String(localized: "Detener \(groups.map(\.title).formatted(.list(type: .and)))"), args: ["stop", keys.joined(separator: ",")])
    }

    /// S43: where one service points (`apunta-set`); a running service is rebuilt and redeployed alone.
    func point(_ s: ServiceInfo, _ key: StackPointing.Key, to value: String) {
        let running = s.state != .stopped
        let target = value == "local" ? String(localized: "Local") : StackPointing.short(value)
        run(title: String(localized: "\(s.name) apunta a \(target)"),
            args: StackPointing.arguments(service: s.key, key: key, value: value, running: running))
    }

    /// `compilar-para` (S28): builds wars for a destination into runtime/compilados; local runs stay as they are.
    @discardableResult
    func compileFor(title: String, args: [String]) -> Job? {
        guard !isBusy, scriptExists else { return nil }
        run(title: title, args: args)
        return job
    }

    private func label(_ keys: [String]) -> String {
        if let g = [StackGroup.main, .movil].first(where: { Set(keys) == Set(services(of: $0).map(\.key)) }) { return g.title }
        return keys.compactMap { service($0)?.name ?? $0 }.joined(separator: ", ")
    }

    private func run(title: String, args: [String]) {
        guard !isBusy, scriptExists else { return }
        let j = Job(title: title, args: args, script: scriptPath)
        job = j
        selection = .activity
        j.start()
        Task { await refresh() }
    }

    // MARK: Logs and stats

    /// One shared tailer per file, for every log pane of the app.
    /// S45: the outgoing calls of a project as JSONL lines (ERP proxy / Node hook files as they are; an Android
    /// app's logcat rebuilt by AndroidOutboundParser), shown by OutboundView.
    func outboundTailer(for path: String, logcat: Bool = false) -> LogTailer {
        let key = path + "#salientes"
        if let t = tailers[key] { return t }
        var transform: ((String) -> [String])?
        if logcat { let p = AndroidOutboundParser(); transform = { p.feed($0) } }
        let t = LogTailer(path: path, transform: transform)
        tailers[key] = t
        t.start()
        return t
    }

    func tailer(for path: String) -> LogTailer {
        if let t = tailers[path] { return t }
        let t = LogTailer(path: path)
        tailers[path] = t
        t.start()
        return t
    }

    func memoryText(_ key: String) -> String {
        guard let m = stats[key]?.memory else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(m), countStyle: .memory)
    }

    func uptimeText(_ key: String) -> String {
        guard let d = stats[key]?.started else { return "—" }
        let f = DateComponentsFormatter()
        f.allowedUnits = [.day, .hour, .minute]
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        return f.string(from: d, to: Date()) ?? "-"
    }
}
