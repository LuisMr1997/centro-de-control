import Foundation
import Observation

/// Android devices connected to this Mac and what the app knows about each: the selected one and the apps running
/// on it, the apk installed on every online device (S32), what a device reaches on the network (S35), the USB
/// tunnel to the pocket proxy (S26) and this Mac's LAN changes (S36). Refreshed by the Workspace's 5 s device loop.
/// Pollers assign only on change: the MenuBarExtra rebuilds its menu (closing open submenus) on every set.
@Observable
final class DeviceCenter {
    private(set) var all: [AndroidDevice] = []
    /// The device the panels act on; remembered across launches.
    var selectedSerial: String? {
        didSet { UserDefaults.standard.set(selectedSerial, forKey: "deviceSerial") }
    }
    /// runnable id -> app pid on the selected device.
    private(set) var appPids: [String: Int] = [:]
    /// S32: "serial|package" -> apk installed on each online device for every native Android app.
    private(set) var installedApps: [String: InstalledApp] = [:]
    /// S35: "serial|host:port" -> the device answered a HEAD there (asked from the device).
    private(set) var reach: [String: Bool] = [:]
    /// S50 e: project path -> why its app went to another emulator («Pixel API34 estaba ocupado por …»).
    private(set) var choiceNotes: [String: String] = [:]
    /// S50 b: project path -> serial it used last ([ProjectDeviceMemory]); the global selection stays as it is.
    private(set) var projectDevices: [String: String] {
        didSet { UserDefaults.standard.set(projectDevices, forKey: ProjectDeviceMemory.key) }
    }

    /// "serial|package" -> logcat followed for that app.
    @ObservationIgnored private(set) var logcats: [String: LogcatSession] = [:]
    /// serial -> last time `levantar-local.sh pocket` was run for it (avoids re-running while adb settles).
    @ObservationIgnored private var tunnelAttempts: [String: Date] = [:]
    /// S36: this Mac's LAN IPv4 at the last check (nil = not checked yet).
    @ObservationIgnored private var lastLAN: [String]?

    init() {
        selectedSerial = UserDefaults.standard.string(forKey: "deviceSerial")
        projectDevices = UserDefaults.standard.dictionary(forKey: ProjectDeviceMemory.key) as? [String: String] ?? [:]
    }

    // MARK: Per-project device (S50 b)

    /// Selects the device this project used last when it is online; otherwise the selection stays.
    func applyProject(_ path: String) {
        guard let serial = ProjectDeviceMemory.restore(remembered: projectDevices, project: path, online: online.map(\.serial)),
              serial != selectedSerial else { return }
        selectedSerial = serial
    }

    /// Selects [serial] and remembers it for this project only.
    func select(_ serial: String?, project: String?) {
        if serial != selectedSerial { selectedSerial = serial }
        guard let serial, let project, projectDevices[project] != serial else { return }
        projectDevices = ProjectDeviceMemory.remember(serial, project: project, in: projectDevices)
    }

    func setChoiceNote(_ note: String?, project: String) {
        if choiceNotes[project] != note { choiceNotes[project] = note }
    }

    var selected: AndroidDevice? { all.first { $0.serial == selectedSerial } }
    /// Connected and authorized (adb state `device`).
    var online: [AndroidDevice] { all.filter { $0.state == "device" } }

    // MARK: Polling

    func refresh() async {
        let list = await Task.detached { Adb.devices() }.value
        if list != all { all = list }
        let online = list.filter { $0.state == "device" }
        if selectedSerial == nil || !online.contains(where: { $0.serial == selectedSerial }) {
            // prefer a real device (the pocket) over an emulator
            let pick = online.first { !$0.isEmulator } ?? online.first
            if pick?.serial != selectedSerial { selectedSerial = pick?.serial }
        }
    }

    /// Pids of the given apps (runnable id, package) on the selected device; empty when it is offline.
    func refreshAppPids(_ apps: [(id: String, package: String)]) async {
        guard let serial = selectedSerial, all.contains(where: { $0.serial == serial && $0.state == "device" }) else {
            if !appPids.isEmpty { appPids = [:] }
            return
        }
        let pids = await Task.detached {
            // `pidof a b c` prints the pids in no fixed order, so ask per package
            Dictionary(uniqueKeysWithValues: apps.compactMap { id, pkg in Adb.pidof(pkg, serial: serial).map { (id, $0) } })
        }.value
        if pids != appPids { appPids = pids }
    }

    /// Mobile backend up -> every connected device reaches it over USB (adb reverse to the pocket proxy), with no manual `--pocket`.
    func ensurePocketTunnels(_ stack: StackModel) async {
        guard !stack.isBusy, stack.scriptExists, let movil = stack.service(role: .mobile), movil.state == .up,
              let proxy = stack.snapshot?.deps.proxyPort else { return }
        let online = self.online.map(\.serial)
        let missing = await Task.detached {
            online.filter { !Adb.hasReverse(serial: $0, device: movil.port, host: proxy) }
        }.value
        let due = missing.filter { tunnelAttempts[$0].map { Date().timeIntervalSince($0) > 30 } ?? true }
        guard !due.isEmpty else { return }
        for s in due { tunnelAttempts[s] = Date() }
        // the launcher's own command: starts the proxy if needed and reverses every connected device
        _ = try? await Shell.capture(script: stack.scriptPath, args: ["pocket"])
    }

    /// S32: base.apk installed on each online device for every given package; pulled again only when the install
    /// changes there (path, mtime or size), so «Apunta a» shows what the device really runs.
    func refreshInstalledApps(packages: Set<String>) async {
        let online = self.online
        let previous = installedApps
        let next = await Task.detached {
            var out: [String: InstalledApp] = [:]
            for d in online {
                for pkg in packages {
                    guard let fp = InstalledApks.fingerprint(serial: d.serial, package: pkg) else { continue }
                    let key = d.serial + "|" + pkg
                    if let old = previous[key], old.fingerprint == fp { out[key] = old; continue }
                    if let app = InstalledApks.read(serial: d.serial, model: d.model, package: pkg, fingerprint: fp) { out[key] = app }
                }
            }
            return out
        }.value
        if next != installedApps { installedApps = next }
    }

    /// S36: true once after this Mac's LAN IPv4 changed (Wi-Fi joined, cable plugged); what the devices answered is
    /// forgotten then, the routes changed too.
    func lanChanged() -> Bool {
        let now = HostNetwork.lanIPv4()
        defer { lastLAN = now }
        guard let before = lastLAN, before != now else { return false }
        if !reach.isEmpty { reach = [:] }
        return true
    }

    // MARK: Reach (S35)

    /// Asks the selected device whether it reaches each host:port.
    func refreshReach(_ targets: [String]) async {
        guard let serial = selectedSerial, selected?.state == "device", !targets.isEmpty else { return }
        let found = await Task.detached { DeviceReach.probe(serial: serial, targets: targets) }.value
        var next = reach
        for (t, ok) in found { next[serial + "|" + t] = ok }
        if next != reach { reach = next }
    }

    /// nil = not asked yet (or the destination has no server address).
    func reaches(_ d: Destination) -> Bool? {
        guard let serial = selectedSerial, let t = d.value(.devServer) else { return nil }
        return reach[serial + "|" + t]
    }

    // MARK: Installed apps (S32)

    /// Installed copies of a project's Android app, one per online device that has it.
    func installedApps(of project: Project) -> [InstalledApp] {
        let packages = Set(project.runnables.compactMap { r -> String? in
            if case .android(let id, _, _) = r.kind { id } else { nil }
        })
        return installedApps.values.filter { packages.contains($0.package) }.sorted { $0.serial < $1.serial }
    }

    // MARK: Logcat

    /// The logcat of an app on the selected device, started on first use.
    func logcat(package pkg: String) -> LogcatSession? {
        guard let serial = selectedSerial, selected?.state == "device" else { return nil }
        let key = serial + "|" + pkg
        if let s = logcats[key] { return s }
        let s = LogcatSession(serial: serial, package: pkg)
        logcats[key] = s
        s.start()
        return s
    }

    /// A closed app leaves no logcat behind.
    func clearLogcat(serial: String, package pkg: String) {
        logcats[serial + "|" + pkg]?.clear()
    }
}
