import Foundation
import Observation

@Observable
final class AgentQuotas {
    private(set) var accounts: [QuotaAccount] = []
    private(set) var loading = false
    private(set) var lastRefresh: Date?

    func refresh(agents: [CodingAgent]) async {
        guard !loading else { return }
        loading = true
        // show the accounts right away (with their last known numbers), then fill them in
        if accounts.isEmpty {
            accounts = QuotaSources.plan(agents).map { a in
                var a = a
                if let last = LastGood.load(for: a.id) { a.windows = last.windows; a.updated = last.date; a.stale = true }
                return a
            }
        }
        accounts = await Task.detached { await QuotaLoader.load(agents: agents) }.value
        lastRefresh = Date()
        loading = false
    }
}
