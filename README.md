<img src="Resources/AppIcon-preview.png" width="128" alt="Ícono de CClaude">

# CClaude

App para macOS que permite usar varias cuentas de Claude a la vez. Cada perfil es un Claude independiente, con su propia sesión, sus propios datos y un ícono de otro color.

Proyecto personal no oficial, sin relación con Anthropic.

## Qué hace

- Crea perfiles que se abren como apps separadas ("Claude Trabajo", "Claude Personal") desde Spotlight, Launchpad o el Dock.
- Separa también la configuración de Claude Code de cada perfil.
- No modifica tu Claude original.
- Actualiza los perfiles cuando se actualiza el Claude original, y avisa si hay una versión nueva que instalar ahí.
- Opcionalmente, corrige en segundo plano los perfiles que macOS o el actualizador abran con la cuenta equivocada.

## Requisitos

- macOS 14 o posterior.
- Claude instalado en `/Applications/Claude.app`.
- Swift 5.9 o posterior para compilar (viene con Xcode 15 o sus herramientas de línea de comandos).

## Instalación

```bash
git clone https://github.com/gabriel3312cl/cclaude.git
cd cclaude
./build.sh install
```

Esto compila la app y la copia a `/Applications/CClaude.app`, reemplazando la versión anterior si existe. Debe quedar en esa ruta, porque ahí la buscan los lanzadores y el vigilante.

Para compilar sin instalar, ejecuta `./build.sh`. El resultado queda en `build/CClaude.app`.

## Uso

1. Abre CClaude y elige **Nuevo perfil**.
2. Escribe un nombre y elige el color del ícono.
3. Abre el perfil e inicia sesión con la cuenta que quieras.

Después puedes abrirlo directamente desde su lanzador, en `~/Applications`.

La casilla **Corregir perfiles automáticamente** activa el vigilante. También se puede controlar desde la terminal:

```bash
/Applications/CClaude.app/Contents/MacOS/CClaude --watcher on
/Applications/CClaude.app/Contents/MacOS/CClaude --watcher off
```

## Cómo funciona

Cada perfil usa una copia de `Claude.app`, que en APFS es un clon y casi no ocupa espacio extra. CClaude la abre con `--user-data-dir` y `CLAUDE_CONFIG_DIR` apuntando a las carpetas del perfil. El contenido del clon no se altera, para que su firma siga siendo válida.

El clon comparte identificador con el Claude original, así que su actualizador podría reemplazarlo y reabrirlo con la otra cuenta. Para evitarlo, CClaude bloquea la carpeta del perfil y vuelve a clonar el original cuando cambia de versión. Esa actualización ocurre al abrir el perfil.

Por eso el botón de actualizar que muestra Claude dentro de un perfil no funciona, ni con contraseña de administrador. Cuando hay una versión descargada más nueva que el original, CClaude lo avisa en su ventana y, si el vigilante está activo, con una alerta al reabrirse el perfil.

El vigilante es un agente de `launchd`. Si detecta un perfil abierto sin sus datos, lo cierra y lo vuelve a abrir correctamente.

| Ruta | Contenido |
| --- | --- |
| `~/Library/Application Support/CClaude/profiles.json` | Lista de perfiles |
| `~/Library/Application Support/CClaude/Profiles/<id>/` | Clon, sesión y datos de cada perfil |
| `~/Library/Application Support/CClaude/cclaude.log` | Registro |
| `~/Applications/Claude <nombre>.app` | Lanzador del perfil |
| `~/Library/LaunchAgents/dev.cclaude.watcher.plist` | Vigilante, si está activo |

## Desinstalación

1. Desactiva **Corregir perfiles automáticamente**.
2. Cierra y elimina cada perfil desde CClaude. Sus datos van a la Papelera.
3. Borra `/Applications/CClaude.app` y `~/Library/Application Support/CClaude`.

Elimina los perfiles desde la app y no desde Finder, porque sus carpetas están bloqueadas.

## Desarrollo

El código está en `Sources/CClaude`:

- `App.swift`: punto de entrada, modos de ejecución y estado de la ventana.
- `ContentView.swift`: interfaz.
- `Engine.swift`: perfiles, clones, lanzadores e inicio de procesos.
- `Watcher.swift`: vigilante.

El ícono se regenera con `swift scripts/make-icon.swift`.

## Licencia

[MITNC-1.0](LICENSE) ("MIT + NO CLAUDE"): una MIT modificada que no concede derechos a Anthropic ni a sus filiales. Las redistribuciones y obras derivadas deben mantener esa exclusión.
