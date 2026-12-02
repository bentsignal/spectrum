# Spectrum

Spectrum is one native creative app: an app-managed library of images and
canvases, an image editor for color and crop, and a canvas editor for layered
composition. Video, audio, and music come next.

Download it from the [latest release](https://github.com/bentsignal/spectrum/releases/latest):
`Spectrum-macOS.dmg` (open it, then drag Spectrum to Applications) or
`Spectrum-Windows-Setup.exe`. It updates itself from Settings (the button at the
foot of the sidebar, or Command+K), where you can also choose the stable or nightly
track or go back to an earlier version.

Run the desktop app from source with `cargo run --release -p spectrum-desktop`. The
`spectrum` CLI (`cargo run --release -p spectrum --bin spectrum -- --help`)
exposes every library and editing operation as JSON.

See [Architecture](docs/ARCHITECTURE.md), [CLI](docs/CLI.md), and
[Development](docs/DEVELOPMENT.md).
