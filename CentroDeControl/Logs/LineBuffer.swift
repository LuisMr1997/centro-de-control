import Foundation
import Observation

/// Append-only line store shared by file tails and script output. Bounded so memory stays flat.
@Observable
final class LineBuffer {
    private(set) var lines: [String] = []
    /// Absolute index of `lines[0]` (lines dropped by the cap are counted here).
    private(set) var firstAbsolute = 0
    /// Bumps on every change; views read it to refresh.
    private(set) var version = 0
    /// Bumps when existing lines go away (reset or trim): views must redraw from scratch.
    private(set) var generation = 0

    private let cap = 60_000
    private let trimTo = 50_000

    var endAbsolute: Int { firstAbsolute + lines.count }

    func append(_ new: [String]) {
        guard !new.isEmpty else { return }
        lines.append(contentsOf: new)
        if lines.count > cap {
            let drop = lines.count - trimTo
            lines.removeFirst(drop)
            firstAbsolute += drop
            generation += 1
        }
        version += 1
    }

    func reset() {
        lines.removeAll(keepingCapacity: true)
        firstAbsolute = 0
        generation += 1
        version += 1
    }
}
