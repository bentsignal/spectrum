# sp.window

The app's window: what it shows, what happens in it, its text, and the system's dialogs and
clipboard. It behaves and draws as GPUI 0.2.2 does on Windows, to the pixel, and is written to do so
on a Mac. Only `Native` in `native.blood` talks to the system, through `window.h`; each system has
its own files behind that header.

| Files | What they do |
| --- | --- |
| `window.blood`, `types.blood`, `keys.blood` | The window, its events, and key names |
| `scene.blood`, `order.blood` | One frame's shapes, scaled, rounded, and ordered |
| `draw.blood`, `atlas.blood` | Textures, glyph and icon caches, and batches |
| `path.blood`, `curves.blood`, `stroke.blood`, `fill.blood` | Paths to triangles |
| `text.blood` | Shaped lines kept from frame to frame, wrapping, character widths |
| `window_win.cpp`, `input_win.cpp`, `shell_win.cpp` | The window procedure, input, and dialogs |
| `gfx_win.cpp`, `text_win.cpp` | Direct3D 11 and DirectWrite |
| `window_mac.mm`, `input_mac.mm`, `shell_mac.mm`, `inside_mac.h` | AppKit's window, input, and dialogs |
| `gfx_mac.mm`, `text_mac.mm` | Metal and CoreText |
| `shaders.metal.inc`, `shader_common.metal.inc` | GPUI's Metal shaders, compiled when a window opens |
| `*.hlsl`, `shaders.sh`, `shaders_win.h` | The shaders; run `shaders.sh` after changing one |

The Windows files are C++ because DirectWrite and DirectComposition have no C headers.

On a Mac AppKit wants the main thread for itself: dragging an edge or an open menu runs a loop of its
own that does not return. The app therefore runs on a second stack of that same thread, and
`sp_window_poll` switches between the two; `window_mac.mm` says how. A hidden window is no window of
AppKit's at all, only a Metal texture, so scripted checks need no screen.

## Using it

A program provides `Native` once, at its root, and its package names this one with
`allow_ffi: true`:

```
provide { sp.window.Native } { run() }
```

Each frame: `scene.clear(window.scale())`, draw into the scene, `window.present(mut text, scene)`.
A `TextLine` is a number for a line `Text` keeps, so shape every line again in each frame; that only
looks it up. After a `Lost` event every image and mask has to be given again.

Finding the graphics card is most of the time a window takes to open. A program that has work to do
first calls `sp.window.warm()`, which starts finding it on a thread of its own.

GPUI draws emoji with the opacity of what holds them and ignores the text color's alpha, so
`Scene.emoji_opacity` sets it apart from the color. `Scene.clear` sets it back to 1.

## Ported code

- GPUI 0.2.2, Copyright Zed Industries, Apache-2.0: the shaders, the order and batching of shapes,
  how they are scaled and rounded, window procedure, title bar, key names, DirectWrite use, line
  cache and wrapping.
- lyon, MIT or Apache-2.0: flattening of curves, stroke joins and caps.
- etagere, MIT or Apache-2.0: places in a texture.
- Windows Terminal, Copyright Microsoft, MIT: the gamma table in `text_win.cpp`.
