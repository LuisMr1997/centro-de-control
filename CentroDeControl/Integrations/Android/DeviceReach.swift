import Foundation

/// S35: can the device reach a server? Asked FROM the device (read-only): one HEAD per host:port through toybox nc,
/// all in parallel; any bytes back = it answers. adb reverse targets (127.0.0.1) count, they are what the app uses.
nonisolated enum DeviceReach {
    /// host:port the shell line accepts (it runs on the device).
    static func isSafe(_ target: String) -> Bool {
        target.range(of: #"^[A-Za-z0-9.\-]+:[0-9]{1,5}$"#, options: .regularExpression) != nil
    }

    /// One device shell line: prints «T <host:port> <first bytes of the answer>» per target.
    static func command(_ targets: [String]) -> String {
        let jobs = targets.filter(isSafe).map { t -> String in
            let host = t.split(separator: ":").dropLast().joined(separator: ":"), port = t.split(separator: ":").last ?? ""
            return "( r=$( (printf 'HEAD / HTTP/1.0\\r\\n\\r\\n'; sleep 2) | toybox nc -w 2 \(host) \(port) 2>/dev/null | head -c 12 | tr -d '\\r\\n'); echo \"T \(t) $r\" ) &"
        }
        return jobs.joined(separator: " ") + " wait"
    }

    /// «T host:port HTTP/1.1 404» -> reachable; «T host:port » -> not.
    static func parse(_ output: String) -> [String: Bool] {
        var out: [String: Bool] = [:]
        for raw in output.split(whereSeparator: \.isNewline) {
            let parts = raw.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2, parts[0] == "T", isSafe(String(parts[1])) else { continue }
            let answer = parts.count > 2 ? parts[2].trimmingCharacters(in: .whitespaces) : ""
            out[String(parts[1])] = !answer.isEmpty
        }
        return out
    }

    static func probe(serial: String, targets: [String]) -> [String: Bool] {
        let list = Array(Set(targets.filter(isSafe))).sorted()
        guard !list.isEmpty else { return [:] }
        return parse(Adb.run(["-s", serial, "shell", command(list)], timeout: 10))
    }
}
