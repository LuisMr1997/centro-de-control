import Foundation

/// Feeds the bell: new blocking lines in every followed log, ERP state changes, failed actions.
extension Workspace {
    func watchNotices() {
        for r in allRunnables {
            let p = owner(r)
            switch states[r.id] ?? .stopped {
            case .managed: notices.scan(path: logPath(r), project: p, label: r.name)
            default: break
            }
            if case .compose(let f) = r.kind, composeRunning?.contains(f) == true {
                notices.scan(path: Compose.logPath(r), project: p, label: r.name)
            }
            if case .mobileJS(_, _, let launcher?) = r.kind, launcher.isEmpty == false {
                notices.scan(path: r.path + "/.run-logs/metro.log", project: p, label: "Metro")
            }
        }
        for (key, session) in devices.logcats {
            let pkg = String(key.split(separator: "|").last ?? "")
            let r = allRunnables.first { $0.androidPackage == pkg }
            notices.scan(path: session.logPath, project: r.flatMap(owner), label: r?.name ?? pkg)
        }
        watchStack()
        watchFailedJobs()
    }

    private func watchStack() {
        for svc in stack.services {
            let stackProject = self.stackProject(for: svc.identity.group)
            if svc.state != .stopped { notices.scan(path: svc.log, project: stackProject, label: svc.name) }
            let before = lastServiceStates[svc.key]
            if svc.state == .error, before != .error {
                notices.post(key: "erp|\(svc.key)|error", project: stackProject, title: String(localized: "\(svc.name) no arrancó"),
                             detail: NoticeCenter.lastError(in: svc.log) ?? String(localized: "Revisa su catalina.out"), severity: .error)
            }
            lastServiceStates[svc.key] = svc.state
        }
        if let up = stack.oracleUp {
            if !up, lastOracle != false, let d = stack.snapshot?.deps {
                notices.post(key: "erp|oracle", project: stackProject(for: .main), title: String(localized: "Oracle no responde"),
                             detail: String(localized: "\(d.oracleHost):\(d.oraclePort) (\(stack.snapshot?.db ?? "")) · ¿VPN o red interna?"), severity: .error)
            }
            lastOracle = up
        }
    }

    /// Builds, installs, compose and ERP script actions that ended with an error.
    private func watchFailedJobs() {
        var finished: [(Job, Project?)] = jobs.compactMap { id, j in
            (j, allRunnables.first { $0.id == id }.flatMap(owner))
        }
        if let j = stack.job {
            // a script action belongs to the mobile repo only when it touches nothing but its services
            let keys = (j.args.dropFirst(2).first ?? "").split(separator: ",").map(String.init)
            let known = stack.identities
            let mobile = !keys.isEmpty && keys.allSatisfy { known.group(of: $0) == .movil }
            finished.append((j, stackProject(for: mobile ? .movil : .main)))
        }
        for (j, p) in finished where !j.running && !notifiedJobs.contains(j.id) {
            notifiedJobs.insert(j.id)
            guard !j.succeeded else { continue }
            let why = j.buffer.lines.reversed().first { BlockingRule.match($0) != nil || LineKind.of($0) == .error } ?? String(localized: "Código \(j.exitCode ?? -1)")
            notices.post(key: "job|\(j.id)", project: p, title: String(localized: "Falló: \(j.title)"), detail: why, severity: .error)
        }
    }
}
