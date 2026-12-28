import Foundation
import Testing
@testable import Centro_de_Control

/// First-launch folder of the environments and the one-time migration of older installs (S8a), on a scratch
/// home and a scratch defaults domain.
final class EnvironmentSettingsTests {
    private let home = ScratchFolder("env-home")
    private let defaults: UserDefaults

    /// The suite is a path inside the scratch folder: nothing is written to ~/Library/Preferences.
    init() { defaults = UserDefaults(suiteName: home.path + "/defaults")! }

    private func load() -> (home: String, extras: [String]) { EnvironmentSettings.load(from: defaults, userHome: home.path) }

    @Test("S8a new install without a code folder: ~/Developer, no extra folders")
    func newInstall() {
        let s = load()
        #expect(s.home == home.path + "/Developer" && s.extras == [])
        #expect(defaults.string(forKey: "envHome") == home.path + "/Developer" && defaults.stringArray(forKey: "extraEnvs") == [])
    }

    @Test("new install: an existing extra folder of the old defaults is not picked up")
    func newInstallIgnoresOldExtra() {
        home.mkdir("ideas/ideas")
        #expect(load().extras == [])
    }

    @Test("new install: the code folder with the most repositories is still detected")
    func newInstallDetects() {
        home.mkdir("Developer")
        home.mkdir("Projects/team/app/.git")
        #expect(load().home == home.path + "/Projects")
    }

    @Test("existing data without a setting: the old folders are kept and stored", arguments: ["knownProjects", "selectedProject"])
    func migration(key: String) {
        home.mkdir("ideas/ideas")
        home.mkdir("Projects/team/app/.git")   // detection would choose this one
        defaults.set(key == "knownProjects" ? ["/p/a"] as Any : "/p/a", forKey: key)
        let s = load()
        #expect(s.home == home.path + "/Documents/DEV" && s.extras == [home.path + "/ideas/ideas"])
        #expect(defaults.string(forKey: "envHome") == s.home && defaults.stringArray(forKey: "extraEnvs") == s.extras)
    }

    @Test("migration runs once: later choices stay")
    func migrationOnce() {
        home.mkdir("ideas/ideas")
        defaults.set(["/p/a"], forKey: "knownProjects")
        _ = load()
        defaults.set("/elsewhere", forKey: "envHome")
        defaults.set([String](), forKey: "extraEnvs")
        let s = load()
        #expect(s.home == "/elsewhere" && s.extras == [])
    }

    @Test("an explicit setting is never touched")
    func explicitKept() {
        home.mkdir("ideas/ideas")
        defaults.set(["/p/a"], forKey: "knownProjects")
        defaults.set("/mine", forKey: "envHome")
        defaults.set(["/mine/extra"], forKey: "extraEnvs")
        let s = load()
        #expect(s.home == "/mine" && s.extras == ["/mine/extra"])
    }
}
