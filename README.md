# Spectrum

Spectrum is one native creative app: an app-managed library of images,
canvases, footage, audio, and videos, with an editor for each.

Download it from the [latest release](https://github.com/bentsignal/spectrum/releases/latest):
`Spectrum-macOS.dmg` (open it, then drag Spectrum to Applications; Apple
silicon, macOS 15 or later) or `Spectrum-Windows-Setup.exe`. It updates itself
from Settings (Command+3, beside Projects and Assets), where you can also go
back to an earlier version, or try dev builds of changes not released yet,
which keep a library of their own.

Spectrum is written in [Blood](https://blood-lang.org). Build it with
`bash blood/build.sh`: the app and the `spectrum` CLI, which exposes every
library and editing operation as JSON, go to `blood/out/spectrum`.

See [Architecture](docs/ARCHITECTURE.md), [CLI](docs/CLI.md),
[Development](docs/DEVELOPMENT.md), and [the source](blood/README.md).
