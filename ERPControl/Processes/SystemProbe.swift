import Foundation
import Darwin

nonisolated enum SystemProbe {
    /// Process names that count as "this project is running" when their cwd is inside it.
    static let runtimeNames: Set<String> = ["node", "java", "bun", "deno", "python", "python3", "ruby", "php",
                                            "dotnet", "go", "uvicorn", "gunicorn", "next-server"]

    /// Runtimes of every stack: the built-in list, python3.x builds, and the processes the recipes declare.
    static func isRuntime(_ name: String) -> Bool {
        runtimeNames.contains(name) || recipeProcesses.contains(name) || name.lowercased().hasPrefix("python")
    }
    private static let recipeProcesses = RecipeCatalog.shared.processNames

    static func snapshot() -> SystemState {
        var s = SystemState()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return s }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
            let name = withUnsafePointer(to: &info.pbi_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) * 2) { String(cString: $0) }
            }
            let short = withUnsafePointer(to: &info.pbi_comm) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) { String(cString: $0) }
            }
            let ppid = Int32(info.pbi_ppid)
            let n = name.isEmpty ? short : name
            s.procs[pid] = ProcInfo(pid: pid, ppid: ppid, name: n, cwd: cwd(pid) ?? "",
                                    args: isRuntime(n) ? arguments(pid) : "")
            s.children[ppid, default: []].append(pid)
        }
        s.ports = listeningPorts()
        return s
    }

    /// argv joined by spaces (KERN_PROCARGS2: argc, exec path, padding, then the arguments).
    static func arguments(_ pid: Int32) -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return "" }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return "" }
        let argc = buf.withUnsafeBytes { $0.load(as: Int32.self) }
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }   // exec path
        while i < size && buf[i] == 0 { i += 1 }   // padding
        var out: [String] = []
        while i < size && out.count < argc {
            let start = i
            while i < size && buf[i] != 0 { i += 1 }
            out.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return out.joined(separator: " ")
    }

    static func cwd(_ pid: Int32) -> String? {
        var vpi = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vpi, size) == size else { return nil }
        return withUnsafePointer(to: &vpi.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }

    /// pid -> listening TCP ports (one lsof call, ~50 ms).
    static func listeningPorts() -> [Int32: [Int]] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var out: [Int32: Set<Int>] = [:]
        var current: Int32 = 0
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            if line.hasPrefix("p") { current = Int32(line.dropFirst()) ?? 0 }
            else if line.hasPrefix("n"), let port = line.split(separator: ":").last.flatMap({ Int($0) }) {
                out[current, default: []].insert(port)
            }
        }
        return out.mapValues { $0.sorted() }
    }

    /// SIGTERM the whole tree, SIGKILL whatever is left after a grace period.
    static func killTree(_ root: Int32, state: SystemState, grace: Double = 4) {
        let all = [root] + state.descendants(of: root)
        for p in all.reversed() { kill(p, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) {
            for p in all where kill(p, 0) == 0 { kill(p, SIGKILL) }
        }
    }
}
