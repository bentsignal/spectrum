---
status: in_progress
priority: high
---

# Fast builds, bounded disk, and CI as the gate

Built 2026-11-28 (see the agent guide and [Development](../docs/DEVELOPMENT.md)):
the `fast` profile, cached CI, `workspace-clean`, and the benchmark's `--gate`.
A timing comparison on pull requests was tried and removed (2026-11-29):
shared runners swung up to +877% between identical builds, so timing is
checked on the user's Mac before promoting a nightly. Left: count more work per
edit (GPU uploads, renders, main-thread tasks) so the gate catches wasted
work, not only broken features; and set up sccache and the daily clean on the
build machine.
