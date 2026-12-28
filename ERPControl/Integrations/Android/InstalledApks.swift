import Foundation

/// S32: the apk a device really runs, read from the device (never app/build/outputs).
nonisolated struct InstalledApp: Sendable, Equatable, Identifiable {
    let serial: String
    let model: String
    let package: String
    let fingerprint: InstalledApks.Fingerprint
    /// Local copy of the device's base.apk (cache).
    let localPath: String
    let inspection: ArtifactInspection

    var id: String { serial + "|" + package }
    var deviceName: String { model.replacingOccurrences(of: "_", with: " ") }
}

nonisolated enum InstalledApks {
    /// What identifies the installed base.apk on the device: a new install changes path, mtime or size.
    struct Fingerprint: Sendable, Hashable {
        let devicePath: String
        let mtime: Int
        let size: Int64
        var version: String?
        var updated: String?
    }

    static var cacheDir: String {
        NSHomeDirectory() + "/Library/Caches/com.luismarin.ERPControl/installed-apks"
    }

    /// Output of the shell line in `fingerprint`: "<path>|<mtime>|<size>" plus dumpsys lines. nil = not installed.
    static func parse(_ output: String) -> Fingerprint? {
        var fp: Fingerprint?
        var version: String?, updated: String?
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let parts = line.split(separator: "|")
            if fp == nil, parts.count == 3, parts[0].hasPrefix("/"), let m = Int(parts[1]), let s = Int64(parts[2]) {
                fp = Fingerprint(devicePath: String(parts[0]), mtime: m, size: s)
            } else if version == nil, line.hasPrefix("versionName=") {
                version = String(line.dropFirst("versionName=".count))
            } else if updated == nil, line.hasPrefix("lastUpdateTime=") {
                updated = String(line.dropFirst("lastUpdateTime=".count))
            }
        }
        fp?.version = version
        fp?.updated = updated
        return fp
    }

    /// One adb call (read-only). nil = the package is not installed or the device did not answer.
    static func fingerprint(serial: String, package: String) -> Fingerprint? {
        // the package goes inside a device shell line: accept only an applicationId
        guard package.range(of: #"^[A-Za-z0-9_.]+$"#, options: .regularExpression) != nil else { return nil }
        let line = "p=$(pm path \(package) 2>/dev/null | grep -m1 'base.apk' | cut -d: -f2); "
            + "[ -n \"$p\" ] && stat -c '%n|%Y|%s' \"$p\" && dumpsys package \(package) 2>/dev/null | grep -E 'versionName=|lastUpdateTime='"
        return parse(Adb.run(["-s", serial, "shell", line]))
    }

    static func localPath(serial: String, package: String) -> String {
        let safe = serial.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" }
        return cacheDir + "/" + String(safe) + "-" + package + ".apk"
    }

    /// Copies base.apk off the device (reuses the cached copy when it is the same file) and inspects it.
    static func read(serial: String, model: String, package: String, fingerprint fp: Fingerprint) -> InstalledApp? {
        let fm = FileManager.default
        let local = localPath(serial: serial, package: package)
        let mtime = Date(timeIntervalSince1970: TimeInterval(fp.mtime))
        if !isCached(local, fp) {
            try? fm.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
            let part = local + ".part"
            try? fm.removeItem(atPath: part)
            _ = Adb.run(["-s", serial, "pull", fp.devicePath, part], timeout: 180)
            let size = (try? fm.attributesOfItem(atPath: part))?[.size] as? NSNumber
            guard size?.int64Value == fp.size else { try? fm.removeItem(atPath: part); return nil }
            try? fm.removeItem(atPath: local)
            guard (try? fm.moveItem(atPath: part, toPath: local)) != nil else { return nil }
            // the copy carries the device's install time: an unchanged install is never pulled again
            try? fm.setAttributes([.modificationDate: mtime], ofItemAtPath: local)
        }
        let inspection = ArtifactInspector.inspect(path: local, kind: .apk, mtime: mtime, size: fp.size, firstParty: [])
        return InstalledApp(serial: serial, model: model, package: package, fingerprint: fp, localPath: local, inspection: inspection)
    }

    private static func isCached(_ local: String, _ fp: Fingerprint) -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: local),
              let size = a[.size] as? NSNumber, let date = a[.modificationDate] as? Date else { return false }
        return size.int64Value == fp.size && Int(date.timeIntervalSince1970) == fp.mtime
    }
}
