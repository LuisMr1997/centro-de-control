import Foundation
@testable import Centro_de_Control

/// Inputs shared by the destination suites (S28-S38): launcher ports, the four config files that name the same
/// backend differently, and a launcher manifest. Made-up values.
enum DestinationFixtures {
    static var hints: DetectionHints {
        var h = DetectionHints()
        h.servicePorts = [38080: .init(key: "rest", name: "app-rest"), 38081: .init(key: "notif", name: "app-notificacion"),
                          38082: .init(key: "movil", name: "app-movil")]
        return h
    }

    static func role(_ key: String, _ value: String) -> KeyBinding? {
        RoleDetector.bind(file: "f", key: key, value: value, hints: hints)
    }

    /// Different names in different files for the same role.
    static let sources = [
        ConfigSource.parse(file: "app-persistencia/src/main/resources/properties/ERPConfig.properties", text: "url.erp.rest=http://localhost:8080/erp-back\nmodo.produccion=false\n"),
        ConfigSource.parse(file: "api/src/main/resources/application.yml", text: "erp:\n  backend:\n    url: ${backend.url}\nnotif:\n  endpoint: ${NOTIF_URL:http://localhost:8080/app-notificacion}\n"),
        ConfigSource.parse(file: "pom.xml", text: "<project><properties><backend.url>http://10.0.0.5:8080/erp-back</backend.url></properties><profiles><profile><id>servidor</id><properties><modo.prod>true</modo.prod></properties></profile></profiles></project>"),
        ConfigSource.parse(file: "web/.env", text: "# backend\nREST_API=\"http://10.0.0.5:8080/erp-back\"\n"),
    ]

    static var detected: [KeyBinding] { RoleDetector.detect(sources, hints: hints) }

    /// value says backend, name says notifications.
    static var ambiguous: KeyBinding { role("notif.url", "http://h:8080/erp-back")! }

    /// The ambiguous key after the user picked notifications.
    static var chosen: KeyBinding {
        var c = ambiguous
        c.role = .notifications
        c.confirmed = true
        return c
    }

    static let manifestJSON = #"{"destino":"servidor","creado":"2026-11-23T10:00:00-05:00","valores":{"rest":"http://localhost:8080/erp-back","notif":"http://localhost:8080/app-notificacion","modo":true,"tareasModo":true,"db":"database_local"},"wars":[{"svc":"rest","archivo":"app-rest-dev.war","bytes":123,"sha256":"ab","contexto":"/erp-back","verificado":{"url.erp.rest":"http://localhost:8080/erp-back","url.erp.notificacion":"http://localhost:8080/app-notificacion","modo.produccion":"true"}}]}"#

    static var manifest: StackDestinationLauncher.Manifest? {
        StackDestinationLauncher.result(["[compilar-para] compilando rest…", "BUILD SUCCESS", "RESULT " + manifestJSON])
    }

    /// «Servidor» of the ERP: WildFly on 8080 with the /erp-back context.
    static let server = Destination(id: "servidor", name: "Servidor", values: ["backend": "http://localhost:8080/erp-back",
                                                                               "notifications": "http://localhost:8080/app-notificacion",
                                                                               "production": "true", "database": "database_local"])
}
