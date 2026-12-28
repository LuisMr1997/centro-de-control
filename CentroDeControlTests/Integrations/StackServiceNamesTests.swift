import Foundation
import Testing
@testable import Centro_de_Control

/// S12: the names of the full-stack launcher's modules come from its `json` snapshot, never from the app.
struct StackSnapshotRolesTests {
    @MainActor private func snapshot(_ services: [String], extra: String = "", deps: String = "") throws -> Snapshot {
        let json = """
        {"script":"/s","db":"database_local",\(extra)"services":[\(services.joined(separator: ","))],
         "deps":{"oracleHost":"h","oraclePort":1521,"mongoHost":"m","mailSmtp":1025,"mailUI":8025,"proxyPort":38090,\(deps)
                 "proxyUp":false,"requestsLog":"","mailLog":"","buildLog":"/r/build.log"}}
        """
        return try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
    }

    private func service(_ key: String, _ name: String, _ extra: String = "") -> String {
        #"{"key":"\#(key)","name":"\#(name)","port":1,"context":"x","debugPort":2,"state":"arriba","pid":null,"errors":0,"log":"","accessLog":""\#(extra)}"#
    }

    @Test("json without `role`: the contract keys keep their groups, order and names")
    @MainActor func withoutRole() throws {
        let s = try snapshot([service("rest", "app-rest"), service("notif", "app-notificacion"), service("movil", "app-movil"),
                              service("web", "app-web"), service("tareas", "app-tareas")])
        let ids = s.services.map(\.identity)
        #expect(ids.map(\.role) == [.backend, .notifications, .mobile, .frontend, .jobs])
        #expect(StackDestinationLauncher.services(of: .main, known: ids) == ["rest", "notif", "web", "tareas"])
        #expect(StackDestinationLauncher.services(of: .movil, known: ids) == ["movil"])
        #expect(s.dbProfilesDir == nil && s.deps.mobileBuildLog == nil)
    }

    @Test("json with `role` and keys the app does not know: roles win over keys, unknown keys are ignored")
    @MainActor func withRole() throws {
        let s = try snapshot([service("api", "shop-api", #","role":"backend","future":{"a":1}"#), service("push", "shop-push", #","role":"notifications""#),
                              service("pocket", "shop-pocket", #","role":"mobile""#), service("cron", "shop-cron", #","role":"jobs""#),
                              service("web", "shop-web", #","role":"something-new""#), service("extra", "shop-extra")],
                             extra: #""dbProfilesDir":"/r/profiles","future":[1],"#, deps: #""mobileBuildLog":"/r/pocket.log","#)
        let ids = s.services.map(\.identity)
        #expect(ids.map(\.role) == [.backend, .notifications, .mobile, .jobs, .frontend, nil])
        #expect(StackDestinationLauncher.services(of: .main, known: ids) == ["api", "push", "cron", "web", "extra"])
        #expect(StackDestinationLauncher.services(of: .movil, known: ids) == ["pocket"])
        #expect(ids.role(of: "cron") == .jobs && ids.group(of: "pocket") == .movil)
        #expect(ids.isJobs(module: "shop-cron") && !ids.isJobs(module: "shop-web"))
        #expect(s.dbProfilesDir == "/r/profiles" && s.deps.mobileBuildLog == "/r/pocket.log")
    }

    @Test("before the first json: contract keys; a key nobody knows belongs to no group")
    func beforeSnapshot() {
        let none: [StackServiceIdentity] = []
        #expect(StackDestinationLauncher.services(of: .main, known: none) == ["rest", "notif", "web", "tareas"])
        #expect(StackDestinationLauncher.services(of: .movil, known: none) == ["movil"])
        #expect(none.role(of: "tareas") == .jobs && none.group(of: "movil") == .movil && none.group(of: "x") == nil)
        #expect(none.isJobs(module: "app-tareas-diarias") && !none.isJobs(module: "app-rest"))
    }

    @Test("compile sheet: the first json adds the services it did not know, keeps what the user unticked")
    func reselect() {
        let old = ["rest", "notif", "web", "tareas"]
        #expect(StackDestinationLauncher.reselect(["rest", "web"], from: old, to: old) == ["rest", "web"])
        #expect(StackDestinationLauncher.reselect(["rest", "web"], from: old, to: ["rest", "notif", "cron"]) == ["rest", "cron"])
        #expect(StackDestinationLauncher.reselect([], from: [], to: ["api"]) == ["api"])
    }

    @Test("detection reason names the service the launcher reported on that port")
    func reasonNamesService() {
        var h = DetectionHints()
        h.servicePorts = [4000: .init(key: "api", name: "shop-api", role: "backend"), 4001: .init(key: "notif", name: "shop-push"),
                          4002: .init(key: "web", name: "shop-web")]
        let rest = RoleDetector.byValue("http://localhost:4000/", hints: h)
        #expect(rest?.role == .backend && rest?.reason == String(localized: "puerto \("4000") = \("shop-api") local"), "\(rest?.reason ?? "nil")")
        let push = RoleDetector.byValue("http://localhost:4001/", hints: h)
        #expect(push?.role == .notifications && push?.reason.contains("shop-push") == true, "\(push?.reason ?? "nil")")
        #expect(RoleDetector.byValue("http://localhost:4002/", hints: h) == nil)
    }
}

/// S12: the launcher's repos, database profiles and wars are found without knowing any folder name.
struct StackServiceNamesTests {
    let scratch = ScratchFolder("erp-names")

    @Test("a repo with the launcher file is the main one, a link to it is the mobile one, whatever the folders are called")
    func symlinkIsMobile() throws {
        let old = "erp-" + "movil"   // the folder name the app used to look for
        let script = scratch.write(old + "/docs_lm/levantar-local.sh", "#!/bin/bash\n")
        scratch.mkdir("pocket/docs_lm")
        try FileManager.default.createSymbolicLink(atPath: scratch.path + "/pocket/docs_lm/levantar-local.sh",
                                                   withDestinationPath: "../../\(old)/docs_lm/levantar-local.sh")
        let main = scratch.path + "/" + old, mobile = scratch.path + "/pocket"
        #expect(StackGroup.of(repo: main) == .main && StackGroup.of(repo: mobile) == .movil && StackGroup.of(repo: scratch.path) == .main)
        for (repo, want) in [(main, StackGroup.main), (mobile, .movil)] {
            let p = ProjectScanner.project(at: repo, env: scratch.path, group: "g")
            guard case .stack(let real, let group)? = p.runnables.first?.kind else { Issue.record("no launcher in \(repo)"); continue }
            #expect(group == want && URL(fileURLWithPath: real).resolvingSymlinksInPath() == URL(fileURLWithPath: script).resolvingSymlinksInPath())
        }
        #expect(StackGroup.mobileRepos(script: script) == [mobile])
    }

    // MARK: Database profiles

    @Test("profiles folder: the declared one, else the module with the most database_*.properties")
    func profilesFolder() {
        let props = "src/main/resources/properties"
        scratch.write([
            "a-api/\(props)/database_local.properties": "jdbc.url=jdbc:oracle:thin:U/P@10.0.0.1:1521:wrong\n",
            "data/\(props)/database_local.properties": "jdbc.url=jdbc:oracle:thin:U/P@10.0.0.1:1521:db1\n",
            "data/\(props)/database_test.properties": "jdbc.url=jdbc:oracle:thin:U/P@10.0.0.2:1521:db2\n",
            "data/\(props)/other.properties": "x=1\n",
            "profiles/database_far.properties": "jdbc.url=jdbc:oracle:thin:U/P@10.0.0.3:1521:db3\n",
        ], under: "main")
        let root = scratch.path + "/main"
        #expect(StackDestinationLauncher.profilesDir(declared: nil, stackRoot: root) == root + "/data/" + props)
        #expect(StackDestinationLauncher.profilesDir(declared: root + "/profiles", stackRoot: root) == root + "/profiles")
        #expect(StackDestinationLauncher.profilesDir(declared: root + "/missing", stackRoot: root) == root + "/data/" + props)
        #expect(StackDestinationLauncher.profilesDir(declared: nil, stackRoot: root + "/profiles") == nil)
    }

    // MARK: Wars

    private func war(_ path: String, _ module: String, _ mtime: Double) -> BuildArtifact {
        BuildArtifact(path: path, kind: .war, size: 1, modified: Date(timeIntervalSince1970: mtime), change: .updated,
                      module: module, provider: "Java", inspection: ArtifactInspection())
    }

    @Test("latest wars: the snapshot names of the group; without a snapshot every war of the repo, newest per module")
    func latestWars() {
        let all = [war("/m/api/target/a.war", "api", 1), war("/m/api/target/b.war", "api", 5), war("/m/tools/target/t.war", "tools", 3),
                   war("/m/pocket/target/p.war", "pocket", 4), war("/other/api/target/z.war", "api", 9)]
        func latest(_ group: StackGroup, _ services: [StackServiceIdentity]) -> [String] {
            DestinationScan.latestArtifacts(root: "/m", mode: .stackLauncher(script: "/m/s"), group: group, artifacts: all, services: services).map(\.name)
        }
        let known: [StackServiceIdentity] = [.init(key: "rest", name: "api"), .init(key: "movil", name: "pocket")]
        #expect(latest(.main, known) == ["b.war"])
        #expect(latest(.movil, known) == ["p.war"])
        #expect(latest(.main, []) == ["b.war", "p.war", "t.war"])
    }

    // MARK: Guard

    @Test("no launcher module name is written in the sources, the catalog or the tests")
    func noHardCodedNames() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let banned = ["persistencia", "notificacion", "tareas-programadas", "movil", "rest", "web"].map { "erp-" + $0 } + ["lecturas sin " + "enviar"]
        var read = 0, hits: [String] = []
        for folder in ["CentroDeControl", "CentroDeControlTests"] {
            let files = try #require(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where ["swift", "xcstrings", "json", "cjs", "sh", "plist"].contains(file.pathExtension) {
                let text = try String(contentsOf: file, encoding: .utf8)
                read += 1
                for name in banned where text.contains(name) { hits.append(file.lastPathComponent + ": " + name) }
            }
        }
        #expect(read > 100, "read \(read) files")
        #expect(hits.isEmpty, "\(hits.joined(separator: "\n"))")
    }
}
