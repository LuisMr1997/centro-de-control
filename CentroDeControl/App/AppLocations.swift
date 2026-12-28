import Foundation

/// Folders the app owns by name. What the user manages (recipes, destinations, tools, runtimes) lives in
/// ~/Library/Application Support/Centro de Control and is not listed here.
nonisolated enum AppLocations {
    static let logsFolder = "Library/Logs/CentroDeControl"
    static let cachesFolder = "Library/Caches/com.luismarin.CentroDeControl"
    static let supportFolder = "Library/Application Support/CentroDeControl"

    static let logs = root + "/" + logsFolder
    static let caches = root + "/" + cachesFolder
    static let support = root + "/" + supportFolder

    /// Home of the app under test: the tests launch and stop real processes, and their logs must not reach the
    /// user's folders (a logs folder created there would also turn the migration into a merge).
    static let testHome = NSTemporaryDirectory() + "centrodecontrol-tests-home-\(getpid())"

    private static let root = TestHost.isActive ? testHome : NSHomeDirectory()
}
