# Spectrum in Blood

This folder is Spectrum rewritten in [Blood](https://blood-lang.org). The Rust
version beside it (`apps/`, `crates/`) is the reference: it stays until this
one does everything it does. What Spectrum should be is unchanged; see
[docs/DIRECTION.md](../docs/DIRECTION.md) and
[docs/ARCHITECTURE.md](../docs/ARCHITECTURE.md).

## Rules

- **Same files.** Libraries and `.spectrum` documents are read and written by
  both versions: same SQLite schemas, same JSON, same ids, same format number.
  Check both ways, with the Rust CLI reading what Blood wrote.
- **Same results.** Pixels, timing math, and command output match Rust. Compare
  with real output from the Rust CLI, not with what the code seems to say.
- **Never touch the user's library.** Always pass `--library <throwaway dir>` or
  set `SPECTRUM_LIBRARY`. This version's own default library is separate.
- Leave out what only existed to work around Rust or GPUI. Port behavior and
  looks, not structure: Rust types, builders, and trait layers need no counterpart.
- C is allowed only in FFmpeg and in the small window layer (`window/`, C++ on
  Windows, whose DirectWrite has no C interface). Everything else is Blood. A Mac
  adds three small files for what it offers only that way: `net/urlsession.m`,
  `program/speakers_mac.c`, and `velopack/mac.c`.
- What is not ported fails with a message saying so. Nothing is quietly wrong.

## Packages

Package `sp.<name>` lives in `<name>/`. Dependencies point down this list.

| Package | From | Holds |
| --- | --- | --- |
| `base` | | `Fault`, the one error type, and helpers |
| `time` | spectrum-time | flicks, frame rates, timecode |
| `imaging` | spectrum-imaging | pixels, adjustments, the develop pipeline |
| `fonts` | spectrum-fonts, harfbuzz | font files, shaping, glyph outlines |
| `raw` | rawler, jxl-oxide | Camera RAW: every format rawler reads, its camera tables, and developing |
| `codecs` | the image crate | our copy of Blood's image package, without its limit of 67 million pixels |
| `image` | spectrum-image | codecs (TIFF is `tiff*.blood` and `fax.blood`), the image document, its commands |
| `canvas` | spectrum-canvas | the canvas document, commands, and renderer |
| `media` | spectrum-media | footage and audio through FFmpeg's C API |
| `video` | spectrum-video | the video document, commands, and timeline |
| `program` | the desktop's player, previews, and copies, and spectrum-assets' video export | a video's frames and sound, drawn from its files, and the threads that play and export them |
| `bench` | the desktop's benchmark, without a window | times footage, audio, and video editing against the budgets |
| `revisions` | spectrum-revisions | the `.spectrum` revision store |
| `document` | spectrum-document | a document with undo, sessions, and files |
| `library` | spectrum-library | the library index |
| `assets` | spectrum-assets | the service the app and CLI save through |
| `net` | ureq | reading from the web through the operating system |
| `velopack` | the velopack crate | installs, their startup hooks, and applying a release |
| `cli` | apps/spectrum | the `spectrum` command |
| `flex` | taffy | the layout GPUI uses |
| `window` | GPUI's Windows and macOS platforms | the window, input, text, and drawing; the only C++ and Objective-C++ |
| `app` | apps/spectrum-desktop, gpui-component | the app: [app/README.md](app/README.md) |
| `parity` | | compares this version's pixels with Rust's, and both apps' pictures (`parity/driver`) |

## Style

Files stay under 1,000 lines, split by responsibility. No semicolons. Comments
say why, in plain words, and only where it isn't clear. Public items get one
`///` line. Errors are `fails { sp.base.Fault }` with a message a person can
act on. Mark helpers `priv`. Tests sit in `<name>/<name>_tests.blood`, named as
sentences.

## Commands

```sh
export PATH="/s/dev/tools/blood-llvm/bin:/s/dev/tools/blood-0.0.22/bin:$PATH"   # LLVM first
cd blood
blood check imaging --all-errors
blood test imaging
blood build sp.parity.main --release --lto thin -o out/parity.exe   # never --lto full
bash build.sh                                   # both programs, ready to run, in out/spectrum
```

Packages over FFmpeg link with `LINK="/LIBPATH:$FFMPEG_DIR\lib"`.

The app is checked in three ways, none of which shows a window or takes real input
([app/README.md](app/README.md)):

- `bash parity/driver/compare.sh NAME` runs one script in the Rust app and this one and
  compares their pictures; `all.sh LIBRARIES` runs every script.
- `spectrum-desktop --benchmark --hidden --strict --report OUT.json [--only a,b]` runs the Rust
  app's interaction benchmark: every scenario, feature check, and budget. It makes its own library.
  A line `held up N ms: PART` names what kept the window from answering.
- `blood test app`, `blood test window`.

When several people work at once, each adds `--db .blood/<name>` so their
builds do not wait on each other.

The Rust reference CLI is `target/fast/spectrum.exe`
(`cargo build --profile fast -p spectrum --bin spectrum`); FFmpeg's `bin` must
be on `PATH`.

## Drawing a canvas

`render_document_region_with` and the other `_with` functions keep decoded photos, layers, and text
in the `sp.canvas.Pictures` they are given, and drop what has not been used lately. An open canvas
holds one `Pictures.interactive()` for as long as it is open. The functions without `_with` start
afresh each time. While a stroke is being drawn, `preview_paint_command` gives the canvas to show.

`document/files.blood` checks an unpacked file against its hash once, then writes what the file
was (length, times, and number on disk) beside it in `.<hash>.<ext>.checked`. The file is read
again only when that no longer matches. Rust remembers the same in memory, for as long as it runs.

## Language notes

Learned porting to 0.0.22. The compiler's hints are good: read them.

- Closures: `{ a, b => ... }`, `{ index, mut chunk => ... }`. No parentheses.
- Optional: `Option<T>`, `x is .Some(v)`, `a.field = .Some(v)`.
- `catch` arms name each error type; a catch-all arm that covers several cannot
  read the error. `std.sys.Fs.read` fails with one type, `read_text` with two.
- Only `main` and `test` may `provide` a layer; everything else declares
  `needs { std.tasks.Tasks }`. Layer: `provide { std.tasks.Tasks = std.tasks.PoolTasks } { ... }`.
  A service without a default layer cannot be in `main`'s own `needs`.
- `s.clone()` for `str`, `.to_owned()` only for `view`. Functions return `str`.
- `v.push_bytes(xs[a..b])` appends a slice of bytes; `append_copy` takes a `Vec`.
- `Vec.pop` and `Vec.insert` can fail and must be handled; `truncate` cannot.
- `std.num.max/min` for integers, `std.f32.max/min` for floats. Overflow traps.
- `@derive(std.Json)` with field defaults behaves like serde's
  `#[serde(default)]`; `@std.Json(tag: ..., rename_all: ...)` matches tagged enums.
- 128-bit math: `std.u64.mul_wide`, `std.u64.div_rem_wide`.
- Parallel loops: `std.tasks.par_for_chunks_mut(mut data, n) { index, mut chunk => ... }`.
- `bsqlite` (in `blood/bsqlite`, our copy; its README says what we changed) shares
  WAL databases with SQLite on Windows, so a file may be open here and in the
  Rust app at once. Open with `open_waiting` or `open_rw_waiting`, which wait
  their turn; the plain ones fail with `Busy` at once.
- Files Blood opens can be deleted or replaced by others while they are open;
  the Rust version's cannot. The Rust version removes a document's working copy,
  its `publish.lock` included, without taking the lock. So after waiting for a
  lock, or writing, check the file is still the one its path names, as
  `sp.revisions` does (`held`, `in_place`).
- A document's file is replaced at every edit, and the replaced file is written to
  at the next one (`revisions/publish.blood`). Read documents through
  `sp.revisions`, which locks what it reads against that; do not open the file.
- No `use`: names are written in full. Test files share the package's namespace.
- A guard on any `match` arm makes every arm's payload borrowed. To move payloads
  out, match without guards and test inside the arm.
- To change a value held in an optional field, `std.mem.take` it, change it, and
  put it back: pattern bindings cannot be `mut`.
- Closures only exist as call arguments. They cannot be stored.
- `.Some(x)` needs an expected type; annotate the `let`.
- Two arguments may not reach the same `mut` owner: copy the read side to a
  local first (`let at = c.at; c.seek(at)`).
- FFI structs are `@repr(C) @derive(Copy)`; `mut s: S` passes `S*`. There is no
  pointer to a Blood buffer, so C that keeps memory needs memory from C.
- A `priv` method can only be called in its own file, and `x.method()` never
  reaches a method on a `priv` type from another file: write `Type.method(x)`
  or make it a function.
- A closure handed on to another function goes straight through
  (`with_mutex(s, change)`), never wrapped in a second closure. Inside a
  closure, a call that takes a closure of its own must sit in a named function.
- Threads: `scope { let t = fork { work(...) }; defer std.tasks.Task.join_ok(move t); ... }`.
  A closure given to a function that `needs { std.tasks.Tasks }` may only use
  `shareable` services, unless that function is `@inline`.

- A closure cannot change something `mut` that it captures when it is handed to
  one of our own functions. Return a `Vec` and loop over it instead.
- `if` and `match` arms must have one type: a `Vec` and an array do not mix,
  even where either would do. A helper returning `Vec` settles it.
- `needs { ... }` comes before `fails { ... }`. A field's default must be a
  closed value, not a call or arithmetic.
- `std.slice.copy_within` takes the destination first. A shift's amount has the
  type of the value it shifts.
- Two free functions of a package may not share a name, even in two files.
  "no impl of the required trait" can also mean a wrong argument type.
- `a * b + c` is never fused; `std.simd.f32x8.fma` rounds once, as Rust's
  `mul_add` does. Matching Rust to the last bit needs the same choice in each
  place, and constants Rust computes in `f32` must be written as that result.

## Camera RAW

`sp.raw.decode` gives the samples, `develop` a picture, `info` the metadata, and
`thumbnail` and `preview` what the camera stored. Files pick their reader by
content, as in rawler. Everything else opens photos through `Image.photo`,
`Image.pixels`, and `Image.proxy` in `sp.image`, which know RAW from the rest;
`read_picture` with a path does not.

Results equal rawler's to the last bit. rawler's own threads race on X-Trans
photos and lossy 16-bit Phase One files, so it can give two answers for one
file; ours is the one it gives on a single thread.

A file that cannot be opened is refused in the words Rust's command line uses,
kept in `raw/refusals.blood` and `image/tiff_refusals.blood`. Where Rust panics,
ours refuses the file or opens it.

## Playing, previewing, and exporting video

`sp.program.run` starts the engine's threads and lends the app's loop an
`Engine`: `player`, `previews`, `copies`, `exports`, and `waveforms`. Nothing
called on it waits. `program/engine.blood` shows the loop; `sp.assets.LibraryFiles`
gives the engine a library's files, `sp.program.Loop` wakes the app when a paused
frame is ready, and `Service.clip_to_play` what the player
opens. `bench/` times it without a window or sound, against the Rust app's
budgets: `bench [--window] <new folder> <footage> <photo> <song> [scenario...]`.
Give `--window` on a busy machine: Windows gives a program without a window its
processor turns several times later, so timings without one say little.

Direct3D decoders get one thread: every further one adds a full-size surface to
the pool (4K: about 1 GB in all) and decodes nothing faster. Playback copies (MPEG-2)
decode on eight: a scrub decodes up to eight of their frames for each picture, and
gains nothing past that. swscale working on a picture in bands puts brightness in
the wrong rows when its output has color at half the height (4:2:0), so those
pictures go to FFmpeg's own threads as one (`media/convert.blood`).

## On a Mac

For Apple silicon. No Mac was at hand, so all of this ran on GitHub's:
`.github/workflows/blood-macos.yml` builds, tests, photographs, and benchmarks it
when `blood-rewrite` is pushed, and `blood-mac-compare.yml` runs it beside the
Rust app with real clicks and typing (`parity/driver/mac`).

```sh
brew install nasm ffmpeg     # for FFmpeg's own build, and the command that makes the tests' clips
bash ffmpeg.sh               # once: static LGPL libraries in out/ffmpeg, as Rust's `static-ffmpeg`
export FFMPEG_DIR="$PWD/out/ffmpeg" LIBRARY_PATH="$PWD/out/ffmpeg/lib"
blood test sp.window
bash build.sh                # out/spectrum, and out/Spectrum.app with its icon and signature
bash parity/driver/screens.sh out/spectrum/spectrum out/spectrum/spectrum-desktop out/pictures window
```

`LIBRARY_PATH` is what `LINK` is on Windows. HarfBuzz is compiled in from
`third_party`, and everything else is a framework of the system's, named in each
`package.blood` under `macos`. `pack.sh` makes the Velopack release and the disk
image.

From another system, `blood build sp.app.main --emit ir --target macos-arm64`
checks all Blood code for a Mac, down to calls that only Windows has. It refuses
`fonts/harfbuzz.cc`, whose include leaves the package: try it on a copy where that
file is empty. A foreign call is left out only behind `if std.os.target() is .MacOs`
itself, not behind a constant with that value.

### Where the Rust app differs on a Mac

| Rust | What a Mac does | Here |
| --- | --- | --- |
| `main.rs` | transparent title bar, lights at 18, 19, no menus, comes to the front, ends with its window | `app/main`, `window/window_mac.mm` |
| `titlebar.rs` | no caption buttons; a press moves the window, a double click does what System Settings says | `app/titlebar`, `sp_window_act` 3 and 4 |
| `workspace.rs`, `header.rs`, `sidebar.rs` | 86 px kept free for the lights | `TRAFFIC_LIGHTS` in `app/titlebar` |
| `secondary-` bindings | Command instead of Control | `Mods.secondary` in `window/types`, `app/shortcuts` |
| `mode_menu.rs`, `tools.rs`, `video_menu.rs` | labels ⌘1, ⌘P, ⌘L, ⌘0, ⌥X | `app/mode_menu`, `canvas/tools`, `video/clip_sidebar`, `video/timeline_menu` |
| `updates.rs` | the `osx` channel | `app/updates` |
| `copies.rs` | copies are made at utility priority | `yield_to_others` in `media/copy`, called by `app/copies` |
| `benchmark.rs` | `sync` before measuring | `app/benchmark/library` |
| gpui-component `input`, `kbd`, `scroll` | a Mac's text keys and symbols; bars show while the pointer is over a list when the system says always | `gpui/field_input`, `gpui/menu`, `gpui/menu_select_bar` |
| GPUI `platform/mac` | key names by keyboard layout, input methods, control-click, scrolling by pixels with momentum, held drags repeat, files and folders in one dialog | `window/input_mac.mm`, `shell_mac.mm` |
| GPUI `text_system`, `metal_renderer`, `shaders.metal` | CoreText glyphs at four places across and four down, Metal | `window/text_mac.mm`, `gfx_mac.mm`, `*.metal.inc`, `quarters` in `window/draw` |
| `spectrum-library` | `~/Library/Application Support`; originals are cloned, not copied | `library/place`; the standard library's `copy_file` clones by itself |
| `spectrum-media/hardware.rs` | VideoToolbox, for every format it takes | `media/hardware`, `media/layout` |
| `spectrum-revisions/live.rs` | documents are saved as clones; cache folders are private | no spares in `revisions/publish`, `keep_private` in `revisions/live` |
| `no_replace.rs` | a new document's rename fails if a file came there meanwhile | not matched, on Windows neither: `create` looks first whether anything is there |
| `font_source.rs`, `document_export.rs`, `files.rs` | opens fonts without following links, renames over an export, knows files by inode | the standard library does these alike on every system |
| the velopack crate | `UpdateMac` in the bundle, packages in `~/Library/Caches/velopack` | `velopack/system`, `velopack/install` |
| the ureq crate | web requests; here through the system's own client and proxy settings | `net/client`, `net/urlsession.m` |

Not the same, and known:

- **macOS 15 or later.** Blood's programs run on nothing older; the Rust app
  says 11. `MACOSX_DEPLOYMENT_TARGET=14.0` may do and is untried. No Intel Macs.
- The pointer's place is rounded to a whole device pixel; GPUI keeps fractions.
- `ureq` ignores the proxy set in the system; this version uses it.
- On a device with one channel, Rust plays the average of both sides, and this
  version what Core Audio makes of them.

Not tried for real on a Mac: input methods and the accent menu, a trackpad's
momentum, two screens of different sharpness, and sound (how far what is heard is
from the picture).

The language source, standard library, and packages are readable in a clone of
the Blood repository (`std/`, `pkg/`); its `skills/blood` folder explains the
language and its traps.

## Done when

The Rust app is the specification: same screens, same controls, same words,
same behavior. Nothing is redesigned, left out, or put off as "remaining".
Windows comes first, then macOS. The Windows version is done when all of these
hold, and not before:

1. **Every screen matches side by side.** Both apps are opened on the same
   library in the same window size, and their pictures are compared: layout,
   sizes, colors, words, icons, and states (hover, selected, open menus).
   Only the anti-aliasing of letters may differ.
2. **Every feature and shortcut in the Rust app works**, including Camera RAW,
   TIFF, updates, right-click menus, dragging files in, and history as a tree.
3. **The interaction benchmark passes**: every scenario in
   `apps/spectrum-desktop/src/benchmark` runs against this app, within its
   `interactive` budgets. Budgets are never raised.
4. **It was used with real clicks, typing, drags, and sound** in a real window.
5. The Rust CLI and this one give the same results on the same library, and
   both apps can have one library open and edit it at once.

Do not report it finished, or stop, while any of these is open.

## Windows against Rust

Checked on December 25, 2026, both apps on the same library, on the same PC.

- `parity/driver` opened every screen in both apps with the messages Windows
  sends for a mouse and a keyboard, 73 scripts. What still differs is what
  moves by itself (selection outlines, a stroke half painted, preview
  progress), what Rust draws late, and the list below.
- The benchmark passed five full runs in a row. Rust missed five to seven
  budgets on the same PC.
- All 429 tests pass. Every exported video frame is the same as Rust's.

| | Rust | Blood |
| --- | --- | --- |
| Desktop app, without FFmpeg | 44.3 MB | 17.5 MB |
| Command line | 26.4 MB | 14.7 MB |
| Installer | 108.6 MB | 92.7 MB |
| Memory, library open | 355 MB | 149 MB |
| Memory, editing a photo | 522 MB | 294 MB |
| Memory, editing a canvas | 415 MB | 220 MB |
| Memory, editing a video | 679 MB | 340 MB |
| Open an edited photo | 324 ms | 245 ms |
| Open a very large canvas | 902 ms | 684 ms |
| Zoom a canvas until sharp, p95 | 393 ms | 171 ms |
| Slider to screen, p95 | 17.6 ms | 12.5 ms |
| Scrub a video, p95 | 13.4 ms | 17.6 ms |
| Export 14 s of 1080p, H.264 / ProRes | 4.8 / 9.2 s | 5.2 / 9.1 s |

Time a program under a name `out/quick.ps1` or the like lifts from Windows's
power saving: one started without a window runs on the slow cores, about three
times slower, whichever version it is.

Not tried for real: an input method for Chinese or Japanese, two monitors of
different scale, Windows's Snap layouts, and opening a link or a folder.

Different on purpose, mostly where Rust loses work or shows something late:

- An undone canvas shows at once. Rust waits for the next mouse move.
- A color dragged outside its picker follows the pointer. Rust stops there.
- The Volume slider follows undo.
- A canvas fits a resized window at once. Rust waits for the next mouse move.
- Edits waiting to be saved are saved on close, and edits made during an undo
  are kept. Rust can lose both.
- A brush stroke stops at 4096 points. Rust loses such a stroke.
- Going to a revision of an open video shows it at once.
- Right-clicking through a dialog does nothing.
- The history tree opens in the middle of its view. Rust sometimes centers it
  for a window of another size.
- A new text layer on a Mac has the keyboard at once. Rust's field does not, so
  typing changes tools.
- Going to another branch right after naming one shows that branch's name. Rust's
  field keeps the first name, and gives it to the second branch once it is left.
- The app keeps its library and settings in "Spectrum Blood", not "Spectrum".

### On a Mac

Checked on December 25, 2026, on GitHub's Macs (macOS 26, Apple silicon, a sharp
1920 by 1200 screen): the same 73 scripts with real mouse and keyboard events, and
one for zooming, minimizing, and full screen. What still differs is as on Windows,
and the first and last row of some pictures, where GPUI lets the neighbors in a
texture shine through. The benchmark's feature checks pass. Timed once each:

| | Rust | Blood |
| --- | --- | --- |
| Open an edited photo | 604 ms | 371 ms |
| Open a very large canvas | 3.6 s | 0.8 s |
| Zoom a canvas until sharp | 968 ms | 150 ms |
| Scrub a video | 74 ms | 45 ms |
| Edit an edited photo | 91 ms | 113 ms |
| Resize text | 33 ms | 57 ms |

The last two are slower than Rust. Editing an edited photo took 102 and 113 ms in two
runs and 431 ms in a third, over its budget of 180, on a Mac with three cores that
other jobs may share. Held to three cores, a Windows PC takes 51 to 53 ms, and 13 ms
(as Rust) with all of its cores. Letting the small pictures of a drag overtake its
first full-size one was tried and did not help.

## Parity

One line per Rust source file in `apps/spectrum-desktop/src` as it is matched
and checked against the running Rust app. A file not listed is not done.

| Rust file | Blood file | Checked |
| --- | --- | --- |
| color.rs, color_fields.rs | photo/color, color_sidebar, color_table | photo-sections, photo-sliders, photo-mixer |
| curves.rs | photo/curves | photo-curves |
| histogram.rs | photo/histogram | every photo script |
| compare.rs | photo/view | photo-sections, photo-more, photo-small, photo-large |
| crop.rs | photo/crop, crop_view | photo-crop |
| preview.rs | photo/preview, saves | photo-sliders, photo-more; timed with photo-drag, photo-drag-heavy |
| image_zoom.rs, gesture.rs | photo/zoom, zoom_control, zoom_anim, detail, gesture | photo-zoom, photo-pan; two-finger scrolls only by tests |
| info.rs | photo/info | photo-more, photo-small, photo-large |
| export.rs | export/area | photo-export, photo-grid; not the system's save dialog |
| color_picker.rs, color_text.rs, colors.rs | colors/color_picker, colors/color_text, colors/area | side-picker, side-typed, side-gradient; not Copy and Paste, which would take the person's clipboard |
| gradient_editor.rs | colors/gradient_editor | side-gradient, side-effects |
| canvas_layers.rs | canvas/layer_list, canvas/side | side-layers, side-edit, side-small, side-large |
| canvas_style.rs, layer_styles.rs | canvas/style, canvas/effects | side-look, side-effects, side-drag |
| font_browser.rs, font_lists.rs | canvas/font_browser, canvas/font_lists | side-fonts. After a weight is picked, Rust's canvas keeps the old face; this one shows the new |
| main.rs | main, shortcuts, gpui/run | shell1 to shell4, system-window |
| shortcuts.rs | shortcuts | shell4 and every script that presses keys |
| workspace.rs | state, shell, main, fields | shell1, editors |
| editors.rs | photo/area, canvas/area, video/area | editors |
| titlebar.rs | titlebar, shell | system-window |
| mode_menu.rs | mode_menu, shell | shell4, editors |
| header.rs | header | editors, shell2 |
| sidebar.rs | sidebar | shell1, shell2, small |
| home.rs | home | shell1, small, large |
| project.rs | library | shell1 |
| library.rs | library | shell1, shell2, shell3, system-dialogs |
| grid.rs | grid, thumbs | shell2, shell3, photo-grid |
| marquee.rs | marquee | shell2 |
| kinds.rs | kinds | shell2 |
| picker.rs | picker | shell-picker; placing and replacing an image read only |
| palette.rs | palette, canvas/tools, video/timeline_menu, history/moves | shell1, shell3, timeline-media, history-go |
| settings.rs | settings | shell3, small, large |
| updates.rs | updates | read only, and tests |
| prefs.rs | prefs, colors/area | read only |
| store.rs | store | every script |
| edits.rs | edits | photo-more |
| following.rs | following | history-watch |
| trash.rs | trash | shell3 |
| copies.rs | copies | read only |
| retire.rs | none: the window frees its own pictures | read only |
| theme.rs | theme, gpui/button_theme | every script |
| icons.rs | icons | every script; all 64 drawings are the same as the SVG files |
| controls.rs | controls, gpui/slider | side-typed, timeline-more |
| perf.rs | perf, script | photo-drag, photo-pan |
| rotate.rs | photo/rotate | canvas-arrange |
| crop_tool.rs | photo/crop_tool, canvas/size | canvas-pen |
| stand_ins.rs | photo/stand_ins, canvas/pictures | read only |
| canvas_state.rs | canvas/state, area, whole, cache | canvas-move, canvas-blend |
| canvas_view.rs | canvas/input, drag, view, place | canvas-move, canvas-view, canvas-arrange |
| canvas_split.rs | canvas/split | canvas-blend |
| canvas_stack.rs | canvas/place, pictures, patch | canvas-move, canvas-paint |
| layer_cache.rs | canvas/cache, layers, pictures | canvas-move, canvas-inside |
| layer_detail.rs | canvas/layers, whole, zoom | canvas-view |
| layer_clipboard.rs | canvas/clipboard | canvas-arrange |
| layer_drag.rs | canvas/layer_list | side-layers, canvas-inside |
| layer_masks.rs | canvas/masks | canvas-inside, canvas-paint, canvas-select |
| selection_view.rs | canvas/selection, ants | canvas-select |
| tools.rs, tool_options.rs | canvas/tools, area | canvas-tools, canvas-options |
| tool_panel.rs | canvas/tool_panel | canvas-options |
| zoom.rs | canvas/zoom, photo/zoom_control | canvas-view |
| guides.rs | canvas/guides, drag | canvas-size, canvas-arrange |
| canvas_size.rs | canvas/size | canvas-size |
| eyedropper.rs | canvas/eyedropper | canvas-pen, canvas-options |
| brush.rs | canvas/brush, patch | canvas-paint, canvas-options |
| pen.rs | canvas/pen | canvas-pen |
| unit_drag.rs | canvas/unit_drag | canvas-inside |
| video_state.rs | video/editor, editing | video-editor, history-video |
| video_view.rs | video/monitor | video-editor, video-split |
| video_program.rs, video_preview.rs | video/marks, stage; program/pictures, program, previews | video-editor, timeline-scrub |
| video_timeline.rs | video/timeline_input, timeline_snap | timeline-select, timeline-tools, timeline-more |
| video_layout.rs | video/timeline_layout, timeline_editor | timeline-view, timeline-long |
| video_tracks.rs | video/timeline_view, timeline_tracks | timeline-menus, timeline-view |
| video_menu.rs | video/timeline_menu, clip_edits | timeline-menus |
| video_clips.rs | video/clip_pictures, timeline_paint | timeline-view, timeline-long |
| video_adding.rs | video/adding | timeline-media |
| video_sidebar.rs | video/clip_sidebar, media_sidebar, clip_edits, exports | timeline-more, timeline-media |
| video_speed.rs, video_speed_panel.rs | video/speed_edit, speed_graph, speed_sidebar | timeline-speed |
| video_export.rs | video/forms, format, exports | video-forms, video-export; not the system's save dialog |
| player.rs | video/playback, player; program/player | video-player, video-audio; playing itself only by tests, as it is heard |
| player_view.rs | video/player_view, transport | video-player, video-audio |
| player_open.rs | video/player; program/engine | video-player, video-audio |
| player_decode.rs, audio_out.rs | program/pictures, player, sound_out, sound, speakers | video-player for paused frames; the rest read only, and tests |
| history_layout.rs | history/layout | history-photo, history-branch |
| history_view.rs | history/moves, view, watch, pictures | history-go, history-name, history-watch, history-canvas, history-video |
| history_panel.rs | history/panel | history-photo, history-name, history-small, history-large |
| history_paint.rs | history/tree | every history script |
