# Development

Spectrum builds on Windows and on Macs with Apple silicon (macOS 15 or later).

## Setup

Both need [Blood](https://blood-lang.org) 0.0.22 and the `ffmpeg` command, with
which tests make their clips. `.github/actions/blood/action.yml` is the exact
recipe CI follows.

**macOS.** Xcode, then `brew install ffmpeg nasm`. `blood/build.sh` builds the
FFmpeg the app carries the first time (`blood/ffmpeg.sh`). To test, name it:

```sh
cd blood
export FFMPEG_DIR="$PWD/out/ffmpeg" LIBRARY_PATH="$PWD/out/ffmpeg/lib"
```

**Windows.** Git Bash, VS 2022 Build Tools (C++), LLVM 23 first on `PATH`, and
the LGPL shared FFmpeg 9.0 build from the `build-deps-ffmpeg-windows` release:

```sh
export FFMPEG_DIR='S:\dev\tools\ffmpeg\ffmpeg-n9.0.2-982-g836df4e858-win64-lgpl-shared-9.0'
export LINK="/LIBPATH:$FFMPEG_DIR\\lib" PATH="$(cygpath "$FFMPEG_DIR")/bin:$PATH"
```

The build machine, Winserve, keeps the repository, tools, and build output on
`S:`, set up without admin rights: Blood in `S:\dev\tools\blood-0.0.22`, its
LLVM in `S:\dev\tools\blood-llvm`, and the `ffmpeg` command (a GPL build with
libx264) in `S:\dev\tools\ffmpeg-cli\bin`.

## Commands

From `blood/`:

```sh
blood check sp.app.main --all-errors   # types and ownership, in seconds
blood test sp.canvas                   # one package's tests
blood run sp.repo.main -- check        # documents, tasks, and file sizes
bash build.sh                          # the app and the CLI, in out/spectrum
out/spectrum/spectrum-desktop --library <dir>
out/spectrum/spectrum-desktop --benchmark --hidden --strict --report out.json
```

Started without `--library`, both programs open your real library. The
benchmark makes a library of its own; `--only <scenario,...>` runs a few.

To see what a change does to the screens, run scripts of clicks and typing in
two builds and compare their pictures ([blood/screens](../blood/screens/README.md)).

## Disk space

Build output is `blood/.blood` (the compiler's cache) and `blood/out`. Clean
daily on a machine that builds Spectrum, and after merging:

```sh
bash scripts/clean.sh [--dry-run] [--days N]
```

It removes the build output of worktrees whose branch is merged, or where
nothing was built for three days.

## Releases

There is one track, stable. `gh workflow run release.yml` builds `main` into
"Spectrum 0.1.<run>" (tag `v0.1.<run>`), marked latest, with the changes since
the last release. Before it is published, a throwaway Mac and Windows computer
install the newest release, make a library with it, update it to the new one,
and check that nothing in the library changed (`blood/screens/update.py`). Each
release carries a download per system (`Spectrum-macOS.dmg`, signed and
notarized, and `Spectrum-Windows-Setup.exe`, signed in CI with the owner's Azure
Artifact Signing certificate through a login that may only sign; see
`.github/workflows/packages.yml`), and the Velopack package and feed each
system updates from, such as `releases.stable-osx.json`. Dev builds are not
signed: they install from inside Spectrum, where Windows asks nothing. New users download one of the first two from the
[latest release](https://github.com/bentsignal/spectrum/releases/latest).

Every push to a pull request gets a **dev build**, release `dev-pr-<number>`,
version `0.0.<run>`, feed `releases.pr-<system>.json`, deleted when the pull
request closes. Spectrum's Settings (Command+3) lists the releases to install,
newer or older; "Show dev builds" adds one row per open pull request. A dev
build installs in Spectrum's place and says "Spectrum Dev" in its window, with
the warm icon. It opens the dev library, which every dev build shares and no
release touches (`%APPDATA%\SpectrumDev\data`, or `~/Library/Application
Support/Spectrum Dev`: the library of the Spectrum Dev app there was before).
Its Settings always list the dev builds and have "Back to stable", which
installs the newest release, whose library is as it was. `pack.sh` packs a dev
build only for the `pr` track, and the `pr` track only a dev build.

When a build cannot start or reach its Settings, the way back needs nothing of
it. On Windows, "Spectrum - go back to stable" in the Start menu downloads the
newest `Spectrum-Windows-Setup.exe` and runs it, which replaces whatever build
is installed (`blood/app/recovery.blood`; each install and update writes it).
On a Mac, download the newest `Spectrum-macOS.dmg` and drag Spectrum over the
one in Applications.

Timing is checked only before a release, never in CI or on the shared build
machine: on the user's Mac, with nothing heavy running, build `main` and run
`bash scripts/compare-releases.sh`. It fails when the build is over 25% and
20 ms slower than the latest release.

Releases up to 0.1.8 were written in Rust. They read and write the same
library, so going back to one works; their source is in Git before the pull
request that brought Blood in (#124).
