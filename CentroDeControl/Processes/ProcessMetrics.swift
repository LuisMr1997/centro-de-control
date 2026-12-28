import Foundation
import Darwin

/// Physical footprint (what Activity Monitor shows as Memory) and start time of a process.
nonisolated func processStats(pid: Int32) -> (memory: UInt64, started: Date)? {
    var usage = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &usage) { ptr in
        ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    guard r == 0 else { return nil }
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    let started = Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
    return (usage.ri_phys_footprint, started)
}

/// Free + inactive + purgeable memory, roughly what Activity Monitor calls available.
nonisolated func freeMemoryBytes() -> UInt64 {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let r = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    guard r == KERN_SUCCESS else { return 0 }
    // getpagesize(), not vm_kernel_page_size: Swift 6 rejects that global mutable var
    let page = UInt64(getpagesize())
    return (UInt64(stats.free_count) + UInt64(stats.inactive_count) + UInt64(stats.purgeable_count)) * page
}
