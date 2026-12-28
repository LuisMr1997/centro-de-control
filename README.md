<p align="center">
  <img src="docs/images/logo.png" alt="Centro de Control app icon" width="128" height="128">
</p>

<h1 align="center">Centro de Control</h1>

<p align="center"><strong>One native macOS window to find, prepare, run and watch every local project you develop.</strong></p>

<p align="center">
  <a href="https://github.com/LuisMr1997/centro-de-control/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/LuisMr1997/centro-de-control?label=download"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

[Español](README.es.md) · [Documentation](#documentation) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md) · [MIT License](LICENSE)

![macOS 15.0+](https://img.shields.io/badge/macOS-15.0%2B-blue) ![Swift 6.0](https://img.shields.io/badge/Swift-6.0-orange) ![License: MIT](https://img.shields.io/badge/license-MIT-green)

Centro de Control scans the folders where you keep your repositories, works out what each one can run, installs what is missing when you ask it to, starts it, and shows its log, ports, memory and errors in one place. It is a SwiftUI app with no Swift package dependencies.

> The Xcode project and scheme are named `CentroDeControl`, and the Swift module is `Centro_de_Control`. The built app is `Centro de Control.app`, and its display name is "Centro de Control de Desarrollo".

## Table of contents

- [Who it is for](#who-it-is-for)
- [Screenshots](#screenshots)
- [Feature tour](#feature-tour)
- [Requirements](#requirements)
- [Build from source](#build-from-source)
- [First run](#first-run)
- [Usage](#usage)
- [Settings](#settings)
- [Supported stacks](#supported-stacks)
- [Command-line diagnostics](#command-line-diagnostics)
- [Running the tests](#running-the-tests)
- [Localization](#localization)
- [Files, privacy and security](#files-privacy-and-security)
- [Project layout](#project-layout)
- [Documentation](#documentation)
- [Contributing](#contributing)
- [License](#license)

## Who it is for

It is useful if you:

- work on many repositories at once, for one or several clients or teams;
- mix stacks (Node, Python, Java, PHP, Go, Android, Docker Compose and others) and do not want to remember each start command;
- want to clone a repository and get it running without reading its setup notes first;
- need to know what is running on your Mac, on which port, and what it costs in memory;
- open projects in a terminal together with a coding agent.

It is a local development tool. It does not deploy to servers and it does not replace your editor.

## Screenshots

Captured over a demo environment of public repositories. The interface is shown in Spanish, its source language; it is also translated into English.

**Main window**: environments, projects and the coloured log of a running project, with JSON formatted and HTTP calls highlighted.

![Main window with environments, projects and a running log](docs/images/screens/main-window.png)

**Setup sheet** for a freshly cloned project: what it needs on this Mac and the exact commands it will run.

![Setup sheet of a freshly cloned Next.js project](docs/images/screens/setup-sheet.png)

**Outgoing HTTP calls** of a project, with request and response headers and bodies.

![Outgoing HTTP calls table with a selected POST request](docs/images/screens/outgoing-calls.png)

**Destinations**: which endpoints each environment file points to, per destination.

![Destinations setup with Local, Pruebas and Producción](docs/images/screens/destinations.png)

**Terminal button**: open the project in your terminal, free or with a coding agent.

![Terminal menu with the detected coding agents](docs/images/screens/agent-picker.png)

**Command palette** (⌘K): jump to any project or action.

![Command palette filtering projects](docs/images/screens/command-palette.png)

## Feature tour

Labels are quoted as they appear in the English interface.

### Environments

An *environment* is a folder that groups projects. Every subfolder of your environments home is one, so `~/Developer/client-a` and `~/Developer/personal` become two environments. You can also add extra folders, each treated as one whole environment.

- The picker at the top of the sidebar shows each environment with its project count, how many projects are running and its unread notifications. You can also view all environments together.
- **New Environment…** creates the folder and selects it. The name is converted to uppercase.
- The sidebar groups projects into running, pinned, recent and the rest, with search. It shows each project's main technology, branch and last activity.
- New repositories appear on their own: the app scans again every 20 seconds.

### Project detection

The scanner looks for Git repositories up to three levels inside each environment and reads their files. It recognizes:

- `package.json` web apps, Expo and React Native apps;
- native Android apps built with Gradle;
- Docker Compose files;
- `run*.sh` and `start*.sh` scripts at the repository root;
- repository launcher scripts that implement the [launcher contract](docs/launcher-contract.md), including multi-service ones;
- everything else through a catalog of [34 JSON recipes](docs/recipes.md).

A monorepo can expose several runnable parts, and you choose between them in the project view. The exact order and rules are in [docs/project-detection.md](docs/project-detection.md).

### Run, stop and live state

- **Start**, **Restart** and **Stop** act on the project's own command. When a project has several scripts, you pick one.
- Each process runs with the right runtime for that project only. For Node, the app uses the version the project asks for and shows why it chose it.
- The state comes from real processes and is refreshed every few seconds: stopped, running with its PID and clickable ports, or running outside the app. A dev server you started in a terminal is detected too.
- Before launching, a readiness gate checks for missing dependencies, runtimes, tools or env files. If something is missing, the setup sheet opens instead of starting a process that would fail.
- When a process ends on its own, the panel shows its exit code and probable cause, and **Show failure output** opens its last output.
- Processes keep running after you quit the app.

### Setup in one click

The setup sheet opens when a new repository appears, or when you choose **Prepare…**. It lists what the project needs on this Mac, such as:

- a Node version, a language runtime or a JDK;
- package managers and build tools;
- project dependencies;
- `.env` files created from their templates, asking only for values it cannot infer;
- Docker, or the Android SDK.

You can review the exact commands first. **Install and Start** runs the pending steps in order and then launches the project. If a required step fails, it stops there and you can retry from that point.

### Readable logs

One renderer normalizes the output of web servers, JVM apps, Metro, logcat, Maven, Gradle and Compose:

- separate colors for time, level, HTTP method, status, URL and logger;
- JSON bodies printed vertically;
- framework stack frames folded, so your own frames stand out;
- line filter, errors-only mode, find (⌘F) and clickable URLs and `localhost` ports;
- **Readable** and **Raw** modes.

### Blocking notices

The bell in the toolbar collects what stops you from working: a busy port, a compilation error, a missing dependency, a crash, a service that did not start, or a failed action. Repeated errors are grouped with a counter. Clicking a notice takes you to its project.

These notices live inside the app. It does not post macOS notifications.

### Terminals

Open any project in Warp, Ghostty, iTerm2, kitty, WezTerm, Alacritty, Hyper, Tabby or Terminal. Only installed terminals are offered.

- Warp and iTerm2 open a tab, and WezTerm adds one when it is already running.
- Ghostty splits the focused terminal. Versions without the required AppleScript support open a window.
- Hyper and Tabby open the folder only: the app cannot start a coding agent in them.

### Editors

Open a project in an installed editor, including Visual Studio Code, Cursor, Windsurf, Zed, Sublime Text, Nova, Xcode, Android Studio and several JetBrains IDEs. In automatic mode, Xcode and Swift Package projects prefer Xcode, and native Android projects prefer Android Studio.

### Coding agents

The terminal button can open a project with a coding agent already started. The app detects 17 command-line agents through your login shell: Claude Code, OpenCode, Hermes, Codex, Gemini CLI, Cursor Agent, Amp, Goose, Aider, Qwen Code, Crush, Factory Droid, Kiro, GitHub Copilot CLI, Cline, Kilo Code and Gentle Shell.

Shell aliases that wrap an agent, such as separate work and personal profiles, appear as their own entries.

### Agent usage

The **AI Usage** toolbar button shows how much of each supported agent account's limits you have used, when they reset and whether your pace will last. The data comes from the [CodexBar](https://github.com/steipete/CodexBar) command-line tool.

If CodexBar is missing, **Install CodexBar** downloads its release from GitHub, checks its SHA-256 and stores it in the app's support folder. Agents without a supported usage provider do not appear here.

### Destinations

A *destination* is a named set of values that says where a project points: its API, database, development server and similar. The app reads the project's configuration files, proposes destinations such as local, test and production, and asks you to confirm them before it writes or builds anything for a destination.

- **Points to** shows the destination that matches the current configuration.
- For projects configured through files, choosing a destination writes the matching keys, after confirmation, and keeps comments and formatting. Properties, `.env`, YAML and `pom.xml` files can be rewritten. JSON files are read but not modified.
- For native Android apps, values are passed to Gradle as `-P` flags and `gradle.properties` is not changed.
- **Build for…** builds for a destination and checks what the resulting artifact really points to, when the artifact contains keys that can be compared.
- Database credentials are stored in the macOS Keychain, not in the destinations file.

### Build artifacts

The **Builds** view lists the WAR, EAR, JAR, APK, AAB, web bundles and recipe-declared outputs of a project. For the Java, Android and web formats it looks inside and shows where they point, plus facts such as version, package or context path. Credentials found in URLs are masked.

### Scheduled tasks

The **Scheduled tasks** view lists Spring `@Scheduled` methods and NestJS `@Cron` handlers with a readable schedule. These come from reading the source, so they are read-only. A repository launcher that provides its own tasks can also let you enable them and run one immediately.

### Outgoing HTTP calls

The **Outgoing** tab answers "what is my app calling?". Each row has the time, method, status, duration and full URL. Selecting it shows request and response headers and bodies, and you can copy it as cURL.

- **Node web projects:** a small hook is loaded when you start the project from the app. It records `http`, `https` and `fetch` calls.
- **Android:** calls are read from OkHttp's `HttpLoggingInterceptor` output in logcat, so the project must use it.
- **Repository launchers** can provide their own records.

The Node hook masks common secret headers and fields, but bodies can still contain sensitive data.

### Android devices and emulators

- Choose a connected device or emulator; the choice is remembered per project.
- Build, install, open and stop apps, with logcat for the app on that device.
- If the selected emulator is showing another project's app, Centro de Control looks for a free emulator or boots an available AVD. If none is free, it tells you and uses the selected one.
- See which destination an installed native app points to and whether the device can reach that server.
- For Expo and React Native, start Metro and open the Android app from the same panel.

### Docker Compose

Start, restart and stop a stack and follow the logs of all its containers. **Stop** in the project panel runs `docker compose down`, which removes containers and keeps volumes. The toolbar stop picker runs `docker compose stop`, which keeps the containers.

### Mule 3

Mule 3 projects are detected through their Studio project file and POM. Setup can download the matching Mule Community runtime, check it against the repository's SHA-1, and use a separate Mule home for each project. The panel waits for the deployment result, not just for the process.

### Command palette

Press ⌘K to jump to a project, prepare it, build it for a destination, reveal it in Finder or pin it. The search ignores accents and accepts several words.

### Menu bar

The menu bar extra shows whether something is running, lists running and recent projects, and opens the main window.

### Memory, CPU and stop picker

The toolbar shows the RAM and CPU used by the selected environment, with a breakdown per project. Docker containers and apps on devices are not counted.

**Stop** lets you choose which running projects to stop, or all of them, and asks for confirmation. It also stops processes you started from another terminal.

## Requirements

To build:

- macOS 15.0 or later;
- Xcode 26 or later. The project uses the Swift 6 language mode.

To run the app itself, nothing else is mandatory. **Homebrew is not required.** The app uses these tools when a project needs them:

| Tool | Used for | If it is missing |
| --- | --- | --- |
| Git | Cloning your repositories | Install the Xcode Command Line Tools |
| [mise](https://mise.run) | Language runtimes and build tools | Setup can install it with the official installer |
| nvm | Node versions, when you already use it | Setup installs Node through mise |
| npm, yarn, pnpm or bun | Node dependencies and scripts | npm comes with Node; setup can install yarn or pnpm |
| JDK, Maven, Gradle | JVM and Android projects | Setup can install them with mise |
| Android SDK (`adb`, emulator) | Android devices and builds | Install Android Studio |
| Docker Desktop | Compose stacks | Install it yourself; setup can open it |
| CodexBar CLI | Agent usage | One click in the usage panel |

## Download

1. Download `Centro-de-Control-<version>.zip` from the [latest release](https://github.com/LuisMr1997/centro-de-control/releases/latest) and check it against the `.sha256` file published next to it (`shasum -a 256 -c <file>.sha256`).
2. Unzip it and move **Centro de Control.app** to `/Applications` (or `~/Applications`).
3. Open it once. The app is not notarized with an Apple Developer ID, so macOS blocks the first launch. Open **System Settings › Privacy & Security**, scroll to the message about Centro de Control and choose **Open Anyway**. On macOS 15, right-click › Open no longer skips this step.

   From a terminal you can instead remove the download quarantine: `xattr -dr com.apple.quarantine "/Applications/Centro de Control.app"`.

The release is built from the tagged commit; if you prefer, build it yourself as described below.

## Build from source

### 1. Get the code

```bash
git clone https://github.com/LuisMr1997/centro-de-control.git
cd centro-de-control
open CentroDeControl.xcodeproj
```

### 2. Choose a signing identity

The project signs with a local certificate named `ERPControl Local`. **That certificate does not come with a fresh clone**, so the build fails until you do one of the following.

**Option A: Sign to Run Locally (quickest).** In Xcode, select the project, open **Signing & Capabilities** and set the signing certificate to **Sign to Run Locally** for both the `CentroDeControl` and `CentroDeControlTests` targets. Do not commit that change.

**Option B: create your own `ERPControl Local` certificate (best for regular development).**

1. Open **Keychain Access**.
2. Choose **Keychain Access › Certificate Assistant › Create a Certificate…**.
3. Name it exactly `ERPControl Local`, with identity type **Self Signed Root** and certificate type **Code Signing**.
4. Check that this command lists it:

   ```bash
   security find-identity -v -p codesigning
   ```

   If it is not listed, open the certificate in Keychain Access and trust it for code signing.

**Why it matters:** macOS ties privacy grants, such as access to Documents, to the app's signature. With Sign to Run Locally that signature changes when the app is rebuilt, so macOS may ask again. A stable certificate lets the grants survive rebuilds.

### 3. Build and run

In Xcode, select the `CentroDeControl` scheme and press ⌘R. From a terminal:

```bash
xcodebuild -scheme CentroDeControl -configuration Release -derivedDataPath build build
open "build/Build/Products/Release/Centro de Control.app"
```

To use Sign to Run Locally without editing the project, add `CODE_SIGN_IDENTITY=-` to the `xcodebuild` command.

You can then move `Centro de Control.app` to `/Applications`.

## First run

1. **Privacy prompt.** On a new install the app looks for your projects folder, and some of the usual places are inside Documents, so macOS may ask whether it can access that folder. It also asks if you choose a folder inside Desktop or Downloads. Choose **Allow** if you keep projects there, or the app will not find them. You can change this later in **System Settings › Privacy & Security › Files & Folders**.
2. **Environments home.** On a new install the app checks the usual code folders, such as `~/Developer`, `~/Projects`, `~/Code` or `~/Documents/GitHub`, and picks the one with the most Git repositories. If none has any, it uses `~/Developer`; if that folder does not exist, it is created with your first **New Environment…**. No extra folders are added, and existing installs keep their folders. To use another folder, open **Settings** (⌘,), choose **Change…** under **Environments**, and then **Save and Search**.
3. **Folder layout.** Put repositories inside an environment folder:

   ```text
   ~/Developer
   ├── client-a          ← environment
   │   ├── web-shop      ← Git repository
   │   └── api
   └── personal          ← environment
       └── blog
   ```

4. **Existing repositories** found by the first scan are only listed. The setup sheet opens on its own for repositories that appear later.
5. **Automation prompt.** macOS may ask for permission to control Ghostty or iTerm2 the first time you open a project in them.

### Updating from a build named ERPControl

Older builds were identified as `com.luismarin.ERPControl`. Quit the old build before you open the new one: a setting changed in the old build after the first launch of the new one is not brought over. The first launch of a newer build brings over your settings, logs, device backups, caches and destination credentials. Projects started by the old build keep running and are recognized. macOS treats the new build as another app, so:

- It asks again, once, for access to Documents and any other protected folder you use.
- It can ask for access to the Keychain, once for each saved user name or password. Choose **Allow**. If you refuse, the old item is kept and the app asks again on the next launch.

The old settings and Keychain items are not deleted. The logs and device-backups folders are moved and the old paths become links to the new ones; in the caches folder only the app's own `corpus` and `installed-apks` folders move that way, and the system's URL cache stays where it was.

## Usage

1. Choose an environment and select a project in the sidebar.
2. Press **Start**. If something is missing, review the setup sheet and press **Install and Start**.
3. Follow the log and click the port to open the app in your browser.
4. Use the terminal and editor buttons to work on it. Their arrows show every installed option.
5. Stop it from its panel, or stop several projects with **Stop** in the toolbar.

| Shortcut | Action |
| --- | --- |
| ⌘K | Go to a project or action |
| ⌘R | Start the project shown (web, script and recipe panels) |
| ⌘F | Find in the log |
| ⌘, | Settings |

## Settings

| Section | What you can change |
| --- | --- |
| Environments | Environments home |
| Extra environments | Additional folders, each one a whole environment. **Detect** repeats the search for an environments home and clears the extra folders, and **Save and Search** applies the changes of both sections |
| Terminal | Default terminal, editor, and the agent opened by the terminal button |
| Project Recipes | Open the recipes folder, view bundled recipes, reload, and see invalid or unreviewed files |
| Local ERP (last section) | Path of the `levantar-local.sh` repository launcher; normally found by the scan |

## Supported stacks

| Area | Recognized projects |
| --- | --- |
| Web and mobile JavaScript | A `package.json` with a `dev`, `start`, `serve` or `develop` script, or one that begins with `dev` or `start`; Expo; React Native |
| Android | Native Gradle apps |
| Python | Django, FastAPI, Flask, Streamlit, generic Python |
| JVM | Spring Boot (Maven and Gradle, including modules), Maven, Gradle, Mule 3 |
| PHP | Laravel, Symfony, generic PHP |
| Ruby | Rails, Jekyll, Rack |
| Other languages | Go, Rust, .NET, Deno, Elixir and Phoenix, Dart and Flutter, Swift packages |
| Xcode | Projects and workspaces, which open in Xcode |
| Sites and task runners | Hugo, static sites, Procfile, just, Task, Makefile |
| Containers | Docker Compose |

Recipes are plain JSON. You can add your own, or replace a bundled one, by placing a `.json` file in `~/Library/Application Support/Centro de Control/recipes`. The app asks you to review an external recipe before it runs any of its commands, and again whenever it changes. See [docs/recipes.md](docs/recipes.md).

## Command-line diagnostics

The app binary accepts flags that print what it detects, without opening the window:

```bash
APP="build/Build/Products/Release/Centro de Control.app/Contents/MacOS/Centro de Control"

"$APP" --selftest                        # environments, projects, running processes, agents and devices
"$APP" --paths-check                     # Android SDK, JDKs, editors and tools found on this Mac
"$APP" --readiness-scan /path/to/repo    # what would run and what is missing
"$APP" --artifacts-scan /path/to/repo    # build outputs and where they point
"$APP" --destinos-scan /path/to/repo     # detected configuration keys and destinations
"$APP" --tasks-scan /path/to/repo        # scheduled tasks
```

Not every flag is read-only: `--setup-run <repo>` installs what the project needs, and `--selftest <project>` can start and stop a project. Output is mostly in Spanish and can include local paths and configuration values, so review it before sharing. The full list is in [docs/diagnostics.md](docs/diagnostics.md).

## Running the tests

```bash
xcodebuild -scheme CentroDeControl test
```

The suite has more than 400 tests written with Swift Testing. The app acts as the test host, but opens no window and does not appear in the Dock. The signing requirement above also applies here. See [docs/testing.md](docs/testing.md).

## Localization

Spanish is the source language, and the English translation lives in `CentroDeControl/Resources/Localizable.xcstrings`. The app follows your macOS language. To choose one for this app only, use **System Settings › General › Language & Region › Applications**. Names defined in recipes and the diagnostics output are not translated.

## Files, privacy and security

The app is **not sandboxed**, because it has to run your projects' commands, inspect processes and read your repositories. Everything it starts has your user's permissions. Read [SECURITY.md](SECURITY.md) before using it with repositories you do not trust; in particular, scanning can execute a launcher script's `json` command.

There is no telemetry code. Network access comes from the tools you use through the app (installers, package managers, CodexBar, your own projects) and from its connection checks.

| Location | Content |
| --- | --- |
| `~/Library/Application Support/Centro de Control` | User recipes, destinations, copied builds, downloaded tools and Mule runtimes |
| `~/Library/Application Support/CentroDeControl/device-backups` | Android app data saved before replacing an app signed with another key |
| `~/Library/Logs/CentroDeControl` | Process output and recorded HTTP calls |
| `~/Library/Caches/com.luismarin.CentroDeControl` | Copies of installed APKs and the detection corpus |
| macOS Keychain | Destination credentials |
| macOS user defaults | Preferences, pinned and known projects |

The app also writes in your repositories when you ask it to: `.env` files, dependencies, build outputs and destination values. Values you type for a `.env` file are stored there as plain text.

## Project layout

```text
CentroDeControl/
├── App/               Entry point, scenes and menu bar
├── Workspace/         Shared state and actions
├── Domain/            Core models
├── Discovery/         Project scanner, runtimes and recipe engine
├── Processes/         Launching, state, metrics and shell helpers
├── Setup/             Setup planner, .env files and setup sheet
├── Logs/              Log rendering, notices and HTTP records
├── Integrations/      Terminals, editors, agents, Android, Compose, launchers and others
├── Features/          SwiftUI views
├── Diagnostics/       Command-line diagnostics
├── Shared/            Small helpers
└── Resources/         Recipes, string catalog, assets and Node hook
CentroDeControlTests/  Swift Testing suites
tools/                 Icon generator and Node hook tests
```

## Documentation

- [Architecture](docs/architecture.md)
- [Project detection](docs/project-detection.md)
- [Recipe catalog](docs/recipes.md)
- [Launcher contract](docs/launcher-contract.md)
- [Command-line diagnostics](docs/diagnostics.md)
- [Testing](docs/testing.md)

## Contributing

Issues and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md) and follow the [Code of Conduct](CODE_OF_CONDUCT.md). Report vulnerabilities privately, as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 Luis Marín
