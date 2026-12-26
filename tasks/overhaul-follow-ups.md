---
status: todo
priority: normal
---

# Overhaul follow-ups

Work left after the one-app overhaul. Done since:
agents work in their own sessions (together or separate) and the desktop
follows a together agent live; HarfBuzz is the only text engine; large photos
render on canvases; the CLI ships inside the app executable; the
interaction benchmark guards editing speed; edited photos
drag smoothly at any size; zoom, placing, and opening canvases render only
what is shown.

1. **Remaining compatibility code.** Gradients keep a legacy two-stop encoding; the
   revision store mirrors each session's default cursor in two tables.
2. **RAW files over 25 megapixels** do not open in the image editor: their
   full development is refused above that size to bound memory (48 bytes a
   pixel). Develop the editor's 2560 px source at reduced size instead, then
   add a large RAW to the interaction benchmark.
3. **Old image renders.** Each set of edits on an image placed in a canvas
   leaves a full-size render in `previews/`; remove an image's older renders
   when a new one is made.
4. **Startup of large canvases** decodes every photo once per session. Keep
   the reduced copies on disk so a canvas reopened later starts from them.
5. **Zooming into an edited photo on a canvas** waits for the photo's
   full-size render the first time after each edit (about 0.5 s for 24 MP,
   longer for larger ones). Render the part on screen from the original with
   its edits instead.
6. **Dragging on a canvas drawn as one image** (one with blend modes) draws
   the moving layer apart over the rest: a layer that blends, or layers
   above it that blend with it, show unblended until the drop. The first
   frames of the drag trail by a few points while its parts render.
7. **Zooms on a Retina screen.** A real Mac (2026-10-11) took 360-680 ms
    to show a zoom sharp (budget 300). Shapes now draw only the part each
    band needs (poster 681 to 201 ms on the Mac). Drawing text that way too
    made the plain, heavy, and blend canvases slower on the Mac (to 620-880
    ms) and was undone. The heavy canvas's twelve photos' reduced copies are
    still resized whole for each zoom level. The user called zoom fine for
    now (400 ms); revisit later, on every platform.

The history tree view is next, in [revision lifecycle](revision-lifecycle.md).
