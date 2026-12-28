import Foundation
import Testing
@testable import Centro_de_Control

/// S47 d: launchable apps in subfolders with their own build (Spring Boot modules of a Maven/Gradle multi-module) are
/// run options in addition to a root docker-compose; their required Spring variables are asked like .env ones.
struct NestedAppsTests {
    let scratch = ScratchFolder("nested")

    private static let bootPom = """
        <project><parent><artifactId>spring-boot-starter-parent</artifactId></parent>
        <artifactId>users</artifactId><properties><java.version>11</java.version></properties>
        <build><plugins><plugin><artifactId>spring-boot-maven-plugin</artifactId></plugin></plugins></build></project>
        """
    private static let main = "package x;\n@SpringBootApplication\npublic class UsersApplication { public static void main(String[] a) {} }\n"

    /// erp-back-microservices shape: aggregator root (no wrapper) + old compose, services/ reactor with mvnw,
    /// one Spring Boot module and one library module.
    private var micro: String {
        scratch.write([
            "pom.xml": "<project><packaging>pom</packaging><modules><module>services</module></modules></project>",
            "docker-compose.yml": "services:\n  db:\n    image: mysql\n",
            "services/mvnw": "#!/bin/sh\n",
            "services/pom.xml": "<project><parent><artifactId>spring-boot-starter-parent</artifactId></parent><packaging>pom</packaging><properties><java.version>21</java.version></properties><modules><module>users</module><module>shared</module><module>audits</module></modules></project>",
            "services/users/pom.xml": Self.bootPom,
            "services/users/src/main/java/x/UsersApplication.java": Self.main,
            "services/users/src/main/resources/application.yml": "server:\n  port: 8004\neureka:\n  instance:\n    instanceId: ${spring.application.name}:${random.int}\n    ipAddress: ${A}\n    port: ${B:8761}\n",
            "services/users/src/main/resources/bootstrap.yml": "spring:\n  application:\n    name: ${APP_NAME}\n  cloud:\n    config:\n      uri: ${CONFIG_URI:http://localhost:8888}\n",
            "services/shared/pom.xml": "<project><parent><artifactId>spring-boot-starter-parent</artifactId></parent><artifactId>shared</artifactId></project>",
            "services/shared/src/main/java/x/Lib.java": "package x; public class Lib {}\n",
            // no plugin in its pom, but a Spring Boot main class: still an app (inherits the plugin)
            "services/audits/pom.xml": "<project><parent><artifactId>services</artifactId></parent><dependencies><dependency><artifactId>spring-boot-starter-web</artifactId></dependency></dependencies></project>",
            "services/audits/src/main/java/x/AuditsApplication.java": Self.main.replacingOccurrences(of: "Users", with: "Audits"),
        ], under: "micro")
        return scratch.path + "/micro"
    }

    private func runnables(_ repo: String) -> [String] {
        ProjectScanner.project(at: repo, env: scratch.path, group: "x").runnables.map { "\($0.name)=\($0.kindTag)" }
    }

    @Test("root compose + every Spring Boot module of the nested reactor")
    func nestedMavenModules() {
        #expect(runnables(micro) == ["micro=compose", "services/audits=recipe-java-spring-maven-module",
                                     "services/users=recipe-java-spring-maven-module"])
    }

    @Test("regression: a Spring Boot project at the root is detected as before (one runnable)")
    func rootSpringUnchanged() {
        scratch.write(["pom.xml": Self.bootPom, "mvnw": "#!/bin/sh\n", "src/main/java/x/UsersApplication.java": Self.main], under: "solo")
        #expect(runnables(scratch.path + "/solo") == ["solo=recipe-java-spring-maven"])
    }

    @Test("Gradle: Spring Boot subproject of the root build")
    func nestedGradle() {
        scratch.write([
            "settings.gradle.kts": "rootProject.name = \"gr\"\ninclude(\"api\")\n", "gradlew": "#!/bin/sh\n",
            "build.gradle.kts": "plugins { java }\n",
            "api/build.gradle.kts": "plugins { id(\"org.springframework.boot\") version \"3.3.0\" }\n",
            "api/src/main/kotlin/x/App.kt": "@SpringBootApplication\nclass App\n",
        ], under: "gr")
        #expect(runnables(scratch.path + "/gr").contains("api=recipe-java-spring-gradle-module"))
    }

    @Test("a repo with its own launcher script keeps only that launcher")
    func ownLauncherWins() {
        scratch.write(["run-services.sh": "#!/bin/bash\n", "src/Services/Users/pom.xml": Self.bootPom,
                       "src/Services/Users/src/main/java/x/UsersApplication.java": Self.main], under: "launcher")
        #expect(runnables(scratch.path + "/launcher") == ["launcher=script"])
    }

    private func launcherRepo(_ name: String, script: String) -> String {
        scratch.write(["run.sh": script, "pom.xml": "<project><packaging>pom</packaging><modules><module>users</module></modules></project>",
                       "mvnw": "#!/bin/sh\n", "users/pom.xml": Self.bootPom,
                       "users/src/main/java/x/UsersApplication.java": Self.main], under: name)
        return scratch.path + "/" + name
    }

    @Test("a launcher script that starts the module hides that module (no second way to start it)")
    func launcherCoversModule() {
        #expect(runnables(launcherRepo("covers", script: "#!/bin/bash\ncd users && ../mvnw spring-boot:run\n")) == ["covers=script"])
    }

    @Test("a launcher script unrelated to the module does not hide it")
    func launcherUnrelated() {
        #expect(runnables(launcherRepo("unrelated", script: "#!/bin/bash\necho 'limpia la caché'\n"))
                == ["unrelated=script", "users=recipe-java-spring-maven-module"])
    }

    // MARK: D1 .env values are loaded literally

    @Test("values of the module .env are loaded as written: no $ expansion, no command substitution, spaces kept")
    func envLoadedLiterally() throws {
        let dir = scratch.path + "/lit"
        scratch.write("lit/.env", "P=a$b\nQ=`echo hacked`\nR='single $HOME'\nS=\"double x\"\nT=two words\n# C=1\n")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", RecipeEngine.envLoader(dir + "/.env") + #"printf '%s|%s|%s|%s|%s|%s' "$P" "$Q" "$R" "$S" "$T" "${C-unset}""#]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(out == "a$b|`echo hacked`|single $HOME|double x|two words|unset")
    }

    @Test("a pom saved in Latin-1 (old Spanish descriptions) is still read")
    func latin1Pom() throws {
        let repo = micro
        let pom = Self.bootPom.replacingOccurrences(of: "<artifactId>users</artifactId>", with: "<artifactId>square</artifactId><description>Aplicación para cuadre</description>")
        let dir = repo + "/services/square"
        try FileManager.default.createDirectory(atPath: dir + "/src/main/java/x", withIntermediateDirectories: true)
        try #require(pom.data(using: .isoLatin1)).write(to: URL(fileURLWithPath: dir + "/pom.xml"))
        scratch.write("micro/services/square/src/main/java/x/SquareApplication.java", Self.main)
        scratch.write("micro/services/pom.xml", "<project><parent><artifactId>spring-boot-starter-parent</artifactId></parent><packaging>pom</packaging><modules><module>users</module><module>square</module></modules></project>")
        #expect(runnables(repo).contains("services/square=recipe-java-spring-maven-module"))
        let r = try #require(RecipeCatalog.shared.recipe("java-spring-maven-module"))
        #expect(RecipeEngine.runtime(r, dir)?.version == "temurin-11")
    }

    // MARK: Commands

    private func command(_ module: String, _ recipe: String) throws -> String {
        let r = try #require(RecipeCatalog.shared.recipe(recipe))
        return try #require(RecipeEngine.launchCommand(r, module))
    }

    @Test("Maven module runs with the wrapper of its reactor: package that module (+ what it needs), then java -jar")
    func mavenCommand() throws {
        let cmd = try command(micro + "/services/users", "java-spring-maven-module")
        #expect(cmd.contains("cd '\(micro)/services' && sh ./mvnw -B -DskipTests -pl 'users' -am package"))
        #expect(cmd.contains("cd '\(micro)/services/users' && exec java -jar"))
    }

    @Test("Gradle subproject runs :<path>:bootRun with the root wrapper")
    func gradleCommand() throws {
        nestedGradle()
        let cmd = try command(scratch.path + "/gr/api", "java-spring-gradle-module")
        #expect(cmd.contains("cd '\(scratch.path)/gr' && sh ./gradlew ':api:'bootRun"))
    }

    @Test("JDK major from the module pom, else from its parent pom")
    func jdkMajor() throws {
        let r = try #require(RecipeCatalog.shared.recipe("java-spring-maven-module"))
        let base = micro
        #expect(RecipeEngine.runtime(r, base + "/services/users")?.version == "temurin-11")
        #expect(RecipeEngine.runtime(r, base + "/services/audits")?.version == "temurin-21")
    }

    @Test("nested module recipes never win the generic match of a folder")
    func nestedRecipesNotGeneric() {
        scratch.write(["pom.xml": Self.bootPom], under: "plain")
        #expect(RecipeCatalog.shared.match(scratch.path + "/plain")?.id == "java-spring-maven")
    }

    // MARK: Spring variables

    @Test("required Spring variables: ${VAR} without default, not a key of the config, not random.*")
    func requiredVariables() {
        #expect(SpringConfig.requiredVariables(in: micro + "/services/users") == ["A", "APP_NAME"])
    }

    @Test("asked in the setup modal as an env file of the module, and the launch blocks until it exists")
    func askedInSetup() throws {
        let repo = micro
        let p = ProjectScanner.project(at: repo, env: scratch.path, group: "x")
        let users = try #require(p.runnables.first { $0.name == "services/users" })
        let need = try #require(SetupPlanner.plan(p, only: users, dockerUp: true).envs.first)
        #expect(need.fromConfig && need.target == users.path + "/.env" && need.missing.map(\.key) == ["A", "APP_NAME"])
        #expect(need.missing.allSatisfy { $0.needsInput })
        #expect(SetupPlanner.blocking(p, users, dockerUp: true).contains { $0.id == "env|" + users.path + "/.env" })
        try EnvFile.write(need, values: ["A": "10.0.0.1"])
        let text = try String(contentsOfFile: users.path + "/.env", encoding: .utf8)
        #expect(text.contains("A=10.0.0.1\n") && text.contains("APP_NAME=\n") && !text.contains("server:"))
        #expect(!SetupPlanner.blocking(p, users, dockerUp: true).contains { $0.kind == .env })
    }

    @Test("the module launch loads that env file")
    func launchLoadsEnv() throws {
        let cmd = try command(micro + "/services/users", "java-spring-maven-module")
        #expect(cmd.contains(RecipeEngine.envLoader(micro + "/services/users/.env")))   // loaded literally (D1)
    }
}
