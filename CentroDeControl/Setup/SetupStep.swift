import Foundation

/// One thing a project needs before it can run (S17). `satisfied` steps are shown as already OK and skipped.
nonisolated struct SetupStep: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case review, node, runtime, manager, deps, env, after, docker, tool, launch }
    let id: String
    let kind: Kind
    let title: String
    let detail: String
    /// bash run in `dir`; nil for the .env step (written by the app), the launch step (the app's own action) and the
    /// review of a user recipe (the user's approval).
    let command: String?
    let dir: String
    let satisfied: Bool
    /// What is shown to the user when it differs from the command (the launch step, the review, a recipe's own command).
    var shownCommand: String? = nil

    /// The command without the app's own environment prelude (PATH, nvm, mise): what the plan/recipe runs.
    var display: String? { shownCommand ?? command?.components(separatedBy: "\n").last }
}

nonisolated struct SetupPlan: Sendable {
    let project: Project
    let steps: [SetupStep]
    let envs: [EnvNeed]
    /// User recipes of this plan without a review of their current content: nothing of theirs may run yet (S13).
    var unreviewed: [Recipe] = []
    var pending: [SetupStep] { steps.filter { !$0.satisfied } }
}
