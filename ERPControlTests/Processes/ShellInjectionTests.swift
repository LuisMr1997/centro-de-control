import Foundation
import Testing
@testable import Centro_de_Control

/// S15: a value read from a repository reaches the shell as text, never as code. Each test builds the command with the
/// app's own builder, runs it with /bin/bash in a scratch folder (HOME there too, tools stubbed) and looks for the file
/// `pwned` that the crafted value tries to create.
struct ShellInjectionTests {
    let scratch = ScratchFolder("injection")

    /// Closes any kind of quoting and asks for a command in every way bash has.
    static let payload = "1'; touch pwned; '\"; touch pwned; \"$(touch pwned)`touch pwned`"
    private static let mise = #"mise() { printf '%s\n' "$*" >> "$HOME/calls"; echo "${MISE_STUB:-export PROBE=ok}"; }; "#

    /// Marks left by an injected command anywhere in the scratch folder (its folders may carry the name of the payload).
    private var pwned: [String] {
        (FileManager.default.enumerator(atPath: scratch.path)?.compactMap { $0 as? String } ?? [])
            .filter { ($0 as NSString).lastPathComponent == "pwned" }
    }
    private var calls: String { (try? String(contentsOfFile: scratch.path + "/calls", encoding: .utf8)) ?? "" }

    private func stub(_ rel: String, _ body: String) {
        chmod(scratch.write(rel, "#!/bin/bash\n" + body + "\n"), 0o755)
    }

    private func bash(_ command: String, env: [String: String] = [:]) throws -> (code: Int32, out: String) {
        scratch.mkdir("cwd")
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", command]
        p.currentDirectoryURL = URL(fileURLWithPath: scratch.path + "/cwd")
        p.environment = ["HOME": scratch.path, "PATH": scratch.path + "/stubs:/usr/bin:/bin"].merging(env) { $1 }
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: A. Runtime version of a recipe

    /// What each file's own syntax lets through.
    static let versions: [(recipe: String, file: String, text: String, version: String)] = {
        let toml = "1'; }; touch pwned; { echo '$(touch pwned)`touch pwned`"
        let word = #"1.0';};touch${IFS}pwned;#"$(touch${IFS}pwned)`touch${IFS}pwned`"#
        return [("rust", "rust-toolchain.toml", "[toolchain]\nchannel = \"\(toml)\"\n", toml),
                ("flutter", ".fvmrc", "{\"flutter\": \"\(toml)\"}", toml),
                ("elixir", ".tool-versions", "elixir \(word)\n", word),
                ("elixir-phoenix", ".tool-versions", "elixir \(word)\n", word)]
    }()

    @Test("A: a crafted runtime version is only text, in the command and in its error message", arguments: versions)
    func runtimeVersion(_ c: (recipe: String, file: String, text: String, version: String)) throws {
        scratch.write("repo/" + c.file, c.text)
        let recipe = try #require(RecipeCatalog.shared.recipe(c.recipe))
        let spec = try #require(RecipeEngine.runtime(recipe, scratch.path + "/repo")?.spec)
        #expect(spec.hasSuffix("@" + c.version))
        let prelude = RecipeEngine.prelude(recipe, scratch.path + "/repo")
        let ok = try bash(Self.mise + prelude + "echo \"PROBE=$PROBE\"")
        #expect(pwned.isEmpty && ok.code == 0 && ok.out == "PROBE=ok\n", "\(ok)")
        let failed = try bash(Self.mise + prelude, env: ["MISE_STUB": "false"])
        #expect(pwned.isEmpty && failed.code == 1 && failed.out == "mise no pudo preparar \(spec)\n", "\(failed)")
        #expect(calls == "env -s bash \(spec)\nenv -s bash \(spec)\n")
    }

    @Test("A: normal versions still prepare the runtime", arguments: [
        ("rust", "rust-toolchain.toml", "[toolchain]\nchannel = \"1.79.0\"\n", "rust@1.79.0"),
        ("rust", "rust-toolchain.toml", "[toolchain]\nchannel = \"stable\"\n", "rust@stable"),
        ("elixir", ".tool-versions", "elixir 1.16.2-otp-26\n", "elixir@1.16.2-otp-26"),
    ])
    func normalRuntimeVersion(_ id: String, _ file: String, _ text: String, _ spec: String) throws {
        scratch.write("repo/" + file, text)
        let recipe = try #require(RecipeCatalog.shared.recipe(id))
        let r = try bash(Self.mise + RecipeEngine.prelude(recipe, scratch.path + "/repo") + "echo \"PROBE=$PROBE\"")
        #expect(r.code == 0 && r.out == "PROBE=ok\n" && calls == "env -s bash \(spec)\n", "\(r) \(calls)")
    }

    // MARK: B. Node version and reason

    private func json(_ o: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: o), as: UTF8.self)
    }

    /// nvm without the version: `use` fails until `install` was asked, so the message and both calls run.
    private func stubNvm() {
        scratch.write(".nvm/nvm.sh", #"nvm() { printf '%s\n' "$*" >> "$HOME/calls"; [ "$1" = install ] && : > "$HOME/done"; [ -f "$HOME/done" ]; }"# + "\n")
        stub("stubs/node", "echo v20.0.0")
    }

    private func nodeRepo(_ source: String, _ value: String) throws -> String {
        switch source {
        case ".nvmrc", ".node-version": scratch.write("repo/" + source, value + "\n")
        case "volta": scratch.write("repo/package.json", try json(["volta": ["node": value]]))
        case "engines": scratch.write("repo/package.json", try json(["engines": ["node": ">=18 || " + value]]))
        default: scratch.write("repo/\(source)/\(value)/Dockerfile", "FROM node:20\n")
        }
        return scratch.path + "/repo"
    }

    @Test("B: a crafted Node version or reason is only text", arguments: [".nvmrc", ".node-version", "volta", "engines", "apps", "packages"],
          [true, false])
    func nodeVersion(_ source: String, nvm: Bool) throws {
        stubNvm()
        let dir = try nodeRepo(source, Self.payload)
        let node = NodeVersion.detect(dir: dir)
        #expect(node.version == Self.payload || node.reason.contains(Self.payload))
        let machine = NodeMachine(installs: nvm ? [] : [.init(version: "20.0.0", bin: scratch.path + "/stubs", manager: "path")], hasNvm: nvm)
        let r = try bash(ProcessManager.nodePrelude(dir: dir, machine: machine) + "echo END")
        let installing = nvm ? "Instalando Node \(node.version) con nvm…\n" : ""
        #expect(pwned.isEmpty && r.code == 0, "\(r)")
        #expect(r.out == installing + "node v20.0.0 · elegido por: \(node.reason)\nEND\n")
        #expect(calls == (nvm ? ["use --silent", "install", "use --silent"].map { "\($0) \(node.version)\n" }.joined() : ""))
    }

    @Test("B: normal versions still select Node", arguments: [(".nvmrc", "20.11.1"), (".node-version", "lts/iron"), ("volta", "20.11.1"), ("apps", "shop")])
    func normalNodeVersion(_ source: String, _ value: String) throws {
        stubNvm()
        let dir = try nodeRepo(source, value)
        let node = NodeVersion.detect(dir: dir)
        let r = try bash(ProcessManager.nodePrelude(dir: dir, machine: NodeMachine(installs: [], hasNvm: true)) + "echo END")
        #expect(r.code == 0 && r.out == "Instalando Node \(node.version) con nvm…\nnode v20.0.0 · elegido por: \(node.reason)\nEND\n", "\(r)")
        #expect(calls.hasPrefix("use --silent \(node.version)\ninstall \(node.version)\n"))
    }

    // MARK: C. Module and build folders

    /// Launches the Spring Boot module `apps/<module>` of a Gradle build in `<root>`; the arguments its wrapper got.
    private func gradleArgs(root: String, module: String) throws -> (code: Int32, out: String) {
        scratch.write([
            "settings.gradle": "include 'x' // \"apps:\(module)\"\n", "gradlew": "printf '%s\\n' \"$@\"\n",
            "apps/\(module)/build.gradle": "plugins { id 'org.springframework.boot' version '3.3.0' }\n",
        ], under: root)
        let recipe = try #require(RecipeCatalog.shared.recipe(NestedApps.gradleRecipe))
        return try bash(Self.mise + #require(RecipeEngine.launchCommand(recipe, scratch.path + "/\(root)/apps/\(module)")))
    }

    @Test("C: a crafted Gradle module folder is only text")
    func gradleModule() throws {
        let r = try gradleArgs(root: "gr", module: Self.payload)
        #expect(pwned.isEmpty && r.code == 0 && r.out == ":apps:\(Self.payload):bootRun\n", "\(r)")
    }

    @Test("C: a build folder named like a recipe placeholder is not expanded again inside its quotes")
    func placeholderInFolder() throws {
        let r = try gradleArgs(root: "gr${DIR}$(touch pwned)", module: "api")
        #expect(pwned.isEmpty && r.code == 0 && r.out == ":apps:api:bootRun\n", "\(r)")
    }

    @Test("C: a normal Gradle module still runs its own bootRun")
    func normalGradleModule() throws {
        let r = try gradleArgs(root: "gr", module: "api")
        #expect(r.code == 0 && r.out == ":apps:api:bootRun\n", "\(r)")
    }

    // MARK: D. Package manager of package.json

    private func webCommand(packageManager: String) throws -> String {
        scratch.write("repo/package.json", try json(["packageManager": packageManager, "scripts": ["dev": "x"]]))
        let p = ProjectScanner.project(at: scratch.path + "/repo", env: scratch.path, group: "x")
        let r = try #require(p.runnables.first)
        // the stubs win over any Node this Mac puts first on PATH
        return #"npm() { printf '%s\n' "npm $*" >> "$HOME/calls"; }; "# + (try #require(WebCommand.command(for: r, script: "dev")))
    }

    @Test("D: a crafted packageManager is only text")
    func packageManager() throws {
        stubNvm()
        let r = try bash(webCommand(packageManager: Self.payload + "@1.0.0"))
        #expect(pwned.isEmpty && r.code == 127, "\(r)")
        #expect(r.out.contains("Instalando \(Self.payload) para Node ") && calls.contains("npm install -g \(Self.payload) --silent\n"))
    }

    @Test("D: a normal packageManager still runs the script")
    func normalPackageManager() throws {
        stubNvm()
        stub("stubs/s15pm", #"echo "RUN $*""#)
        let r = try bash(webCommand(packageManager: "s15pm@4.5.0"))
        #expect(r.code == 0 && r.out.hasSuffix("RUN run dev\n"), "\(r)")
    }

    // MARK: E. Android application id (this Mac's shell and the device's)

    /// adb as the real one: the words after `shell`/`exec-out` are joined with spaces and run by the device's shell.
    private func stubAdb() -> String {
        stub("stubs/adb", """
            printf '%s\\n' "$*" >> "$HOME/calls"; shift 2
            case "$1" in
              shell) shift; /bin/bash -c "$*";;
              exec-out) shift; /bin/bash -c "$*"; head -c 4096 /dev/zero;;
            esac
            """)
        for tool in ["monkey", "run-as", "pidof"] { stub("stubs/" + tool, #"printf '%s\n' "\#(tool) $*" >> "$HOME/device""#) }
        return scratch.path + "/stubs/adb"
    }
    private var device: String { (try? String(contentsOfFile: scratch.path + "/device", encoding: .utf8)) ?? "" }

    @Test("E: the application id is only text for this Mac's shell and for the device's", arguments: [payload, "com.example.shop"])
    func applicationId(_ pkg: String) throws {
        let adb = stubAdb(), q = ProcessManager.q
        let open = try bash(Adb.openCommand(pkg, serial: "S1", adb: adb))
        #expect(open.code == 0 && open.out == "App abierta\n", "\(open)")
        _ = try bash(([adb] + Adb.shellArgs("S1", ["pidof", pkg])).map(q).joined(separator: " "))
        let backup = scratch.path + "/backup"
        let r = try bash(Workspace.uninstallCommand(pkg, serial: "S1", backupDir: backup, adb: adb))
        #expect(pwned.isEmpty)
        let saved = try #require(FileManager.default.contentsOfDirectory(atPath: backup).first)
        #expect(saved.hasPrefix(pkg + "-S1-"))
        #expect(r.code == 0 && r.out == "Respaldando datos de la app…\nCopia: \(backup)/\(saved)\n", "\(r)")
        #expect(device == "monkey -p \(pkg) -c android.intent.category.LAUNCHER 1\npidof \(pkg)\nrun-as \(pkg) tar cf - .\n")
        #expect(calls.hasSuffix("-s S1 uninstall \(pkg)\n"))
    }

    // MARK: F. Folder names typed into a terminal

    @Test("F: a folder with control characters (Ctrl-C, Return) is never typed into a session")
    func typedFolder() {
        #expect(DevTools.typedLine(dir: "/r/a\u{3}touch pwned\r", inner: nil) == nil)
        #expect(DevTools.typedLine(dir: "/r/it's", inner: "claude") == #"cd '/r/it'\''s' && claude"#)
    }
}
