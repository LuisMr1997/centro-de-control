import Foundation

/// Shell commands that start a Node web app or Metro (shared by the UI, the setup plan and the self-test).
nonisolated enum WebCommand {
    static func command(for r: Runnable, script: String) -> String? {
        guard case .web(let manager, _) = r.kind else { return nil }
        // pnpm 10+ installs dependencies on its own before `run`: the app only starts, it never installs
        let noInstall = manager == "pnpm" ? "export pnpm_config_verify_deps_before_run=false; " : ""
        // S44: the hook logs every outgoing call of this process (http, https, fetch) with its full URL
        let outbound = OutboundHook.exports(logPath: ProcessManager.outboundLogPath(for: r.id))
        return ProcessManager.nodePrelude(dir: r.path) + ensure(manager) + noInstall + outbound + "exec \(ProcessManager.q(manager)) run \(ProcessManager.q(script))"
    }

    /// yarn/pnpm must belong to the selected Node, not to another nvm version still on PATH.
    static func ensure(_ manager: String) -> String {
        guard manager != "npm", manager != "bun" else { return "" }
        // it can come from `packageManager` in package.json: quoted once, then only its variable is used
        return """
        __pm=\(ProcessManager.q(manager)); if [ "$(dirname "$(command -v "$__pm" 2>/dev/null)")" != "$NVM_BIN" ]; then \
        echo "Instalando $__pm para Node $(node -v)…"; npm install -g "$__pm" --silent >/dev/null 2>&1; hash -r; fi

        """
    }

    static func metro(for r: Runnable) -> String? {
        guard case .mobileJS(let fw, _, _) = r.kind else { return nil }
        let start = fw == "expo" ? "npx expo start --port 8081" : "npx react-native start --port 8081"
        // S50 d: never CI=1 — Metro reads it (ci-info) and turns its file watcher off, so edits never reach the app.
        // The launch is already non-interactive: ProcessManager starts it with stdin from /dev/null.
        return ProcessManager.nodePrelude(dir: r.path) + "unset CI CONTINUOUS_INTEGRATION; exec " + start
    }
}
