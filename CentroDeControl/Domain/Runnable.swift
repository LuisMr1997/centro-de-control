import Foundation

nonisolated enum RunnableKind: Hashable, Sendable {
    /// Local ERP stack driven by docs_lm/levantar-local.sh; each repo owns only its group of services.
    case stack(script: String, group: StackGroup)
    /// Node app with a dev/start script (Vite, Next, Nest, Angular...).
    case web(manager: String, scripts: [String])
    /// Expo / React Native app: Metro + device logcat. `launcher` = repo's own docs_lm/run.sh.
    case mobileJS(framework: String, package: String?, launcher: String?)
    /// Native Android app (Gradle). `launcher` = repo's own emulator script, if any.
    case android(appId: String, launcher: String?, legacy: Bool)
    case compose(file: String)
    /// The repo's own start script (run-services.sh, start.sh...).
    case script(path: String)
    /// Any other stack, driven by a JSON recipe (Python, Go, Rust, Java, PHP, Ruby, .NET, Flutter...).
    case recipe(id: String)
}

nonisolated struct Runnable: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let kind: RunnableKind

    var id: String { path + "#" + kindTag }

    var kindTag: String {
        switch kind {
        case .stack: "erp"
        case .web: "web"
        case .mobileJS: "mobile"
        case .android: "android"
        case .compose: "compose"
        case .script: "script"
        case .recipe(let id): "recipe-" + id
        }
    }

    var kindLabel: String {
        switch kind {
        case .stack(_, let g): String(localized: "\(g.title) local")
        case .web(let manager, _): "Web · \(manager)"
        case .mobileJS(let fw, _, _): fw == "expo" ? "Expo" : "React Native"
        case .android(_, _, let legacy): legacy ? String(localized: "Android (legado)") : "Android"
        case .compose: "Docker Compose"
        case .script(let p): (p as NSString).lastPathComponent
        case .recipe(let id): RecipeCatalog.shared.recipe(id).map { $0.name == $0.language ? $0.name : "\($0.name) · \($0.language)" } ?? id
        }
    }

    var icon: String {
        switch kind {
        case .stack: "server.rack"
        case .web: "globe"
        case .mobileJS: "iphone.gen3"
        case .android: "apps.iphone"
        case .compose: "shippingbox"
        case .script: "terminal"
        case .recipe(let id): RecipeCatalog.shared.recipe(id)?.icon ?? "shippingbox.circle"
        }
    }

    /// Android package whose logcat belongs to this runnable.
    var androidPackage: String? {
        switch kind {
        case .android(let id, _, _): id
        case .mobileJS(_, let pkg, _): pkg
        default: nil
        }
    }
}
