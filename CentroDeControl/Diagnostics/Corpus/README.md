# Corpus de detección de destinos (S29c)

`--corpus-check` pasa la detección de destinos por repos públicos reales, fijados por commit, y la compara con lo
que una persona leyó en sus archivos de configuración. Sirve para medir cada cambio de detección antes de soltarlo.

```
"Centro de Control.app/Contents/MacOS/Centro de Control" --corpus-check [--offline] [--only id,id] [--dump] [--corpus archivo] [--cache dir]
```

- Descarga cada repo una vez (`git fetch --depth 1 --filter=blob:none` del commit fijado; sparse si hay `subdir`) en
  `~/Library/Caches/com.luismarin.CentroDeControl/corpus/<id>`. Nunca compila, instala ni ejecuta nada del repo (hooks y LFS
  desactivados). `--offline` usa solo la caché (lo que falte cuenta como fallo).
- Imprime `PASS|FAIL <id>` con cada diferencia, un resumen por stack (claves acertadas/esperadas, archivos de entorno,
  precisión) y `RESULT n/N PASS`. Sale con 0 solo si todos pasan.
- `--dump` imprime lo detectado en cada repo (útil para escribir o revisar expectativas).
- La detección entra por UNA función: `CorpusAdapter.detect(root:)` en `CorpusCheck.swift`. Si cambia el modelo de
  detección, se cambia solo ese cuerpo.

## Cómo añadir un repo

1. Elegir un repo público, conocido y estable, que tenga archivos de configuración reales (un `.env.example` vale como
   forma cuando el real está en `.gitignore`).
2. Fijar el commit: `gh api repos/<owner>/<repo>/commits/HEAD --jq .sha` (sha completo, nunca una rama).
3. Leer sus archivos de configuración a mano (no ejecutar el detector para escribir lo esperado) y añadir la entrada:

```json
{
  "id": "nombre-corto",
  "repo": "https://github.com/owner/repo",
  "commit": "<sha completo>",
  "subdir": "carpeta/del/proyecto",           // opcional: raíz de la detección (y sparse checkout)
  "stack": "Next.js several .env",             // agrupa el resumen
  "materialize": [{"from": ".env.example", "to": ".env"}],   // opcional: plantilla -> nombre real (como el README del repo)
  "extraKeys": "report",                       // opcional: por defecto "fail"
  "notes": "qué archivos se leyeron y por qué",
  "expected": {
    "services": [{"name": "postgres", "keys": [".env:DB_HOST", ".env:DB_PORT"]}],
    "environments": [{"name": "Local", "files": [".env"]}],
    "unboundKeysAllowed": [".env:SECRET_*", "docker-compose*.yml:*"]
  }
}
```

4. Ejecutar `--corpus-check --only nombre-corto --dump` y revisar las diferencias: si la expectativa está mal (no la
   detección), corregirla citando el archivo en `notes`.

## Cómo se escriben las expectativas

- **Claves** `archivo:CLAVE`, relativas a la raíz de detección. Archivo sin distinguir mayúsculas; en la clave da igual
  escribir el anidamiento con `.`, `:` o `__` (YAML/JSON se aplanan con `.`: `spring.datasource.url`,
  `ConnectionStrings.CatalogConnection`).
- **Servicios** = lo que S29a llama servicio: un destino distinto (base de datos, Redis, el API propio, Supabase,
  Firebase, el front web por `FRONTEND_URL`/`CORS_ORIGIN`…). Las claves de un servicio incluyen sus credenciales y la
  misma clave en cada archivo de entorno. El NOMBRE es solo informativo: se compara la AGRUPACIÓN. Un servicio pasa si
  todas sus claves están ligadas, todas en el mismo servicio detectado, y ese servicio no contiene claves de otro
  servicio esperado.
- **`unboundKeysAllowed`**: globs (`*`, `?`) de claves que pueden quedar sin ligar o ligadas a cualquier servicio sin
  penalizar: valores vacíos, `null` o de ejemplo (`<your-project>`), secretos que no son un destino (JWT, APP_KEY),
  interruptores (`NODE_ENV`, `APP_DEBUG`), el puerto propio, y casos discutibles (se dice por qué en `notes`). Sin `:`
  el glob es de archivo (cualquier clave).
- **Claves extra**: una clave ligada que no está en ningún servicio ni en `unboundKeysAllowed` es un falso positivo;
  falla el repo salvo `"extraKeys": "report"` (repos grandes donde solo se exigen los servicios más claros).
- **Entornos**: S29a nombra `.env/.env.local/.env.development/dev` → `Local`, `staging/test/qa/stg` → `Pruebas`,
  `production/prod/prd` → `Producción`; otros perfiles (`mysql`, `Docker`, `PostgreSQL`) conservan su nombre. Se
  comparan por nombre (sin acentos/mayúsculas, «Local 2» = «Local») y los archivos de un mismo nombre se juntan. Un
  entorno pasa si existe y tiene todos sus archivos; falla si un archivo esperado aparece en OTRO entorno. Archivos
  que nadie listó (p. ej. un `application.yml` base) se toleran.
- Solo se espera un entorno para archivos que guardan valores de algún servicio esperado. `environments: []` = no se
  exige ninguno.
- **Controles negativos** (`services: []`): repos donde los archivos no tienen ningún destino; cualquier clave ligada
  es un falso positivo.
