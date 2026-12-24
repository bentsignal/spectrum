# sp.app

The app. Its screens are the Rust app's, to the pixel: `apps/spectrum-desktop/src` is the reference
for every size, color, word, and gesture. The layout is `sp.flex` (GPUI's), the window and drawing
are `sp.window` (GPUI's too), and `gpui/` holds the elements and widgets between them.

| Files | What they do |
| --- | --- |
| `main`, `gpui/run` | Start, the loop, worker threads, one frame |
| `state` | `App`, `Msg`, and the enums every area adds to |
| `jobs` | Work on other threads: `Work`, `Done`, lanes, flags |
| `gpui/el`, `styled` | Elements and their styles, named as in GPUI |
| `gpui/button*`, `field*`, `menu*`, `slider`, `dialog`, `notice`, `tooltip`, `kbd` | gpui-component's widgets |
| `gpui/frame`, `events`, `paint`, `text` | Places, listeners, and drawing of a frame |
| `controls` | Sliders with a readout, segments, chips, and groups for sidebars |
| `shell`, `titlebar`, `header`, `sidebar`, `grid`, `library`, `palette`, … | Everything around the editors |
| `photo/`, `colors/`, `canvas/`, `video/`, `history/`, `export/` | The editors, an area each |
| `script` | Runs the same script of input as the Rust driver and takes pictures |

## How it works

- **State** is one `App`. A listener is a `Msg`; `update` runs it, then the screen is made again from
  `App` by functions that return `El`. Nothing else changes `App`, except `*_frame` functions, which
  run before each frame, and `on_done`.
- **An area** has its own `…Msg`, `…Work`, `…Done`, and `…Paint` enums and the functions `state`,
  `jobs`, `shell`, `shortcuts`, `fields`, `sidebar`, and `palette` call. `area.blood` in each folder
  lists them; their names and types are fixed, their insides are the area's.
- **Elements** read like GPUI: `div().flex().gap(u(2.0)).px(u(3.0)).child(…).on_click(.Canvas(.Pick(id)))`.
  `u(n)` is GPUI's `n` of its spacing scale (3.5 px each), a bare number is pixels, and rem is 14 px.
  Text is `.say("…")` or `text("…")`; `text_sm()` is 12.25 px and `text_xs()` 10.5 px.
  An element with listeners, `hover`, or `active` needs an `id` that no sibling shares:
  `id_of("row", n)` for one of many.
- **Where something is**: `.mark("name")` keeps an element's last place for `a.ui.at("name")`, as the
  Rust app keeps `Bounds` from a canvas prepaint. A Rust `canvas(…).absolute().size_full()` without an
  inset sits *after* its parent's padding: use a marked `div().absolute().size_full()` child, not a
  mark on the parent, unless the parent has no padding. `.track_scroll("name")` with `a.ui.scroll_at` and
  `scroll_to_item`.
- **Drawing by hand**: `canvas(.Canvas(.Board))` puts the picture in the layout; `paint_board(a, p,
  at, mut pen)` then draws it: `pen.quad`, `fill`, `outline`, `path`, `image`, `icon`, `letters`,
  `within`.
- **Listeners** get `mut ev: Ev`: `ev.x`, `ev.y` (in the window), `ev.at` (the element's place),
  `ev.mods`, `ev.clicks`, `ev.held`, `ev.dx/dy` for the wheel. `ev.stop = true` is
  `stop_propagation`, `ev.prevent = true` is `prevent_default`. The order is GPUI's.
- **Later**: `a.ui.after(ms, msg)`; `a.ui.cancel(id)`. **Again next frame**: `a.ui.moving = true` in a
  `*_frame` function. `a.ui.now` is nanoseconds; `MS` is one millisecond of it.
- **Slow things** go to another thread: `a.send(.Now, .Canvas(.Render { … }))`, done by
  `canvas_work(root, w) -> CanvasDone needs { Away }`, which opens its own `sp.assets.Service`, and
  brought back to `canvas_done(mut a, d)`. Progress on the way: `Desk.tell(…)`. To give up on work
  that is out of date: `a.raise(flag, n)` and `Desk.flag(flag)`.
- **Pictures**: `a.ui.win.image(rgba, w, h)`, `replace_image`, `free_image` (free what you replace).
- **Fields** are made once in `add_…_fields`, drawn with `field(a.ui, key, FieldLook { … })`, and heard
  in `…_field(mut a, f, what)`. Read `a.ui.value(key)`, write `a.ui.set_value(key, text)`.
- **Menus, dialogs, notices**: `open_menu(mut a, menu().item("…", msg), .Pointer)`,
  `open_dialog(mut a, Dialog { … })`, `a.ui.notify(notice(.Success, "…"))`, `a.say_error("…")`.

## Building and checking against Rust

```sh
export PATH="/s/dev/tools/blood-llvm/bin:/s/dev/tools/blood-0.0.22/bin:$PATH"
export FFMPEG_DIR='S:\dev\tools\ffmpeg\ffmpeg-n9.0.2-982-g836df4e858-win64-lgpl-shared-9.0'
export PATH="$PATH:$(cygpath "$FFMPEG_DIR")/bin" LINK="/LIBPATH:$(cygpath -w "$FFMPEG_DIR/lib")"
cd blood
blood check app --all-errors
blood build sp.app.main -o out/app.exe
blood test app
bash parity/driver/compare.sh shell1     # runs parity/driver/scripts/shell1.txt in both apps
```

`parity/driver/build.sh` builds the Rust app with a script driver (25 minutes; reuse the exe that
is there with `RUST=`). `--script FILE` runs the same script here; `script.blood` lists the commands.
`compare.sh` gives each app a fresh copy of the demo library, runs the script, and says how many
pixels differ in each picture and where; `out/compare/diff/NAME` has Rust, Blood, and the difference
side by side. `sheet.py OUT.png PICTURE...` puts many pictures on one sheet. About 80 pixels always
differ: small icons are smoothed a little differently. Anything more is a mistake to find.

The windows are off the screen and get no real input. Never press what opens a system dialog
("Import assets", "From your computer…", a "Choose…" button): it would show on the person's screen.

The demo library, for `open KIND ID` after `project ID`:

| Id | Kind | Name |
| --- | --- | --- |
| `79ce4a4c-172e-43a5-af8d-215e3399402c` | image | src |
| `dc2fde82-86b8-4301-8300-07daad53e5b5` | footage | Drift |
| `9b10e54f-242f-4056-a216-0564843d9f66` | image | Dusk |
| `341c7ea3-e7c4-4690-9750-c1bfeb030ca3` | image | Fractal |
| `3a28d0d8-1cf8-4e6a-8400-7ca69c71e5b2` | audio | Hum |
| `ea61a468-343c-47ef-af0c-eda31822776c` | image | Moss |
| `e938d778-24b1-4fad-8cdf-f053ded0296b` | canvas | Poster |
| `2126329f-6cc8-4f5f-91b4-ac631202556e` | video | Trip |
| `8519adb5-8979-4d33-acae-49bdfce9337b` | project | Sampler |
