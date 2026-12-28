# Architecture

The project has two targets, declared in [`ERPControl.xcodeproj`](../ERPControl.xcodeproj/project.pbxproj): the app (`ERPControl`, product name "Centro de Control") and its unit tests (`ERPControlTests`). The deployment target is macOS 15.0, the language mode is Swift 6, and the app's default actor isolation is `MainActor`. Pure logic is marked `nonisolated` so that it can run off the main thread and be tested directly. The app is not sandboxed: it reads your project folders and runs shell commands.

There are no third-party package dependencies.

## Source tree

Everything is under [`ERPControl/`](../ERPControl).

| Folder | Responsibility |
| --- | --- |
| [`App/`](../ERPControl/App) | Entry point ([`AppMain.swift`](../ERPControl/App/AppMain.swift)), the scenes ([`ERPControlApp.swift`](../ERPControl/App/ERPControlApp.swift): main window, menu bar extra, Settings) and the menu bar content. |
| [`Workspace/`](../ERPControl/Workspace) | `Workspace`, the observable state of the app, and its extensions, one per concern. |
| [`Discovery/`](../ERPControl/Discovery) | Finds repositories and what each one can run: scanner, nested apps, badges, Node versions, JDK and SDK locations, and the recipe engine in `Recipes/`. |
| [`Setup/`](../ERPControl/Setup) | Works out what a project still needs (runtime, tools, dependencies, `.env`) and shows the setup modal that installs it. |
| [`Processes/`](../ERPControl/Processes) | Launches and stops processes, reads the process table and ports, decides what is running and why a run ended. |
| [`Logs/`](../ERPControl/Logs) | Follows and renders log files, runs one-off jobs, decodes outgoing HTTP calls. `Notices/` turns blocking log lines into notices. |
| [`Integrations/`](../ERPControl/Integrations) | Everything that talks to an external tool or convention (next table). |
| [`Domain/`](../ERPControl/Domain) | Plain value types: `Project`, `Runnable`, `RunState`, `DevEnvironment`, `Destination`, `BuildArtifact`, `ScheduledTask`, `TechBadge`. |
| [`Features/`](../ERPControl/Features) | SwiftUI views, by area: `MainWindow`, `Sidebar`, `ProjectDetail`, `Panels`, `LogViewer`, `Toolbar`, `Destinations`, `CommandPalette`, `Settings`. |
| [`Diagnostics/`](../ERPControl/Diagnostics) | Command-line checks that run instead of the UI, and launch flags that drive the UI for screenshots. See [Diagnostics](diagnostics.md). |
| [`Shared/`](../ERPControl/Shared) | Small helpers used everywhere (hex colours). |
| [`Resources/`](../ERPControl/Resources) | Bundled files: [`recipes.json`](../ERPControl/Resources/recipes.json), [`outbound-hook.cjs`](../ERPControl/Resources/outbound-hook.cjs), the string catalog and the asset catalog. |

### Integrations

| Folder | What it does |
| --- | --- |
| [`AgentQuota/`](../ERPControl/Integrations/AgentQuota) | Usage of your coding-agent accounts, read through the CodexBar CLI. |
| [`Agents/`](../ERPControl/Integrations/Agents) | Coding-agent CLIs, and the shell aliases that wrap them. |
| [`Android/`](../ERPControl/Integrations/Android) | `adb`, connected devices, logcat, installed APKs, choice of a free emulator. |
| [`Artifacts/`](../ERPControl/Integrations/Artifacts) | Finds build outputs (WAR, EAR, JAR, APK, AAB, web bundles, recipe globs) and reads which endpoints they point to. |
| [`Compose/`](../ERPControl/Integrations/Compose) | Docker Compose: which stacks are up, their commands and logs. |
| [`Destinations/`](../ERPControl/Integrations/Destinations) | Detects the services a project's config files point to, stores named destinations and applies or builds for them. |
| [`ERP/`](../ERPControl/Integrations/ERP) | Client of the [full-stack launcher](launcher-contract.md#full-stack-launcher) (`docs_lm/levantar-local.sh`). |
| [`Editors/`](../ERPControl/Integrations/Editors) | Installed code editors and which one fits a project. |
| [`Launchers/`](../ERPControl/Integrations/Launchers) | The [multi-service launcher](launcher-contract.md#multi-service-launcher) contract. |
| [`Mule/`](../ERPControl/Integrations/Mule) | Mule 3 apps: version, runtime download, assembly and JDBC drivers. |
| [`Tasks/`](../ERPControl/Integrations/Tasks) | Scheduled tasks: Spring `@Scheduled`, NestJS cron and the full-stack launcher. |
| [`Terminals/`](../ERPControl/Integrations/Terminals) | Installed terminals, and opening one in a project folder. |
| [`Tools/`](../ERPControl/Integrations/Tools) | Finds helper CLIs (mise, CodexBar) and holds their install scripts. |

## Key types

### Workspace

[`Workspace`](../ERPControl/Workspace/Workspace.swift) is the main `@Observable` object behind the UI. It holds the projects, the state of every runnable, the running jobs and the feature centers (`NoticeCenter`, `DeviceCenter`, `DestinationCenter`, `ArtifactCenter`, `TaskCenter`, `DevTools`, `AgentQuotas`). `Workspace.swift` keeps the state and the polling loops; the extensions add behavior:

| Extension | Concern |
| --- | --- |
| [`+Android`](../ERPControl/Workspace/Workspace+Android.swift) | Build, install, open and stop Android apps; run repo launchers. |
| [`+Artifacts`](../ERPControl/Workspace/Workspace+Artifacts.swift) | Context used to classify the endpoints of build outputs. |
| [`+Destinations`](../ERPControl/Workspace/Workspace+Destinations.swift) | "Compilar para…" (build for a destination) and the check of its result. |
| [`+Emulators`](../ERPControl/Workspace/Workspace+Emulators.swift) | Picks or boots a free emulator before a device action. |
| [`+Environments`](../ERPControl/Workspace/Workspace+Environments.swift) | Creates an environment folder; reveals a project. |
| [`+Launchers`](../ERPControl/Workspace/Workspace+Launchers.swift) | Starts and stops the services of a multi-service script. |
| [`+Lists`](../ERPControl/Workspace/Workspace+Lists.swift) | Read-only lists and counts for the sidebar and toolbar. |
| [`+Notices`](../ERPControl/Workspace/Workspace+Notices.swift) | Feeds the bell from logs, service states and failed jobs. |
| [`+Palette`](../ERPControl/Workspace/Workspace+Palette.swift) | Items and actions of the ⌘K palette. |
| [`+Processes`](../ERPControl/Workspace/Workspace+Processes.swift) | Launch, stop, one-off jobs, "stop everything". |
| [`+Readiness`](../ERPControl/Workspace/Workspace+Readiness.swift) | The gate that opens the setup modal when something is missing. |
| [`+Setup`](../ERPControl/Workspace/Workspace+Setup.swift) | Queue of new projects, and the default start action. |
| [`+Tasks`](../ERPControl/Workspace/Workspace+Tasks.swift) | Task store and log of a project. |

### Discovery and setup

| Type | Role |
| --- | --- |
| [`ProjectScanner`](../ERPControl/Discovery/ProjectScanner.swift) | Walks the environments, finds Git repositories and returns a `Project` with its `Runnable`s. File reads only, no shell. |
| [`TechDetector`](../ERPControl/Discovery/TechDetector.swift) | Picks the technology badge of a project. |
| [`RecipeCatalog`](../ERPControl/Discovery/Recipes/RecipeCatalog.swift) | Loads the bundled recipes and the user's, sorted by priority. |
| [`RecipeEngine`](../ERPControl/Discovery/Recipes/RecipeEngine.swift) | Matches a recipe against a folder and turns it into shell commands. |
| [`SetupPlanner`](../ERPControl/Setup/SetupPlanner.swift) | Builds the `SetupPlan` of a project: ordered steps, each already satisfied or with the action that satisfies it. `blocking` (in [`+Readiness`](../ERPControl/Setup/SetupPlanner+Readiness.swift)) returns the steps that must stop a launch. |
| [`ToolLocator`](../ERPControl/Integrations/Tools/ToolLocator.swift) | Finds `mise` and `codexbar`: app bundle, app tools folder, `~/.local/bin`, Homebrew. |

### Processes and logs

| Type | Role |
| --- | --- |
| [`ProcessManager`](../ERPControl/Processes/ProcessManager.swift) | Starts a command detached from the app (it survives quitting), with its output in a log file and its PID on disk. |
| [`SystemProbe`](../ERPControl/Processes/SystemProbe.swift) | Snapshot of processes, working directories and listening ports. |
| [`StateResolver`](../ERPControl/Processes/StateResolver.swift) | Turns that snapshot into a `RunState` per runnable: `stopped`, `managed` (launched here) or `external` (launched elsewhere). |
| [`LaunchReadiness`](../ERPControl/Processes/LaunchReadiness.swift) | For recipes with a `ready` rule, decides whether a live process is still starting, serving or failed, from its log and ports. |
| [`RunEnd`](../ERPControl/Processes/RunEnd.swift) | Explains why a run ended: exit code, the log line that caused it, and whether preparing the project would fix it. |
| [`LogTailer`](../ERPControl/Logs/LogTailer.swift) / [`LogRenderer`](../ERPControl/Logs/LogRenderer.swift) | Follow a file and colour it; JSON is pretty-printed and library stack frames are folded. See [Stack traces](#stack-traces). |
| [`Job`](../ERPControl/Logs/Job.swift) | One command whose output is shown live (install, build, launcher action). |
| [`BlockingRule`](../ERPControl/Logs/Notices/BlockingRule.swift) | The patterns that mean "this blocks your work": missing tool, busy port, crash, failed build… |
| [`NoticeCenter`](../ERPControl/Logs/Notices/NoticeCenter.swift) | Reads the new lines of each followed log, applies `BlockingRule` and keeps the notices. |

### Launchers and destinations

| Type | Role |
| --- | --- |
| [`LauncherCatalogLoader`](../ERPControl/Integrations/Launchers/LauncherCatalogLoader.swift) | Asks a start script for its catalog and caches the answer per script version. |
| [`ServiceLauncher`](../ERPControl/Integrations/Launchers/ServiceLauncher.swift) | Pure rules of that contract: selection, arguments, state per service. |
| [`ERPModel`](../ERPControl/Integrations/ERP/ERPModel.swift) | Polls the full-stack launcher and runs one of its actions at a time. |
| [`DestinationStore`](../ERPControl/Integrations/Destinations/DestinationStore.swift) | One JSON file per project with its destinations. Database users and passwords go to the login Keychain (`DestinationSecrets`), never to the JSON. |

## Data flow

```mermaid
flowchart TD
    ENV["Environments (folders)"] --> SCAN["ProjectScanner"]
    REC["RecipeCatalog<br/>recipes.json + user recipes"] --> SCAN
    SCAN --> PROJ["Project + Runnables"]
    PROJ --> WS["Workspace"]
    WS -->|"Levantar"| GATE{"SetupPlanner.blocking<br/>anything missing?"}
    GATE -->|"yes"| SETUP["Setup modal<br/>install steps, env files"]
    SETUP --> RUN
    GATE -->|"no"| RUN["Launch"]
    RUN --> PM["ProcessManager<br/>detached process"]
    RUN --> JOB["Job<br/>launcher script, build"]
    PM --> LOG["Log files"]
    PM --> PROBE["SystemProbe snapshot"]
    PROBE --> STATE["StateResolver"]
    STATE --> WS
    LOG --> READY["LaunchReadiness"]
    READY --> WS
    LOG --> VIEW["LogTailer + LogRenderer"]
    LOG --> NC["BlockingRule + NoticeCenter"]
    JOB -->|"failed"| NC
    NC --> BELL["Bell in the toolbar"]
```

1. **Scan.** `Workspace.rescan()` lists the environments, scans them off the main thread and stores the projects. It also loads the catalogs of multi-service scripts.
2. **Gate.** The launch buttons of a project's panel call `whenReady`. If the setup plan lacks something, the setup modal opens and runs the launch as its last step. The full-stack launcher panel skips the gate, because its script prepares and builds on its own.
3. **Launch.** Long-running processes go through `ProcessManager.launch`. Builds, installs, Compose commands and launcher scripts run as a `Job`.
4. **State.** Every refresh takes a `SystemProbe` snapshot and resolves the state of the runnables. A process started outside the app counts as running only if it listens on a port.
5. **End of a run.** The launch wrapper writes the exit code to a file. If a run ended without being stopped from the app, `RunEnd` finds the cause and a notice is posted. A one-shot command that exits with 0 posts nothing.
6. **Notices.** `NoticeCenter` starts at the end of each log and reads only what is added. The same notice within 10 minutes increases a counter instead of adding a row, and at most 150 notices are kept.

`NoticeCenter` follows the logs of processes launched by the app, Compose stacks, Metro started by a repo script, logcat and full-stack launcher services. The service logs of a multi-service launcher are shown but not scanned; a failed launcher job does post a notice.

### Stack traces

The log view folds runs of library frames into one line, so that your own code stands out. No package names have to be configured: `LogRenderer` treats a frame as yours unless it belongs to a known runtime or library package (`libraryPackages`: the JDK, Spring, Android, .NET and similar) or comes from a place that never holds your code, such as `node_modules` or the internals of Node. To fold the frames of one more library, add its package prefix to that list.

### Polling

| What | Interval | Where |
| --- | --- | --- |
| Process states, usage, notices | 3 s | `Workspace.start()` |
| New projects | 20 s | `Workspace.start()` |
| Devices and installed apps | 5 s | `Workspace.start()` |
| Agents and their quotas | 5 min | `Workspace.start()` |
| Full-stack launcher snapshot | 4 s, or 2 s during an action | `ERPModel.startPolling()` |
| Full-stack launcher dependencies | 15 s | `ERPModel.startPolling()` |
| Open log files | 0.5 s | `LogTailer.start()` |

The intervals are the pause between two passes. Most values are assigned only when they changed, because every change rebuilds the menu bar menu and would close its open submenus.

## Files on disk

| Path | Content |
| --- | --- |
| `~/Library/Logs/ERPControl/<run>/` | Per runnable: `output.log`, `output.prev.log`, `salientes.jsonl` (outgoing calls) and the small state files `pid`, `exit`, `oneshot`, `stopped`. |
| `~/Library/Logs/ERPControl/hooks/` | The copy of the Node hook that launched processes load. |
| `~/Library/Logs/ERPControl/emulators/` | Output of the emulators booted by the app. |
| `~/Library/Application Support/Centro de Control/recipes/` | [Your own recipes](recipes.md#user-recipes). |
| `~/Library/Application Support/Centro de Control/destinos/` | Destinations, one JSON file per project. |
| `~/Library/Application Support/Centro de Control/compilados/` | APKs built for a destination. |
| `~/Library/Application Support/Centro de Control/tools/` | Tools installed by the app. |
| `~/Library/Application Support/Centro de Control/runtimes/`, `mule/` | Mule runtimes, and one Mule home per project. |
| `~/Library/Application Support/ERPControl/device-backups/` | App data saved before reinstalling an Android app signed with another key. |

Settings are kept in the app's `UserDefaults` domain. [`EnvironmentSettings`](../ERPControl/Workspace/EnvironmentSettings.swift) decides the [environment folders](project-detection.md#environments) on the first launch and stores them. Stopping a run from the app empties its log; a run that failed keeps its output in `output.prev.log`.
