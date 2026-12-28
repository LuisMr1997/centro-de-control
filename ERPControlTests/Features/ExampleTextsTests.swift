import Foundation
import Testing
@testable import Centro_de_Control

/// S8d: the examples shown in Settings and the panels are generic, and each one keeps its English text.
struct ExampleTextsTests {
    @Test("S8d generic examples, translated", arguments: [
        ("Cada carpeta dentro de esta es un ambiente (Trabajo, Personal, Clientes…).",
         "Each folder inside this one is an environment (Work, Personal, Clients…)."),
        ("Por ejemplo http://192.168.1.10:8081/erp-back", "For example http://192.168.1.10:8081/erp-back"),
        ("Agrupa los frames de librerías y del runtime; los de tu código se ven siempre",
         "Groups library and runtime frames; frames from your code are always shown"),
    ])
    func genericExamples(es: String, en: String) throws {
        let path = try #require(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try #require(Bundle(path: path))
        #expect(english.localizedString(forKey: es, value: "missing", table: nil) == en)
    }
}
