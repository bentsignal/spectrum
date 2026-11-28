---
status: in_progress
priority: high
---

# Resolve Spectrum's packaged macOS icon appearance

Earlier revisions inset a 400-pixel photo into Icon Composer's 870-point safe
area over a slightly different fill, with glass translucency, which showed a
band and edge lines around the art; an earlier plain image ignored the Dock
grid and looked oversized. Rebuilt 2026-11-28: the art is now a Blender scene
(`assets/branding/source/spectrum-mark.py`) rendered at 2048 pixels and
placed full-bleed. Checked as macOS draws it at 512, 128, 64, and 32 points.

Left: the user's look in the real Dock, and a signed package from CI.
