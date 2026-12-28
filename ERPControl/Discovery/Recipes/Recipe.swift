import Foundation

/// A declarative recipe: how to recognise a kind of project and run it in DEV mode on this Mac (S18).
/// Bundled in recipes.json; files in the user's recipes folder add new ones or replace a bundled one by id.
nonisolated struct Recipe: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let name: String
    let language: String
    var icon: String?
    /// Higher wins when several recipes match the same folder (framework > language > generic).
    var priority: Int?
    let detect: Detect
    var runtime: Runtime?
    var tools: [Tool]?
    /// First entry whose `when` holds is the install command.
    var install: [Step]?
    /// Any of these paths exists = dependencies already installed.
    var installed: [String]?
    /// Command that exits 0 when dependencies are installed (used when there is no marker path).
    var installedCheck: String?
    /// Run after install and after the .env is written (e.g. `php artisan key:generate`); every matching entry runs.
    var after: [Step]?
    /// Command prefix that runs inside the project's environment (uv run , poetry run , .venv/bin/); first match.
    var exec: [Prefix]?
    /// Dev commands, first matching one is the default; others are offered in the picker.
    let run: [Step]
    var port: Int?
    /// .env keys the project generates itself (not asked to the user).
    var envGenerated: [String]?
    /// Extra process names that mean "this project is running" when started outside the app.
    var processes: [String]?
    /// Badge in the project list: text (defaults to the name) and brand colour (#RRGGBB).
    var badge: String?
    var color: String?
    /// Build outputs relative to the project (globs, `**` allowed): shown under "Compilados" (S27).
    var artifacts: [String]?
    /// Config files a destination writes (S28) and keys forced to a role (`"API_URL": "apiBase"`).
    var destinations: DestinationFiles?
    /// S47 d: only for apps found inside a multi-module build (`NestedApps`), never the generic match of a folder.
    var nested: Bool?
    /// S47 d: the framework config whose required variables are asked and loaded from the app's `.env` ("spring").
    var configEnv: String?
    /// S49: the application server the app is deployed into before it runs (`mule3`: Mule 3 CE standalone runtime).
    var container: String?
    /// S49 c: log lines that mean the launched server is serving / failed to deploy (the process alone is not enough).
    var ready: Ready?
    /// nil = bundled with the app; otherwise the user file it came from (not part of the JSON).
    var origin: String?

    enum CodingKeys: String, CodingKey {
        case id, name, language, icon, priority, detect, runtime, tools, install, installed, installedCheck, after, exec, run, port,
             envGenerated, processes, badge, color, artifacts, destinations, nested, configEnv, container, ready
    }

    struct Ready: Codable, Hashable, Sendable {
        /// Regex (case-insensitive, per line): the server is up.
        let log: String
        /// Regex: the deployment failed although the process keeps running.
        var failed: String?
    }

    var isBundled: Bool { origin == nil }

    struct DestinationFiles: Codable, Hashable, Sendable {
        var files: [String]?
        var keys: [String: String]?
    }

    struct Detect: Codable, Hashable, Sendable {
        /// Every one must exist (globs like *.csproj allowed).
        var files: [String]?
        /// At least one must exist.
        var any: [String]?
        /// At least one file~regex must match (case-insensitive).
        var contains: [String]?
        /// None may exist.
        var not: [String]?
    }

    struct Runtime: Codable, Hashable, Sendable {
        /// mise tool name (python, go, java, ruby, rust, dotnet, deno, elixir, flutter...).
        let tool: String
        /// Binary that proves the runtime is on PATH when no version is pinned.
        var binary: String?
        /// "file~regex" with one capture group; the first match pins the version.
        var versionFrom: [String]?
        /// mise version spec template, e.g. "temurin-{v}" for java.
        var template: String?
        /// Version installed with mise when nothing is pinned and the binary is missing.
        var fallback: String?
        /// false = never use mise (install with `install` instead, e.g. brew php).
        var mise: Bool?
        var install: String?
        /// "jdk": a JDK of that major already on this Mac (MachinePaths) is used before asking mise for one.
        var machine: String?
        /// S49: version the stack requires whatever the files say (Mule 3 runs only on Java 8); used after `versionFrom`.
        var pinned: String?
    }

    struct Tool: Codable, Hashable, Sendable {
        let command: String
        let install: String
        var when: String?
    }

    struct Step: Codable, Hashable, Sendable {
        var when: [String]?
        var label: String?
        let run: String
        /// S47 B1: a server/watcher that should keep running (its end, even with exit 0, is «se detuvo solo»).
        /// Unset: long-lived when the command takes $PORT; otherwise a one-shot command (exit 0 = finished normally).
        var longLived: Bool?
    }

    struct Prefix: Codable, Hashable, Sendable {
        var when: [String]?
        let prefix: String
    }
}
