import Foundation
import CryptoKit

/// A recipe from someone else runs commands on this Mac (S22): external recipes need an explicit review,
/// asked again whenever their content changes. Until then none of their commands runs, `installedCheck` included (S13).
nonisolated extension Recipe {
    var fingerprint: String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = (try? enc.encode(self)) ?? Data(id.utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    var isTrusted: Bool {
        isBundled || (UserDefaults.standard.dictionary(forKey: "trustedRecipes") as? [String: String])?[id] == fingerprint
    }

    func trust() {
        var map = (UserDefaults.standard.dictionary(forKey: "trustedRecipes") as? [String: String]) ?? [:]
        map[id] = fingerprint
        UserDefaults.standard.set(map, forKey: "trustedRecipes")
    }

    /// Commands the review must show besides the setup steps: the check the app runs by itself and every dev command.
    func reviewCommands(_ dir: String) -> String {
        ([installedCheck].compactMap { $0 } + RecipeEngine.runs(self, dir).map(\.command)).joined(separator: "\n")
    }
}
