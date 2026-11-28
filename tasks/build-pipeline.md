---
status: in_progress
priority: high
---

# Fast builds, bounded disk, and CI as the gate

Built 2026-11-28 (see the agent guide and [Development](../docs/DEVELOPMENT.md)):
the `fast` profile, cached CI, `workspace-clean`, the benchmark's `--gate`,
and the timing comparison posted on pull requests. Left: count more work per
edit (GPU uploads, renders, main-thread tasks) so the gate catches wasted
work, not only broken features; and set up sccache and the daily clean on the
build machine.
