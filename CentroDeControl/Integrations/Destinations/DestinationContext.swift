import Foundation

/// Inputs from the running app (or the scan diagnostics): launcher facts and artifacts already read.
nonisolated struct DestinationContext: Sendable {
    var hints = DetectionHints()
    var ctx = LocalContext()
    /// ERP: what local runs use (backend/notifications/production/database).
    var local: [String: String] = [:]
    var stackScript: String?
    var group: StackGroup?
    /// Services of the launcher's last snapshot (names of the war modules, roles); empty until it answers.
    var services: [StackServiceIdentity] = []
    /// Folder of the database profiles the launcher declares, if any.
    var dbProfilesDir: String?
    /// DB_PROPS the launcher uses now.
    var db: String?
    var artifacts: [BuildArtifact] = []
    var recipeFiles: [String] = []
    /// Keys a recipe forces to a role (recipes.json `destinations.keys`).
    var recipeKeys: [String: DestinationRole] = [:]
    var storeFolder = DestinationStore.folder
    /// Folder of the DB_PROPS profiles of the repo that holds the launcher.
    var profilesDir: String? {
        stackScript.flatMap { s in
            let root = ((s as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            return StackDestinationLauncher.profilesDir(declared: dbProfilesDir, stackRoot: root)
        }
    }
    /// `config-json` / `compilados-json` answers when the launcher has them.
    var configJSON: StackDestinationLauncher.ConfigFiles?
    var compiledJSON: [StackDestinationLauncher.Manifest]?
    /// S33: this Mac's LAN IPv4 now (device apps get «Esta Mac <IP>» from their loopback destination).
    var lanAddresses: [String] = []
    /// S37: device port -> this Mac's port (adb reverse) for ports listening on the LAN.
    var lanPortMap: [Int: Int] = [:]
}
