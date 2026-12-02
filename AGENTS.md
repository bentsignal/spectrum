# Agent guide

Read [docs/INDEX.md](docs/INDEX.md) for the authoritative project documents.
Keep durable work in one Markdown file per task under [tasks/](tasks/), using
the project-local `create-task` skill. List and validate tasks with
`cargo run -p workspace-guardrails --bin workspace-tasks -- list`.
Record lasting product decisions in [docs/DIRECTION.md](docs/DIRECTION.md)
or the owning architecture document. Git and pull requests retain completed
work history.

## Source control, CI, and build space

Agents work in a Git worktree on their own branch, usually on a build machine
rather than the user's laptop. At the start of a run, inspect the branch,
worktree, and remote state. Never overwrite unrelated changes or force-push
`main`. Finish work as a pull request to `main`:

1. Before pushing, run `cargo fmt --all -- --check`, `cargo clippy --workspace
   --all-targets --locked -- -D warnings`, and the tests of the crates you
   changed (`cargo test -p <crate>`). Serialize local Rust builds.
2. Push and open the pull request. CI is the gate: format, lint, every test,
   storage costs, and the interaction benchmark's correctness on Linux and
   macOS. Fix every failure and push again; never merge a red pull request.
3. CI does not judge timing: shared runners and a busy build machine are too
   uneven. Before a nightly is promoted, `scripts/compare-releases.sh` on the
   user's Mac checks it is not slower than stable; the fixed budgets are
   targets. Never change a budget or the threshold without the user's approval.
4. CI builds Spectrum Dev from the pull request (release `dev-pr-<number>`);
   the user installs it from Spectrum Dev's Settings. Say when it is ready.
5. Merge when CI passes and any review the user asked for is done, then
   report the merged commit. Cut a nightly or promote one to stable only when
   the user asks ([Development](docs/DEVELOPMENT.md), "Releases").
   Tracks: stable is a tested nightly promoted as its own release (same bytes,
   only stable files); Spectrum Dev is a separate app and library. Build and
   test Windows work on Winserve through a T3 Code thread in its environment.

End each run with `cargo run -p workspace-guardrails --bin workspace-clean`,
which removes the build output of merged and idle worktrees. Never remove
source, uncommitted changes, user project files, or a package still under
review.

This repository is the Spectrum monorepo. The GPUI desktop app lives in
`apps/spectrum-desktop` and the `spectrum` CLI in `apps/spectrum`. The library
service is `crates/spectrum-assets`; engines are `crates/spectrum-image`,
`crates/spectrum-canvas`, and `crates/spectrum-media` (footage and audio) over
the durable document layer `crates/spectrum-document`.
Shared pixel behavior lives in `crates/spectrum-imaging`; repository policy
checks live in `tools/workspace-guardrails`. See
[Architecture](docs/ARCHITECTURE.md). Keep each editor's UI focused, and put
behavior shared by editors in a neutral crate rather than one app or engine.
The user keeps real work in Spectrum: never wipe or set aside a library. A
change to how the index or documents are stored raises
`spectrum_library::format::FORMAT` and adds an upgrade from the previous
format, tested on a library in that format. Follow
[Spectrum direction](docs/DIRECTION.md) when designing storage or commands.

Use `spectrum` for all automation. Do not edit library storage manually; the
CLI and the service apply validation and durable history. Library commands
take asset UUIDs; editor commands select `--asset <UUID>`, and canvas layer IDs
are local to the canvas. Use `--library <dir>` or `SPECTRUM_LIBRARY` for a test
library; never touch the user's real library.

Start with:

```sh
cargo run --release -p spectrum --bin spectrum -- schema
cargo run --release -p spectrum --bin spectrum -- library
cargo run --release -p spectrum --bin spectrum -- images --help
cargo run --release -p spectrum --bin spectrum -- canvas --help
```

Every GUI mutation is a `spectrum_image::Command` or `spectrum_canvas::Command`
saved through `spectrum_assets::Service`; the desktop app is a visual client of
the same engines agents use. When adding a user-facing feature, add its engine
command and CLI surface before or alongside its GUI control. Keep originals
immutable and export only to user-selected paths outside the library.

All Rust source files under `apps/`, `crates/`, and `tools/` must stay at or
below 1,000 lines. `workspace-guardrails` enforces this automatically. Treat
the limit as a backstop: split files by responsibility before they approach it.

## Benchmarks

`bash scripts/interaction-benchmark.sh` runs the real desktop app on a
throwaway library and drives image, canvas, and video editing through its
handlers; `cargo test` also bounds the storage work each edit, open, and idle
check does (`crates/spectrum-assets/tests/interaction_costs.rs`). New editing
features add their interaction to the benchmark, and new tools, layer
controls, and sliders join its feature checks
(`apps/spectrum-desktop/src/benchmark/features.rs`), which check that each
works, is saved, undoes, and redoes. When working on performance, compare
your build with stable: `bash scripts/compare-releases.sh v0.1.N <your app>`.
For rendering changes, also run `spectrum images benchmark --strict` and
`spectrum canvas benchmark --strict`.
Record outcomes in the relevant task only after CI passes.
