# Contributing

Thank you for helping improve Centro de Control. By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

Report security problems privately, as described in [SECURITY.md](SECURITY.md), and not in a public issue.

## Before you start

- For a bug, open an issue with the steps to reproduce it.
- For a new feature or a large change, open an issue first so the approach can be agreed on.
- Small fixes, new recipes and documentation can go straight to a pull request.

## Build

You need macOS 15.0 or later and Xcode 26 or later. There are no package dependencies to install.

A fresh clone cannot sign with the project's `ERPControl Local` identity. Follow [Choose a signing identity](README.md#2-choose-a-signing-identity) first, then:

```bash
xcodebuild -scheme CentroDeControl build
```

If you switch the project to **Sign to Run Locally**, do not commit that change.

Xcode picks up new files in the `CentroDeControl` and `CentroDeControlTests` folders automatically. You do not need to edit the project to add them.

[docs/architecture.md](docs/architecture.md) explains how the code is organized.

## Test

Tests use [Swift Testing](https://developer.apple.com/documentation/testing) and live in `CentroDeControlTests`:

```bash
xcodebuild -scheme CentroDeControl test
```

**Write the test first.** For every behavior change:

1. Add a test that describes the expected behavior and watch it fail for the right reason.
2. Make the smallest change that passes it.
3. Refactor with the tests green.

Keep rules in pure functions so they can be tested without the UI, a device or the network. Tests must not touch the developer's real projects, preferences or Keychain items; use temporary folders and separate defaults. If a change cannot be tested automatically, explain in the pull request how you checked it. See [docs/testing.md](docs/testing.md).

## Add or change a recipe

Bundled recipes live in `CentroDeControl/Resources/recipes.json`. The format is described in [docs/recipes.md](docs/recipes.md).

1. Try the recipe first as a `.json` file in `~/Library/Application Support/Centro de Control/recipes`, then use **Settings › Project Recipes › Reload and Search**.
2. Give it a unique `id`, precise `detect` rules and a `priority` that does not hide a more specific recipe.
3. Use the command that starts the project in development mode.
4. Do not assume Homebrew. Prefer the project's own wrapper, or a runtime installed with mise.
5. Move it to `recipes.json` and add tests in `CentroDeControlTests/Discovery/RecipesTests.swift`.
6. Check it against a real project with `--readiness-scan <repo>`, described in [docs/diagnostics.md](docs/diagnostics.md).
7. Update the catalog in `docs/recipes.md`.

## Interface text

- Write source strings in **Spanish**. It is the development language.
- Add the **English** translation in `CentroDeControl/Resources/Localizable.xcstrings` in the same pull request.
- Use neutral Spanish with the *tú* form.
- Outside SwiftUI text, use `String(localized:)`.
- Command-line diagnostics are not localized.

If you change what the README says, update both `README.md` and `README.es.md`.

## Code style

- Write code, comments and documentation in **English**.
- Follow the style and folder structure of the surrounding code.
- Keep changes focused. Leave unrelated refactors for another pull request.
- Discuss new dependencies first; the app currently has no Swift package dependencies.
- Quote every external value that reaches a shell. `ProcessManager.q` does this.
- Do slow work, such as file scans and processes, off the main actor.

## Private data

Everything here is public. Code, tests, fixtures, screenshots and logs must not contain credentials, personal paths, client or company names, internal hosts or real database names. Use `example.com`, `192.168.1.x` and names such as `alice` or `database_test`.

## Commits

Use [Conventional Commits](https://www.conventionalcommits.org/):

```text
feat(recipes): detect Astro projects
fix(logs): keep user frames visible in folded traces
docs: explain local signing
```

Common types are `feat`, `fix`, `docs`, `test`, `refactor`, `perf`, `build` and `chore`. Mark a breaking change with `!` or a `BREAKING CHANGE:` footer.

## Pull request checklist

- [ ] The change has one clear purpose, and the description explains why it is needed.
- [ ] Tests were written first, or the description explains why that does not apply.
- [ ] `xcodebuild -scheme CentroDeControl test` passes.
- [ ] New interface text has its Spanish source and English translation.
- [ ] Documentation and `CHANGELOG.md` (under `[Unreleased]`) are updated when users will notice the change.
- [ ] Interface changes include screenshots without private data.
- [ ] Local signing changes and private data are not included.
- [ ] Commits follow Conventional Commits.

Contributions are licensed under the project's [MIT License](LICENSE).
