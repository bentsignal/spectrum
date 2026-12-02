# NixOS development

From the repository root, enter the locked Linux development environment:

```sh
nix develop
```

If flakes are not enabled in your Nix configuration, use
`nix --extra-experimental-features 'nix-command flakes' develop`.
The first entry downloads dependencies. `flake.lock` pins NixOS 26.05 packages
and Rust 1.95, including Cargo, Clippy, rustfmt, rust-analyzer, the C/C++ compiler,
CMake, pkg-config, libclang/bindgen support, and native Wayland/X11/OpenGL
libraries. No system Rust install or sudo is needed. Other platforms continue to use `rust-toolchain.toml` and
the existing GitHub Actions build matrix.

Run these commands inside the shell:

```sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --all-targets --locked
cargo build --release --workspace --bins --locked
bash scripts/package-spectrum.sh
./target/release/spectrum schema
./target/release/spectrum-desktop
```

For a single command without an interactive shell, use, for example,
`nix develop -c cargo test --workspace --all-targets --locked`.
Start an editor from this shell to inherit the toolchain and library paths.
Keep Cargo builds serialized and monitor `du -sh target` per the agent guide.
The shell sets `TMPDIR` to `target/tmp` so test fixtures stay on the workspace
mount. This avoids revision-storage inode exchange failures when `/tmp` is a
separate bind mount from the workspace and the desktop application cache.

Launch GUIs from a terminal in your graphical session so they inherit the
Wayland/X11 and desktop portal environment. The shell exposes dynamically
loaded native libraries and prefers `/run/opengl-driver/lib` for the running
NixOS generation's graphics driver.

On the tested KDE Wayland session, native Wayland windows rendered but KDE
marked them unresponsive. X11/XWayland opened the packaged GUI normally.
Use this per-process fallback on that session (requires XWayland and `DISPLAY`):

```sh
env -u WAYLAND_DISPLAY -u WAYLAND_SOCKET ./target/release/spectrum-desktop
```

The packaging script writes to `target/dist`. Run its binaries inside
`nix develop` too. Packages
built on NixOS reference the Nix store; these directories are local development
artifacts, not portable distributions for other Linux machines. Use the
existing Linux CI artifacts for the existing distribution workflow.

To deliberately update the pinned environment, run `nix flake update`, then
repeat all checks, builds, packaging, and GUI smoke tests before committing
the changed lock file. The development shell supports x86_64 and aarch64 Linux;
validate on the target architecture before relying on a new one.

## Builds and disk space

The `fast` Cargo profile (optimized, no link-time optimization) serves pull
request checks, dev builds, and the benchmark; `release` (thin LTO, one
codegen unit) serves nightly and stable. Debug builds keep line tables only,
and dependencies carry no debug info. On a machine that builds Spectrum,
share one size-capped compile cache across worktrees and clean daily:

```sh
cargo install sccache --locked
export RUSTC_WRAPPER=sccache SCCACHE_CACHE_SIZE=30G   # in the shell profile
# crontab -e (Linux, macOS), or a daily Task Scheduler job on Windows:
0 4 * * * cd ~/dev/spectrum && cargo run -q -p workspace-guardrails --bin workspace-clean
```

`workspace-clean` removes `target/` from worktrees whose branch is merged or
that nothing built in three days, and stale incremental caches elsewhere.

**Windows build machine.** Winserve keeps the repository, tools, and build output on `S:`, set up without admin
rights: Git, `gh`, rustup (MSVC), VS 2022 Build Tools (C++); libclang (`bin/libclang.dll`, `lib/clang/`) from LLVM's
`clang+llvm-*-x86_64-pc-windows-msvc.tar.xz` in `S:\dev\tools\LLVM`; FFmpeg as `.github/actions/windows-ffmpeg` gets it,
in `S:\dev\tools\ffmpeg`, with its `FFMPEG_DIR`, `LIBCLANG_PATH`, and `RUSTFLAGS` as user variables and `bin` on `Path`.
Test fixtures need `ffmpeg` with libx264: put a GPL build's `bin` (gyan.dev essentials) first on `Path`.

## Releases

Each GitHub release carries a download per system (`Spectrum-macOS.dmg`,
signed and notarized, and `Spectrum-Windows-Setup.exe`, unsigned, so
SmartScreen asks once), and the Velopack package and feed per system that the
app updates from, such as `releases.nightly-osx.json`.

- **Dev builds**: every pull request push, `fast` profile, as Spectrum Dev (its
  own app, library, and icon), release `dev-pr-<number>`, version `0.0.<run>`.
  Deleted when the pull request closes.
- **Nightly**: `gh workflow run release.yml -f action=nightly` builds `main`
  with `release` into "Spectrum 0.1.<run> Nightly" (tag `v0.1.<run>-nightly`),
  a prerelease listing its changes.
- **Stable**: `gh workflow run release.yml -f action=promote [-f release=v0.1.N-nightly]`
  publishes that nightly as "Spectrum 0.1.N" (tag `v0.1.N`), marked latest: the
  same bytes, with files renamed for the stable track.

Spectrum's Settings page (Command+3) lists its track's releases to
install, newer or older, then restarts; Spectrum Dev lists open pull requests.
New users download `Spectrum-macOS.dmg` or `Spectrum-Windows-Setup.exe` from
the [latest release](https://github.com/bentsignal/spectrum/releases/latest).
Timing is checked only here, never in CI or on the shared build machine,
whose load varies: before promoting, run the installed nightly's strict
benchmark on the user's Mac with nothing else heavy running:
`/Applications/Spectrum.app/Contents/MacOS/spectrum-desktop --benchmark --strict`.
