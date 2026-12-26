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

Each GitHub release carries a download per system (`Spectrum-macOS.dmg`,
signed and notarized, and `Spectrum-Windows-Setup.exe`, unsigned, so
SmartScreen asks once), and the Velopack package and feed per system that the
app updates from, such as `releases.nightly-osx.json`.

- **Dev builds**: every pull request push, as Spectrum Dev (its own app,
  library, and icon), release `dev-pr-<number>`, version `0.0.<run>`. Deleted
  when the pull request closes.
- **Nightly**: `gh workflow run release.yml -f action=nightly` builds `main`
  into "Spectrum 0.1.<run> Nightly" (tag `v0.1.<run>-nightly`), a prerelease
  listing its changes. Before it is published, a throwaway Mac and Windows
  computer install the newest stable release, make a library with it, update
  it to the nightly, and check that nothing in the library changed
  (`blood/screens/update.py`).
- **Stable**: `gh workflow run release.yml -f action=promote [-f release=v0.1.N-nightly]`
  publishes that nightly as "Spectrum 0.1.N" (tag `v0.1.N`), marked latest: the
  same bytes, with files renamed for the stable track.

Spectrum's Settings page (Command+3) lists its track's releases to
install, newer or older, then restarts; Spectrum Dev lists open pull requests.
New users download `Spectrum-macOS.dmg` or `Spectrum-Windows-Setup.exe` from
the [latest release](https://github.com/bentsignal/spectrum/releases/latest).
Timing is checked only here, never in CI or on the shared build machine: before
promoting, run `bash scripts/compare-releases.sh` on the user's Mac with nothing
heavy running. It fails when the nightly is over 25% and 20 ms slower than stable.

Releases up to 0.1.8 were written in Rust. They read and write the same
library, so going back to one works; their source is in Git before the pull
request that brought Blood in (#124).
