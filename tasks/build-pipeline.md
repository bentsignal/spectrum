---
status: in_progress
priority: high
---

# Fast builds, bounded disk, and CI as the gate

Built 2026-11-28 (see the agent guide and [Development](../docs/DEVELOPMENT.md)):
CI on macOS and Windows, `scripts/clean.sh`, and the benchmark's `--gate`.
A timing comparison on pull requests was tried and removed (2026-11-29):
shared runners swung up to +877% between identical builds, so timing is
checked on the user's Mac before a release. CI runs its tests beside the
build and benchmark, and keeps Blood's objects between runs (2027-01-01). Left: count more work per
edit (GPU uploads, renders, main-thread tasks) so the gate catches wasted
work, not only broken features; and set up the daily clean on the build machine.
