import Testing
@testable import Centro_de_Control

/// S50: a device app goes to a free emulator when the selected one shows another project's app.
struct EmulatorChoiceTests {
    private let own: Set<String> = ["com.crt_app"]
    private let avds = ["Pixel_API34", "Pixel_API34_Inventarios"]

    private func emu(_ port: Int, avd: String?, front: String?, online: Bool = true) -> EmulatorProbe {
        EmulatorProbe(serial: "emulator-\(port)", online: online, isEmulator: true, avd: avd, foreground: front, model: "sdk_gphone64_arm64")
    }

    private func phone(front: String?) -> EmulatorProbe {
        EmulatorProbe(serial: "R58N123", online: true, isEmulator: false, avd: nil, foreground: front, model: "TC22")
    }

    // MARK: Busy rule

    @Test("an emulator showing another project's app is busy; own app, launcher or system screens are free")
    func busyVsFree() {
        #expect(EmulatorChoice.isBusy(emu(5580, avd: "Pixel_API34", front: "host.exp.exponent"), own: own))
        #expect(EmulatorChoice.isBusy(emu(5580, avd: "Pixel_API34", front: "com.other.app"), own: own))
        #expect(!EmulatorChoice.isBusy(emu(5580, avd: "Pixel_API34", front: "com.crt_app"), own: own))
        #expect(!EmulatorChoice.isBusy(emu(5580, avd: "Pixel_API34", front: "com.google.android.apps.nexuslauncher"), own: own))
        #expect(!EmulatorChoice.isBusy(emu(5580, avd: "Pixel_API34", front: "com.android.launcher3"), own: own))
        #expect(!EmulatorChoice.isBusy(emu(5580, avd: "Pixel_API34", front: "com.android.systemui"), own: own))
        #expect(!EmulatorChoice.isBusy(emu(5580, avd: "Pixel_API34", front: "com.android.settings"), own: own))
        // a vendor launcher counts as free because it is the device's HOME activity, not by its name
        var vendor = emu(5580, avd: "Pixel_API34", front: "com.vendor.home")
        vendor.home = "com.vendor.home"
        #expect(!EmulatorChoice.isBusy(vendor, own: own))
        #expect(!EmulatorChoice.isBusy(emu(5580, avd: "Pixel_API34", front: nil), own: own))
    }

    @Test("S50 a: diálogos del sistema (permisos, instalador) no ocupan el emulador")
    func systemDialogsFree() {
        for p in ["com.google.android.permissioncontroller", "com.android.packageinstaller", "com.google.android.packageinstaller"] {
            #expect(!EmulatorChoice.isBusy(emu(5580, avd: "A", front: p), own: ["com.crt_app"]))
        }
        #expect(EmulatorChoice.isBusy(emu(5580, avd: "A", front: "com.x.launcherdemo"), own: ["com.crt_app"]))
    }

    @Test("m7: an applicationIdSuffix build (<own>.debug) is the project's own app")
    func suffixIsOwn() {
        #expect(!EmulatorChoice.isBusy(emu(5580, avd: "A", front: "com.crt_app.debug"), own: own))
        #expect(EmulatorChoice.isBusy(emu(5580, avd: "A", front: "com.crt_app2"), own: own))
    }

    @Test("HOME package from cmd package resolve-activity --brief")
    func homeFromResolve() {
        let out = "priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=true\ncom.google.android.apps.nexuslauncher/.NexusLauncherActivity"
        #expect(DeviceBusy.homePackage(resolve: out) == "com.google.android.apps.nexuslauncher")
        #expect(DeviceBusy.homePackage(resolve: "No activity found") == nil)
    }

    // MARK: Boot outcome (B1) and command (m3)

    private let busy = EmulatorChoice.Busy(serial: "emulator-5580", label: "Pixel API34", package: "host.exp.exponent")

    @Test("B1: a failed, timed-out, cancelled or not started boot keeps the busy emulator, rings the bell, never says «se arrancó»")
    func bootFailure() {
        #expect(EmulatorChoice.bootOutcome(JobEnd(code: 0, cancelled: false)) == .ready)
        #expect(EmulatorChoice.bootOutcome(JobEnd(code: EmulatorChoice.bootTimeoutCode, cancelled: false)) == .timeout)
        #expect(EmulatorChoice.bootOutcome(JobEnd(code: 15, cancelled: true)) == .cancelled)
        #expect(EmulatorChoice.bootOutcome(JobEnd(code: 1, cancelled: false)) == .exit(1))
        #expect(EmulatorChoice.bootOutcome(JobEnd(code: nil, cancelled: false)) == .notStarted)
        let failures: [EmulatorChoice.BootOutcome] = [.timeout, .exit(1), .cancelled, .notStarted]
        for o in failures {
            let r = EmulatorChoice.afterBoot(o, avd: "Pixel_API34_Inventarios", busy: busy)
            #expect(r.bell)
            #expect(r.note?.contains("se arrancó") == false)
            #expect(r.note?.contains("Pixel API34 Inventarios") == true)
            #expect(r.note?.contains("host.exp.exponent") == true)
        }
        // each cause reads differently
        #expect(Set(failures.compactMap { EmulatorChoice.afterBoot($0, avd: "X", busy: busy).note }).count == 4)
        // while booting the note does not claim it already started
        let booting = EmulatorChoice.boot(avd: "Pixel_API34_Inventarios", port: 5558, busy: busy).note ?? ""
        #expect(!booting.contains("se arrancó"))
    }

    @Test("B1: a boot that worked is unchanged: no bell, «se arrancó»")
    func bootSuccess() {
        let r = EmulatorChoice.afterBoot(.ready, avd: "Pixel_API34_Inventarios", busy: busy)
        #expect(!r.bell)
        #expect(r.note == "Pixel API34 estaba ocupado por host.exp.exponent: se arrancó Pixel API34 Inventarios")
    }

    /// Shell quoting state of each character: the needle must only appear inside single quotes opened outside double
    /// quotes (inside "…" a quote is literal and `$(…)` runs).
    private func onlySingleQuoted(_ needle: String, in cmd: String) -> Bool {
        enum S { case none, single, double }
        let chars = Array(cmd)
        var states: [S] = []
        var s = S.none
        var i = 0
        while i < chars.count {
            let c = chars[i]
            switch s {
            case .none:
                states.append(.none)
                if c == "'" { s = .single } else if c == "\"" { s = .double } else if c == "\\", i + 1 < chars.count { states.append(.none); i += 1 }
            case .single:
                if c == "'" { states.append(.none); s = .none } else { states.append(.single) }
            case .double:
                states.append(.double)
                if c == "\"" { s = .none } else if c == "\\", i + 1 < chars.count { states.append(.double); i += 1 }
            }
            i += 1
        }
        let n = Array(needle)
        guard n.count <= chars.count else { return false }
        var found = false
        for start in 0...(chars.count - n.count) where Array(chars[start..<start + n.count]) == n {
            found = true
            if states[start..<start + n.count].contains(where: { $0 != .single }) { return false }
        }
        return found
    }

    @Test("m3: the boot command keeps the AVD name and log path inside single quotes")
    func bootCommandQuoting() {
        let avd = "a$(touch /tmp/x)"
        let cmd = EmulatorChoice.bootCommand(emulator: "/sdk/emulator/emulator", adb: "/sdk/platform-tools/adb", avd: avd, port: 5558,
                                             logDir: "/Users/u/Library/Logs/CentroDeControl/emulators")
        #expect(onlySingleQuoted(avd, in: cmd))
        #expect(cmd.contains("-port 5558"))
        #expect(cmd.contains("exit \(EmulatorChoice.bootTimeoutCode)"))
        // the checker catches the old form
        #expect(!onlySingleQuoted(avd, in: "echo \"== Arrancando \(avd)\"; nohup e -avd '\(avd)'"))
    }

    @Test("a real device is never busy, whatever is in front")
    func realDeviceNeverBusy() {
        #expect(!EmulatorChoice.isBusy(phone(front: "com.other.app"), own: own))
    }

    @Test("Expo Go is the project's own app only for an Expo Go based project")
    func expoGoOwnership() {
        #expect(DeviceBusy.ownPackages(package: "com.example.wallet", expoGo: true) == ["com.example.wallet", "host.exp.exponent"])
        #expect(DeviceBusy.ownPackages(package: "com.crt_app", expoGo: false) == ["com.crt_app"])
        #expect(DeviceBusy.ownPackages(package: nil, expoGo: false).isEmpty)
        #expect(DeviceBusy.usesExpoGo(framework: "expo", dependencies: ["expo", "react-native"], hasAndroidFolder: false))
        #expect(!DeviceBusy.usesExpoGo(framework: "expo", dependencies: ["expo", "expo-dev-client"], hasAndroidFolder: false))
        #expect(!DeviceBusy.usesExpoGo(framework: "expo", dependencies: ["expo"], hasAndroidFolder: true))
        #expect(!DeviceBusy.usesExpoGo(framework: "react-native", dependencies: ["react-native"], hasAndroidFolder: false))
    }

    // MARK: adb / ps readings

    @Test("foreground package from dumpsys activity activities")
    func foregroundFromDumpsys() {
        let api34 = "    topResumedActivity=ActivityRecord{bcac172 u0 com.crt_app/.MainActivity t250}\n"
        #expect(DeviceBusy.foregroundPackage(dumpsys: api34) == "com.crt_app")
        let old = "  mResumedActivity: ActivityRecord{1a2b u0 host.exp.exponent/.experience.ExperienceActivity t12}\n"
        #expect(DeviceBusy.foregroundPackage(dumpsys: old) == "host.exp.exponent")
        #expect(DeviceBusy.foregroundPackage(dumpsys: "") == nil)
    }

    @Test("running emulators (port -> AVD) from ps")
    func runningFromPs() {
        let ps = """
        /sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64 -avd Pixel_API34 -port 5580 -no-snapshot-save
        /sdk/emulator/crashpad_handler --no-rate-limit --monitor-pid=37998
        /sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64 -avd Pixel_API34_Inventarios -port 5582
        /sdk/emulator/emulator @Other_AVD -no-window
        /usr/bin/grep emulator
        """
        #expect(DeviceBusy.runningEmulators(ps: ps) == [5580: "Pixel_API34", 5582: "Pixel_API34_Inventarios", 5554: "Other_AVD"])
    }

    @Test("ports taken on IPv4 or IPv6 count as used")
    func listeningPortsBothStacks() {
        let lsof = "p37998\nf38\nn127.0.0.1:5581\nf39\nn[::1]:5581\nf42\nn*:5560\nf43\nn[::1]:5562\np78366\n"
        #expect(DeviceBusy.listeningPorts(lsof: lsof) == [5581, 5560, 5562])
    }

    // MARK: Decision

    @Test("selected emulator busy -> another online free emulator")
    func switchesToFreeEmulator() {
        let devices = [emu(5580, avd: "Pixel_API34", front: "host.exp.exponent"),
                       emu(5582, avd: "Pixel_API34_Inventarios", front: "com.google.android.apps.nexuslauncher")]
        let c = EmulatorChoice.decide(selected: "emulator-5580", devices: devices, own: own, avds: avds,
                                      runningAVDs: ["Pixel_API34", "Pixel_API34_Inventarios"], usedPorts: [5580, 5581, 5582, 5583])
        #expect(c == .switchTo(serial: "emulator-5582", label: "Pixel API34 Inventarios",
                               busy: .init(serial: "emulator-5580", label: "Pixel API34", package: "host.exp.exponent")))
        // S50 e (language-independent: the catalog may render it in English)
        #expect(["Pixel API34", "host.exp.exponent", "Pixel API34 Inventarios"].allSatisfy { c.note?.contains($0) == true })
    }

    @Test("selected emulator free or own app in front -> keep")
    func keepsFreeSelection() {
        let devices = [emu(5580, avd: "Pixel_API34", front: "com.crt_app"),
                       emu(5582, avd: "Pixel_API34_Inventarios", front: "com.android.launcher3")]
        #expect(EmulatorChoice.decide(selected: "emulator-5580", devices: devices, own: own, avds: avds,
                                      runningAVDs: Set(avds), usedPorts: [5580, 5581, 5582, 5583]) == .keep)
    }

    @Test("no free online emulator -> boot a non-running AVD on the first free even port")
    func bootsFreeAVD() {
        let devices = [emu(5554, avd: "Pixel_API34", front: "host.exp.exponent")]
        let c = EmulatorChoice.decide(selected: "emulator-5554", devices: devices, own: own, avds: avds,
                                      runningAVDs: ["Pixel_API34"], usedPorts: [5554, 5555, 5556, 5557])
        #expect(c == .boot(avd: "Pixel_API34_Inventarios", port: 5558,
                           busy: .init(serial: "emulator-5554", label: "Pixel API34", package: "host.exp.exponent")))
        #expect(["Pixel API34", "host.exp.exponent", "Pixel API34 Inventarios"].allSatisfy { c.note?.contains($0) == true })
        #expect(EmulatorChoice.freePort(used: []) == 5554)
        #expect(EmulatorChoice.freePort(used: [5555]) == 5556)   // a pair is taken when either port is
        #expect(EmulatorChoice.freePort(used: Set(stride(from: 5554, through: 5585, by: 1))) == nil)
    }

    @Test("another emulator busy too and every AVD running -> none available, with the reason")
    func noneAvailable() {
        let devices = [emu(5580, avd: "Pixel_API34", front: "host.exp.exponent"),
                       emu(5582, avd: "Pixel_API34_Inventarios", front: "com.other.app")]
        let c = EmulatorChoice.decide(selected: "emulator-5580", devices: devices, own: own, avds: avds,
                                      runningAVDs: Set(avds), usedPorts: [5580, 5581, 5582, 5583])
        let busy = EmulatorChoice.Busy(serial: "emulator-5580", label: "Pixel API34", package: "host.exp.exponent")
        #expect(c == .noneFree(busy: busy, reason: .noAVD))
        #expect(c.note?.contains("host.exp.exponent") == true)
        let noPort = EmulatorChoice.decide(selected: "emulator-5580", devices: [devices[0]], own: own, avds: avds,
                                           runningAVDs: ["Pixel_API34"], usedPorts: Set(5554...5585))
        #expect(noPort == .noneFree(busy: busy, reason: .noPort))
    }

    @Test("an offline emulator is never picked")
    func offlineIgnored() {
        let devices = [emu(5580, avd: "Pixel_API34", front: "host.exp.exponent"),
                       emu(5582, avd: "Pixel_API34_Inventarios", front: nil, online: false)]
        let c = EmulatorChoice.decide(selected: "emulator-5580", devices: devices, own: own, avds: avds,
                                      runningAVDs: Set(avds), usedPorts: [5580, 5581, 5582, 5583])
        #expect(c == .noneFree(busy: .init(serial: "emulator-5580", label: "Pixel API34", package: "host.exp.exponent"), reason: .noAVD))
    }

    @Test("regression: a setup with a single real device keeps today's selection")
    func singleRealDeviceKeeps() {
        #expect(EmulatorChoice.decide(selected: "R58N123", devices: [phone(front: "com.other.app")], own: own, avds: avds,
                                      runningAVDs: [], usedPorts: []) == .keep)
        #expect(EmulatorChoice.decide(selected: nil, devices: [], own: own, avds: [], runningAVDs: [], usedPorts: []) == .keep)
        #expect(EmulatorChoice.keep.note == nil)
    }

    // MARK: Per-project memory (S50 b)

    @Test("each project gets back its own device when it is online, without touching the others")
    func perProjectMemory() {
        var map: [String: String] = [:]
        map = ProjectDeviceMemory.remember("emulator-5582", project: "/dev/orders", in: map)
        map = ProjectDeviceMemory.remember("emulator-5580", project: "/dev/wallet", in: map)
        #expect(map == ["/dev/orders": "emulator-5582", "/dev/wallet": "emulator-5580"])
        #expect(ProjectDeviceMemory.restore(remembered: map, project: "/dev/orders", online: ["emulator-5580", "emulator-5582"]) == "emulator-5582")
        #expect(ProjectDeviceMemory.restore(remembered: map, project: "/dev/wallet", online: ["emulator-5580", "emulator-5582"]) == "emulator-5580")
        #expect(ProjectDeviceMemory.restore(remembered: map, project: "/dev/orders", online: ["emulator-5580"]) == nil)
        #expect(ProjectDeviceMemory.restore(remembered: map, project: "/dev/new", online: ["emulator-5580"]) == nil)
    }

    // MARK: Metro (S50 d)

    @Test("Metro starts with file watching: no CI=1")
    func metroWatches() {
        let dir = ScratchFolder("metro")
        dir.write("package.json", #"{"dependencies":{"react-native":"0.72.4"}}"#)
        for fw in ["react-native", "expo"] {
            let r = Runnable(path: dir.path, name: "app", kind: .mobileJS(framework: fw, package: "com.crt_app", launcher: nil))
            let cmd = WebCommand.metro(for: r) ?? ""
            #expect(!cmd.contains("CI=1"))
            #expect(!cmd.contains("CI=true"))
            #expect(cmd.contains("--port 8081"))
        }
    }
}
