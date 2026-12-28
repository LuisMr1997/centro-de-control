import Darwin
import Foundation
import Testing
@testable import Centro_de_Control

/// S49: Mule 3 projects are detected, prepared (JDK 8, Mule CE runtime, Maven aliases), assembled, launched until the log
/// says DEPLOYED, and stopped with their whole process tree.
struct MuleTests {
    let scratch = ScratchFolder("mule")

    static func pom(mule: String = "3.9.0", sqljdbc4: Bool = false) -> String {
        """
        <project><modelVersion>4.0.0</modelVersion><groupId>com.example</groupId><artifactId>hello-mule</artifactId>
        <version>1.0.0-SNAPSHOT</version>
        <properties><mule.version>\(mule)</mule.version></properties>
        <dependencies>
          <dependency><groupId>org.mule.modules</groupId><artifactId>mule-module-http</artifactId><version>${mule.version}</version><scope>provided</scope></dependency>
          <dependency><groupId>com.google.code.gson</groupId><artifactId>gson</artifactId><version>2.8.2</version></dependency>
        \(sqljdbc4 ? "  <dependency><groupId>com.microsoft.sqlserver</groupId><artifactId>sqljdbc4</artifactId><version>4.0</version><scope>test</scope></dependency>" : "")
        </dependencies></project>
        """
    }

    static let muleProjectXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <mule-project xmlns="http://www.mulesoft.com/tooling/project" runtimeId="org.mule.tooling.server.3.9.0" schemaVersion="5.3.0.0">
            <name>hello-mule</name>
        </mule-project>
        """

    /// An Anypoint Studio Mule 3 project as cloned (mule-project.xml, pom with mule.version, src/main/app).
    @discardableResult
    private func muleApp(_ name: String = "esb", mule: String = "3.9.0", sqljdbc4: Bool = false) -> String {
        scratch.write([
            "pom.xml": Self.pom(mule: mule, sqljdbc4: sqljdbc4),
            "mule-project.xml": Self.muleProjectXML,
            "src/main/app/hello-mule.xml": "<mule/>",
            "src/main/app/mule-app.properties": "a=1\n",
            "src/main/app/mule-deploy.properties": "config.resources=hello-mule.xml\n",
        ], under: name)
        return scratch.path + "/" + name
    }

    private func project(_ dir: String) -> Project {
        ProjectScanner.project(at: dir, env: scratch.path, group: "x")
    }

    // MARK: (a) detection

    @Test("mule-project.xml + Mule 3 pom -> Mule runnable with its own badge, not generic Maven")
    func detectsMule3() {
        let p = project(muleApp())
        #expect(p.runnables.map(\.kindTag) == ["recipe-mule3"])
        #expect(p.tech?.name == "Mule")
        #expect(MuleProject.detect(p.path) == MuleProject(dir: p.path, version: "3.9.0", appName: "hello-mule"))
    }

    @Test("regression: a plain Maven project stays generic Maven")
    func plainMavenUnchanged() {
        scratch.write("plain/pom.xml", "<project><artifactId>x</artifactId></project>")
        let p = project(scratch.path + "/plain")
        #expect(p.runnables.map(\.kindTag) == ["recipe-java-maven"])
        #expect(MuleProject.detect(p.path) == nil)
    }

    @Test("Mule 4 (or a pom without Mule 3) is not taken as Mule 3")
    func mule4NotMule3() {
        let dir = muleApp("m4", mule: "4.4.0")
        #expect(MuleProject.detect(dir) == nil)
        #expect(project(dir).runnables.map(\.kindTag) != ["recipe-mule3"])
    }

    // MARK: (b) setup plan

    @Test("setup plan: JDK 8, the Mule CE runtime of the pom from the official distribution into the support folder")
    func setupPlanRuntime() {
        let dir = muleApp()
        let p = project(dir)
        let steps = SetupPlanner.plan(p, only: p.runnables[0], dockerUp: true).steps
        let runtime = steps.first { $0.kind == .runtime && $0.title.lowercased().contains("java") }
        #expect(runtime?.title.contains("8") == true, "\(steps.map(\.title))")
        let mule = steps.first { $0.id == "mule|3.9.0" }
        #expect(mule?.kind == .runtime)
        let url = "https://repository.mulesoft.org/nexus/content/repositories/releases/org/mule/distributions/mule-standalone/3.9.0/mule-standalone-3.9.0.tar.gz"
        #expect(MuleRuntime.downloadURL("3.9.0") == url)
        let install = MuleRuntime.installCommand("3.9.0", support: scratch.path + "/support")
        #expect(install.contains(url) && install.contains(".sha1") && install.contains(scratch.path + "/support/runtimes/mule-standalone-3.9.0"))
        #expect(!MuleRuntime.home("3.9.0").hasPrefix(dir))
        #expect(MuleRuntime.home("3.9.0", support: "/S") == "/S/runtimes/mule-standalone-3.9.0")
    }

    @Test("setup plan: the sqljdbc4 alias only when the pom declares it, installed under the old coordinates")
    func aliasOnlyWhenDeclared() {
        let without = project(muleApp("no-alias"))
        let with = project(muleApp("alias", sqljdbc4: true))
        func aliasSteps(_ p: Project) -> [String] {
            SetupPlanner.plan(p, only: p.runnables[0], dockerUp: true).steps.map(\.id).filter { $0.hasPrefix("alias|") }
        }
        #expect(aliasSteps(without).isEmpty)
        #expect(aliasSteps(with) == ["alias|com.microsoft.sqlserver:sqljdbc4:4.0"])
        let a = MavenAlias.needed(in: with.path)
        #expect(a.map(\.declared) == ["com.microsoft.sqlserver:sqljdbc4:4.0"])
        #expect(a.first?.replacement.hasPrefix("com.microsoft.sqlserver:mssql-jdbc:") == true && a.first?.replacement.hasSuffix(".jre8") == true)
        let cmd = a.first?.installCommand(repo: "/R") ?? ""
        #expect(cmd.contains("install:install-file") && cmd.contains("-DgroupId=com.microsoft.sqlserver")
                && cmd.contains("-DartifactId=sqljdbc4") && cmd.contains("-Dversion=4.0"))
        // Maven caches the earlier «not found» (.lastUpdated) and would not look again
        #expect(cmd.contains("/R/com/microsoft/sqlserver/sqljdbc4/4.0") && cmd.contains("lastUpdated"))
        #expect(MavenAlias.needed(in: without.path).isEmpty)
    }

    @Test("alias installed = the jar exists under the old coordinates in the local repository")
    func aliasInstalled() {
        let a = MavenAlias.table[0]
        #expect(!a.isInstalled(repo: scratch.path + "/m2"))
        scratch.write("m2/com/microsoft/sqlserver/sqljdbc4/4.0/sqljdbc4-4.0.jar", "jar")
        #expect(a.isInstalled(repo: scratch.path + "/m2"))
    }

    @Test("local repository: settings.xml <localRepository> wins over ~/.m2/repository")
    func localRepository() {
        #expect(MavenAlias.localRepository(home: scratch.path) == scratch.path + "/.m2/repository")
        scratch.write(".m2/settings.xml", "<settings><localRepository>/data/m2</localRepository></settings>")
        #expect(MavenAlias.localRepository(home: scratch.path) == "/data/m2")
    }

    // MARK: (c) assembly + launch

    @Test("assembly plan: app files from src/main/app, target/classes, runtime libraries only (provided/test excluded)")
    func assemblyPlan() {
        let dir = muleApp()
        guard let m = MuleProject.detect(dir) else { Issue.record("not detected as Mule 3"); return }
        let a = MuleAssembly.plan(m, instance: "/I")
        #expect(a.appDir == "/I/apps/hello-mule")
        #expect(a.appFiles.map { ($0 as NSString).lastPathComponent }.sorted() == ["hello-mule.xml", "mule-app.properties", "mule-deploy.properties"])
        #expect(a.classes == dir + "/target/classes")
        #expect(a.libFolder == dir + "/target/mule-lib")
        #expect(MuleAssembly.copyGoals.contains("dependency:copy-dependencies") && MuleAssembly.copyGoals.contains("-DincludeScope=runtime")
                && MuleAssembly.copyGoals.contains("-DoutputDirectory=target/mule-lib"))
    }

    @Test("assembly script builds the exploded app in the per-project Mule home, never inside the repo")
    func assemblyRuns() throws {
        let dir = muleApp()
        scratch.write("esb/target/classes/com/x/A.class", "c")
        scratch.write("esb/target/mule-lib/gson-2.8.2.jar", "j")
        scratch.write("home/lib/boot/mule-module-reboot-3.9.0.jar", "b")
        scratch.write("home/conf/log4j2.xml", "<Configuration/>")
        let home = scratch.path + "/home", inst = scratch.path + "/inst"
        guard let m = MuleProject.detect(dir) else { Issue.record("not detected as Mule 3"); return }
        let a = MuleAssembly.plan(m, instance: inst)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", a.script(home: home, instance: inst)]
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        let fm = FileManager.default
        for f in ["hello-mule.xml", "mule-app.properties", "mule-deploy.properties", "classes/com/x/A.class", "lib/gson-2.8.2.jar"] {
            #expect(fm.fileExists(atPath: inst + "/apps/hello-mule/" + f), "\(f)")
        }
        #expect(fm.fileExists(atPath: inst + "/lib/boot/mule-module-reboot-3.9.0.jar"))
        #expect(fm.fileExists(atPath: inst + "/conf/log4j2.xml") && fm.fileExists(atPath: inst + "/domains/default"))
        let repoFiles = try fm.subpathsOfDirectory(atPath: dir).filter { !$0.hasPrefix("target") && !$0.hasPrefix("src") }
        #expect(repoFiles.sorted() == ["mule-project.xml", "pom.xml"])
    }

    @Test("launch runs the JVM in the foreground of the launched tree (no wrapper, no daemon) with JDK 8 from the prelude")
    func launchCommand() {
        let dir = muleApp()
        let p = project(dir)
        guard let recipe = RecipeCatalog.shared.recipe("mule3"), let cmd = RecipeEngine.launchCommand(recipe, dir) else {
            Issue.record("no mule3 recipe"); return
        }
        let line = cmd.components(separatedBy: "\n").last ?? ""
        #expect(line.contains("mvn") && line.contains(MuleAssembly.copyGoals) && line.contains("-Djava.ext.dirs="))
        #expect(line.contains("org.mule.module.reboot.MuleContainerBootstrap") && line.contains("exec "))
        #expect(!line.contains("bin/mule") && !line.contains("nohup") && !line.contains(" & "))
        #expect(line.contains("-Dmule.home=") && line.contains("-Dmule.forceConsoleLog=true"))
        #expect(RunEnd.longLived(p.runnables[0], label: nil))
    }

    // MARK: readiness

    /// The rule of the bundled mule3 recipe (what the app really uses).
    static var rule: Recipe.Ready { RecipeCatalog.shared.recipe("mule3")?.ready ?? Recipe.Ready(log: "^$", failed: nil) }

    @Test("readiness: the Mule summary saying DEPLOYED = serving; before it = starting")
    func readinessDeployed() {
        let start = ["INFO  2026-12-15 12:33:49,304 [main] org.mule.module.launcher.MuleDeploymentService: Deploying app",
                     "+ Initializing app 'hello-mule'  +"]
        #expect(LaunchReadiness.evaluate(start, rule: Self.rule, ports: []) == .starting)
        // the domain summary (2 columns) comes first and says nothing about the app
        let domain = start + ["* default                                       * DEPLOYED           *"]
        #expect(LaunchReadiness.evaluate(domain, rule: Self.rule, ports: []) == .starting)
        let done = domain + ["* hello-mule                                    * default                        * DEPLOYED           *"]
        #expect(LaunchReadiness.evaluate(done, rule: Self.rule, ports: []) == .ready)
        #expect(LaunchReadiness.evaluate(start + ["* Started app 'hello-mule'                                          *"], rule: Self.rule, ports: []) == .ready)
        #expect(LaunchReadiness.evaluate(start, rule: Self.rule, ports: [18083]) == .ready)
    }

    @Test("readiness: FAILED in the summary = failed with its cause, and the bell gets it")
    func readinessFailed() {
        let lines = ["ERROR 2026-12-15 [main] org.mule.module.launcher.DefaultArchiveDeployer: ",
                     "Root Exception was: Address already in use. Type: class java.net.BindException",
                     "* default                                       * DEPLOYED           *",
                     "* hello-mule                                    * default                        * FAILED             *"]
        let phase = LaunchReadiness.evaluate(lines, rule: Self.rule, ports: [])
        #expect(phase == .failed(cause: "Root Exception was: Address already in use. Type: class java.net.BindException"))
        #expect(BlockingRule.match(lines[3]) != nil)
    }

    // MARK: verifier corrections (T49 review)

    /// The verifier's fixtures (verify-t49/fx/mule4lit, mule4ldap): Mule 4 Studio projects with a literal 3.x
    /// org.mule coordinate (mule-maven-plugin 3.8.2, mule-ldap-connector 3.3.4).
    static func mule4Pom(plugin: String, connector: String, connectorVersion: String) -> String {
        """
        <project><modelVersion>4.0.0</modelVersion><groupId>x</groupId><artifactId>m4</artifactId><version>1</version><packaging>mule-application</packaging>
        <properties><app.runtime>4.4.0</app.runtime><mule.maven.plugin.version>3.8.2</mule.maven.plugin.version></properties>
        <build><plugins><plugin><groupId>org.mule.tools.maven</groupId><artifactId>mule-maven-plugin</artifactId><version>\(plugin)</version><extensions>true</extensions></plugin></plugins></build>
        <dependencies><dependency><groupId>org.mule.connectors</groupId><artifactId>\(connector)</artifactId><version>\(connectorVersion)</version><classifier>mule-plugin</classifier></dependency></dependencies></project>
        """
    }

    static let mule4Studio = #"<?xml version="1.0" encoding="UTF-8"?><mule-project xmlns="http://www.mulesoft.com/tooling/project" runtimeId="org.mule.tooling.server.4.4.0.ee" schemaVersion="5.0.0"><name>m4</name></mule-project>"#

    @Test("Mule 4 with a literal 3.x org.mule plugin/connector is not Mule 3", arguments: [
        ("mule4lit", "3.8.2", "mule-http-connector", "1.7.3"),
        ("mule4ldap", "${mule.maven.plugin.version}", "mule-ldap-connector", "3.3.4"),
    ])
    func mule4LiteralNotMule3(_ name: String, _ plugin: String, _ connector: String, _ version: String) {
        scratch.write(["pom.xml": Self.mule4Pom(plugin: plugin, connector: connector, connectorVersion: version),
                       "mule-project.xml": Self.mule4Studio, "mule-artifact.json": #"{"minMuleVersion":"4.4.0"}"#,
                       "src/main/mule/f.xml": "<mule/>"], under: name)
        let dir = scratch.path + "/" + name
        #expect(MuleProject.detect(dir) == nil)
        #expect(!project(dir).runnables.map(\.kindTag).contains("recipe-mule3"))
    }

    @Test("Mule 3 version: <mule.version>, else the Studio runtimeId (never a plugin or connector version)")
    func versionSources() {
        scratch.write(["pom.xml": "<project><dependencies><dependency><groupId>org.mule.modules</groupId><artifactId>mule-module-http</artifactId><version>3.8.1</version></dependency></dependencies></project>",
                       "mule-project.xml": #"<mule-project runtimeId="org.mule.tooling.server.3.9.0"><name>rt</name></mule-project>"#,
                       "src/main/app/f.xml": "<mule/>"], under: "rt")
        let dir = scratch.path + "/rt"
        #expect(MuleProject.detect(dir)?.version == "3.9.0")
        #expect(project(dir).runnables.map(\.kindTag) == ["recipe-mule3"])
    }

    @Test("a declared alias (scope test) ends up in the app's own lib/, never in the shared runtime lib")
    func aliasJarInAppLib() throws {
        let dir = muleApp("esb-alias", sqljdbc4: true)
        let repo = scratch.path + "/m2"
        scratch.write("m2/com/microsoft/sqlserver/sqljdbc4/4.0/sqljdbc4-4.0.jar", "driver")
        scratch.write("home/lib/boot/mule-module-reboot-3.9.0.jar", "b")
        scratch.write("home/conf/log4j2.xml", "<Configuration/>")
        guard let m = MuleProject.detect(dir) else { Issue.record("not detected"); return }
        let home = scratch.path + "/home", inst = scratch.path + "/inst-alias"
        let a = MuleAssembly.plan(m, instance: inst, repo: repo)
        #expect(a.aliasJars == [repo + "/com/microsoft/sqlserver/sqljdbc4/4.0/sqljdbc4-4.0.jar"])
        #expect(MuleAssembly.plan(MuleProject.detect(muleApp("plain-m3"))!, instance: inst, repo: repo).aliasJars.isEmpty)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", a.script(home: home, instance: inst)]
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(FileManager.default.fileExists(atPath: a.appDir + "/lib/sqljdbc4-4.0.jar"))
        #expect(!FileManager.default.fileExists(atPath: home + "/lib/sqljdbc4-4.0.jar"))
    }

    @Test("a failed runtime download (bad SHA-1, missing, truncated) leaves no .descarga-* folder", arguments: ["bad", "missing", "trunc"])
    func downloadLeavesNothing(_ kind: String) throws {
        let src = scratch.path + "/dl-src"
        scratch.write("dl-src/mule-standalone-3.9.0/lib/boot/mule-module-reboot-3.9.0.jar", "jar")
        let repo = scratch.path + "/dl-repo"
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        let prep = "tar czf \(repo)/good.tar.gz -C \(src) mule-standalone-3.9.0 && shasum -a 1 \(repo)/good.tar.gz | cut -c1-40 > \(repo)/good.tar.gz.sha1"
            + " && cp \(repo)/good.tar.gz \(repo)/bad.tar.gz && echo 0000000000000000000000000000000000000000 > \(repo)/bad.tar.gz.sha1"
            + " && head -c 100 \(repo)/good.tar.gz > \(repo)/trunc.tar.gz && cp \(repo)/good.tar.gz.sha1 \(repo)/trunc.tar.gz.sha1"
        func bash(_ c: String) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-c", c]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            return p.terminationStatus
        }
        #expect(try bash(prep) == 0)
        let support = scratch.path + "/support-" + kind
        let file = kind == "missing" ? "nothere" : kind
        let cmd = MuleRuntime.installCommand("3.9.0", support: support, url: "file://\(repo)/\(file).tar.gz")
        #expect(cmd.contains(#"trap 'rm -rf "$T"' EXIT"#))
        #expect(try bash(cmd) != 0)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: support + "/runtimes")) ?? []
        #expect(left.filter { $0.hasPrefix(".descarga") }.isEmpty, "\(left)")
        #expect(MavenAlias.table[0].installCommand(repo: "/R").contains(#"trap 'rm -rf "$T"' EXIT"#))
    }

    @Test("stop: the delayed second clear never empties the log of a relaunch (one-shot that ended OK)")
    func stopDoesNotEraseRelaunch() throws {
        let id = "centrodecontrol-tests-mule-stop3-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: ProcessManager.dir(for: id)) }
        let pid = try ProcessManager.launch(id: id, command: "exec sleep 60", cwd: scratch.path)
        Thread.sleep(forTimeInterval: 0.3)
        ProcessManager.stop(id: id, pid: pid, state: SystemProbe.snapshot(), grace: 1)
        _ = try ProcessManager.launch(id: id, command: "echo salida-del-relanzamiento; sleep 0.2", cwd: scratch.path, longLived: false)
        Thread.sleep(forTimeInterval: 0.6)
        // what Workspace.refreshStates does with a one-shot that exited 0: its pid file goes
        if let rec = ProcessManager.record(for: id), !rec.isRunning, RunEnd.report(rec, lines: []) == nil { ProcessManager.clearPid(for: id) }
        #expect(ProcessManager.record(for: id) == nil)
        Thread.sleep(forTimeInterval: 2)
        let log = (try? String(contentsOfFile: ProcessManager.logPath(for: id), encoding: .utf8)) ?? ""
        #expect(log.contains("salida-del-relanzamiento"))
    }

    @Test("app name «..» or «.» or with separators stays inside apps/ (falls back to the folder name)", arguments: ["..", ".", "../../x", "a/b"])
    func appNameSanitized(_ name: String) {
        scratch.write(["pom.xml": Self.pom(), "mule-project.xml": "<mule-project><name>\(name)</name></mule-project>",
                       "src/main/app/f.xml": "<mule/>"], under: "carpeta-app")
        guard let m = MuleProject.detect(scratch.path + "/carpeta-app") else { Issue.record("not detected"); return }
        #expect(!m.appName.isEmpty && !m.appName.contains("/") && m.appName.trimmingCharacters(in: CharacterSet(charactersIn: ".")) != "")
        #expect(!m.appName.hasPrefix("."))
        let appDir = MuleAssembly.plan(m, instance: "/I").appDir
        #expect((appDir as NSString).standardizingPath.hasPrefix("/I/apps/") && (appDir as NSString).deletingLastPathComponent == "/I/apps")
        if name == ".." || name == "." { #expect(m.appName == "carpeta-app") }
    }

    @Test("local repository: .mvn/maven.config -Dmaven.repo.local wins over settings.xml")
    func localRepositoryMavenConfig() {
        scratch.write(".m2/settings.xml", "<settings><localRepository>/data/m2</localRepository></settings>")
        scratch.write(["pom.xml": "<project/>", ".mvn/maven.config": "-B\n-Dmaven.repo.local=/proj/repo -T 2\n"], under: "cfg")
        scratch.write(["pom.xml": "<project/>", ".mvn/maven.config": "-Dmaven.repo.local=.repo\n"], under: "rel")
        scratch.write(["pom.xml": "<project/>"], under: "none")
        #expect(MavenAlias.localRepository(home: scratch.path, project: scratch.path + "/cfg") == "/proj/repo")
        #expect(MavenAlias.localRepository(home: scratch.path, project: scratch.path + "/rel") == scratch.path + "/rel/.repo")
        #expect(MavenAlias.localRepository(home: scratch.path, project: scratch.path + "/none") == "/data/m2")
    }

    // MARK: (d) stop

    @Test("stop: lines a server logs while shutting down (Mule shutdown hook) do not stay in the emptied log")
    func stopClearsShutdownLines() throws {
        let id = "centrodecontrol-tests-mule-stop2-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: ProcessManager.dir(for: id)) }
        let pid = try ProcessManager.launch(id: id, command: "trap 'sleep 0.3; echo Stopping app; exit 0' TERM; while :; do sleep 0.1; done", cwd: scratch.path)
        Thread.sleep(forTimeInterval: 0.5)
        ProcessManager.stop(id: id, pid: pid, state: SystemProbe.snapshot(), grace: 1)
        Thread.sleep(forTimeInterval: 2.5)
        let size = (try? FileManager.default.attributesOfItem(atPath: ProcessManager.logPath(for: id))[.size] as? Int) ?? -1
        #expect(size == 0)
    }

    @Test("stop: killing the launched tree leaves no process and the log empty")
    func stopLeavesNothing() throws {
        let id = "centrodecontrol-tests-mule-stop-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: ProcessManager.dir(for: id)) }
        // same shape as the Mule launch: build/assembly steps, then the JVM exec'd in the launched shell
        let pid = try ProcessManager.launch(id: id, command: "true && cd \(ProcessManager.q(scratch.path)) && exec sleep 60", cwd: scratch.path)
        Thread.sleep(forTimeInterval: 0.5)
        let tree = [pid] + SystemProbe.snapshot().descendants(of: pid)
        #expect(tree.count >= 2)
        SystemProbe.killTree(pid, state: SystemProbe.snapshot(), grace: 1)
        ProcessManager.clearPid(for: id)
        ProcessManager.clearLog(for: id)
        Thread.sleep(forTimeInterval: 1.5)
        #expect(tree.allSatisfy { kill($0, 0) != 0 })
        let size = (try? FileManager.default.attributesOfItem(atPath: ProcessManager.logPath(for: id))[.size] as? Int) ?? -1
        #expect(size == 0)
    }
}
