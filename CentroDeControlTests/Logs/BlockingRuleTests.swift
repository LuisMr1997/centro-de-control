import Testing
@testable import Centro_de_Control

/// BlockingRule against sample lines: only what blocks work reaches the bell (extend with every new rule).
struct BlockingRuleTests {
    @Test("blocking line -> notice title", arguments: [
        ("Error: listen EADDRINUSE: address already in use :::5173", "Puerto ocupado: no pudo arrancar"),
        ("E/AndroidRuntime( 4082): FATAL EXCEPTION: main", "La app se cerró (crash)"),
        ("17-Nov-2026 SEVERE [main] org.springframework.web.context.ContextLoader Context initialization failed", "El servicio no arrancó"),
        ("Failed to compile.", "No compila"),
        ("ERROR TS2304: Cannot find name 'x'", "No compila"),
        ("java.sql.SQLSyntaxErrorException: ORA-00942: la tabla o vista no existe", "Error de Oracle"),
        ("FATAL ERROR: Reached heap limit Allocation failed - JavaScript heap out of memory", "Sin memoria"),
        ("17-Nov-2026 11:00:00.000 INFO [main] Server startup in 3000 ms", nil),
        ("[APP-API] 17-11-2026 ERROR com.example.erp.Foo - validación de negocio", nil),
        ("DEPRECATION WARNING: Using / for division", nil),
        // S47 b: something the project needs is not installed -> the setup modal fixes it
        ("/bin/sh: next: command not found", "Falta preparar el proyecto"),
        ("sh: 1: vite: not found", "Falta preparar el proyecto"),
        ("ModuleNotFoundError: No module named 'django'", "Falta preparar el proyecto"),
        ("The operation couldn’t be completed. Unable to locate a Java Runtime.", "Falta preparar el proyecto"),
        ("error Command failed with exit code 127.", "Falta preparar el proyecto"),
        ("GET /api/users/9 404 user: not found", nil),
    ] as [(String, String?)])
    func match(_ line: String, _ title: String?) {
        #expect(BlockingRule.match(line)?.title == title)
    }
}
