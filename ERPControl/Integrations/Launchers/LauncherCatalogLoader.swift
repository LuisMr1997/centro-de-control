import Foundation

/// S48: reads a start script's catalog (`bash <script> json`) once per script version. Only scripts that declare the
/// `json` branch are run, with a timeout and no stdin, so a script that ignores the argument can never hang the app.
nonisolated enum LauncherCatalogLoader {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (mtime: Date, catalog: LauncherCatalog?)] = [:]

    static func catalog(script: String, timeout: TimeInterval = 10) -> LauncherCatalog? {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: script)[.modificationDate] as? Date) ?? .distantPast
        lock.lock()
        if let hit = cache[script], hit.mtime == mtime { lock.unlock(); return hit.catalog }
        lock.unlock()
        let c = load(script: script, timeout: timeout)
        lock.lock(); cache[script] = (mtime, c); lock.unlock()
        return c
    }

    private static func load(script: String, timeout: TimeInterval) -> LauncherCatalog? {
        guard let text = RecipeEngine.readText(script), ServiceLauncher.supportsJSON(text) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script, "json"]
        p.currentDirectoryURL = URL(fileURLWithPath: script).deletingLastPathComponent()
        p.environment = Shell.environment
        p.standardInput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        guard (try? p.run()) != nil else { return nil }
        // read on a side queue: a full pipe would otherwise block the script and look like a timeout
        let box = DataBox()
        let reader = DispatchGroup()
        reader.enter()
        DispatchQueue.global(qos: .utility).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            reader.leave()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            return nil
        }
        guard reader.wait(timeout: .now() + 2) == .success, p.terminationStatus == 0 else { return nil }
        return ServiceLauncher.parse(String(decoding: box.data, as: UTF8.self))
    }
}

nonisolated private final class DataBox: @unchecked Sendable {
    var data = Data()
}
