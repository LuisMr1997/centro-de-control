import Foundation

/// Builds kept for one destination (ERP runtime/compilados/<destino>, Android compilados/<project>/<destino>).
nonisolated struct CompiledForDestination: Sendable, Identifiable {
    let id: String
    let name: String
    let folder: String
    let created: String?
    var items: [(artifact: BuildArtifact, verification: DestinationVerification, service: String?)] = []

    var ok: Bool { items.allSatisfy(\.verification.ok) && !items.isEmpty }
}
