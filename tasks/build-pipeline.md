---
status: todo
priority: urgent
---

# Fast builds, bounded disk, and CI as the gate

Decided with the user (2026-11-28). Work happens on a separate machine and
GitHub Actions does the checking; nobody's laptop compiles to verify a PR.

- A fast profile for pull request checks and dev builds; full optimization
  (thin LTO, one codegen unit) only for nightly and stable.
- Cached Rust builds in GitHub Actions (free for this public repository).
- Less debug info, a shared size-capped compile cache per machine, and a
  daily cleanup that removes build output of worktrees whose pull request is
  merged or closed, and of builds unused for days.
- Pull requests are gated on counted work (frames, uploads, storage writes,
  main-thread tasks), which is the same on any machine. Wall-clock timing
  becomes an interleaved comparison of the pull request against `main` on
  the same runner, posted on the pull request as a warning. An agent must
  call out any timing warning to the user before merging. The user runs the
  absolute timing check on their Mac before promoting a nightly to stable.
- `main` CI has failed on the macOS timing benchmark since 2026-10-14; the
  change above resolves it.
