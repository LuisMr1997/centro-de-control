# Testing

There are three kinds of checks:

| Check | Covers | Needs |
| --- | --- | --- |
| [Unit tests](#unit-tests) | The rules of the app | Xcode |
| [Node hook test](#node-hook-test) | The script that records outgoing HTTP calls | nvm, Python 3, network |
| [Detection corpus](#detection-corpus) | Destination detection on real public repositories | A build of the app, Git, network the first time |

## Unit tests

```bash
xcodebuild -scheme CentroDeControl -derivedDataPath /tmp/centrodecontrol-build test
```

Any folder works for `-derivedDataPath`. Keep it outside the repository or use `build/` or `DerivedData/`, which Git ignores. A fresh clone must choose a signing identity first; the [project README](../README.md) explains how.

To run part of the suite:

```bash
xcodebuild -scheme CentroDeControl -derivedDataPath /tmp/centrodecontrol-build test \
  -only-testing:CentroDeControlTests/ServiceLauncherTests
```

The tests use [Swift Testing](https://developer.apple.com/documentation/testing) (`@Test`, `#expect`) and live in [`CentroDeControlTests/`](../CentroDeControlTests), in folders that follow the source tree:

| Folder | Tests |
| --- | --- |
| [`Destinations/`](../CentroDeControlTests/Destinations) | Role, service and environment detection, proposals, storage, verification, Android builds, launcher contract, rules learned from the corpus |
| [`Discovery/`](../CentroDeControlTests/Discovery) | Recipes, user recipes and their trust review, nested apps, Node versions |
| [`Features/`](../CentroDeControlTests/Features) | Command palette, example texts shown in the UI |
| [`Integrations/`](../CentroDeControlTests/Integrations) | Launchers, artifacts, scheduled tasks, Mule, emulator choice, agents, quotas, terminals |
| [`Logs/`](../CentroDeControlTests/Logs) | Blocking rules, links, outgoing calls, folding of stack traces |
| [`Processes/`](../CentroDeControlTests/Processes) | State of processes, how a run ended |
| [`Setup/`](../CentroDeControlTests/Setup) | Setup plan, readiness gate, env templates |
| [`Workspace/`](../CentroDeControlTests/Workspace) | Environment folders of new and existing installs, launch gate, migration of older builds |
| [`Support/`](../CentroDeControlTests/Support) | Shared helpers |

### The app as a test host

The tests are hosted by the app itself. [`AppMain.swift`](../CentroDeControl/App/AppMain.swift) detects the test runner and starts an empty app: no window, no Dock icon, no menu bar item and no polling.

The host keeps the logs, caches and device backups folders of [`AppLocations`](../CentroDeControl/App/AppLocations.swift) in a temporary folder, removed when it exits, and never runs the [migration of older builds](architecture.md#data-of-older-builds).

The host uses the app's real `UserDefaults` domain, `com.luismarin.CentroDeControl`. A test that changes a stored setting, or creates a `Workspace` (which stores its first-launch settings), must save the previous values and restore them, as `UserRecipeTests` does in [`RecipesTests.swift`](../CentroDeControlTests/Discovery/RecipesTests.swift).

### Tests that depend on the Mac

Tests that read the real machine carry the `.readsThisMac` tag. One of them expects at least one network interface with an IPv4 address, so it fails on a Mac without a network.

The tests that write to the Keychain are off by default because macOS may ask for permission. They write, read and delete scratch items:

```bash
TEST_RUNNER_CENTRODECONTROL_KEYCHAIN_TESTS=1 \
  xcodebuild -scheme CentroDeControl -derivedDataPath /tmp/centrodecontrol-build test
```

`xcodebuild` removes the `TEST_RUNNER_` prefix and passes the rest to the tests.

### Writing a test

- Test the pure type, not the view: most rules are `nonisolated` functions that take plain values.
- For files, use `ScratchFolder` from [`Support/`](../CentroDeControlTests/Support/ScratchFolder.swift). It creates a temporary folder and removes it at the end.
- Import the app with `@testable import Centro_de_Control`.
- Use neutral data in fixtures: `example.com`, `*.example.internal`, users such as `alice`. No real hosts, names or credentials.

New files are picked up on their own; the Xcode project does not list them one by one.

## Node hook test

```bash
bash tools/outbound-hook/run-tests.sh
```

[`run-tests.sh`](../tools/outbound-hook/run-tests.sh) checks that [`outbound-hook.cjs`](../CentroDeControl/Resources/outbound-hook.cjs) records every call and does not change what the application sees. It runs [`hooktest.js`](../tools/outbound-hook/hooktest.js) with and without the hook and compares both results. It also covers an ES module project and checks that the hook does nothing when `CENTRODECONTROL_OUTBOUND_LOG` is not set.

It uses Node 16.16.0, 22.15.0 and 24, and skips the ones that are not installed in nvm. It also needs:

- the local ports 38990 and 38991 free, and nothing listening on 38993;
- network access, for one request to `https://example.com/`.

Exit codes: 0 when everything passes, 1 on a failure, 2 when nvm or all those Node versions are missing.

Run it after any change to the hook. The hook is loaded into every Node web app the app starts, so it must never break one.

## Detection corpus

Destination detection reads the config files of a project and decides which keys belong to which service. The corpus measures it against 27 public repositories, each pinned to a commit, with the expected result written by a person who read the files. The list is in [`corpus.json`](../CentroDeControl/Diagnostics/Corpus/corpus.json).

```bash
APP="/tmp/centrodecontrol-build/Build/Products/Debug/Centro de Control.app/Contents/MacOS/Centro de Control"
"$APP" --corpus-check
```

| Option | Effect |
| --- | --- |
| `--offline` | Use only the repositories already downloaded. A missing one counts as a failure. |
| `--only <id,id>` | Check only these repositories. |
| `--dump` | Print everything that was detected. |
| `--corpus <file>` | Use another corpus file. |
| `--cache <dir>` | Use another download folder. |

The repositories are downloaded to `~/Library/Caches/com.luismarin.CentroDeControl/corpus` with a shallow Git fetch, with hooks and LFS downloads disabled. Nothing in them is built, installed or run.

The output has one `PASS` or `FAIL` line per repository with its differences (`MISS` if it could not be downloaded), a table per stack and a final `RESULT n/N PASS`. The exit code is 0 only when all of them pass.

Run it before and after a change in [`Integrations/Destinations/`](../CentroDeControl/Integrations/Destinations), and compare. The [corpus README](../CentroDeControl/Diagnostics/Corpus/README.md) (in Spanish) explains how to add a repository and write its expectations. When the corpus reveals a bug, add a unit test with a small fixture, as [`CorpusRulesTests.swift`](../CentroDeControlTests/Destinations/CorpusRulesTests.swift) does.
