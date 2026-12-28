import Foundation
import Testing
@testable import Centro_de_Control

/// S49 (T49 c): a Mule 3 app compiles like Anypoint Studio does: the runtime's lib/mule, lib/opt and lib/user on the
/// compile classpath (never copied into the app), plus the JDBC drivers its sources need that nothing provides.
struct MuleCompileTests {
    let scratch = ScratchFolder("mule-compile")

    private func app(_ name: String, java: [String: String] = [:], pomExtra: String = "") -> String {
        var files = [
            "pom.xml": "<project><properties><mule.version>3.9.0</mule.version></properties><dependencies>\(pomExtra)</dependencies></project>",
            "mule-project.xml": #"<mule-project runtimeId="org.mule.tooling.server.3.9.0"><name>\#(name)</name></mule-project>"#,
            "src/main/app/flow.xml": "<mule/>",
        ]
        for (k, v) in java { files[k] = v }
        scratch.write(files, under: name)
        return scratch.path + "/" + name
    }

    // MARK: 1. compile classpath like Studio

    @Test("build goals put the runtime's lib/mule, lib/opt and lib/user on javac's classpath, app/lib semantics unchanged")
    func compileClasspath() {
        let goals = MuleAssembly.libGoals(home: "/RT", extraDirs: ["/m2/ojdbc8/19.6.0.0"])
        #expect(goals.contains("-Djava.ext.dirs="))
        for d in ["/RT/lib/mule", "/RT/lib/opt", "/RT/lib/user", "/m2/ojdbc8/19.6.0.0"] { #expect(goals.contains(d), "\(d)") }
        // the JDK's own extension folder stays first (ext dirs replace it otherwise)
        #expect(goals.contains("${JAVA_HOME}/jre/lib/ext"))
        #expect(goals.contains(MuleAssembly.copyGoals))
        if let ext = goals.firstRange(of: "-Djava.ext.dirs="), let copy = goals.firstRange(of: MuleAssembly.copyGoals) {
            #expect(ext.lowerBound < copy.lowerBound)
        }
    }

    @Test("the runtime jars are never copied into apps/<app>/lib (only target/mule-lib, aliases, drivers)")
    func runtimeNotInAppLib() {
        let dir = app("rt-free")
        guard let m = MuleProject.detect(dir) else { Issue.record("not detected"); return }
        let script = MuleAssembly.plan(m, instance: "/I", repo: "/R", runtimeHome: "/RT").script(home: "/RT", instance: "/I")
        #expect(!script.contains("/RT/lib/mule") && !script.contains("/RT/lib/opt") && !script.contains("/RT/lib/user"))
    }

    // MARK: 2. JDBC drivers the sources need

    static let dao = "package com.x;\nimport oracle.jdbc.pool.OracleDataSource;\npublic class ConexionDao { OracleDataSource ds; }\n"

    @Test("a source importing oracle.jdbc needs ojdbc8; none without it")
    func driverNeeded() {
        let with = app("ora", java: ["src/main/java/com/x/ConexionDao.java": Self.dao])
        let spring = app("ora-xml", java: ["src/main/resources/META-INF/db.xml": #"<bean class="oracle.jdbc.pool.OracleDataSource"/>"#])
        let without = app("no-ora", java: ["src/main/java/com/x/A.java": "package com.x; class A {}"])
        #expect(MuleDriver.needed(in: with, runtimeHome: "/nada").map(\.package) == ["oracle.jdbc"])
        #expect(MuleDriver.needed(in: spring, runtimeHome: "/nada").map(\.package) == ["oracle.jdbc"])
        #expect(MuleDriver.needed(in: without, runtimeHome: "/nada").isEmpty)
    }

    @Test("not needed when the pom or the runtime already provides it")
    func driverProvided() {
        let pom = app("ora-pom", java: ["src/main/java/com/x/ConexionDao.java": Self.dao],
                      pomExtra: "<dependency><groupId>com.oracle.database.jdbc</groupId><artifactId>ojdbc11</artifactId><version>23.7.0.25.01</version></dependency>")
        #expect(MuleDriver.needed(in: pom, runtimeHome: "/nada").isEmpty)
        let rt = app("ora-rt", java: ["src/main/java/com/x/ConexionDao.java": Self.dao])
        scratch.write("runtime/lib/opt/ojdbc6.jar", "jar")
        #expect(MuleDriver.needed(in: rt, runtimeHome: scratch.path + "/runtime").isEmpty)
        // a commented-out dependency provides nothing
        let commented = app("ora-com", java: ["src/main/java/com/x/ConexionDao.java": Self.dao],
                            pomExtra: "<!-- <dependency><groupId>com.oracle</groupId><artifactId>ojdbc6</artifactId><version>11</version></dependency> -->")
        #expect(MuleDriver.needed(in: commented, runtimeHome: "/nada").map(\.package) == ["oracle.jdbc"])
    }

    @Test("version: newest of the table's line already in the local repository, else the fallback from Central")
    func driverVersion() {
        let d = MuleDriver.table[0]
        let repo = scratch.path + "/m2"
        #expect(d.version(repo: repo) == d.fallback)
        #expect(!d.isInstalled(repo: repo))
        let base = "m2/com/oracle/database/jdbc/ojdbc8"
        scratch.write("\(base)/19.6.0.0/ojdbc8-19.6.0.0.jar", "j")
        scratch.write("\(base)/19.10.0.0/ojdbc8-19.10.0.0.jar", "j")
        scratch.write("\(base)/23.7.0.25.01/ojdbc8-23.7.0.25.01.jar", "j")
        scratch.write("\(base)/19.20.0.0/ojdbc8-19.20.0.0.pom", "only the pom")
        #expect(d.version(repo: repo) == "19.10.0.0")
        #expect(d.isInstalled(repo: repo))
        #expect(d.jar(repo: repo) == repo + "/com/oracle/database/jdbc/ojdbc8/19.10.0.0/ojdbc8-19.10.0.0.jar")
        #expect(d.coordinates(repo: repo) == "com.oracle.database.jdbc:ojdbc8:19.10.0.0")
    }

    @Test("missing driver: downloaded from Central with checksum verification")
    func driverInstall() {
        let d = MuleDriver.table[0]
        let cmd = d.installCommand(repo: scratch.path + "/vacio")
        #expect(cmd.contains("dependency:get") && cmd.contains("-Dartifact=com.oracle.database.jdbc:ojdbc8:\(d.fallback)")
                && cmd.contains("--strict-checksums") && cmd.contains("-Dtransitive=false"))
    }

    @Test("plan: driver step in setup, its jar in apps/<app>/lib and its folder on the compile classpath")
    func driverInPlan() throws {
        let dir = app("ora-plan", java: ["src/main/java/com/x/ConexionDao.java": Self.dao])
        guard let m = MuleProject.detect(dir) else { Issue.record("not detected"); return }
        let repo = scratch.path + "/m2"
        scratch.write("m2/com/oracle/database/jdbc/ojdbc8/19.6.0.0/ojdbc8-19.6.0.0.jar", "driver")
        let jar = repo + "/com/oracle/database/jdbc/ojdbc8/19.6.0.0/ojdbc8-19.6.0.0.jar"
        let a = MuleAssembly.plan(m, instance: scratch.path + "/inst", repo: repo, runtimeHome: "/nada")
        #expect(a.driverJars == [jar])
        #expect(a.script(home: "/RT", instance: scratch.path + "/inst").contains(ProcessManager.q(jar) + " " + ProcessManager.q(a.appDir + "/lib/")))
        let p = ProjectScanner.project(at: dir, env: scratch.path, group: "x")
        let steps = SetupPlanner.plan(p, only: p.runnables[0], dockerUp: true).steps
        #expect(steps.contains { $0.id == "driver|oracle.jdbc" }, "\(steps.map(\.id))")
        let plain = app("plain-plan")
        let p2 = ProjectScanner.project(at: plain, env: scratch.path, group: "x")
        #expect(!SetupPlanner.plan(p2, only: p2.runnables[0], dockerUp: true).steps.contains { $0.id.hasPrefix("driver|") })
    }
}

/// S49 (T49 c): why a run that ended with an error ended — the first real error, never the Maven help boilerplate —
/// and its whole output kept after the automatic clear.
struct RunEndCauseTests {
    static let mavenFailure = """
        [INFO] Compiling 418 source files with javac [debug target 1.8] to target/classes
        [INFO] -------------------------------------------------------------
        [ERROR] COMPILATION ERROR :
        [INFO] -------------------------------------------------------------
        [ERROR] /Users/x/esb/src/main/java/com/esb/dto/compras/VwItemProducto.java:[49,34] unmappable character for encoding UTF-8
        [ERROR] /Users/x/esb/src/main/java/com/esb/dao/ConexionDao.java:[5,24] package oracle.jdbc.pool does not exist
        [ERROR] /Users/x/esb/src/main/java/com/esb/dao/ConexionCreditoDao.java:[5,24] package oracle.jdbc.pool does not exist
        [ERROR] /Users/x/esb/src/main/java/com/esb/ws/Cliente.java:[7,32] package org.mule.module.client does not exist
        [ERROR] /Users/x/esb/src/main/java/com/esb/dao/ConexionDao.java:[20,17] cannot find symbol
        [INFO] 98 errors
        [INFO] BUILD FAILURE
        [ERROR] Failed to execute goal org.apache.maven.plugins:maven-compiler-plugin:3.16.0:compile (default-compile) on project esb-integracion: Compilation failure: Compilation failure:
        [ERROR] /Users/x/esb/src/main/java/com/esb/dao/ConexionDao.java:[5,24] package oracle.jdbc.pool does not exist
        [ERROR] -> [Help 1]
        [ERROR]
        [ERROR] To see the full stack trace of the errors, re-run Maven with the -e switch.
        [ERROR] Re-run Maven using the -X switch to enable full debug logging.
        [ERROR]
        [ERROR] For more information about the errors and possible solutions, please read the following articles:
        [ERROR] [Help 1] http://cwiki.apache.org/confluence/display/MAVEN/MojoFailureException
        """.components(separatedBy: "\n")

    @Test("Maven compile failure: the first real error line plus each missing package, never [Help 1]")
    func mavenCompileCause() {
        let end = RunEnd.classify(exitCode: 1, lines: Self.mavenFailure)
        let cause = end.cause ?? ""
        let lines = cause.components(separatedBy: "\n")
        #expect(lines.first == "ConexionDao.java:[5,24] package oracle.jdbc.pool does not exist", "\(cause)")
        #expect(cause.contains("package org.mule.module.client does not exist"))
        #expect(!cause.contains("Help 1") && !cause.contains("cwiki") && !cause.contains("unmappable"))
        #expect(lines.count <= 4)
        #expect(!end.needsSetup)
    }

    @Test("a Maven failure without a file:line error shows «Failed to execute goal»")
    func mavenGoalCause() {
        let lines = ["[INFO] BUILD FAILURE",
                     "[ERROR] Failed to execute goal on project x: Could not resolve dependencies for project x:x:jar:1: com.microsoft.sqlserver:sqljdbc4:jar:4.0 was not found",
                     "[ERROR] -> [Help 1]", "[ERROR] ",
                     "[ERROR] [Help 1] http://cwiki.apache.org/confluence/display/MAVEN/DependencyResolutionException"]
        let cause = RunEnd.classify(exitCode: 1, lines: lines).cause ?? ""
        #expect(cause.hasPrefix("Failed to execute goal on project x: Could not resolve dependencies"), "\(cause)")
        #expect(!cause.contains("cwiki"))
    }

    @Test("regression: a non-Maven error still gives its last error line")
    func otherCause() {
        let lines = ["ready on :3000", "Error: listen EADDRINUSE: address already in use :::3000"]
        #expect(RunEnd.classify(exitCode: 1, lines: lines).cause == "Error: listen EADDRINUSE: address already in use :::3000")
    }

    @Test("the failed output stays readable as output.prev.log; output.log is emptied")
    func failedLogKept() throws {
        let id = "centrodecontrol-tests-failedlog-\(UUID().uuidString)"
        let d = ProcessManager.dir(for: id)
        defer { try? FileManager.default.removeItem(atPath: d) }
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        try Self.mavenFailure.joined(separator: "\n").write(toFile: ProcessManager.logPath(for: id), atomically: true, encoding: .utf8)
        ProcessManager.keepFailedLog(for: id)
        let prev = (try? String(contentsOfFile: ProcessManager.prevLogPath(for: id), encoding: .utf8)) ?? ""
        #expect(prev.contains("package oracle.jdbc.pool does not exist") && prev.contains("Compiling 418 source files"))
        let size = (try? FileManager.default.attributesOfItem(atPath: ProcessManager.logPath(for: id))[.size] as? Int) ?? -1
        #expect(size == 0)
    }
}
