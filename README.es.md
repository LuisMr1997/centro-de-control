<p align="center">
  <img src="docs/images/logo.png" alt="Icono de la app Centro de Control" width="128" height="128">
</p>

<h1 align="center">Centro de Control</h1>

<p align="center"><strong>Una sola ventana nativa de macOS para encontrar, preparar, ejecutar y vigilar todos los proyectos que desarrollas en local.</strong></p>

<p align="center">
  <a href="https://github.com/LuisMr1997/centro-de-control/releases/latest"><img alt="Última versión" src="https://img.shields.io/github/v/release/LuisMr1997/centro-de-control?label=descargar"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="Licencia MIT" src="https://img.shields.io/badge/licencia-MIT-blue"></a>
</p>

[English](README.md) · [Documentación](#documentación) · [Contribuir](CONTRIBUTING.md) · [Seguridad](SECURITY.md) · [Cambios](CHANGELOG.md) · [Licencia MIT](LICENSE)

![macOS 15.0+](https://img.shields.io/badge/macOS-15.0%2B-blue) ![Swift 6.0](https://img.shields.io/badge/Swift-6.0-orange) ![Licencia: MIT](https://img.shields.io/badge/licencia-MIT-green)

Centro de Control recorre las carpetas donde guardas tus repositorios, averigua qué puede ejecutar cada uno, instala lo que falta cuando se lo pides, lo levanta y muestra su log, sus puertos, su memoria y sus errores en un solo lugar. Es una app SwiftUI sin dependencias de paquetes Swift.

> El proyecto de Xcode y el esquema se llaman `CentroDeControl`, y el módulo de Swift, `Centro_de_Control`. La app compilada es `Centro de Control.app` y su nombre visible es «Centro de Control de Desarrollo».

## Contenido

- [Para quién es](#para-quién-es)
- [Capturas](#capturas)
- [Recorrido por las funciones](#recorrido-por-las-funciones)
- [Requisitos](#requisitos)
- [Compilar desde el código](#compilar-desde-el-código)
- [Primer arranque](#primer-arranque)
- [Uso](#uso)
- [Ajustes](#ajustes)
- [Tecnologías compatibles](#tecnologías-compatibles)
- [Diagnósticos por línea de comandos](#diagnósticos-por-línea-de-comandos)
- [Ejecutar las pruebas](#ejecutar-las-pruebas)
- [Idiomas](#idiomas)
- [Archivos, privacidad y seguridad](#archivos-privacidad-y-seguridad)
- [Estructura del proyecto](#estructura-del-proyecto)
- [Documentación](#documentación)
- [Contribuir](#contribuir)
- [Licencia](#licencia)

## Para quién es

Te resulta útil si:

- trabajas en muchos repositorios a la vez, para uno o varios clientes o equipos;
- mezclas tecnologías (Node, Python, Java, PHP, Go, Android, Docker Compose y otras) y no quieres recordar cada comando de arranque;
- quieres clonar un repositorio y ponerlo en marcha sin leer antes sus notas de instalación;
- necesitas saber qué está corriendo en tu Mac, en qué puerto y cuánta memoria consume;
- abres proyectos en una terminal junto con un agente de programación.

Es una herramienta de desarrollo local. No despliega en servidores ni sustituye a tu editor.

## Capturas

Capturas tomadas sobre un ambiente demo de repositorios públicos.

**Ventana principal**: ambientes, proyectos y el log con colores de un proyecto en ejecución, con el JSON formateado y las llamadas HTTP resaltadas.

![Ventana principal con ambientes, proyectos y un log en vivo](docs/images/screens/main-window.png)

**Ventana de preparación** de un proyecto recién clonado: lo que necesita en esta Mac y los comandos exactos que ejecutará.

![Ventana de preparación de un proyecto Next.js recién clonado](docs/images/screens/setup-sheet.png)

**Llamadas HTTP salientes** de un proyecto, con cabeceras y cuerpos de la petición y la respuesta.

![Tabla de llamadas salientes con una petición POST seleccionada](docs/images/screens/outgoing-calls.png)

**Destinos**: a qué endpoints apunta cada archivo de entorno, por destino.

![Configuración de destinos con Local, Pruebas y Producción](docs/images/screens/destinations.png)

**Botón de terminal**: abre el proyecto en tu terminal, libre o con un agente de programación.

![Menú de terminal con los agentes detectados](docs/images/screens/agent-picker.png)

**Paleta de comandos** (⌘K): salta a cualquier proyecto o acción.

![Paleta de comandos filtrando proyectos](docs/images/screens/command-palette.png)

## Recorrido por las funciones

Los textos de la interfaz se citan como aparecen en español.

### Ambientes

Un *ambiente* es una carpeta que agrupa proyectos. Cada subcarpeta de tu carpeta de ambientes es uno, así que `~/Developer/client-a` y `~/Developer/personal` son dos ambientes. También puedes agregar carpetas extra, y cada una cuenta como un ambiente completo.

- El selector de la parte superior de la barra lateral muestra cada ambiente con su número de proyectos, cuántos están en ejecución y sus notificaciones sin leer. También puedes ver todos los ambientes juntos.
- **Nuevo ambiente…** crea la carpeta y la selecciona. El nombre se convierte a mayúsculas.
- La barra lateral agrupa los proyectos en ejecución, fijados, recientes y los demás, con buscador. Muestra la tecnología principal, la rama y la última actividad de cada proyecto.
- Los repositorios nuevos aparecen solos: la app vuelve a buscar cada 20 segundos.

### Detección de proyectos

El escáner busca repositorios Git hasta tres niveles dentro de cada ambiente y lee sus archivos. Reconoce:

- apps web con `package.json`, y apps Expo y React Native;
- apps Android nativas con Gradle;
- archivos de Docker Compose;
- scripts `run*.sh` y `start*.sh` en la raíz del repositorio;
- scripts de arranque del repositorio que cumplen el [contrato de launcher](docs/launcher-contract.md), incluidos los de varios servicios;
- todo lo demás, mediante un catálogo de [34 recetas JSON](docs/recipes.md).

Un monorepo puede ofrecer varias partes ejecutables, y eliges entre ellas en la vista del proyecto. El orden y las reglas exactas están en [docs/project-detection.md](docs/project-detection.md).

### Levantar, detener y estado en vivo

- **Levantar**, **Reiniciar** y **Detener** actúan sobre el comando propio del proyecto. Si tiene varios scripts, eliges uno.
- Cada proceso usa el entorno de ejecución correcto solo para ese proyecto. En Node, la app usa la versión que pide el proyecto y muestra por qué la eligió.
- El estado sale de los procesos reales y se actualiza cada pocos segundos: detenido, corriendo con su PID y sus puertos pulsables, o corriendo fuera de la app. También detecta un servidor de desarrollo que levantaste en una terminal.
- Antes de levantar, una comprobación busca dependencias, entornos de ejecución, herramientas o archivos env que falten. Si falta algo, se abre la ventana de preparación en lugar de arrancar un proceso que fallaría.
- Cuando un proceso termina solo, el panel muestra su código de salida y la causa probable, y **Ver salida del fallo** abre su última salida.
- Los procesos siguen corriendo después de cerrar la app.

### Preparación con un clic

La ventana de preparación se abre cuando aparece un repositorio nuevo o cuando eliges **Preparar…**. Muestra lo que el proyecto necesita en esta Mac, por ejemplo:

- una versión de Node, un lenguaje o un JDK;
- gestores de paquetes y herramientas de compilación;
- las dependencias del proyecto;
- archivos `.env` creados a partir de sus plantillas, preguntando solo los valores que no puede deducir;
- Docker o el SDK de Android.

Puedes revisar antes los comandos exactos. **Instalar y levantar** ejecuta en orden los pasos pendientes y después levanta el proyecto. Si falla un paso obligatorio, se detiene ahí y puedes reintentar desde ese punto.

### Logs legibles

Un único renderizador normaliza la salida de servidores web, apps JVM, Metro, logcat, Maven, Gradle y Compose:

- colores distintos para hora, nivel, método HTTP, estado, URL y logger;
- cuerpos JSON en vertical;
- trazas de framework plegadas, para que destaquen las líneas de tu código;
- filtro de líneas, modo de solo errores, búsqueda (⌘F) y URL y puertos de `localhost` pulsables;
- modos **Legible** y **Crudo**.

### Avisos de bloqueo

La campana de la barra de herramientas reúne lo que te impide avanzar: un puerto ocupado, un error de compilación, una dependencia que falta, un cierre inesperado, un servicio que no arrancó o una acción fallida. Los errores repetidos se agrupan con un contador. Al pulsar un aviso vas a su proyecto.

Estos avisos viven dentro de la app. No envía notificaciones de macOS.

### Terminales

Abre cualquier proyecto en Warp, Ghostty, iTerm2, kitty, WezTerm, Alacritty, Hyper, Tabby o Terminal. Solo se ofrecen las terminales instaladas.

- Warp e iTerm2 abren una pestaña, y WezTerm la agrega cuando ya está abierto.
- Ghostty divide la terminal activa. Las versiones sin la compatibilidad de AppleScript necesaria abren una ventana.
- Hyper y Tabby solo abren la carpeta: la app no puede iniciar en ellas un agente de programación.

### Editores

Abre un proyecto en un editor instalado, como Visual Studio Code, Cursor, Windsurf, Zed, Sublime Text, Nova, Xcode, Android Studio y varios IDE de JetBrains. En modo automático, los proyectos de Xcode y de Swift Package prefieren Xcode, y los de Android nativo prefieren Android Studio.

### Agentes de programación

El botón de terminal puede abrir un proyecto con un agente de programación ya iniciado. La app detecta 17 agentes de línea de comandos a través de tu shell de inicio de sesión: Claude Code, OpenCode, Hermes, Codex, Gemini CLI, Cursor Agent, Amp, Goose, Aider, Qwen Code, Crush, Factory Droid, Kiro, GitHub Copilot CLI, Cline, Kilo Code y Gentle Shell.

Los alias de tu shell que envuelven a un agente, por ejemplo un perfil de trabajo y otro personal, aparecen como entradas propias.

### Uso de los agentes

El botón **Uso IA** de la barra de herramientas muestra cuánto has gastado de los límites de cada cuenta compatible, cuándo se reinician y si tu ritmo alcanza. Los datos vienen de la herramienta de línea de comandos [CodexBar](https://github.com/steipete/CodexBar).

Si falta CodexBar, **Instalar CodexBar** descarga su versión desde GitHub, comprueba su SHA-256 y la guarda en la carpeta de soporte de la app. Los agentes sin un proveedor de uso compatible no aparecen aquí.

### Destinos

Un *destino* es un conjunto de valores con nombre que dice a dónde apunta un proyecto: su API, su base de datos, su servidor de desarrollo y similares. La app lee los archivos de configuración del proyecto, propone destinos como local, pruebas y producción, y te pide confirmarlos antes de escribir o compilar nada para un destino.

- **Apunta a** muestra el destino que coincide con la configuración actual.
- En los proyectos que se configuran con archivos, al elegir un destino se escriben las claves correspondientes, después de confirmar, y se conservan los comentarios y el formato. Se pueden reescribir archivos de propiedades, `.env`, YAML y `pom.xml`. Los archivos JSON se leen, pero no se modifican.
- En las apps Android nativas, los valores se pasan a Gradle como opciones `-P` y `gradle.properties` no cambia.
- **Compilar para…** compila para un destino y comprueba a dónde apunta de verdad el resultado, cuando este contiene claves que se pueden comparar.
- Las credenciales de base de datos se guardan en el llavero de macOS, no en el archivo de destinos.

### Compilados

La vista **Compilados** muestra los WAR, EAR, JAR, APK, AAB, bundles web y resultados declarados por recetas de un proyecto. En los formatos Java, Android y web mira dentro y muestra a dónde apuntan, además de datos como la versión, el paquete o la ruta de contexto. Las credenciales que encuentra en las URL se ocultan.

### Tareas programadas

La vista **Tareas programadas** muestra los métodos `@Scheduled` de Spring y los `@Cron` de NestJS con un horario legible. Salen de leer el código, así que son de solo lectura. Un launcher de repositorio que ofrece sus propias tareas también puede permitirte activarlas y ejecutar una al momento.

### Llamadas HTTP salientes

La pestaña **Salientes** responde a «¿a quién llama mi app?». Cada fila tiene la hora, el método, el estado, la duración y la URL completa. Al seleccionarla ves las cabeceras y los cuerpos de la petición y la respuesta, y puedes copiarla como cURL.

- **Proyectos web de Node:** se carga un pequeño hook cuando levantas el proyecto desde la app. Registra las llamadas `http`, `https` y `fetch`.
- **Android:** las llamadas se leen de la salida de `HttpLoggingInterceptor` de OkHttp en logcat, así que el proyecto debe usarlo.
- **Los launchers de repositorio** pueden aportar sus propios registros.

El hook de Node oculta las cabeceras y los campos secretos habituales, pero los cuerpos aún pueden contener datos sensibles.

### Dispositivos y emuladores Android

- Elige un dispositivo conectado o un emulador; la elección se recuerda por proyecto.
- Compila, instala, abre y detén apps, con el logcat de la app en ese dispositivo.
- Si el emulador elegido muestra la app de otro proyecto, Centro de Control busca un emulador libre o arranca un AVD disponible. Si no hay ninguno libre, te avisa y usa el elegido.
- Consulta a qué destino apunta una app nativa instalada y si el dispositivo alcanza ese servidor.
- En Expo y React Native, levanta Metro y abre la app Android desde el mismo panel.

### Docker Compose

Levanta, reinicia y detén un stack, y sigue los logs de todos sus contenedores. **Detener** en el panel del proyecto ejecuta `docker compose down`, que elimina los contenedores y conserva los volúmenes. El selector de detención de la barra de herramientas ejecuta `docker compose stop`, que conserva los contenedores.

### Mule 3

Los proyectos Mule 3 se detectan por su archivo de proyecto de Studio y su POM. La preparación puede descargar la versión correspondiente de Mule Community, comprobarla con el SHA-1 del repositorio y usar un Mule home separado para cada proyecto. El panel espera el resultado del despliegue, no solo a que exista el proceso.

### Paleta de comandos

Pulsa ⌘K para ir a un proyecto, prepararlo, compilarlo para un destino, mostrarlo en Finder o fijarlo. La búsqueda ignora los acentos y acepta varias palabras.

### Barra de menús

El icono de la barra de menús indica si hay algo corriendo, muestra los proyectos en ejecución y recientes, y abre la ventana principal.

### Memoria, CPU y selector de detención

La barra de herramientas muestra la RAM y la CPU que usa el ambiente seleccionado, con el detalle por proyecto. No cuenta los contenedores de Docker ni las apps de los dispositivos.

**Detener** te deja elegir qué proyectos en ejecución detener, o todos, y pide confirmación. También detiene los procesos que levantaste desde otra terminal.

## Requisitos

Para compilar:

- macOS 15.0 o posterior;
- Xcode 26 o posterior. El proyecto usa el modo de lenguaje Swift 6.

Para ejecutar la app no hace falta nada más. **Homebrew no es necesario.** La app usa estas herramientas cuando un proyecto las necesita:

| Herramienta | Para qué se usa | Si falta |
| --- | --- | --- |
| Git | Clonar tus repositorios | Instala las Command Line Tools de Xcode |
| [mise](https://mise.run) | Lenguajes y herramientas de compilación | La preparación puede instalarlo con su instalador oficial |
| nvm | Versiones de Node, si ya lo usas | La preparación instala Node con mise |
| npm, yarn, pnpm o bun | Dependencias y scripts de Node | npm viene con Node; la preparación puede instalar yarn o pnpm |
| JDK, Maven, Gradle | Proyectos JVM y Android | La preparación puede instalarlos con mise |
| SDK de Android (`adb`, emulador) | Dispositivos y compilaciones Android | Instala Android Studio |
| Docker Desktop | Stacks de Compose | Instálalo tú; la preparación puede abrirlo |
| CLI de CodexBar | Uso de los agentes | Un clic en el panel de uso |

## Descarga

1. Descarga `Centro-de-Control-<versión>.zip` de la [última versión](https://github.com/LuisMr1997/centro-de-control/releases/latest) y compruébalo con el archivo `.sha256` que se publica junto a él (`shasum -a 256 -c <archivo>.sha256`).
2. Descomprímelo y mueve **Centro de Control.app** a `/Applications` (o a `~/Applications`).
3. Ábrela una vez. La app no está notarizada con un Developer ID de Apple, así que macOS bloquea el primer arranque. Abre **Ajustes del Sistema › Privacidad y seguridad**, baja hasta el aviso sobre Centro de Control y elige **Abrir igualmente**. En macOS 15, clic derecho › Abrir ya no evita este paso.

   Desde una terminal puedes quitar la cuarentena de la descarga: `xattr -dr com.apple.quarantine "/Applications/Centro de Control.app"`.

La versión publicada se compila desde el commit etiquetado; si lo prefieres, compílala tú como se explica a continuación.

## Compilar desde el código

### 1. Obtén el código

```bash
git clone https://github.com/LuisMr1997/centro-de-control.git
cd centro-de-control
open CentroDeControl.xcodeproj
```

### 2. Elige una identidad de firma

El proyecto firma con un certificado local llamado `ERPControl Local`. **Ese certificado no viene en un clon nuevo**, así que la compilación falla hasta que hagas una de estas dos cosas.

**Opción A: «Sign to Run Locally» (la más rápida).** En Xcode, selecciona el proyecto, abre **Signing & Capabilities** y pon el certificado de firma en **Sign to Run Locally** en los dos targets, `CentroDeControl` y `CentroDeControlTests`. No incluyas ese cambio en un commit.

**Opción B: crea tu propio certificado `ERPControl Local` (la mejor para desarrollar con frecuencia).**

1. Abre **Acceso a Llaveros**.
2. Elige **Acceso a Llaveros › Asistente para Certificados › Crear un certificado…**.
3. Llámalo exactamente `ERPControl Local`, con tipo de identidad **Raíz autofirmada** y tipo de certificado **Firma de código**.
4. Comprueba que este comando lo muestra:

   ```bash
   security find-identity -v -p codesigning
   ```

   Si no aparece, abre el certificado en Acceso a Llaveros y márcalo como de confianza para firmar código.

**Por qué importa:** macOS asocia los permisos de privacidad, como el acceso a Documentos, a la firma de la app. Con «Sign to Run Locally» esa firma cambia al recompilar la app, así que macOS puede volver a preguntar. Un certificado estable permite que los permisos sobrevivan a cada compilación.

### 3. Compila y ejecuta

En Xcode, selecciona el esquema `CentroDeControl` y pulsa ⌘R. Desde una terminal:

```bash
xcodebuild -scheme CentroDeControl -configuration Release -derivedDataPath build build
open "build/Build/Products/Release/Centro de Control.app"
```

Para usar «Sign to Run Locally» sin editar el proyecto, agrega `CODE_SIGN_IDENTITY=-` al comando `xcodebuild`.

Después puedes mover `Centro de Control.app` a `/Applications`.

## Primer arranque

1. **Aviso de privacidad.** En una instalación nueva la app busca tu carpeta de proyectos, y algunos de los lugares habituales están dentro de Documentos, así que macOS puede preguntar si puede acceder a esa carpeta. También pregunta si eliges una carpeta dentro de Escritorio o Descargas. Elige **Permitir** si guardas proyectos ahí; si no, la app no los encontrará. Puedes cambiarlo después en **Ajustes del Sistema › Privacidad y seguridad › Archivos y carpetas**.
2. **Carpeta de ambientes.** En una instalación nueva la app revisa las carpetas de código habituales, como `~/Developer`, `~/Projects`, `~/Code` o `~/Documents/GitHub`, y elige la que tiene más repositorios Git. Si ninguna tiene, usa `~/Developer`; si esa carpeta no existe, se crea con tu primer **Nuevo ambiente…**. No se agregan carpetas extra, y las instalaciones existentes conservan sus carpetas. Para usar otra, abre **Ajustes** (⌘,), elige **Cambiar…** en **Ambientes** y después **Guardar y buscar**.
3. **Organización.** Pon los repositorios dentro de una carpeta de ambiente:

   ```text
   ~/Developer
   ├── client-a          ← ambiente
   │   ├── web-shop      ← repositorio Git
   │   └── api
   └── personal          ← ambiente
       └── blog
   ```

4. **Los repositorios que ya existen** en la primera búsqueda solo se muestran en la lista. La ventana de preparación se abre sola con los que aparezcan después.
5. **Permiso de automatización.** macOS puede pedirte permiso para controlar Ghostty o iTerm2 la primera vez que abras un proyecto en ellos.

### Actualizar desde una compilación llamada ERPControl

Las compilaciones anteriores se identificaban como `com.luismarin.ERPControl`. Cierra la compilación anterior antes de abrir la nueva: un ajuste que cambies en la anterior después del primer arranque de la nueva no se trae. El primer arranque de una compilación más reciente trae tus ajustes, logs, copias de dispositivos, cachés y credenciales de destinos. Los proyectos que inició la compilación anterior siguen en ejecución y se reconocen. Para macOS la nueva compilación es otra app, así que:

- Vuelve a pedir, una sola vez, acceso a Documentos y a cualquier otra carpeta protegida que uses.
- Puede pedir acceso al Llavero, una vez por cada usuario o contraseña guardados. Elige **Permitir**. Si lo rechazas, el elemento anterior se conserva y la app vuelve a preguntar en el siguiente arranque.

Los ajustes y los elementos del Llavero anteriores no se borran. Las carpetas de logs y de copias de dispositivos se mueven y las rutas anteriores quedan como enlaces a las nuevas; en la carpeta de cachés solo se mueven así las carpetas propias de la app, `corpus` e `installed-apks`, y la caché de URL del sistema se queda donde estaba.

## Uso

1. Elige un ambiente y selecciona un proyecto en la barra lateral.
2. Pulsa **Levantar**. Si falta algo, revisa la ventana de preparación y pulsa **Instalar y levantar**.
3. Sigue el log y pulsa el puerto para abrir la app en tu navegador.
4. Usa los botones de terminal y editor para trabajar en él. Sus flechas muestran todas las opciones instaladas.
5. Detenlo desde su panel, o detén varios proyectos con **Detener** en la barra de herramientas.

| Atajo | Acción |
| --- | --- |
| ⌘K | Ir a un proyecto o acción |
| ⌘R | Levantar el proyecto visible (paneles web, de script y de receta) |
| ⌘F | Buscar en el log |
| ⌘, | Ajustes |

## Ajustes

| Sección | Qué puedes cambiar |
| --- | --- |
| Ambientes | La carpeta de ambientes |
| Ambientes extra | Carpetas adicionales, cada una un ambiente completo. **Detectar** repite la búsqueda de la carpeta de ambientes y quita las carpetas extra, y **Guardar y buscar** aplica los cambios de las dos secciones |
| Terminal | Terminal predeterminada, editor y agente que abre el botón de terminal |
| Recetas de proyectos | Abrir la carpeta de recetas, ver las incluidas, recargar y ver los archivos no válidos o sin revisar |
| ERP local (última sección) | Ruta del launcher de repositorio `levantar-local.sh`; normalmente la encuentra el escáner |

## Tecnologías compatibles

| Área | Proyectos reconocidos |
| --- | --- |
| JavaScript web y móvil | Un `package.json` con un script `dev`, `start`, `serve` o `develop`, o uno que empiece por `dev` o `start`; Expo; React Native |
| Android | Apps nativas con Gradle |
| Python | Django, FastAPI, Flask, Streamlit, Python genérico |
| JVM | Spring Boot (Maven y Gradle, incluidos módulos), Maven, Gradle, Mule 3 |
| PHP | Laravel, Symfony, PHP genérico |
| Ruby | Rails, Jekyll, Rack |
| Otros lenguajes | Go, Rust, .NET, Deno, Elixir y Phoenix, Dart y Flutter, paquetes Swift |
| Xcode | Proyectos y espacios de trabajo, que se abren en Xcode |
| Sitios y ejecutores de tareas | Hugo, sitios estáticos, Procfile, just, Task, Makefile |
| Contenedores | Docker Compose |

Las recetas son JSON. Puedes agregar las tuyas, o reemplazar una incluida, poniendo un archivo `.json` en `~/Library/Application Support/Centro de Control/recipes`. La app te pide revisar una receta externa antes de ejecutar cualquiera de sus comandos, y otra vez cada vez que cambia. Consulta [docs/recipes.md](docs/recipes.md).

## Diagnósticos por línea de comandos

El binario de la app acepta opciones que imprimen lo que detecta, sin abrir la ventana:

```bash
APP="build/Build/Products/Release/Centro de Control.app/Contents/MacOS/Centro de Control"

"$APP" --selftest                        # ambientes, proyectos, procesos, agentes y dispositivos
"$APP" --paths-check                     # SDK de Android, JDK, editores y herramientas de esta Mac
"$APP" --readiness-scan /ruta/al/repo    # qué se ejecutaría y qué falta
"$APP" --artifacts-scan /ruta/al/repo    # compilados y a dónde apuntan
"$APP" --destinos-scan /ruta/al/repo     # claves de configuración y destinos detectados
"$APP" --tasks-scan /ruta/al/repo        # tareas programadas
```

No todas las opciones son de solo lectura: `--setup-run <repo>` instala lo que el proyecto necesita, y `--selftest <proyecto>` puede levantar y detener un proyecto. La salida está casi toda en español y puede incluir rutas locales y valores de configuración, así que revísala antes de compartirla. La lista completa está en [docs/diagnostics.md](docs/diagnostics.md).

## Ejecutar las pruebas

```bash
xcodebuild -scheme CentroDeControl test
```

La suite tiene más de 400 pruebas escritas con Swift Testing. La app hace de anfitriona de las pruebas, pero no abre ninguna ventana ni aparece en el Dock. El requisito de firma anterior también se aplica aquí. Consulta [docs/testing.md](docs/testing.md).

## Idiomas

El español es el idioma de origen, y la traducción al inglés está en `CentroDeControl/Resources/Localizable.xcstrings`. La app sigue el idioma de macOS. Para elegir uno solo para esta app, usa **Ajustes del Sistema › General › Idioma y región › Aplicaciones**. Los nombres definidos en las recetas y la salida de los diagnósticos no se traducen.

## Archivos, privacidad y seguridad

La app **no usa el sandbox de macOS**, porque tiene que ejecutar los comandos de tus proyectos, inspeccionar procesos y leer tus repositorios. Todo lo que inicia tiene los permisos de tu usuario. Lee [SECURITY.md](SECURITY.md) antes de usarla con repositorios en los que no confías; en particular, el escaneo puede ejecutar el comando `json` de un script de arranque.

No hay código de telemetría. El acceso a la red viene de las herramientas que usas a través de la app (instaladores, gestores de paquetes, CodexBar, tus propios proyectos) y de sus comprobaciones de conexión.

| Ubicación | Contenido |
| --- | --- |
| `~/Library/Application Support/Centro de Control` | Recetas propias, destinos, compilados copiados, herramientas descargadas y versiones de Mule |
| `~/Library/Application Support/CentroDeControl/device-backups` | Datos de apps Android guardados antes de reemplazar una app firmada con otra llave |
| `~/Library/Logs/CentroDeControl` | Salida de los procesos y llamadas HTTP registradas |
| `~/Library/Caches/com.luismarin.CentroDeControl` | Copias de APK instalados y corpus de detección |
| Llavero de macOS | Credenciales de los destinos |
| Preferencias de usuario de macOS | Ajustes, proyectos fijados y conocidos |

La app también escribe en tus repositorios cuando se lo pides: archivos `.env`, dependencias, compilados y valores de los destinos. Los valores que escribes para un archivo `.env` se guardan ahí como texto sin cifrar.

## Estructura del proyecto

```text
CentroDeControl/
├── App/               Punto de entrada, escenas y barra de menús
├── Workspace/         Estado compartido y acciones
├── Domain/            Modelos principales
├── Discovery/         Escáner de proyectos, entornos de ejecución y motor de recetas
├── Processes/         Arranque, estado, métricas y utilidades de shell
├── Setup/             Plan de preparación, archivos .env y su ventana
├── Logs/              Presentación de logs, avisos y registros HTTP
├── Integrations/      Terminales, editores, agentes, Android, Compose, launchers y otras
├── Features/          Vistas SwiftUI
├── Diagnostics/       Diagnósticos por línea de comandos
├── Shared/            Utilidades pequeñas
└── Resources/         Recetas, catálogo de textos, recursos y hook de Node
CentroDeControlTests/  Suites de Swift Testing
tools/                 Generador del icono y pruebas del hook de Node
```

## Documentación

Estas guías están en inglés:

- [Arquitectura](docs/architecture.md)
- [Detección de proyectos](docs/project-detection.md)
- [Catálogo de recetas](docs/recipes.md)
- [Contrato de launcher](docs/launcher-contract.md)
- [Diagnósticos por línea de comandos](docs/diagnostics.md)
- [Pruebas](docs/testing.md)

## Contribuir

Los issues y los pull requests son bienvenidos. Empieza por [CONTRIBUTING.md](CONTRIBUTING.md) y sigue el [Código de conducta](CODE_OF_CONDUCT.md). Informa de las vulnerabilidades en privado, como explica [SECURITY.md](SECURITY.md). Estos tres documentos están en inglés.

## Licencia

[MIT](LICENSE) © 2026 Luis Marín
