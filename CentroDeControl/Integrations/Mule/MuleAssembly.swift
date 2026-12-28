import Foundation

/// S49 c: the exploded Mule 3 app the runtime deploys, built from the repo's own build output (only `target/` is
/// written in the repo): `src/main/app/*` at the app root, `target/classes` as `classes/`, runtime libraries as `lib/`.
nonisolated struct MuleAssembly: Equatable, Sendable {
    /// `<mule home>/apps/<app>`.
    let appDir: String
    /// What goes at the app root: the flows, mule-app.properties and mule-deploy.properties of `src/main/app`.
    let appFiles: [String]
    let classes: String
    /// Filled by `libGoals` in the same Maven run that compiles.
    let libFolder: String
    let projectDir: String
    /// S49 fix: jars of the declared Maven aliases (any scope) copied into the app's own lib/.
    var aliasJars: [String] = []
    /// S49: JDBC drivers the sources need that nothing else provides (MuleDriver), into the app's own lib/ too.
    var driverJars: [String] = []

    /// Maven goals that copy the libraries the app needs at run time (compile + runtime scopes; never `provided`,
    /// which the Mule runtime itself brings, nor `test`).
    static let copyGoals = "dependency:copy-dependencies -DincludeScope=runtime -DoutputDirectory=target/mule-lib"

    /// Compile like Anypoint Studio (its «Mule Server» library container): the runtime's lib/mule, lib/opt and lib/user
    /// (and the folders of the needed JDBC drivers) are visible to javac, without touching the pom and without copying
    /// them into the app. Mechanism: `-Djava.ext.dirs` on the mvn command line. Maven sets it with System.setProperty
    /// after its JVM started, so Maven's own class loaders are untouched; the in-process JDK 8 javac reads it when it
    /// builds its search path, for main and test sources. In-process matters: a forked javac (fork/executable) turns
    /// the «unmappable character» warnings of Studio-era sources into errors. Extension classes come before the
    /// project's classpath, like Mule's parent-first class loading at run time. JDK 8 only (Mule 3 pins it).
    static func libGoals(home: String, extraDirs: [String] = []) -> String {
        let dirs = ["mule", "opt", "user"].map { home + "/lib/" + $0 } + extraDirs
        return "\"-Djava.ext.dirs=${JAVA_HOME}/jre/lib/ext\":" + ProcessManager.q(dirs.joined(separator: ":")) + " " + copyGoals
    }

    static func plan(_ m: MuleProject, instance: String, repo: String? = nil, runtimeHome: String? = nil) -> MuleAssembly {
        let app = m.dir + "/src/main/app"
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: app)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        // a declared alias may be scope test (sqljdbc4 in the ESB) and still be loaded by the flows at run time: Mule CE
        // ships no such driver, so its jar goes into the app's own lib/ (never the shared runtime lib)
        let repo = repo ?? MavenAlias.localRepository(project: m.dir)
        let drivers = MuleDriver.needed(in: m.dir, runtimeHome: runtimeHome ?? MuleRuntime.home(m.version))
        return MuleAssembly(appDir: instance + "/apps/" + m.appName, appFiles: files.map { app + "/" + $0 },
                            classes: m.dir + "/target/classes", libFolder: m.dir + "/target/mule-lib", projectDir: m.dir,
                            aliasJars: MavenAlias.needed(in: m.dir).map { $0.jar(repo: repo) },
                            driverJars: drivers.map { $0.jar(repo: repo) })
    }

    /// Bash (one line) that prepares the project's Mule home and replaces the app in it. Reads the repo, writes only
    /// into `instance`.
    func script(home: String, instance: String) -> String {
        let q = ProcessManager.q
        let app = projectDir + "/src/main/app/", api = projectDir + "/src/main/api"
        let title = "== Desplegando \((appDir as NSString).lastPathComponent) en \(instance.replacingOccurrences(of: NSHomeDirectory(), with: "~"))"
        return "echo \(q(title)) && "
            + "mkdir -p \(q(instance + "/apps")) \(q(instance + "/domains/default")) \(q(instance + "/logs")) && "
            + "ln -sfn \(q(home + "/lib")) \(q(instance + "/lib")) && rm -rf \(q(instance + "/conf")) && cp -R \(q(home + "/conf")) \(q(instance + "/conf")) && "
            + "rm -rf \(q(appDir)) \(q(appDir + "-anchor.txt")) && mkdir -p \(q(appDir + "/lib")) && "
            + "cp -R \(q(app)). \(q(appDir + "/")) && "
            + "{ [ ! -d \(q(classes)) ] || cp -R \(q(classes)) \(q(appDir + "/classes")); } && "
            + "{ [ ! -d \(q(api)) ] || { mkdir -p \(q(appDir + "/classes")) && cp -Rn \(q(api + "/")). \(q(appDir + "/classes/")); }; } && "
            + "{ ls \(q(libFolder)) 2>/dev/null | grep -q '[.]jar$' && cp \(q(libFolder))/*.jar \(q(appDir + "/lib/")) || true; }"
            + (aliasJars + driverJars).map { " && cp \(q($0)) \(q(appDir + "/lib/"))" }.joined()
    }

    /// The Mule container in the foreground of the launched shell (no Tanuki wrapper: it has no arm64 binary), started
    /// from the project's Mule home so nothing is written in the repo. JDK 8 comes from the recipe prelude.
    static func java(home: String, instance: String) -> String {
        let q = ProcessManager.q
        let flags = ["-Dmule.home=" + instance, "-Dmule.base=" + instance, "-Dmule.forceConsoleLog=true",
                     "-Djava.net.preferIPv4Stack=TRUE", "-Dmvel2.disable.jit=TRUE", "-Dorg.quartz.scheduler.skipUpdateCheck=true",
                     "-Djdk.map.althashing.threshold=512", "-Xms256m", "-Xmx1024m", "-XX:+HeapDumpOnOutOfMemoryError"].map(q)
        return "cd \(q(instance)) && exec \"${JAVA_HOME:+$JAVA_HOME/bin/}java\" " + flags.joined(separator: " ")
            + " -cp " + q(instance + "/conf:" + instance + "/lib/boot/*") + " org.mule.module.reboot.MuleContainerBootstrap"
    }
}
