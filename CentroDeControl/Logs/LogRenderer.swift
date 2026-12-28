import AppKit

/// One normalized look for every log (Tomcat/Log4j, Vite/Next/Nest, Metro, logcat, Maven/Gradle,
/// the pocket proxy): each element in its own colour, JSON bodies pretty-printed vertically,
/// framework stack frames folded so the app's own frames stand out.
struct LogRenderer {
    var raw = false
    var compactTraces = true

    private static func rx(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: o)
    }

    // Order matters only for overlapping colours: later rules paint over earlier ones.
    private static let timestamp = rx(#"^(\[[A-Z][A-Z0-9_-]*\]\s+)?(\d{2,4}[-/.]\d{2}[-/.]\d{2,4}[ T]\d{1,2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?(?:\s?[AaPp]\.?\s?[Mm]\.?)?|\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d+|\d{2}-[A-Z][a-z]{2}-\d{4} \d{2}:\d{2}:\d{2}(?:\.\d+)?|\d{1,2}:\d{2}:\d{2}(?:\.\d+)?(?:\s?[AaPp][Mm])?)"#)
    private static let appTag = rx(#"^\[[A-Z][A-Z0-9_-]*\]"#)
    private static let composeService = rx(#"^[\w.-]+\s+\|"#)
    private static let isoTime = rx(#"\b\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?"#)
    private static let levelWord = rx(#"\b(SEVERE|GRAVE|ERROR|FATAL|WARN(?:ING)?|ADVERTENCIA|INFO|INFORMACIÓN|DEBUG|TRACE)\b"#)
    private static let logcatLevel = rx(#"(?<=\d )([VDIWEF])/([^(:]+?)(\(\s*\d+\))?:"#)
    private static let thread = rx(#"\[(?:[^\]]*(?:thread|exec|nio|main|pool|worker|Timer|task)[^\]]*)\]"#, .caseInsensitive)
    private static let javaLogger = rx(#"\b(?:[a-z][a-z0-9_]*\.){2,}[A-Z][\w$]*(?:\.[a-z]\w*)?\b"#)
    private static let method = rx(#"\b(GET|POST|PUT|PATCH|DELETE|OPTIONS|HEAD)\b(?=\s+\S)"#)
    private static let path = rx(#"(?<=(?:GET|POST|PUT|PATCH|DELETE|OPTIONS|HEAD) )(/\S*)"#)
    private static let url = rx(#"\b(?:https?|wss?)://[^\s"'<>)]+"#)
    private static let status = rx(#"(?:(?<=→ )|(?<=-> )|(?<=⇠ )|(?<=" )|(?<=status[ =:])|(?<=HTTP/1\.[01]" ))([1-5]\d\d)\b"#)
    private static let duration = rx(#"\b\d+(?:\.\d+)?\s?ms\b|\b\d+\.\d+\s?s\b"#)
    private static let errorWord = rx(#"\b[\w.$]*(?:Exception|Error)\b(?::)?|\bCaused by:|ORA-\d{5}|\bfailed\b|\bFAILED\b"#)

    private nonisolated static let loopbackClient = try! NSRegularExpression(pattern: #"^(?:0:0:0:0:0:0:0:1|::1|127\.0\.0\.1) - \S+ (?=\[)"#)

    /// S44: an access-log line without its client when that client is this Mac (always the same, pure noise);
    /// requests from other hosts (a device on the LAN) keep their address.
    nonisolated static func dropLoopbackClient(_ line: String) -> String {
        guard let m = loopbackClient.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let r = Range(m.range, in: line) else { return line }
        return String(line[r.upperBound...])
    }

    /// Packages and namespaces of runtimes, frameworks and common libraries (JVM, Android, .NET).
    private static let libraryPackages = [
        // JVM languages and JDK
        "java.", "javax.", "jakarta.", "jdk.", "sun.", "com.sun.", "kotlin.", "kotlinx.", "scala.", "groovy.", "clojure.", "$Proxy",
        // frameworks, servers and build tools
        "org.apache.", "org.springframework.", "org.hibernate.", "org.jboss.", "org.wildfly.", "org.eclipse.", "org.glassfish.",
        "org.mule.", "com.mulesoft.", "org.aspectj.", "org.codehaus.", "org.gradle.", "org.jetbrains.", "org.junit.", "junit.",
        "org.mockito.", "org.testng.", "org.primefaces.", "org.omnifaces.", "org.thymeleaf.", "org.quartz.", "org.jooq.", "org.mybatis.",
        "org.flywaydb.", "liquibase.", "io.netty.", "io.undertow.", "io.quarkus.", "io.vertx.", "io.smallrye.", "io.micronaut.",
        "io.micrometer.", "io.opentelemetry.", "io.reactivex.", "io.grpc.", "io.ktor.", "io.jsonwebtoken.", "io.swagger.", "reactor.",
        "rx.", "akka.", "play.", "feign.", "graphql.", "com.netflix.", "dagger.",
        // data, drivers and utilities
        "oracle.", "com.oracle.", "com.mysql.", "org.mariadb.", "org.postgresql.", "com.microsoft.", "org.h2.", "org.hsqldb.", "org.sqlite.",
        "com.mongodb.", "org.mongodb.", "org.bson.", "redis.clients.", "io.lettuce.", "org.redisson.", "com.rabbitmq.", "org.elasticsearch.",
        "com.zaxxer.", "com.fasterxml.", "com.google.", "com.squareup.", "okhttp3.", "okio.", "retrofit2.", "ch.qos.logback.", "org.slf4j.",
        "net.bytebuddy.", "net.sf.", "net.sourceforge.", "com.itextpdf.", "org.bouncycastle.", "org.joda.", "org.xml.", "org.w3c.",
        "com.amazonaws.", "software.amazon.",
        // Android and React Native
        "android.", "androidx.", "com.android.", "dalvik.", "libcore.", "com.facebook.", "expo.", "host.exp.", "com.swmansion.",
        // .NET
        "System.", "Microsoft.", "Newtonsoft.", "Npgsql.", "Dapper.", "Serilog.", "Swashbuckle.", "lambda_method",
    ]
    /// Places in a frame that are never the user's code: installed packages, Node/JS engine internals, Rust's std.
    private static let libraryPlaces = ["node_modules", "(node:", "node:internal", "(internal/", "(<anonymous>)", "(native)", "[native code]",
                                        "(index ", "/.vite/", "/@vite/", "/@react-refresh", "/.yarn/", "webpack/bootstrap", "webpack-runtime",
                                        "/rustc/", "/.cargo/registry/"]

    /// Frames from the user's own code (kept when folding traces): every frame that says where it is and belongs to no
    /// known runtime, framework or library, so it works for any project and package.
    static func isOwnFrame(_ line: String) -> Bool {
        var frame = line.drop { $0 == " " || $0 == "\t" }
        guard frame.hasPrefix("at ") else { return false }   // «... 23 more»
        frame = frame.dropFirst(3)
        if frame.hasPrefix("async ") { frame = frame.dropFirst(6) }
        if frame.hasPrefix("node:") || frame.hasPrefix("internal/") || libraryPlaces.contains(where: { line.contains($0) }) { return false }
        // «symbol(File.java:3)», «symbol (/path/file.js:1:2)» or a bare «/path/file.js:1:2»
        let symbol = frame.prefix { $0 != "(" }
        if symbol.hasPrefix("/") || symbol.hasPrefix(".") || symbol.contains("://") { return true }
        // JS says its place after a space and a path or line there; its symbols are not packages
        let place = frame.dropFirst(symbol.count).dropFirst().prefix { $0 != ")" }
        if symbol.hasSuffix(" "), place.contains("/") || place.range(of: #":\d+"#, options: .regularExpression) != nil { return true }
        // «java.base/java.lang.Thread.run»: a module or class loader goes before the package
        if symbol.split(separator: "/").contains(where: { part in libraryPackages.contains { part.hasPrefix($0) } }) { return false }
        return symbol.contains(".")   // a bare word («at View») says nothing about where it is
    }

    static func isFrame(_ line: String) -> Bool {
        let t = line.drop { $0 == " " || $0 == "\t" }
        return t.hasPrefix("at ") || t.hasPrefix("... ")
    }

    func render(_ line: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        if raw {
            out.append(NSAttributedString(string: line + "\n", attributes: [.font: LogStyle.font, .foregroundColor: LineKind.of(line).color]))
            return out
        }
        let line = Self.dropLoopbackClient(line)
        let kind = LineKind.of(line)
        if Self.isFrame(line) {
            let own = Self.isOwnFrame(line)
            out.append(NSAttributedString(string: line.trimmingCharacters(in: .whitespaces) + "\n", attributes: [
                .font: own ? LogStyle.bold : LogStyle.font,
                .foregroundColor: own ? LogStyle.text : LogStyle.dim,
                .paragraphStyle: LogStyle.continuation,
            ]))
            return out
        }
        // split off a trailing JSON document, printed vertically below the line
        var head = line
        var json: JSONValue?
        if let (prefix, value) = JSONValue.trailing(in: line) {
            let indent = String(line.prefix { $0 == " " || $0 == "\t" })
            head = indent + prefix
            json = value
        }

        let base: NSColor = kind == .error ? .systemRed : LogStyle.text
        let startsEntry = Self.timestamp.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)) != nil
            || head.hasPrefix("⇄") || head.hasPrefix("⇢") || head.hasPrefix("⇠") || head.hasPrefix("──")
        let s = NSMutableAttributedString(string: head, attributes: [
            .font: LogStyle.font, .foregroundColor: base,
            .paragraphStyle: startsEntry || !head.hasPrefix(" ") ? LogStyle.entry : LogStyle.continuation,
        ])
        let all = NSRange(head.startIndex..., in: head)
        func paint(_ r: NSRegularExpression, group: Int = 0, _ attrs: (String) -> [NSAttributedString.Key: Any]) {
            for m in r.matches(in: head, range: all) {
                let range = m.range(at: group)
                guard range.location != NSNotFound, let rr = Range(range, in: head) else { continue }
                s.addAttributes(attrs(String(head[rr])), range: range)
            }
        }
        paint(Self.javaLogger) { _ in [.foregroundColor: LogStyle.logger] }
        paint(Self.thread) { _ in [.foregroundColor: LogStyle.dim] }
        paint(Self.url) { _ in [.foregroundColor: LogStyle.url, .underlineStyle: NSUnderlineStyle.single.rawValue] }
        paint(Self.path, group: 1) { _ in [.foregroundColor: LogStyle.url] }
        paint(Self.duration) { _ in [.foregroundColor: LogStyle.number] }
        paint(Self.errorWord) { _ in [.foregroundColor: NSColor.systemRed, .font: LogStyle.bold] }
        paint(Self.method, group: 1) { m in [.foregroundColor: LogStyle.method(m), .font: LogStyle.bold] }
        paint(Self.status, group: 1) { c in [.foregroundColor: LogStyle.status(Int(c) ?? 200), .font: LogStyle.bold] }
        paint(Self.levelWord, group: 1) { l in
            [.foregroundColor: LogStyle.level(l) ?? base, .font: LogStyle.bold]
        }
        paint(Self.logcatLevel, group: 1) { l in [.foregroundColor: LogStyle.level(l) ?? base, .font: LogStyle.bold] }
        paint(Self.logcatLevel, group: 2) { _ in [.foregroundColor: LogStyle.logger] }
        paint(Self.timestamp, group: 2) { _ in [.foregroundColor: LogStyle.time] }
        paint(Self.appTag) { _ in [.foregroundColor: LogStyle.logger, .font: LogStyle.bold] }
        paint(Self.isoTime) { _ in [.foregroundColor: LogStyle.time] }
        paint(Self.composeService) { _ in [.foregroundColor: LogStyle.logger, .font: LogStyle.bold] }
        out.append(s)
        out.append(NSAttributedString(string: "\n", attributes: [.font: LogStyle.font]))
        if let json { out.append(json.pretty()) }
        return out
    }

    /// Renders a run of lines, folding consecutive framework stack frames.
    func render<C: Collection>(_ lines: C, keep: (String) -> Bool) -> NSAttributedString where C.Element == String {
        let out = NSMutableAttributedString()
        out.beginEditing()
        var folded = 0
        func flush() {
            guard folded > 0 else { return }
            out.append(NSAttributedString(string: String(localized: "… \(folded) líneas de framework") + "\n", attributes: [
                .font: LogStyle.font, .foregroundColor: LogStyle.time, .paragraphStyle: LogStyle.continuation,
            ]))
            folded = 0
        }
        for line in lines where keep(line) {
            if !raw && compactTraces && Self.isFrame(line) && !Self.isOwnFrame(line) {
                folded += 1
                continue
            }
            flush()
            out.append(render(line))
        }
        flush()
        out.endEditing()
        return out
    }
}
