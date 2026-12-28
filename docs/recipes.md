# Recipes

A recipe is a JSON object that says how to recognise a kind of project, which language version it needs, how to install its dependencies and how to run it in development mode. The app bundles 34 of them in [`CentroDeControl/Resources/recipes.json`](../CentroDeControl/Resources/recipes.json), and you can [add your own](#user-recipes).

Node, Expo, React Native, native Android and Docker Compose projects do not use recipes. They have their own rules, which are [checked first](project-detection.md#scan-order).

## How a recipe is chosen

For each folder the app walks the catalog from the highest `priority` to the lowest and takes the first recipe that matches and has a command for that folder. Framework recipes therefore win over language ones, and language ones over generic ones such as Makefile. With equal priority, the one loaded first wins.

In subfolders of a repository only recipes with priority 30 or higher apply.

## Conditions

Several fields use the same small condition syntax, implemented in [`RecipeEngine`](../CentroDeControl/Discovery/Recipes/RecipeEngine.swift):

| Form | Meaning |
| --- | --- |
| `go.mod` | The path exists, relative to the project folder. |
| `*.csproj`, `requirements/*.txt` | At least one entry matches. `*` works in the last path component only. |
| `pom.xml~spring-boot` | The file contains a match for the regular expression after `~`. Case-insensitive; `^` and `$` match at line ends. |
| `!mvnw` | Negation of any of the above. |

A `when` list holds when **all** its entries hold. An empty or missing `when` always holds.

## Fields

Defined in [`Recipe.swift`](../CentroDeControl/Discovery/Recipes/Recipe.swift). `id`, `name`, `language`, `detect` and `run` are required; everything else is optional.

| Field | Type | Meaning |
| --- | --- | --- |
| `id` | string | Unique identifier. A user recipe with the id of a bundled one replaces it. |
| `name` | string | Name shown in the app. |
| `language` | string | Language shown next to the name. Also used to drop subfolder recipes that the root already builds. |
| `icon` | string | SF Symbols name. |
| `priority` | number | Higher wins. Defaults to 0. |
| `detect` | object | When the recipe matches. See [`detect`](#detect). |
| `runtime` | object | Language version. See [`runtime`](#runtime). |
| `tools` | array | Extra commands the project needs. See [`tools`](#tools). |
| `install` | array of steps | Dependency installation. Only the **first** step whose `when` holds is used. |
| `installed` | array of paths | Dependencies count as installed when **any** of these exists. Globs allowed. |
| `installedCheck` | string | Command that exits with 0 when dependencies are installed. Used when no `installed` path exists; it is stopped after 8 seconds. In a user recipe it only runs after the [trust review](#trust-review). |
| `after` | array of steps | Optional commands run after the installation and after the env file is written, such as migrations. **Every** step whose `when` holds runs, and a failure does not stop the setup. |
| `exec` | array | Command prefix that runs inside the project's environment, as `{ "when": […], "prefix": "uv run " }`. The first match replaces `${X}` in the commands. |
| `run` | array of steps | Development commands. Every step whose `when` holds is offered; the first one is the default. |
| `port` | number | Default port, exported as `PORT` when the variable is not already set. |
| `envGenerated` | array | Env keys the setup modal fills with a random secret instead of asking for them. |
| `processes` | array | Process names that mean "this project is running" when it was started outside the app. |
| `badge` | string | Text of the badge in the project list. Defaults to `name`. |
| `color` | string | Badge colour, as `#RRGGBB`. |
| `artifacts` | array of globs | Build outputs shown under "Compilados". Here `*` works in any component and `**` spans up to four levels. |
| `destinations` | object | Config files a destination writes. See [`destinations`](#destinations). |
| `nested` | boolean | The recipe is only used for [apps inside a multi-module build](project-detection.md#apps-inside-a-multi-module-build), never for a plain folder match. |
| `configEnv` | string | Framework whose config declares required variables. Only `"spring"` is supported: `${VAR}` entries without a default are asked for, and the folder's `.env` is loaded at launch. |
| `container` | string | Application server the app is deployed to. Only `"mule3"` is supported. |
| `ready` | object | How to tell from the log that the server is up. See [`ready`](#ready). |

If a recipe has an `install` step but neither `installed` nor `installedCheck`, the app can never tell that the dependencies are there, and the setup modal opens at every launch. Always declare one of them.

### Steps

Entries of `install`, `after` and `run`:

| Field | Type | Meaning |
| --- | --- | --- |
| `run` | string, required | Shell command, run with bash in the project folder. |
| `when` | array | Conditions for this step. |
| `label` | string | Text shown in the picker or in the step list. Defaults to the command. |
| `longLived` | boolean | `true` for a server or watcher: if it ends on its own, even with exit code 0, the app reports it. `false` for a one-shot command, where 0 means it finished well. When missing, a command that contains `PORT` counts as long-lived. |

Placeholders replaced in commands:

| Placeholder | Value |
| --- | --- |
| `${X}` | The prefix chosen from `exec`, or nothing. |
| `$PORT`, `${PORT}` | The port. |
| `${DIR}` | The project folder, quoted. |
| `${BUILD_ROOT}`, `${BUILD}` | Root folder of the Maven or Gradle build, and its command (wrapper or global tool). |
| `${MAVEN_MODULE}`, `${GRADLE_PROJECT}` | Arguments that select the module in that build. |
| `${MULE_LIBS}`, `${MULE_DEPLOY}`, `${MULE_JAVA}` | Build goals, deployment and start command of a Mule 3 app. |

Paths and module names are already quoted for the shell. Do not put these placeholders inside quotes of your own.

### `detect`

All the parts that are present must hold, and at least one of `files`, `any` or `contains` is needed.

| Field | Holds when |
| --- | --- |
| `files` | Every condition holds. |
| `any` | At least one condition holds. |
| `contains` | At least one `file~regex` matches. |
| `not` | None of the conditions holds. |

### `runtime`

| Field | Type | Meaning |
| --- | --- | --- |
| `tool` | string, required | [mise](https://mise.run) tool name: `python`, `go`, `java`, `ruby`… |
| `binary` | string | Executable that proves the runtime is installed. Defaults to `tool`. |
| `versionFrom` | array | `file~regex` entries with one capture group. The first match pins the version. |
| `pinned` | string | Version the stack requires, used when `versionFrom` finds nothing. |
| `fallback` | string | Version to install when nothing is pinned and the binary is missing. Defaults to `latest`. |
| `template` | string | Shape of the mise version, with `{v}` as the number: `temurin-{v}`. |
| `machine` | string | `"jdk"`: use a JDK of that major version already on the Mac before asking mise for one. |
| `mise` | boolean | `false` to never use mise; `install` is used instead. |
| `install` | string | Install command when mise is not used. |

The version is chosen in this order: `versionFrom`, `pinned`, whatever is installed on the system, `fallback`. A version from mise is activated only for the launched process.

### `tools`

| Field | Type | Meaning |
| --- | --- | --- |
| `command` | string, required | Executable to look for in the usual tool folders. |
| `install` | string, required | Command that installs it. |
| `when` | string | A single condition (not a list). |

### `ready`

| Field | Type | Meaning |
| --- | --- | --- |
| `log` | string, required | Regular expression, tested per line without case: the server is up. A listening port also counts. |
| `failed` | string | Regular expression: the deployment failed although the process is alive. It wins over `log`. |

### `destinations`

| Field | Type | Meaning |
| --- | --- | --- |
| `files` | array of globs | Extra config files where service addresses are looked up. |
| `keys` | object | Forces a key to a role: `{ "API_URL": "apiBase" }`. |

Roles are `backend`, `notifications`, `database`, `production`, `apiBase`, `devServer`, `frontend` and `service` ([`Destination.swift`](../CentroDeControl/Domain/Destination.swift)). No bundled recipe uses this field.

## Bundled recipes

The commands are the defaults; several recipes offer more in the picker. "Priority" decides between recipes that match the same folder.

### Python

| Id | Recognised by | Runs | Port | Priority |
| --- | --- | --- | --- | --- |
| `python-django` | `manage.py` and a dependency file | `manage.py runserver` | 8000 | 80 |
| `python-fastapi` | `fastapi` in the dependencies | `uvicorn --reload` | 8000 | 75 |
| `python-flask` | `flask` in the dependencies | `flask run --debug` | 5001 | 74 |
| `python-streamlit` | `streamlit` in the dependencies | `streamlit run` | 8501 | 73 |
| `python` | `pyproject.toml`, `requirements.txt`, `setup.py`, `Pipfile` or `uv.lock` | `main.py`, `app.py`, `run.py` or `src/main.py` | – | 40 |

### Java and Kotlin

| Id | Recognised by | Runs | Port | Priority |
| --- | --- | --- | --- | --- |
| `mule3` | `mule-project.xml` and `pom.xml` for Mule 3 | Package, deploy and start Mule CE | – | 75 |
| `java-spring-maven` | `spring-boot` in `pom.xml` | `spring-boot:run` | 8080 | 70 |
| `java-spring-gradle` | Spring Boot plugin in the Gradle build | `bootRun` | 8080 | 70 |
| `java-maven` | `pom.xml` | `exec:java`, or `package` | – | 45 |
| `java-gradle` | `build.gradle(.kts)`, not Android | `gradle run` | – | 44 |
| `java-spring-maven-module` | Spring Boot module of a Maven build (nested) | Package and `java -jar` | 8080 | 0 |
| `java-spring-gradle-module` | Spring Boot module of a Gradle build (nested) | `bootRun` of the module | 8080 | 0 |

### PHP

| Id | Recognised by | Runs | Port | Priority |
| --- | --- | --- | --- | --- |
| `php-laravel` | `artisan` and `composer.json` | `composer run dev`, or `artisan serve` | 8000 | 80 |
| `php-symfony` | `composer.json` and `bin/console` | `php -S` on `public/` | 8000 | 78 |
| `php` | `composer.json` or `index.php` | `php -S` | 8000 | 42 |

### Ruby

| Id | Recognised by | Runs | Port | Priority |
| --- | --- | --- | --- | --- |
| `ruby-rails` | `Gemfile` and `config/application.rb` | `bin/dev`, or `rails server` | 3000 | 80 |
| `ruby-jekyll` | `_config.yml` and `jekyll` in the `Gemfile` | `jekyll serve` | 4000 | 75 |
| `ruby` | `Gemfile` | `rackup`, or `app.rb` | 9292 | 41 |

### Go, Rust, .NET, Deno and Elixir

| Id | Recognised by | Runs | Port | Priority |
| --- | --- | --- | --- | --- |
| `go` | `go.mod` | `air`, or `go run` | 8080 | 50 |
| `rust` | `Cargo.toml` | `trunk serve`, `cargo leptos watch` or `cargo run` | 8080 | 50 |
| `dotnet` | `*.csproj`, `*.fsproj`, `*.sln` or `*.slnx` | `dotnet watch run` | – | 50 |
| `deno` | `deno.json(c)` | `deno task dev`, or `main.ts` | 8000 | 60 |
| `elixir-phoenix` | `:phoenix` in `mix.exs` | `mix phx.server` | 4000 | 80 |
| `elixir` | `mix.exs` | `mix run --no-halt` | – | 45 |

### Dart, Flutter and Swift

| Id | Recognised by | Runs | Port | Priority |
| --- | --- | --- | --- | --- |
| `flutter` | Flutter SDK in `pubspec.yaml` | `flutter run` (Chrome, macOS or default device) | 8090 | 70 |
| `dart` | `pubspec.yaml` | `dart run` | – | 45 |
| `swift-package` | `Package.swift` | `swift run` | – | 50 |
| `xcode` | `*.xcworkspace` or `*.xcodeproj` | Opens the project in Xcode | – | 49 |

### Sites and task runners

| Id | Recognised by | Runs | Port | Priority |
| --- | --- | --- | --- | --- |
| `hugo` | `hugo.toml`, `hugo.yaml`, `hugo.json`, or `baseURL` in `config.toml` | `hugo server` | 1313 | 60 |
| `procfile` | `Procfile.dev` or `Procfile` | `overmind start` | – | 20 |
| `justfile` | A `dev`, `run`, `serve` or `start` recipe in the `justfile` | `just dev`, or `just run` | – | 15 |
| `taskfile` | `Taskfile.yml` or `Taskfile.yaml` | `task dev` | – | 15 |
| `makefile` | A `dev`, `run`, `serve`, `start` or `up` target | That target | – | 10 |
| `static-site` | `index.html` without `package.json` | `python3 -m http.server` | 8080 | 5 |

## User recipes

Put `.json` files in `~/Library/Application Support/Centro de Control/recipes`. Each file holds one recipe or an array of them. Files are read in alphabetical order after the bundled catalog, and a recipe with an existing `id` replaces it.

In Settings › Recetas de proyectos:

- "Abrir carpeta de recetas" creates and opens that folder.
- "Ver recetas incluidas" shows the bundled file, a good source of examples.
- "Recargar y buscar" reloads the catalog and scans again. Changes are not picked up until you press it or restart the app.

Files that cannot be read as a recipe are listed there in red.

### Trust review

A recipe runs commands on your Mac, so one that did not come with the app must be reviewed first. Until then none of its commands runs. The review appears in two places:

- "Levantar" (start) shows a dialog with the file it comes from, its `installedCheck` and its `run` commands. Anything still to be installed is then shown in the setup modal.
- The setup modal shows an orange banner and the commands of every step. Its button stays disabled until you tick "Revisé los comandos y confío en esta receta".

The answer is stored with a SHA-256 fingerprint of the recipe's content ([`Recipe+Trust.swift`](../CentroDeControl/Discovery/Recipes/Recipe+Trust.swift)). If the file changes in any field, you are asked again once the catalog is reloaded.

Before the review:

- `installedCheck` does not run, so the app cannot tell whether the dependencies are installed. The [readiness gate](project-detection.md#readiness-gate) opens the setup modal with the pending review.
- The command-line flags [`--setup-run` and `--selftest`](diagnostics.md#commands-that-change-things) refuse the recipe: they print a message to stderr and exit with 77. There is no flag to skip the review.

## Example: a recipe for MkDocs

MkDocs builds documentation sites from a `mkdocs.yml` file. Without a recipe of its own, such a project is treated as plain Python or not recognised at all.

Save this as `mkdocs.json` in the recipes folder:

```json
{
  "id": "mkdocs",
  "name": "MkDocs",
  "language": "Python",
  "icon": "book",
  "priority": 60,
  "detect": { "files": ["mkdocs.yml"] },
  "runtime": {
    "tool": "python",
    "binary": "python3",
    "fallback": "3.12",
    "versionFrom": [".python-version~^([0-9]+\\.[0-9]+(\\.[0-9]+)?)"]
  },
  "install": [
    {
      "when": ["requirements.txt"],
      "run": "python3 -m venv .venv && .venv/bin/pip install -r requirements.txt"
    },
    { "run": "python3 -m venv .venv && .venv/bin/pip install mkdocs" }
  ],
  "installed": [".venv"],
  "exec": [{ "prefix": ".venv/bin/" }],
  "run": [
    { "label": "mkdocs serve", "run": "${X}mkdocs serve -a localhost:$PORT" },
    { "label": "mkdocs build", "run": "${X}mkdocs build", "longLived": false }
  ],
  "port": 8000,
  "badge": "MkDocs",
  "color": "#526CFE",
  "artifacts": ["site"]
}
```

What each choice does:

1. `priority` 60 beats the generic `python` recipe (40) but not a framework such as FastAPI (75), so an API that also has docs is still run as an API.
2. `versionFrom` respects a `.python-version` file. Without one, the Python on the system is used, and 3.12 is installed only if there is none.
3. `install` uses the project's requirements when they exist. `installed` marks the work as done once `.venv` is there.
4. `exec` turns `${X}mkdocs` into `.venv/bin/mkdocs`.
5. `mkdocs serve` contains `PORT`, so it counts as a server. `mkdocs build` is marked as one-shot.

Press "Recargar y buscar", open a project that has a `mkdocs.yml` and press "Levantar". To check a recipe without running the project, use [`--readiness-scan`](diagnostics.md#scans): it prints the recipe that matched, its command and what the gate would ask for.
