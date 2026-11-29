---
status: in_progress
priority: high
---

# Fast builds, bounded disk, and CI as the gate

Built 2026-11-28 (see the agent guide and [Development](../docs/DEVELOPMENT.md)):
the `fast` profile, cached CI, `workspace-clean`, the benchmark's `--gate`,
and the timing comparison posted on pull requests. Left: count more work per
edit (GPU uploads, renders, main-thread tasks) so the gate catches wasted
work, not only broken features; set up sccache and the daily clean on the
build machine; and make the timing comparison trustworthy. Comparing #119's
unchanged app with `main` still flagged blend_zoom canvas_render p95 +67% and
video_tools feature_shown p95 +31%: two interleaved runs on a shared runner
are not enough. Try more rounds of the slow scenarios only.
