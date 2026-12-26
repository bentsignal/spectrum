# Agent guide

Read [docs/INDEX.md](docs/INDEX.md) for the authoritative project documents.
Keep durable work in one Markdown file per task under [tasks/](tasks/), using
the project-local `create-task` skill. List and validate tasks from `blood/`
with `blood run sp.repo.main -- list`. Record lasting product decisions in
[docs/DIRECTION.md](docs/DIRECTION.md) or the owning architecture document. Git
and pull requests retain completed work history.

## Source control, CI, and build space

Agents work in a Git worktree on their own branch, usually on a build machine
rather than the user's laptop. At the start of a run, inspect the branch,
worktree, and remote state. Never overwrite unrelated changes or force-push
`main`. Finish work as a pull request to `main`:

1. Before pushing, run from `blood/`: `blood run sp.repo.main -- check`,
   `blood check sp.app.main --all-errors`, and the tests of the packages you
   changed (`blood test sp.<name>`). Take turns with heavy builds.
2. Push and open the pull request. CI is the gate: every check and test, and
   the interaction benchmark's correctness, on macOS and Windows. Fix every
   failure and push again; never merge a red pull request.
3. CI does not judge timing: shared runners and a busy build machine are too
   uneven. Timing is checked before a nightly is promoted, with the strict
   benchmark on the user's Mac. Never raise a benchmark budget without the
   user's approval.
4. CI builds Spectrum Dev from the pull request (release `dev-pr-<number>`);
   the user installs it from Spectrum Dev's Updates. Say when it is ready.
5. Merge when CI passes and any review the user asked for is done, then
   report the merged commit. Cut a nightly or promote one to stable only when
   the user asks ([Development](docs/DEVELOPMENT.md), "Releases").

End each run with `bash scripts/clean.sh`, which removes the build output of
merged and idle worktrees. Never remove source, uncommitted changes, user
project files, or a package still under review.

This repository is Spectrum, written in Blood. The source is in `blood/`, one
folder per package; [blood/README.md](blood/README.md) lists the packages, the
commands, and what to know about the language. The desktop app is `blood/app`,
the `spectrum` CLI `blood/cli`, and the library service both save through
`blood/assets`. Engines are `blood/image`, `blood/canvas`, `blood/video`, and
`blood/media` (footage and audio) over the durable document layer
`blood/document`. Shared pixel behavior lives in `blood/imaging`. See
[Architecture](docs/ARCHITECTURE.md). Keep each editor's UI focused, and put
behavior shared by editors in a neutral package rather than one app or engine.
C, C++, and Objective-C are for the window layer, HarfBuzz, FFmpeg, and what a
system offers no other way; everything else is Blood.

The user keeps real work in Spectrum: never wipe or set aside a library. A
change to how the index or documents are stored raises `FORMAT` in
`blood/library/format.blood` and adds an upgrade from the previous format,
tested on a library in that format. The library's folder
(`blood/library/place.blood`) never changes without bringing the library along.
Follow [Spectrum direction](docs/DIRECTION.md) when designing storage or
commands.

Use `spectrum` for all automation. Do not edit library storage manually; the
CLI and the service apply validation and durable history. Library commands
take asset UUIDs; editor commands select `--asset <UUID>`, and canvas layer IDs
are local to the canvas. Use `--library <dir>` or `SPECTRUM_LIBRARY` for a test
library; never touch the user's real library, which is what a program started
without either opens.

Start with:

```sh
bash blood/build.sh
blood/out/spectrum/spectrum schema
blood/out/spectrum/spectrum --library <dir> library
blood/out/spectrum/spectrum images --help
blood/out/spectrum/spectrum canvas --help
```

Every GUI mutation is an image, canvas, or video command saved through
`sp.assets.Service`; the desktop app is a visual client of the same engines
agents use. When adding a user-facing feature, add its engine command and CLI
surface before or alongside its GUI control. Keep originals immutable and
export only to user-selected paths outside the library.

Blood source files stay at or below 1,000 lines, which `sp.repo` checks. Treat
the limit as a backstop: split files by responsibility before they approach it.

## Benchmarks

`spectrum-desktop --benchmark --hidden --strict` runs the real desktop app on a
throwaway library and drives image, canvas, and video editing through its
handlers. New editing features add their interaction to it
(`blood/app/benchmark`), and new tools, layer controls, and sliders join its
feature checks, which check that each works, is saved, undoes, and redoes. Run
the strict benchmark locally when working on performance. For rendering
changes, also run `spectrum images benchmark --strict` and
`spectrum canvas benchmark --strict`. Record outcomes in the relevant task only
after CI passes.
