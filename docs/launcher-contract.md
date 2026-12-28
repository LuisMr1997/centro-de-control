# Launcher contracts

If your repository already has a script that starts several services, the app can drive it: list the services, start the ones you pick, show each log and stop them. The script stays in charge, and it keeps working from a terminal.

There are two contracts:

- [Multi-service launcher](#multi-service-launcher): small and generic. Use this one for a new script.
- [Full-stack launcher](#full-stack-launcher): richer, with service roles, WAR deployments and builds per destination.

A third section describes the [log of outgoing HTTP calls](#outgoing-http-calls), which any launcher can write.

## Multi-service launcher

Implemented in [`ServiceLauncher.swift`](../CentroDeControl/Integrations/Launchers/ServiceLauncher.swift) and [`LauncherCatalogLoader.swift`](../CentroDeControl/Integrations/Launchers/LauncherCatalogLoader.swift).

### Requirements

1. The script is in the repository root and its name starts with `run` or `start` and ends with `.sh`. If there are several, the first one alphabetically is used.
2. No earlier [scan rule](project-detection.md#scan-order) matches the root. For example, a root `package.json` with a `dev` script or a Compose file takes precedence.
3. The script has a `case` branch for `json` at the start of a line: `json)`, or with alternatives such as `catalog|json)`. The app looks for this text before running anything, so a script without it is never executed by a scan.
4. `bash <script> json` prints the catalog, exits with 0 and takes less than 10 seconds. It must not start anything or wait for input.

A script that does not meet points 3 and 4 is still listed, as a plain start script with one button and one log.

The catalog is cached until the script's modification date changes. The command runs in the script's folder, without standard input. Standard error is ignored, and any text before the first `{` is skipped, so a banner does no harm as long as it has no braces.

### Catalog

| Key | Type | Required | Meaning |
| --- | --- | --- | --- |
| `v` | integer | yes | Contract version. Use `1`. |
| `services` | array | yes | The services, in start order. An empty list is rejected. |
| `script` | string | no | Path of the script. Only its file name is shown. |
| `logDir` | string | no | Accepted but not used. |
| `mandatory` | array of strings | no | Services that are always started. Their checkbox is locked. |
| `preselect` | array of strings | no | Services ticked the first time. Later, your last choice is remembered. |
| `start` | object | no | `args` (array of strings, required inside the object) and `env` (object of strings). |
| `stop` | object | no | `args`, as above. `env` is accepted but not applied. |

Each service:

| Key | Type | Required | Meaning |
| --- | --- | --- | --- |
| `name` | string | yes | Name shown and passed to the script. Must be unique. |
| `dir` | string | yes | Folder of the service, relative to the script's folder. |
| `log` | string | yes | Absolute path of its log. |
| `match` | string | yes | Text found in the command line of the running service. |
| `port` | integer or null | no | Port, shown as a link. |
| `buildLog` | string | no | Absolute path of its build log, shown in its own tab. |

Unknown keys are ignored.

### Commands

`{services}` stands for the chosen names. It must be a whole argument, and it expands to one argument per service in catalog order.

| Action | Default | Example with `api` and `web` |
| --- | --- | --- |
| Start | `["{services}"]` | `bash run-services.sh api web` |
| Stop | `["exit", "{services}"]` | `bash run-services.sh exit api web` |

- **Start** adds the `mandatory` services and sets `NO_LOG_WINDOW=1`, so the script should not open a terminal window per service. The app shows the logs. If `start.env` defines that variable, the script's value wins.
- **Stop** passes only the services you asked for, or all the active ones. It does not add the mandatory ones. Afterwards the app empties `log` and `buildLog` of each stopped service.
- If a start is still running when you stop, the script receives SIGTERM first. Start each service detached (for example with `nohup`), so that it does not depend on the script.
- A service that is still compiling has no process the script could recognise, so the app ends its process tree directly.

### State

The state comes from the processes of the Mac, not from PID files:

| State | Condition |
| --- | --- |
| "Corriendo" (running) | The command line of a runtime process contains `match`. Its child processes and ports are included. |
| "Arrancando" (starting) | No such process, but some process has its working directory inside `dir`. |
| "Detenido" (stopped) | Neither. |

Command lines are read only for known runtimes: `node`, `java`, `bun`, `deno`, `python`, `ruby`, `php`, `dotnet`, `go`, `uvicorn`, `gunicorn`, `next-server` and the `processes` declared by the [recipes](recipes.md#fields). A service compiled to its own binary, such as a Go executable, is not in that list and would stay in "Arrancando".

Choose a `match` that cannot be part of another service's command line. `/services/api/target` is safer than `api`.

### Complete example

Save as `run-services.sh` in the repository root. It serves three folders with Python's web server, so you can try it as it is after creating `services/config`, `services/api` and `services/web`.

```bash
#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
LOGS="$ROOT/logs"

port_of() {
  case "$1" in
    config) echo 8101 ;;
    api)    echo 8102 ;;
    web)    echo 8103 ;;
    *)      echo "Unknown service: $1" >&2; return 1 ;;
  esac
}

service_json() {
  printf '{"name":"%s","dir":"services/%s","port":%s,"log":"%s/%s.log","match":"http.server %s"}' \
    "$1" "$1" "$(port_of "$1")" "$LOGS" "$1" "$(port_of "$1")"
}

print_json() {
  printf '{"v":1,"script":"%s","mandatory":["config"],"preselect":["config","api"],' "$ROOT/run-services.sh"
  printf '"start":{"args":["{services}"]},"stop":{"args":["exit","{services}"]},"services":['
  service_json config; printf ','
  service_json api; printf ','
  service_json web
  printf ']}\n'
}

start_one() {
  local name="$1" port
  port="$(port_of "$name")"
  if pgrep -f "http.server $port" >/dev/null; then echo "$name is already running"; return; fi
  mkdir -p "$LOGS"
  nohup python3 -m http.server "$port" --directory "$ROOT/services/$name" \
    >"$LOGS/$name.log" 2>&1 </dev/null &
  for _ in $(seq 1 30); do
    if curl -s -o /dev/null "http://localhost:$port/"; then echo "$name is up on port $port"; return; fi
    sleep 1
  done
  echo "$name did not start, see $LOGS/$name.log" >&2
  return 1
}

stop_one() {
  local port
  port="$(port_of "$1")"
  pkill -f "http.server $port" || true
  echo "$1 stopped"
}

case "${1:-}" in
  json)
    print_json
    ;;
  exit)
    shift
    for name in "$@"; do stop_one "$name"; done
    ;;
  "")
    echo "Usage: $0 <service>... | exit <service>... | json"
    exit 2
    ;;
  *)
    for name in "$@"; do start_one "$name"; done
    # From a terminal, follow the last log. The app sets NO_LOG_WINDOW and shows the logs itself.
    if [ "${NO_LOG_WINDOW:-}" != 1 ]; then tail -f "$LOGS/$name.log"; fi
    ;;
esac
```

The app runs the script with `/bin/bash`, which is version 3.2 on macOS, so avoid newer features such as associative arrays. If your paths can contain quotes or backslashes, build the JSON with a tool that escapes them.

To see how the app reads your script, run [`--readiness-scan`](diagnostics.md#scans) on the repository. It prints the services, the exact start and stop commands and the current state, without starting anything.

## Full-stack launcher

A repository with `docs_lm/levantar-local.sh` gets a dedicated panel: services with their state, memory, debug port and error count, dependencies, request logs, scheduled tasks and builds per destination. The file can be a symbolic link, so two repositories can share one launcher.

The client is in [`Integrations/Stack/`](../CentroDeControl/Integrations/Stack) and [`StackDestinationLauncher.swift`](../CentroDeControl/Integrations/Destinations/StackDestinationLauncher.swift). Its limits come from the stack it was written for:

- The app knows five [service roles](#service-roles): backend, notifications, front end, scheduled jobs and mobile backend. The names, ports and context paths come from `json`; none is fixed in the app.
- Two repositories can share the launcher. The one that holds the real file is the main one and shows every service except the mobile backend. The one where `docs_lm/levantar-local.sh` is a symbolic link shows only the mobile backend. The folder names do not matter.
- The app follows one launcher at a time. The first one found is used, and Settings lets you change the path.
- The services are Java web applications deployed as WAR files.

For anything else, use the multi-service contract.

| Command | Purpose |
| --- | --- |
| `json` | Snapshot of services and dependencies |
| `levantar <keys> [--sin-build]` | Build, deploy and start; `--sin-build` skips the build |
| `stop <keys>` | Stop services |
| `apunta-set <key> <rest\|notif> <url\|local> [--levantar]` | Change the address a service calls. `rest` and `notif` are fixed words here, not service keys. |
| `compilar-para <id> <keys> …` | Build for a destination |
| `compilados-json` | List the builds kept per destination |
| `config-json` | Current values of the config files |
| `tareas-json`, `tareas-set`, `tareas-ejecutar` | Scheduled tasks |
| `pocket` | Connect Android devices to the local mobile backend |

`<keys>` is a comma-separated list without spaces: `rest,web`.

`json`, `config-json`, `compilados-json`, `tareas-json` and `pocket` do not run in the script's folder, so the script must not depend on its working directory. Actions run in the script's folder, one at a time, with their output under "Actividad".

### Snapshot: `json`

Called every 4 seconds, or every 2 while an action runs, so it must be fast. The whole output must be one JSON object, with no banner. Unlike the multi-service catalog, all keys are required unless marked optional.

```json
{
  "script": "/path/to/repo/docs_lm/levantar-local.sh",
  "db": "database_local",
  "services": [
    {
      "key": "rest",
      "name": "backend-rest",
      "port": 38080,
      "context": "api",
      "debugPort": 5005,
      "state": "arriba",
      "pid": 4242,
      "errors": 0,
      "log": "/path/to/runtime/instances/rest/logs/catalina.out",
      "accessLog": "/path/to/runtime/instances/rest/logs/access.log",
      "outboundLog": "/path/to/runtime/instances/rest/logs/salientes.jsonl"
    },
    {
      "key": "web",
      "name": "frontend-web",
      "port": 38082,
      "context": "app",
      "debugPort": 5006,
      "state": "parado",
      "pid": null,
      "errors": 0,
      "log": "/path/to/runtime/instances/web/logs/catalina.out",
      "accessLog": "",
      "apunta": { "rest": "", "notif": "https://notifications.example.com/api" }
    }
  ],
  "deps": {
    "oracleHost": "db.example.internal",
    "oraclePort": 1521,
    "mongoHost": "mongo.example.internal",
    "mailSmtp": 1025,
    "mailUI": 8025,
    "proxyPort": 38090,
    "proxyUp": false,
    "requestsLog": "/path/to/runtime/logs/requests.log",
    "mailLog": "/path/to/runtime/logs/mail.log",
    "buildLog": "/path/to/runtime/logs/build.log"
  }
}
```

| Service key | Type | Meaning |
| --- | --- | --- |
| `key` | string | Key passed to the commands. Any value without spaces or commas. |
| `name` | string | Name shown. It must be the Maven module folder, because it is used to find the service's WAR. |
| `role` | string, optional | What the service does, see [Service roles](#service-roles). |
| `port`, `debugPort` | integer | HTTP and JPDA debug ports. |
| `context` | string | Context path without slashes. The app opens `http://localhost:<port>/<context>`. |
| `state` | string | `arriba` (up), `arrancando` (starting), `error` or `parado` (stopped). Any other value counts as stopped. |
| `pid` | integer, optional | Used to read memory and uptime. |
| `errors` | integer | Error count shown in the panel. |
| `log` | string | Server log. The deployed WAR is expected in `webapps/<context>.war`, next to the folder that holds the log. |
| `accessLog` | string | Access log, or an empty string. |
| `outboundLog` | string, optional | [Outgoing calls](#outgoing-http-calls) of the service. |
| `apunta` | object, optional | Addresses it calls, `rest` and `notif`. An empty string means the local service. |

Two more optional keys tell the app where to look, for a stack that does not follow the defaults:

| Key | Type | Meaning | Default |
| --- | --- | --- | --- |
| `dbProfilesDir` | string, optional, at the top level | Absolute path of the folder with the `database_*.properties` profiles, whose `jdbc.url` identifies the database of a WAR | The folder with the most of those files among `src/main/resources` and its direct subfolders, in the root and in each module folder of the main repository |
| `deps.mobileBuildLog` | string, optional | Absolute path of the build log of the mobile backend | `build-movil.log`, next to `buildLog` |

Unknown keys are ignored.

`oracleHost`, `mongoHost` and `mailSmtp` are checked with a TCP connection every 15 seconds. A database that stops answering posts a notice.

### Service roles

The app decides what to show for each service by its role. If `role` is missing or has another value, the key decides, so a launcher that uses these keys needs no `role`:

| `role` | Key with the same meaning | Used for |
| --- | --- | --- |
| `backend` | `rest` | Address of the "Local" destination, "Apunta a" menu |
| `notifications` | `notif` | Address of the "Local" destination, "Apunta a" menu |
| `frontend` | `web` | Colour in the list |
| `jobs` | `tareas` | State, log and restart of the [scheduled tasks](#scheduled-tasks) |
| `mobile` | `movil` | The panel of the mobile repository, the Swagger link and the [device tunnel](#android-devices-pocket) |

A service with neither a known role nor a known key is shown in the main panel, without those extras. Until the first `json` answers, the app offers the keys of this table for "Compilar para…".

### Start and stop

```bash
bash docs_lm/levantar-local.sh levantar rest,web
bash docs_lm/levantar-local.sh levantar rest,web --sin-build
bash docs_lm/levantar-local.sh stop rest,web
```

While `levantar` runs, the badge of each affected service follows the headings the script prints. A heading is a line that contains `== ` followed by one of these words:

| Heading starts with | Badge |
| --- | --- |
| `Compilando` | Building |
| `Deteniendo` | Stopping |
| `Desplegando` | Deploying |
| `Arrancando`, `Esperando despliegues` | Starting |

### Address of a service: `apunta-set`

```bash
bash docs_lm/levantar-local.sh apunta-set web rest https://api.example.com/api --levantar
bash docs_lm/levantar-local.sh apunta-set web rest local
```

The script stores the choice and applies it in the next local build of that service. The app adds `--levantar` when the service is running, so that only that service is rebuilt and redeployed. URLs must start with `http://` or `https://` and contain no spaces or `#`.

### Builds for a destination: `compilar-para`

The app offers this only if the script contains the text `compilar-para)`.

```bash
bash docs_lm/levantar-local.sh compilar-para staging rest,web \
  --rest https://api.staging.example.com/api \
  --notif https://notifications.staging.example.com/api \
  --modo false --db database_test
```

| Argument | Meaning |
| --- | --- |
| First | Destination id, also used as the folder name |
| Second | Services to build |
| `--rest`, `--notif` | Backend and notification addresses. Both are required. |
| `--modo` | Production mode, `true` or `false` |
| `--db` | Database profile, when the destination has one |

The build must not change the local configuration. Its files go to `runtime/compilados/<id>/`, next to the script, with a `manifest.json`. The last line of the output is `RESULT ` followed by the same manifest in one line:

```text
RESULT {"destino":"staging","creado":"2026-01-15T10:30:00","valores":{"rest":"https://api.staging.example.com/api","notif":"https://notifications.staging.example.com/api","modo":false,"db":"database_test"},"wars":[{"svc":"rest","archivo":"backend-rest.war","bytes":1048576,"sha256":"…","contexto":"/api","verificado":{"url.backend":"https://api.staging.example.com/api"}}]}
```

`destino`, `valores` and `wars` are required, and so are `svc` and `archivo` in each WAR. `verificado` holds the values the script read back from the WAR, by config key.

The app decides success by the exit code. It then reads the result with `compilados-json` and inspects each WAR itself to confirm where it points. The `RESULT` line can be parsed by the same code, but today only the tests do so.

| Exit code | Meaning |
| --- | --- |
| 0 | Built and verified |
| 2 | Invalid arguments |
| 3 | The build failed |
| 4 | Verification failed: a WAR does not point where it was asked to |
| 5 | Another build is running |

Codes 3 and 5 also post a notice.

### `compilados-json` and `config-json`

```json
{ "compilados": [ { "destino": "staging", "valores": {}, "wars": [] } ] }
```

Each entry is a manifest as above. If the command gives no valid answer, the app reads the `manifest.json` files on disk.

```json
{ "archivos": [ { "svc": "rest", "archivo": "backend/src/main/resources/app.properties", "claves": { "url.backend": "http://localhost:38080/api" } } ] }
```

`config-json` reports the values the config files hold now, so the app can tell which destination they match.

### Scheduled tasks

`tareas-json` lists the tasks. Each one needs `id` and `active`; `fqn`, `schedule`, `cron`, `fixedRate`, `fixedDelay`, `key`, `scheduled` and `lastRun` are optional. `tareas-set` takes `todas` (all), `ninguna` (none) or a comma-separated list of ids. `tareas-ejecutar <id>` runs one task now. A non-zero exit code is shown as an error, with the last line of the output. See [`StackTaskProvider.swift`](../CentroDeControl/Integrations/Tasks/StackTaskProvider.swift).

### Android devices: `pocket`

When the service with the `mobile` role is up and a connected device has no `adb reverse` rule from its port to `proxyPort`, the app calls `pocket`. The script is expected to start the proxy if needed and to create the rule on every device.

## Outgoing HTTP calls

The "Salientes" tab shows the HTTP calls a service makes. The app reads them from a JSONL file: one JSON object per line, appended when the call ends. The format is decoded in [`Outbound.swift`](../CentroDeControl/Logs/Outbound.swift).

| Key | Type | Meaning |
| --- | --- | --- |
| `v` | integer | Format version, `1` |
| `t` | string, **required** | ISO 8601 time with milliseconds |
| `src` | string | Who wrote it: `node`, `android`, or your own |
| `method` | string, **required** | HTTP method |
| `url` | string, **required** | Full URL |
| `status` | integer or null | Response status; null when there was no response |
| `ms` | integer or null | Duration |
| `reqHeaders`, `resHeaders` | object of strings | Headers, with secrets replaced by `***` |
| `reqBody`, `resBody` | string or null | Body as text |
| `reqBodyBytes`, `resBodyBytes` | integer or null | Real size of the body |
| `error` | string or null | Error code, such as `ECONNREFUSED` |
| `truncated` | boolean | A body was cut |

Lines that do not start with `{` or lack a required key are skipped. A call with an error, without a status or with status 400 or higher is marked as failed.

```json
{"v":1,"t":"2026-01-15T10:30:14.027+00:00","src":"node","method":"POST","url":"https://api.example.com/login","status":200,"ms":156,"reqHeaders":{"content-type":"application/json"},"reqBody":"{\"user\":\"alice\",\"password\":\"***\"}","reqBodyBytes":38,"resHeaders":{},"resBody":"{\"ok\":true}","resBodyBytes":11,"error":null,"truncated":false}
```

There are three sources:

- **Node web apps.** The app loads [`outbound-hook.cjs`](../CentroDeControl/Resources/outbound-hook.cjs) through `NODE_OPTIONS=--require`, and passes the file in `CENTRODECONTROL_OUTBOUND_LOG`. The hook records `http`, `https` and `fetch`.
- **Android apps.** The records are rebuilt from the logcat lines of OkHttp's `HttpLoggingInterceptor`.
- **Full-stack launcher services.** The launcher writes the file named in `outboundLog`.

The hook masks these values in the log only, never in the real call: the headers `Authorization`, `Cookie`, `Set-Cookie`, `X-Api-Key` and `Proxy-Authorization`, and JSON or form fields whose name looks like a password, token or secret. It does not mask URLs, so a secret in a query string is written to the log. It keeps up to 200,000 bytes per body, writes binary bodies as `[binario N bytes · type]` and streamed request bodies of `fetch` as `[stream]`.

A launcher that writes its own file must do its own masking. Android records are not masked either: they show what the app itself printed.
