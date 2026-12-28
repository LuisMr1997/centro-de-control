import Foundation

/// What a detector found in one repo, in corpus terms: services with their `file:KEY` keys, environments with the
/// files each one comes from. Keys and files are relative to the scanned root.
nonisolated struct CorpusDetection: Sendable {
    nonisolated struct Service: Sendable {
        let name: String
        let keys: [String]
    }

    nonisolated struct Environment: Sendable {
        let name: String
        let files: [String]
    }

    var services: [Service] = []
    var environments: [Environment] = []
}

/// The ONE place `--corpus-check` touches the detection code: swap this body when the detection model changes.
nonisolated enum CorpusAdapter {
    /// Current model (S29a): a service is a SLOT (`role` or `role/service`: database, service/supabase,
    /// apiBase/internal), a proposed destination is an environment whose origin lists its files. Pure detection
    /// (`DestinationScan.detect`), nothing stored.
    static func detect(root: String) -> CorpusDetection {
        let detection = DestinationScan.detect(root: root)

        var order: [String] = []
        var keys: [String: [String]] = [:]
        for b in detection.bindings {
            guard let slot = b.slot?.key else { continue }
            if keys[slot] == nil { order.append(slot) }
            keys[slot, default: []].append(b.file + ":" + b.key)
        }
        // environments as «Configurar destinos» lists them (files that hold a bound key), named by their kind
        // (Local / Pruebas / Producción; other profiles keep their own name), variants of one kind together
        let environments = detection.environments.map { e -> CorpusDetection.Environment in
            let env = e.environment
            let name = env.kind == .otro ? env.name : ConfigEnvironment.make(kind: env.kind, variant: "").name
            return CorpusDetection.Environment(name: name, files: e.files)
        }
        return CorpusDetection(services: order.map { CorpusDetection.Service(name: $0, keys: keys[$0] ?? []) },
                               environments: environments)
    }
}

/// `--corpus-check [--offline] [--only id,id] [--dump] [--corpus file] [--cache dir]`: runs the destinations
/// detection over real public repos pinned by commit (corpus.json) and compares it with what a person read in their
/// config files. Repos are fetched shallow and blob-less into the cache, never built or run. Exit 0 = all PASS.
nonisolated enum CorpusCheck {
    nonisolated struct Corpus: Decodable {
        let repos: [Entry]
    }

    nonisolated struct Entry: Decodable {
        let id: String
        let repo: String
        let commit: String
        let subdir: String?
        let stack: String
        let materialize: [Materialize]?
        /// "fail" (default): a bound key nobody expected fails the repo; "report": it only lowers the precision.
        let extraKeys: String?
        let expected: Expected
    }

    nonisolated struct Materialize: Decodable {
        let from: String
        let to: String
    }

    nonisolated struct Expected: Decodable {
        let services: [ExpectedService]
        let environments: [ExpectedEnvironment]
        let unboundKeysAllowed: [String]
    }

    nonisolated struct ExpectedService: Decodable {
        let name: String
        let keys: [String]
    }

    nonisolated struct ExpectedEnvironment: Decodable {
        let name: String
        let files: [String]
    }

    nonisolated struct Outcome {
        var mismatches: [String] = []
        var notes: [String] = []
        var keysExpected = 0
        var keysMatched = 0
        var falsePositives = 0
        var envFilesExpected = 0
        var envFilesMatched = 0
        var pass: Bool { mismatches.isEmpty }
    }

    static let defaultCache = NSHomeDirectory() + "/Library/Caches/com.luismarin.ERPControl/corpus"

    static func run(arguments: [String]) -> Int32 {
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        let offline = arguments.contains("--offline")
        let dump = arguments.contains("--dump")
        let only = value("--only").map { Set($0.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }) }
        let cache = value("--cache") ?? defaultCache

        guard let url = corpusURL(value("--corpus")), let data = try? Data(contentsOf: url) else {
            print("FAIL corpus.json not found (bundle, --corpus or next to CorpusCheck.swift)")
            return 1
        }
        let corpus: Corpus
        do { corpus = try JSONDecoder().decode(Corpus.self, from: data) } catch {
            print("FAIL corpus.json unreadable: \(error)")
            return 1
        }
        let entries = corpus.repos.filter { only?.contains($0.id) ?? true }
        print("corpus \(url.path) · \(entries.count) repos · cache \(cache)\(offline ? " · offline" : "")")

        var results: [(entry: Entry, outcome: Outcome?)] = []
        for entry in entries {
            let checkout = cache + "/" + entry.id
            if let problem = ensureCheckout(entry, at: checkout, offline: offline) {
                print("MISS \(entry.id) [\(entry.stack)] \(problem)")
                results.append((entry, nil))
                continue
            }
            let root = entry.subdir.map { checkout + "/" + $0 } ?? checkout
            for m in entry.materialize ?? [] where !FileManager.default.fileExists(atPath: root + "/" + m.to) {
                // the template copied to the name the project reads, as its README / the setup modal does
                try? FileManager.default.copyItem(atPath: root + "/" + m.from, toPath: root + "/" + m.to)
            }
            let detection = CorpusAdapter.detect(root: root)
            let outcome = compare(entry, detection)
            results.append((entry, outcome))
            let precision = percent(outcome.keysMatched, outcome.keysMatched + outcome.falsePositives)
            print("\(outcome.pass ? "PASS" : "FAIL") \(entry.id) [\(entry.stack)] keys \(outcome.keysMatched)/\(outcome.keysExpected)"
                  + " envs \(outcome.envFilesMatched)/\(outcome.envFilesExpected) precision \(precision)")
            for m in outcome.mismatches { print("     - \(m)") }
            for n in outcome.notes { print("     · \(n)") }
            if dump || !outcome.pass { printDetection(detection, verbose: dump) }
        }
        printSummary(results)
        let passed = results.filter { $0.outcome?.pass == true }.count
        print("RESULT \(passed)/\(results.count) PASS")
        return passed == results.count && !results.isEmpty ? 0 : 1
    }

    // MARK: corpus and cache

    static func corpusURL(_ explicit: String?) -> URL? {
        if let explicit { return URL(fileURLWithPath: (explicit as NSString).expandingTildeInPath) }
        if let bundled = Bundle.main.url(forResource: "corpus", withExtension: "json") { return bundled }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("corpus.json")
        return FileManager.default.fileExists(atPath: source.path) ? source : nil
    }

    /// nil = the pinned commit is checked out. Shallow + blob-less fetch of that one commit (sparse when a subdir is
    /// enough); hooks and LFS smudge disabled, nothing of the repo is executed.
    static func ensureCheckout(_ e: Entry, at dir: String, offline: Bool) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir + "/.git"), git(["rev-parse", "HEAD"], in: dir).output.trimmingCharacters(in: .whitespacesAndNewlines) == e.commit {
            return nil
        }
        if offline { return "not in cache (--offline)" }
        try? fm.removeItem(atPath: dir)
        do { try fm.createDirectory(atPath: dir, withIntermediateDirectories: true) } catch { return "cannot create \(dir): \(error)" }
        var steps: [[String]] = [["init", "-q"], ["remote", "add", "origin", e.repo]]
        if let sub = e.subdir { steps.append(["sparse-checkout", "set", "--cone", sub]) }
        steps.append(["fetch", "-q", "--depth", "1", "--filter=blob:none", "origin", e.commit])
        steps.append(["-c", "advice.detachedHead=false", "checkout", "-q", "FETCH_HEAD"])
        for args in steps {
            let r = git(args, in: dir)
            if r.status != 0 { return "git \(args.joined(separator: " ")) failed: \(r.output.prefix(300))" }
        }
        let head = git(["rev-parse", "HEAD"], in: dir).output.trimmingCharacters(in: .whitespacesAndNewlines)
        return head == e.commit ? nil : "checked out \(head), expected \(e.commit)"
    }

    static func git(_ args: [String], in dir: String) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-c", "core.hooksPath=/dev/null"] + args
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_LFS_SKIP_SMUDGE"] = "1"
        env["PATH"] = (env["PATH"].map { $0 + ":" } ?? "") + "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (127, "\(error)") }
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self))
    }

    // MARK: comparison

    /// `file:KEY` -> comparable form: file without "./", case-insensitive; key nesting written with '.', ':' or '__'.
    static func normalize(_ fileKey: String) -> String {
        let (file, key) = split(fileKey)
        return normalizeFile(file) + "|" + normalizeKey(key)
    }

    static func split(_ fileKey: String) -> (String, String) {
        guard let i = fileKey.firstIndex(of: ":") else { return (fileKey, "") }
        return (String(fileKey[..<i]), String(fileKey[fileKey.index(after: i)...]))
    }

    static func normalizeFile(_ f: String) -> String {
        var s = f.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix("./") { s.removeFirst(2) }
        return s.lowercased()
    }

    static func normalizeKey(_ k: String) -> String {
        k.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "__", with: ".").replacingOccurrences(of: ":", with: ".").lowercased()
    }

    /// `file-glob:key-glob` or `file-glob` alone (any key); `*` and `?` as in shell globs, case-insensitive.
    static func allowed(_ fileKey: String, patterns: [String]) -> Bool {
        let (file, key) = split(fileKey)
        let f = normalizeFile(file), k = normalizeKey(key)
        return patterns.contains { p in
            let hasKey = p.contains(":")
            let (pf, pk) = hasKey ? split(p) : (p, "*")
            return like(f, normalizeFile(pf)) && like(k, hasKey ? normalizeKey(pk) : "*")
        }
    }

    static func like(_ s: String, _ pattern: String) -> Bool {
        NSPredicate(format: "SELF LIKE[c] %@", pattern).evaluate(with: s)
    }

    static func compare(_ e: Entry, _ d: CorpusDetection) -> Outcome {
        var o = Outcome()
        let patterns = e.expected.unboundKeysAllowed

        // detected key -> indexes of the detected services holding it
        var holder: [String: [Int]] = [:]
        for (i, s) in d.services.enumerated() {
            for k in s.keys { holder[normalize(k), default: []].append(i) }
        }
        for (k, idx) in holder where Set(idx).count > 1 {
            o.mismatches.append("key \(k) in \(Set(idx).count) detected services: \(Set(idx).map { d.services[$0].name }.sorted().joined(separator: ", "))")
        }

        var expectedKeys = Set<String>()
        var requiredOf: [Int: [String]] = [:]
        for (i, s) in e.expected.services.enumerated() {
            for k in s.keys {
                expectedKeys.insert(normalize(k))
                if !allowed(k, patterns: patterns) { requiredOf[i, default: []].append(k) }
            }
        }
        // main detected service of each expected one: where most of its required keys landed
        var main: [Int: Int] = [:]
        for (i, s) in e.expected.services.enumerated() {
            let required = requiredOf[i] ?? []
            o.keysExpected += required.count
            var votes: [Int: Int] = [:]
            for k in required {
                guard let j = holder[normalize(k)]?.first else {
                    o.mismatches.append("missing \(s.name): \(k)")
                    continue
                }
                votes[j, default: 0] += 1
            }
            guard let best = votes.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key else { continue }
            main[i] = best
            if votes.count > 1 {
                let names = votes.keys.sorted().map { "«\(d.services[$0].name)»" }.joined(separator: ", ")
                o.mismatches.append("\(s.name) split across \(votes.count) detected services: \(names)")
            }
        }
        // two expected services in one detected service = mixed (SUPABASE_URL and API_URL sharing a role)
        var owners: [Int: [Int]] = [:]
        for (i, j) in main { owners[j, default: []].append(i) }
        for (j, list) in owners where list.count > 1 {
            let names = list.sorted().map { e.expected.services[$0].name }.joined(separator: " + ")
            o.mismatches.append("mixed in detected «\(d.services[j].name)»: \(names)")
        }
        for i in e.expected.services.indices {
            guard let j = main[i] else { continue }
            let exclusive = owners[j]?.count == 1
            for k in requiredOf[i] ?? [] {
                guard let idx = holder[normalize(k)] else { continue }
                if exclusive && idx.first == j { o.keysMatched += 1 } else { o.falsePositives += 1 }
            }
        }
        // bound keys nobody expected
        var extras: [String] = []
        for s in d.services {
            for k in s.keys where !expectedKeys.contains(normalize(k)) && !allowed(k, patterns: patterns) {
                extras.append("\(k) («\(s.name)»)")
            }
        }
        o.falsePositives += extras.count
        if !extras.isEmpty {
            let line = "unexpected bound keys (\(extras.count)): " + extras.prefix(12).joined(separator: ", ") + (extras.count > 12 ? ", …" : "")
            if e.extraKeys == "report" { o.notes.append(line) } else { o.mismatches.append(line) }
        }

        // environments: by name (accents/case/«Local 2» ignored), files merged per name
        func envName(_ n: String) -> String {
            n.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
                .replacingOccurrences(of: #"\s+\d+$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        var detectedEnvs: [String: Set<String>] = [:]
        for env in d.environments { detectedEnvs[envName(env.name), default: []].formUnion(env.files.map(normalizeFile)) }
        var expectedEnvOf: [String: String] = [:]
        for env in e.expected.environments {
            for f in env.files { expectedEnvOf[normalizeFile(f)] = envName(env.name) }
        }
        for env in e.expected.environments {
            let files = env.files.map(normalizeFile)
            o.envFilesExpected += files.count
            guard let found = detectedEnvs[envName(env.name)] else {
                o.mismatches.append("missing environment «\(env.name)» (\(env.files.joined(separator: ", ")))")
                continue
            }
            for (f, original) in zip(files, env.files) {
                if found.contains(f) { o.envFilesMatched += 1 } else { o.mismatches.append("environment «\(env.name)» lacks \(original)") }
            }
        }
        for (name, files) in detectedEnvs {
            for f in files.sorted() {
                if let want = expectedEnvOf[f], want != name { o.mismatches.append("\(f) in environment «\(name)», expected in «\(want)»") }
            }
        }
        return o
    }

    // MARK: output

    static func percent(_ a: Int, _ b: Int) -> String {
        b == 0 ? "-" : "\(Int((Double(a) / Double(b) * 100).rounded()))%"
    }

    static func printDetection(_ d: CorpusDetection, verbose: Bool) {
        let services = d.services.map { s in verbose ? "\(s.name)[\(s.keys.joined(separator: ", "))]" : "\(s.name)[\(s.keys.count)]" }
        let envs = d.environments.map { "\($0.name)(\($0.files.joined(separator: ", ")))" }
        print("     detected services: \(services.isEmpty ? "none" : services.joined(separator: verbose ? "\n                        " : ", "))")
        print("     detected environments: \(envs.isEmpty ? "none" : envs.joined(separator: ", "))")
    }

    static func printSummary(_ results: [(entry: Entry, outcome: Outcome?)]) {
        var stacks: [String] = []
        var rows: [String: (repos: Int, passed: Int, keys: Int, keysOK: Int, fp: Int, envs: Int, envsOK: Int)] = [:]
        for (e, o) in results {
            if rows[e.stack] == nil { stacks.append(e.stack); rows[e.stack] = (0, 0, 0, 0, 0, 0, 0) }
            var r = rows[e.stack]!
            r.repos += 1
            if let o {
                if o.pass { r.passed += 1 }
                r.keys += o.keysExpected; r.keysOK += o.keysMatched; r.fp += o.falsePositives
                r.envs += o.envFilesExpected; r.envsOK += o.envFilesMatched
            }
            rows[e.stack] = r
        }
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        print("")
        print(pad("STACK", 30) + pad("PASS", 8) + pad("KEYS", 10) + pad("ENVS", 10) + "PRECISION")
        var total = (repos: 0, passed: 0, keys: 0, keysOK: 0, fp: 0, envs: 0, envsOK: 0)
        for s in stacks {
            let r = rows[s]!
            print(pad(s, 30) + pad("\(r.passed)/\(r.repos)", 8) + pad("\(r.keysOK)/\(r.keys)", 10) + pad("\(r.envsOK)/\(r.envs)", 10)
                  + percent(r.keysOK, r.keysOK + r.fp))
            total.repos += r.repos; total.passed += r.passed; total.keys += r.keys; total.keysOK += r.keysOK
            total.fp += r.fp; total.envs += r.envs; total.envsOK += r.envsOK
        }
        print(pad("TOTAL", 30) + pad("\(total.passed)/\(total.repos)", 8) + pad("\(total.keysOK)/\(total.keys)", 10)
              + pad("\(total.envsOK)/\(total.envs)", 10) + percent(total.keysOK, total.keysOK + total.fp))
    }
}
