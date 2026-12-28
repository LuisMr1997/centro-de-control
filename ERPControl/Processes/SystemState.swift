import Foundation

nonisolated struct ProcInfo: Sendable {
    let pid: Int32
    let ppid: Int32
    let name: String
    let cwd: String
    /// Command line, read only for runtime processes (empty for the rest).
    var args: String = ""
}

/// Snapshot of the machine: processes (with cwd) and listening TCP ports.
nonisolated struct SystemState: Sendable {
    var procs: [Int32: ProcInfo] = [:]
    var children: [Int32: [Int32]] = [:]
    var ports: [Int32: [Int]] = [:]

    func descendants(of pid: Int32) -> [Int32] {
        var out: [Int32] = []
        var stack = [pid]
        while let p = stack.popLast() {
            for c in children[p] ?? [] { out.append(c); stack.append(c) }
        }
        return out
    }

    func ports(of pids: [Int32]) -> [Int] {
        Array(Set(pids.flatMap { ports[$0] ?? [] })).sorted()
    }
}
