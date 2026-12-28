import Foundation

/// Where the environments live: the stored choice, or the first-launch value, stored so it never changes alone.
nonisolated enum EnvironmentSettings {
    static func load(from d: UserDefaults = .standard, userHome: String = NSHomeDirectory()) -> (home: String, extras: [String]) {
        if d.string(forKey: "envHome") == nil {
            // One-time migration: installs that already have data and never chose a folder relied on the fixed
            // defaults of the first versions, so they keep them; a new install detects its folder.
            let existing = d.object(forKey: "knownProjects") != nil || d.object(forKey: "selectedProject") != nil
            d.set(existing ? userHome + "/Documents/DEV" : MachinePaths.detectProjectsHome(userHome: userHome), forKey: "envHome")
            if d.stringArray(forKey: "extraEnvs") == nil {
                let extra = userHome + "/ideas/ideas"
                d.set(existing && FileManager.default.fileExists(atPath: extra) ? [extra] : [], forKey: "extraEnvs")
            }
        }
        return (d.string(forKey: "envHome") ?? MachinePaths.detectProjectsHome(userHome: userHome), d.stringArray(forKey: "extraEnvs") ?? [])
    }
}
