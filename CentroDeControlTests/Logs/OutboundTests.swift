import Foundation
import Testing
@testable import Centro_de_Control

/// S44/S45: outgoing calls of every project as JSONL records (URL, headers and bodies) and their triage view.
struct OutboundTests {
    private let post = #"{"v":1,"t":"2026-11-27T11:30:14.027-05:00","src":"java-proxy","method":"POST","url":"http://192.168.1.109:8081/erp-back/gestor/seg/x","status":200,"ms":156,"reqHeaders":{"Content-Type":"application/json","Authorization":"***"},"reqBody":"{\"usuId\":263}","reqBodyBytes":13,"resHeaders":{"Content-Type":"application/json"},"resBody":"[{\"id\":1}]","resBodyBytes":10,"error":null,"truncated":false}"#
    private let refused = #"{"v":1,"t":"2026-11-27T11:30:15.000-05:00","src":"node","method":"GET","url":"http://127.0.0.1:1/down","status":null,"ms":3,"reqHeaders":{},"reqBody":null,"reqBodyBytes":0,"resHeaders":null,"resBody":null,"resBodyBytes":0,"error":"ECONNREFUSED","truncated":false}"#

    @Test("JSONL record: every field decodes; time label, status label and error flag")
    func decode() throws {
        let r = try #require(OutboundRecord.decode(post))
        #expect(r.method == "POST" && r.status == 200 && r.ms == 156)
        #expect(r.url == "http://192.168.1.109:8081/erp-back/gestor/seg/x")
        #expect(r.reqBody == #"{"usuId":263}"# && r.resBody == #"[{"id":1}]"#)
        #expect(r.timeLabel == "11:30:14.027")
        #expect(r.statusLabel == "200" && !r.isError)
        let e = try #require(OutboundRecord.decode(refused))
        #expect(e.status == nil && e.statusLabel == "✗ ECONNREFUSED" && e.isError)
        #expect(OutboundRecord.decode("not json") == nil)
        #expect(OutboundRecord.decode(#"{"status":500,"method":"GET","url":"http://h/x","t":"2026-11-27T11:30:14.027-05:00"}"#)?.isError == true)
    }

    @Test("filter: words must all match method, url, status or bodies, case-insensitive")
    func filter() throws {
        let r = try #require(OutboundRecord.decode(post))
        #expect(r.matches(""))
        #expect(r.matches("post seg"))
        #expect(r.matches("USUID"))
        #expect(r.matches("200"))
        #expect(!r.matches("get"))
        #expect(!r.matches("post rrhh"))
    }

    @Test("cURL: method, url, headers (masked ones left out) and body, shell-quoted")
    func curl() throws {
        let r = try #require(OutboundRecord.decode(post))
        #expect(r.curl == #"curl -X POST 'http://192.168.1.109:8081/erp-back/gestor/seg/x' -H 'Content-Type: application/json' --data-raw '{"usuId":263}'"#)
    }

    @Test("cURL: a method read from the log that is not a plain token is shell-quoted (S15)")
    func curlQuotesOddMethod() throws {
        let odd = post.replacingOccurrences(of: #""POST""#, with: #""GET;touch pwned""#)
        #expect(odd != post)
        let r = try #require(OutboundRecord.decode(odd))
        #expect(r.curl.hasPrefix("curl -X 'GET;touch pwned' 'http://"))
    }

    @Test("Android OkHttp BODY logcat becomes the same records, headers and bodies included")
    func okhttp() throws {
        let p = AndroidOutboundParser()
        let lines = [
            "11-27 11:12:15.100 I/okhttp.OkHttpClient(12345): --> POST http://192.168.1.109:38082/app-movil/api/x",
            "11-27 11:12:15.101 I/okhttp.OkHttpClient(12345): Content-Type: application/json; charset=UTF-8",
            "11-27 11:12:15.101 I/okhttp.OkHttpClient(12345): Content-Length: 9",
            "11-27 11:12:15.101 D/MainActivity(12345): unrelated",
            "11-27 11:12:15.102 I/okhttp.OkHttpClient(12345): ",
            "11-27 11:12:15.102 I/okhttp.OkHttpClient(12345): {\"a\":1}",
            "11-27 11:12:15.102 I/okhttp.OkHttpClient(12345): --> END POST (9-byte body)",
            "11-27 11:12:15.140 I/okhttp.OkHttpClient(12345): <-- 200 OK http://192.168.1.109:38082/app-movil/api/x (39ms)",
            "11-27 11:12:15.141 I/okhttp.OkHttpClient(12345): Content-Type: application/json",
            "11-27 11:12:15.141 I/okhttp.OkHttpClient(12345): ",
            "11-27 11:12:15.141 I/okhttp.OkHttpClient(12345): {\"ok\":true}",
            "11-27 11:12:15.142 I/okhttp.OkHttpClient(12345): <-- END HTTP (11-byte body)",
            "11-27 11:12:16.000 I/okhttp.OkHttpClient(12345): --> GET http://10.0.2.2:38082/app-movil/api/y",
            "11-27 11:12:16.000 I/okhttp.OkHttpClient(12345): --> END GET",
            "11-27 11:12:26.000 I/okhttp.OkHttpClient(12345): <-- HTTP FAILED: java.net.SocketTimeoutException: timeout",
        ]
        let out = lines.flatMap { p.feed($0) }.compactMap(OutboundRecord.decode)
        #expect(out.count == 2)
        let a = try #require(out.first)
        #expect(a.method == "POST" && a.status == 200 && a.ms == 39 && a.timeLabel == "11:12:15.100")
        #expect(a.reqHeaders?["Content-Type"] == "application/json; charset=UTF-8")
        #expect(a.reqBody == #"{"a":1}"# && a.resBody == #"{"ok":true}"#)
        #expect(a.resHeaders?["Content-Type"] == "application/json")
        let b = try #require(out.last)
        #expect(b.method == "GET" && b.url == "http://10.0.2.2:38082/app-movil/api/y" && b.status == nil)
        #expect(b.error == "java.net.SocketTimeoutException: timeout")
    }

    @Test("Legible access log: the loopback client and «- -» go, other clients stay")
    func accessLog() {
        let l = #"0:0:0:0:0:0:0:1 - - [27/Nov/2026:11:12:01 -0500] "GET /erp/x.css HTTP/1.1" 304 -"#
        #expect(LogRenderer.dropLoopbackClient(l) == #"[27/Nov/2026:11:12:01 -0500] "GET /erp/x.css HTTP/1.1" 304 -"#)
        #expect(LogRenderer.dropLoopbackClient("127.0.0.1 - - [x] \"GET / HTTP/1.1\" 200 1") == "[x] \"GET / HTTP/1.1\" 200 1")
        let lan = "192.168.1.50 - - [x] \"GET / HTTP/1.1\" 200 1"
        #expect(LogRenderer.dropLoopbackClient(lan) == lan)
        #expect(LogRenderer.dropLoopbackClient("plain line") == "plain line")
    }

    @Test("Node command loads the hook and names the outgoing log of that process")
    func nodeCommand() {
        let r = Runnable(path: "/tmp/p", name: "p", kind: .web(manager: "npm", scripts: ["dev"]))
        let cmd = WebCommand.command(for: r, script: "dev") ?? ""
        #expect(cmd.contains("export CENTRODECONTROL_OUTBOUND_LOG=" + ProcessManager.q(ProcessManager.outboundLogPath(for: r.id))))
        #expect(cmd.contains("--require \\\"" + OutboundHook.path + "\\\""))
        #expect(ProcessManager.outboundLogPath(for: r.id).hasSuffix("/salientes.jsonl"))
    }
}
