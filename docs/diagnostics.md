# Diagnostics

The app binary accepts command-line flags that run a check, print the result and exit before any window exists. They read the same code as the UI, which makes them useful to understand a detection or to report a problem.

Flags are handled in [`Diagnostics.swift`](../CentroDeControl/Diagnostics/Diagnostics.swift). The output is in Spanish and is not translated.

## Running the binary

Run the executable inside the app bundle directly:

```bash
APP="/Applications/Centro de Control.app/Contents/MacOS/Centro de Control"
"$APP" --readiness-scan ~/Developer/my-project
```

For a build made with `-derivedDataPath <dir>`, the bundle is in `<dir>/Build/Products/Debug/`.

- Only one flag is handled per run.
- If a flag that needs a value gets none, it is ignored and the **app opens normally**. `--emulator-scan` and `--render-destinos` print their usage and exit with 2 instead.
- An unknown flag also opens the app.
- macOS may ask for permission to read folders such as Documents, on behalf of the app or of your terminal.
- The output can contain local paths and service addresses. Review it before you paste it in an issue.

## Scans

These do not change your projects or install anything. Some keep a cache or scratch files of their own.

| Flag | Prints |
| --- | --- |
| `--readiness-scan <repo>` | Every run option of the repo with its command, the env files the setup modal would write and the keys it would ask for, and what the [readiness gate](project-detection.md#readiness-gate) would say. For a [multi-service launcher](launcher-contract.md#multi-service-launcher), also its services, the exact start and stop commands and the current state. |
| `--artifacts-scan <repo>` | Build outputs found, with type, date, size and the endpoints read from inside each one. With a full-stack launcher, also a report per service. |
| `--destinos-scan <repo>` | How destinations are detected: config keys with their role and the reason, services, environments, proposed destinations, and where the config and the last build point. Credentials are masked. |
| `--installed-scan <repo>` | For an Android app: version and endpoints of the APK installed on each connected device, and which destination it matches. The APK is copied to a cache on the Mac; the device is not changed. Exits with 1 if the repo has no `applicationId`. |
| `--emulator-scan <repo> [serial]` | For a device app: connected devices, which app each one shows, whether it is busy, the available AVDs and the device the app would choose. `serial` replaces the selected device. Nothing is booted. |
| `--tasks-scan <repo>` | Scheduled tasks and where they were read from. Exits with 1 when there are none to read. |
| `--agents-scan` | Coding agents detected, with their commands. |
| `--quota-scan` | Usage of the accounts of those agents, through CodexBar. Uses the network. |
| `--paths-check` | Checks the parsing of JDK versions, then prints the Android SDK, JDKs, projects folder, editors, mise and CodexBar found. Exits with 1 if a check fails. |
| `--render-check <log>` | How many lines of a log end in JSON and how many of them can be pretty-printed (last 5,000 lines). |
| `--print-codexbar-install` | The script that installs the CodexBar CLI, without running it. |

The `installedCheck` command of a bundled or reviewed recipe can run during `--readiness-scan`; a user recipe without a [trust review](recipes.md#trust-review) is reported as pending review instead. Also, launcher scripts are asked for their JSON.

`--corpus-check` has its own section in [Testing](testing.md#detection-corpus).

### Rendering a view to a file

```bash
"$APP" --render-destinos <repo> <view> <out.png> [--confirmado-con-cambios]
```

Draws a destinations view into a PNG using an off-screen window, and prints the path of the file. `view` is one of:

| View | Draws |
| --- | --- |
| `bar` | The destinations bar of the project header |
| `compilar` | The "Compilar para…" sheet |
| `configurar` | The "Configurar destinos" sheet |
| `configurar-servicios`, `configurar-entornos`, `configurar-destinos` | The same sheet on that tab |

`--confirmado-con-cambios` simulates a confirmed setup with one changed value, to show the difference view. Your stored destinations are not touched.

## Commands that change things

These run project commands, so use them only with repositories you trust. `--setup-run` and `--selftest` refuse a user recipe that has not passed the [trust review](recipes.md#trust-review): they run none of its commands, print a message to stderr and exit with 77. Review the recipe in the app first; there is no flag to skip it.

| Flag | What it does |
| --- | --- |
| `--setup-run <repo>` | Runs the pending setup steps (runtimes, tools, dependencies, post-install) and writes missing env files with their default values. It does not start the project. Stops at the first step that fails, except post-install steps, and returns its exit code. |
| `--selftest [name \| /absolute/path]` | Without a target: lists environments, projects, what is running, agents and devices. With a target: starts its first web or recipe run option, waits for the port or the `ready` rule, makes an HTTP GET, prints the end of the log and stops it. If it was already running, it is left alone. |
| `--open-terminal <bundle-id> <dir> [command]` | Opens that terminal app in the folder, for example `com.apple.Terminal`. Exits with 1 if it is not installed. |

## Launch flags for the UI

These start the normal app and open a part of it, for tests and screenshots. Most are defined in [`LaunchHooks.swift`](../CentroDeControl/Diagnostics/LaunchHooks.swift); the rest are read by the view they open. Pass them with `open`:

```bash
open -a "Centro de Control" --args --show-palette react
```

If the app is already running, quit it first: the arguments only reach a new launch.

| Flag | Effect |
| --- | --- |
| `--show-setup <repo>` | Opens the setup modal of that project once it is scanned. Use the absolute path. |
| `--auto-setup` | The setup modal presses "Instalar y levantar" by itself, so it **installs and starts** the project. It still stops if a user recipe has not been reviewed. |
| `--show-palette [query]` | Opens the ⌘K palette, with a search if given. |
| `--show-envs` | Opens the environment picker. |
| `--show-notices` | Opens the notices. |
| `--show-usage` | Opens the memory and CPU list. |
| `--show-stop` | Opens the stop menu. |
| `--show-quota` | Opens the agent usage. |
| `--show-artifacts` | Opens the selected project on "Compilados". |
| `--show-salientes` | Opens the outgoing calls of the selected full-stack launcher service. |
| `--show-destinos <view>` | Opens a destinations sheet of the selected project: `edit`, `cambios`, `configurar`, `configurar-servicios`, `configurar-entornos` or `configurar-destinos`. Any other value opens "Compilar para…". |
| `--stop-env-test` | **Stops everything** that runs in the selected environment, prints what was running before and after, and quits. |

## Retired flags

Pure checks became unit tests. The old flags print a hint and exit with 2, so an old script fails clearly instead of opening the app:

`--agents-check`, `--artifacts-check`, `--destinos-check`, `--links-check`, `--node-check`, `--notice-check`, `--palette-check`, `--quota-check`, `--recipes-check`, `--setup-check`, `--state-check`, `--tasks-check`.

Run the [test suite](testing.md) instead.
