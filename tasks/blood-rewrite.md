---
status: in_progress
priority: normal
---

# Spectrum in Blood

An exploration: Spectrum rewritten in Blood, in `blood/` on the
`blood-rewrite` branch. The Rust version is the reference and stays until this
one does everything it does. [The porting guide](../blood/PORTING.md) holds the
rules, the package list, and what Blood taught us.

## Left to port

- Images: Camera RAW and TIFF decoding.
- Canvas screen: marquee, lasso, wand, gradient, pen, crop, and eyedropper
  tools; layer adjustments and layer styles. The engine has these; only their
  controls are missing.
- Timeline screen: waveforms, clip thumbnails, playback copies, and an editor
  for speed curves.
- Music documents, Settings, and updates.
- Mac and Linux: file dialogs and sound output call Windows directly.

## Done when

- Everything above works, and the Rust CLI and this one give the same results
  on the same library.
- The interaction benchmark's cases run against this app within its budgets.
