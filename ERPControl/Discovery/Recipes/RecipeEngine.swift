import Foundation

/// Everything a recipe needs at runtime: matching, versions, commands. File reads only, no installs.
nonisolated enum RecipeEngine {
    // MARK: Matching

    static func matches(_ d: Recipe.Detect, _ dir: String) -> Bool {
        if let all = d.files, !holds(all, dir) { return false }
        if let any = d.any, !any.contains(where: { holds([$0], dir) }) { return false }
        if let c = d.contains, !c.contains(where: { contains($0, dir) }) { return false }
        if let not = d.not, not.contains(where: { holds([$0], dir) }) { return false }
        return d.files != nil || d.any != nil || d.contains != nil
    }

    /// `when` holds when every entry holds: a path (glob) that exists, or file~regex that matches, or !path.
    static func holds(_ when: [String]?, _ dir: String) -> Bool {
        (when ?? []).allSatisfy { w in
            if w.hasPrefix("!") { return !holds([String(w.dropFirst())], dir) }
            return w.contains("~") ? contains(w, dir) : exists(w, dir)
        }
    }

    static func exists(_ pattern: String, _ dir: String) -> Bool {
        guard pattern.contains("*") else { return FileManager.default.fileExists(atPath: dir + "/" + pattern) }
        let folder = (pattern as NSString).deletingLastPathComponent
        let name = (pattern as NSString).lastPathComponent
        let base = folder.isEmpty ? dir : dir + "/" + folder
        return ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []).contains { fnmatch(name, $0, 0) == 0 }
    }

    /// "file~regex" (file may be a glob; the first matching file is read).
    static func contains(_ spec: String, _ dir: String) -> Bool {
        capture(spec, dir) != nil
    }

    /// First capture group (or the whole match) of "file~regex" in that file.
    static func capture(_ spec: String, _ dir: String) -> String? {
        guard let sep = spec.firstIndex(of: "~") else { return nil }
        let file = String(spec[..<sep]), pattern = String(spec[spec.index(after: sep)...])
        let paths: [String]
        if file.contains("*") {
            let folder = (file as NSString).deletingLastPathComponent
            let base = folder.isEmpty ? dir : dir + "/" + folder
            paths = ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []).sorted()
                .filter { fnmatch((file as NSString).lastPathComponent, $0, 0) == 0 }.map { base + "/" + $0 }
        } else {
            paths = [dir + "/" + file]
        }
        for p in paths {
            guard let text = readText(p),
                  let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]),
                  let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { continue }
            let r = m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range
            return Range(r, in: text).map { String(text[$0]) }
        }
        return nil
    }

    /// Exports the `KEY=value` lines of an env file literally (S47 D1): no `$`, backtick or command expansion and no word
    /// splitting; one pair of surrounding quotes is removed; comments and invalid names are skipped.
    static func envLoader(_ file: String) -> String {
        let env = ProcessManager.q(file)
        return #"if [ -f \#(env) ]; then while IFS= read -r __l || [ -n "$__l" ]; do __l="${__l%$'\r'}"; "#
            + #"case "$__l" in *=*) ;; *) continue;; esac; __k="${__l%%=*}"; __v="${__l#*=}"; __k="${__k#export }"; "#
            + #"__k="${__k//[[:space:]]/}"; [[ "$__k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue; "#
            + #"if [ ${#__v} -ge 2 ]; then case "$__v" in \"*\"|\'*\') __v="${__v:1:${#__v}-2}";; esac; fi; "#
            + #"export "$__k=$__v"; done < \#(env); unset __l __k __v; fi; "#
    }

    /// UTF-8, else Latin-1: old Maven/Java projects keep Spanish text in ISO-8859-1 (a UTF-8 read returns nil).
    static func readText(_ path: String) -> String? {
        (try? String(contentsOfFile: path, encoding: .utf8)) ?? (try? String(contentsOfFile: path, encoding: .isoLatin1))
    }

    // MARK: Environment

    /// PATH with the usual per-user tool folders (uv, cargo, go, dotnet, mise shims): GUI-launched shells lack them.
    static let pathPrelude: String = {
        let h = NSHomeDirectory()
        let extra = ["\(h)/.local/bin", "\(h)/.cargo/bin", "\(h)/go/bin", "\(h)/.dotnet/tools", "\(h)/.local/share/mise/shims",
                     "\(h)/.pub-cache/bin", "\(h)/.rbenv/shims", "\(h)/.pyenv/shims", "/opt/homebrew/bin", "/usr/local/bin"]
        return "export PATH=\"\(extra.joined(separator: ":")):$PATH\"\n"
    }()

    static func onPath(_ binary: String) -> Bool {
        let h = NSHomeDirectory()
        let dirs = ["\(h)/.local/bin", "\(h)/.cargo/bin", "\(h)/go/bin", "\(h)/.dotnet/tools", "\(h)/.local/share/mise/shims",
                    "\(h)/.pub-cache/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        return dirs.contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(binary)") }
    }

    static var miseInstalled: Bool { ToolLocator.mise != nil }

    nonisolated struct RuntimeChoice: Sendable, Hashable {
        let tool: String
        /// Pinned version (nil = whatever is on PATH).
        let version: String?
        let reason: String
        let viaMise: Bool
        /// S47 d: JAVA_HOME of a JDK already on this Mac with the pinned major (recipes with `machine: jdk`).
        var home: String? = nil
        /// mise spec ("python@3.12"), only when viaMise.
        var spec: String? { viaMise ? "\(tool)@\(version ?? "latest")" : nil }
        var label: String { "\(tool.capitalized) \(version ?? String(localized: "del sistema"))" + (viaMise ? " · mise" : "") }
    }

    static func runtime(_ r: Recipe, _ dir: String) -> RuntimeChoice? {
        guard let rt = r.runtime else { return nil }
        let useMise = rt.mise ?? true
        for spec in rt.versionFrom ?? [] {
            if let raw = capture(spec, dir)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                return choice(rt, raw: raw, reason: String(spec.prefix { $0 != "~" }), useMise: useMise)
            }
        }
        if let raw = rt.pinned {   // S49: the stack itself fixes the version (Mule 3 -> Java 8)
            return choice(rt, raw: raw, reason: String(localized: "lo pide \(r.name)"), useMise: useMise)
        }
        if onPath(rt.binary ?? rt.tool) { return RuntimeChoice(tool: rt.tool, version: nil, reason: String(localized: "instalado en el sistema"), viaMise: false) }
        let fb = rt.fallback.map { v in rt.template.map { $0.replacingOccurrences(of: "{v}", with: v) } ?? v } ?? "latest"
        return RuntimeChoice(tool: rt.tool, version: useMise ? fb : nil, reason: String(localized: "no está instalado"), viaMise: useMise)
    }

    /// A pinned version: a JDK of that major already on this Mac (`machine: jdk`), else mise.
    private static func choice(_ rt: Recipe.Runtime, raw: String, reason: String, useMise: Bool) -> RuntimeChoice {
        let v = rt.template.map { $0.replacingOccurrences(of: "{v}", with: raw) } ?? raw
        if rt.machine == "jdk", let major = Int(raw), let home = MachinePaths.jdk(major) {
            return RuntimeChoice(tool: rt.tool, version: v, reason: reason, viaMise: false, home: home)
        }
        return RuntimeChoice(tool: rt.tool, version: v, reason: reason, viaMise: useMise)
    }

    /// Shell prelude: PATH + the pinned runtime from mise (no global activation needed).
    static func prelude(_ r: Recipe, _ dir: String) -> String {
        var s = pathPrelude
        let rt = runtime(r, dir)
        if let home = rt?.home {
            s += "export JAVA_HOME=\(ProcessManager.q(home)); export PATH=\"$JAVA_HOME/bin:$PATH\"; "
        } else if let spec = rt?.spec {
            s += "eval \"$(mise env -s bash \(ProcessManager.q(spec)))\" || { echo 'mise no pudo preparar' \(ProcessManager.q(spec)); exit 1; }; "
        }
        if r.configEnv != nil {   // S47 d: the values the setup modal asked for (required ${VAR} of its config)
            s += envLoader(dir + "/.env")
        }
        if let port = r.port { s += "export PORT=\"${PORT:-\(port)}\"; " }
        return s + "\n"   // the log header shows only the line after the prelude
    }

    // MARK: Commands

    static func prefix(_ r: Recipe, _ dir: String) -> String {
        (r.exec ?? []).first { holds($0.when, dir) }?.prefix ?? ""
    }

    static func expand(_ cmd: String, _ r: Recipe, _ dir: String) -> String {
        let cmd = cmd.replacingOccurrences(of: "${X}", with: prefix(r, dir))
            .replacingOccurrences(of: "${PORT}", with: "$PORT")
        var values = ["${DIR}": ProcessManager.q(dir)]
        // S47 d: a module of a multi-module build runs from its build root
        if cmd.contains("${BUILD"), let b = JVMBuild.locate(dir) {
            values["${BUILD_ROOT}"] = ProcessManager.q(b.root)
            values["${BUILD}"] = b.command
            values["${MAVEN_MODULE}"] = b.mavenModuleArgs
            values["${GRADLE_PROJECT}"] = b.gradleProject
        }
        // S49: a Mule 3 app is assembled into its own Mule home and the container runs in the foreground
        if cmd.contains("${MULE_"), let m = MuleProject.detect(dir) {
            let home = MuleRuntime.home(m.version), inst = MuleRuntime.instance(for: dir)
            let plan = MuleAssembly.plan(m, instance: inst)
            let driverDirs = plan.driverJars.map { ($0 as NSString).deletingLastPathComponent }
            values["${MULE_LIBS}"] = MuleAssembly.libGoals(home: home, extraDirs: driverDirs)
            values["${MULE_DEPLOY}"] = plan.script(home: home, instance: inst)
            values["${MULE_JAVA}"] = MuleAssembly.java(home: home, instance: inst)
        }
        return fill(cmd, values)
    }

    /// Replaces the placeholders in one pass: a value is never expanded again, so a folder called `a${DIR}` cannot put a
    /// quoted path inside its own quotes and open them (S15).
    private static func fill(_ cmd: String, _ values: [String: String]) -> String {
        var out = "", rest = Substring(cmd)
        while let open = rest.range(of: "${") {
            out += rest[..<open.lowerBound]
            if let close = rest[open.upperBound...].firstIndex(of: "}"), let v = values[String(rest[open.lowerBound...close])] {
                out += v
                rest = rest[rest.index(after: close)...]
            } else {
                out += rest[open]
                rest = rest[open.upperBound...]
            }
        }
        return out + rest
    }

    /// Dev commands available in this folder: (label, shell command without prelude).
    static func runs(_ r: Recipe, _ dir: String) -> [(label: String, command: String)] {
        r.run.filter { holds($0.when, dir) }.map { ($0.label ?? $0.run, expand($0.run, r, dir)) }
    }

    /// Full command the app launches (prelude + dev command).
    static func launchCommand(_ r: Recipe, _ dir: String, label: String? = nil) -> String? {
        let list = runs(r, dir)
        guard let pick = list.first(where: { $0.label == label }) ?? list.first else { return nil }
        return prelude(r, dir) + pick.command
    }

    static func installCommand(_ r: Recipe, _ dir: String) -> String? {
        (r.install ?? []).first { holds($0.when, dir) }.map { expand($0.run, r, dir) }
    }

    /// false also means "unknown": the check of a user recipe never runs before its review (S13).
    static func depsInstalled(_ r: Recipe, _ dir: String) -> Bool {
        if let marks = r.installed, marks.contains(where: { exists($0, dir) }) { return true }
        if let check = r.installedCheck, r.isTrusted {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-c", prelude(r, dir) + check]
            p.currentDirectoryURL = URL(fileURLWithPath: dir)
            p.environment = Shell.environment
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: killer)
            p.waitUntilExit()
            killer.cancel()
            return p.terminationStatus == 0
        }
        return false
    }
}
