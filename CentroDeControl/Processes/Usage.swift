import Foundation

/// RAM and CPU of what one project has running (its processes and their children).
nonisolated struct Usage: Equatable, Sendable {
    var memory: UInt64 = 0
    /// Percent of one core (200 = two cores busy), like Activity Monitor.
    var cpu: Double = 0
    var processes = 0

    static func + (a: Usage, b: Usage) -> Usage {
        Usage(memory: a.memory + b.memory, cpu: a.cpu + b.cpu, processes: a.processes + b.processes)
    }

    var memoryText: String { ByteCountFormatter.string(fromByteCount: Int64(memory), countStyle: .memory) }
    var cpuText: String { cpu < 10 ? String(format: "%.1f %%", cpu) : String(format: "%.0f %%", cpu) }
}
