import Foundation
import Darwin

/// Samples CPU time per pid and turns the difference between two samples into a percentage.
nonisolated final class UsageSampler: @unchecked Sendable {
    private var last: [Int32: (cpu: UInt64, at: UInt64)] = [:]
    private let lock = NSLock()

    /// `groups`: project id -> root pids. Children of each root count for that project once.
    func measure(_ groups: [String: [Int32]], state: SystemState) -> [String: Usage] {
        lock.lock(); defer { lock.unlock() }
        let now = mach_absolute_time()
        var seen: [Int32: (cpu: UInt64, at: UInt64)] = [:]
        var out: [String: Usage] = [:]
        for (id, roots) in groups {
            var pids = Set<Int32>()
            for r in roots { pids.insert(r); pids.formUnion(state.descendants(of: r)) }
            var u = Usage()
            for pid in pids {
                var info = rusage_info_v4()
                let r = withUnsafeMutablePointer(to: &info) { ptr in
                    ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
                }
                guard r == 0 else { continue }
                u.processes += 1
                u.memory += info.ri_phys_footprint
                let cpu = info.ri_user_time + info.ri_system_time
                if let prev = last[pid], now > prev.at, cpu >= prev.cpu {
                    // both values are in mach time units, so the ratio needs no timebase conversion
                    u.cpu += Double(cpu - prev.cpu) / Double(now - prev.at) * 100
                }
                seen[pid] = (cpu, now)
            }
            out[id] = u
        }
        last = seen
        return out
    }
}
