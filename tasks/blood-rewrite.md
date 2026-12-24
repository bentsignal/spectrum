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
- Canvas screen: masks, clipping, guides, the font browser, copy and paste, and
  editing a gradient's stops. The engine has these; only their controls are
  missing.
- Timeline screen: an editor for speed curves, in and out points, moving
  tracks, making playback copies, and exporting without stopping the window.
- History drawn as a tree, edits by several people and agents at once in the
  app, and dragging files into the window.
- Music documents, zoom in the image editor, and updates.
- Mac and Linux: file dialogs and sound output call Windows directly.

## Done when

- Everything above works, and the Rust CLI and this one give the same results
  on the same library.
- The interaction benchmark's cases run against this app within its budgets.
