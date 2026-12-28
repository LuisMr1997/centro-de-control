# Project detection

The app finds Git repositories in your environment folders and works out what each one can run. Scanning only reads files. There are two exceptions: a start script that declares a `json` command is asked for its [catalog](launcher-contract.md#multi-service-launcher), and a [full-stack launcher](launcher-contract.md#full-stack-launcher) found by the scan is asked for its state, repeatedly.

## Environments

An environment is a folder that groups related projects. Two settings define them, in Settings › Ambientes:

- **Home folder.** Every folder inside it is an environment. On a new installation it is detected: among the usual code folders of your home (`Developer`, `Projects`, `Code`, `src`, `Documents/GitHub`…), the one with the most Git repositories. If none of them has any, it is `~/Developer`; the folder is created when you add your first environment from the app.
- **Extra folders.** Each one is an environment as a whole. There are none by default.

The result is stored on the first launch, so it never changes on its own. An installation that already had data keeps the folders it was using, through a one-time migration ([`EnvironmentSettings`](../CentroDeControl/Workspace/EnvironmentSettings.swift)).

"Detectar" (detect) repeats the detection ([`MachinePaths.detectProjectsHome`](../CentroDeControl/Discovery/MachinePaths.swift)) and clears the extra folders. Nothing is saved until you press "Guardar y buscar" (save and search).

Rules, from [`ProjectScanner`](../CentroDeControl/Discovery/ProjectScanner.swift):

- Hidden folders, symbolic links, folders ending in `-worktrees` and build or dependency folders (`node_modules`, `build`, `dist`, `target`, `Pods`, `DerivedData`, `vendor`, `venv`, `Library`) are skipped.
- An environment that is itself a repository counts as one project.
- Otherwise repositories are searched up to three levels down. The search does not enter a repository to look for others.
- A repository needs a `.git` **directory**. Linked worktrees and submodules, where `.git` is a file, are not listed.

Projects are ordered by last Git activity.

## Scan order

For each repository the scanner looks at the root, its direct subfolders and the children of `apps`, `trunk`, `packages`, `services` and `prototipo`. The folders `deploy`, `infra` and `k8s` are left out.

Each folder gives at most one run option (`Runnable`). The first rule that matches wins:

| # | Rule | Run option |
| --- | --- | --- |
| 1 | `docs_lm/levantar-local.sh` exists | [Full-stack launcher](launcher-contract.md#full-stack-launcher) |
| 2 | `package.json` depends on `expo` | Expo app |
| 3 | `package.json` depends on `react-native` | React Native app |
| 4 | `package.json` has a script named `dev`, `start`, `serve` or `develop`, or one that starts with `dev` or `start` | Web / Node app |
| 5 | `gradlew` exists and `app/build.gradle(.kts)` has an `applicationId` | Android app |
| 6 | A Compose file: `compose.yaml`, `compose.yml`, `docker-compose.yml`, `docker-compose.yaml` | Docker Compose |
| 7 | Repo root only: the first `run*.sh` or `start*.sh`, alphabetically | Start script |
| 8 | A [recipe](recipes.md) matches and has a command for the folder | Recipe |

Recipes have extra limits below the root: only those with priority 30 or higher apply, and folders that usually hold docs, tests, assets or native shells (`docs`, `tests`, `scripts`, `ios`, `android`…) are ignored.

Then duplicates are removed:

- A recipe in a subfolder is dropped when it has the same language as the recipe that matches the root, since the root builds it.
- A full-stack launcher hides the Java recipes of its repo.
- The `android/` folder of an Expo or React Native app is dropped when both have the same package name.

The package manager of a web app comes from `packageManager` in `package.json`, or from the nearest lockfile, looking up to two levels above the app. The fallback is `npm`.

### Apps inside a multi-module build

[`NestedApps`](../CentroDeControl/Discovery/NestedApps.swift) adds the Spring Boot apps of a Maven or Gradle build as extra run options. It follows only the modules the build declares (`<module>` in `pom.xml`, `include` in `settings.gradle(.kts)`), up to four levels. A module counts as an app when it applies the Spring Boot plugin or has a `@SpringBootApplication` class.

Nothing is added in a repo with a full-stack launcher, and a module named in the repo's start script is left to that script. The build runs from the reactor or settings root, with its wrapper when there is one ([`JVMBuild`](../CentroDeControl/Discovery/JVMBuild.swift)).

## Technology badge

[`TechDetector`](../CentroDeControl/Discovery/TechDetector.swift) describes the project with the run option that says most about it, in this order: full-stack launcher, web, mobile, recipe with priority 30 or more, Compose, start script, other recipes. A repo whose root is started with Compose or a script still shows its stack when a recipe with priority 30 or more matches the root.

For web apps, the `dev`, `start` and `serve` scripts are read first: `react-scripts`, `next`, `ng`, `nest`, `nuxt` or `astro` in them decide the badge. Otherwise it is the first known dependency, from Next.js, Nuxt and NestJS down to Express, Fastify and Vite. The fallback is Node.js. In a monorepo whose root has no framework, the badge comes from one of its apps, front-end frameworks first.

Recipes bring their own badge text and colour.

## Node version

Each web project runs with its own Node, chosen for that process only. [`NodeVersion`](../CentroDeControl/Discovery/NodeVersion.swift) uses the first source that answers:

1. `.nvmrc`, then `.node-version`.
2. `volta.node` in `package.json`.
3. `engines.node` in `package.json`: the highest installed major that fits the range, or the lowest allowed one if none does. nvm versions are preferred.
4. `FROM node:<version>` in `Dockerfile`, `apps/*/Dockerfile` or `packages/*/Dockerfile`.
5. Node 16 when `react-scripts` or `webpack` is older than version 5, because they fail on Node 17 and later.
6. The default Node.

[`NodeMachine`](../CentroDeControl/Discovery/NodeMachine.swift) knows the versions installed with nvm, Volta, fnm, mise and asdf, plus the `node` binaries on `PATH` and in Homebrew that really run. A matching nvm version is used first, then any other install that fits.

## Readiness gate

Before a launch from a project's panel, the app checks that the project can run. If something is missing, the setup modal ("Preparar") opens with the steps, and your launch runs as its last step. The rules are in [`SetupPlanner+Readiness.swift`](../CentroDeControl/Setup/SetupPlanner+Readiness.swift):

| Missing | Stops the launch? |
| --- | --- |
| Node, language runtime, required tool, Docker | Yes |
| Dependencies | Yes, unless every `installed` marker of the recipe is a build folder (`target`, `build`, `obj`…): then the launch itself fetches them |
| `.env` file | Yes, when a template exists and none of the folder's env files has been created |
| Variables required by a Spring config | Yes, when the module has no `.env` yet |
| Keys missing in an existing `.env` | No |
| yarn or pnpm for the chosen Node | No, the launch installs it |
| Post-install steps such as migrations | No |

The full-stack launcher is not checked: its script prepares and builds on its own.

Env templates are files such as `.env.example`, `.env.sample`, `.env.template` or `.env.dist`, including variants like `.env.development.local.example`. Templates for production or test modes are ignored. Example values that can be used are copied, keys that the recipe declares as generated get a random secret, and you are asked only for empty or placeholder values. An existing file keeps its content; missing keys are appended.

## New projects

The folders are scanned again every 20 seconds. When a repository appears that was not known, has something to run and has finished cloning (`.git/index` exists), the setup modal opens by itself. The first scan only records what is already there ([`Workspace+Setup.swift`](../CentroDeControl/Workspace/Workspace+Setup.swift)).

The modal lists what is installed and what is missing, shows the exact commands, and has one button, "Instalar y levantar" (install and start). It stops at the first failure and "Reintentar" (retry) continues from there. Post-install steps are optional: a failure is marked and the rest goes on. You can open the modal at any time with the wand button of the project.

Missing language runtimes are installed with [mise](https://mise.run), or with nvm for Node when you already use it. A recipe can declare another installer, as the PHP ones do. If mise itself is missing, its official installer runs first.

To see what the gate would say about a repo without launching it, use [`--readiness-scan`](diagnostics.md#scans).
