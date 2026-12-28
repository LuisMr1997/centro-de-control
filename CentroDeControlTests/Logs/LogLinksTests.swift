import Foundation
import Testing
@testable import Centro_de_Control

/// Which endpoints of a log line LogLinks turns into links.
struct LogLinksTests {
    @Test("links found in a log line", arguments: [
        ("  ➜  Local:   http://localhost:5173/", ["http://localhost:5173/"]),
        ("Metro waiting on exp+app://expo-development-client/?url=http%3A%2F%2F192.168.1.5%3A8081", []),
        ("Server listening on 0.0.0.0:3000.", ["http://localhost:3000"]),
        ("Tomcat started on port(s): 8080 (http) -> localhost:8080/app-rest", ["http://localhost:8080/app-rest"]),
        ("GET https://api.test.com/v1/items?id=2 200", ["https://api.test.com/v1/items?id=2"]),
        ("ORA-12541: TNS:no listener", []),
    ] as [(String, [String])])
    func links(_ line: String, _ want: [String]) {
        #expect(LogLinks.find(in: line).map(\.1.absoluteString) == want)
    }
}
