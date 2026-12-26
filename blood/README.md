# Spectrum in Blood

Spectrum is written in [Blood](https://blood-lang.org). What it should be is in
[docs/DIRECTION.md](../docs/DIRECTION.md), how it is built in
[docs/ARCHITECTURE.md](../docs/ARCHITECTURE.md), and setup and commands are in
[docs/DEVELOPMENT.md](../docs/DEVELOPMENT.md).

## Rules

- **Never touch the user's library.** Always pass `--library <throwaway dir>` or
  set `SPECTRUM_LIBRARY`: without either, a program opens the real one.
- **Same files.** People open one library with any release, older ones from before
  Blood included: same SQLite schemas, same JSON, same ids. What changes them
  raises the format (`library/format.blood`).
- **Same pixels.** An edit looks the same in every release. Tests hold hashes and
  numbers from the version this one was ported from.
- C is allowed only in FFmpeg, HarfBuzz, and the small window layer (`window/`,
  C++ on Windows, whose DirectWrite has no C interface). Everything else is Blood.
  A Mac adds three small files for what it offers only that way:
  `net/urlsession.m`, `program/speakers_mac.c`, and `velopack/mac.c`.
- What cannot be done fails with a message saying so. Nothing is quietly wrong.

## Packages

Package `sp.<name>` lives in `<name>/`. Dependencies point down this list, mostly.

| Package | Holds |
| --- | --- |
| `time` | flicks, frame rates, timecode |
| `imaging` | pixels, adjustments, the develop pipeline |
| `fonts` | font files, shaping, glyph outlines |
| `raw` | Camera RAW: every format rawler reads, its camera tables, and developing |
| `codecs` | our copy of Blood's image package, without its limit of 67 million pixels |
| `image` | codecs (TIFF is `tiff*.blood` and `fax.blood`), the image document, its commands |
| `canvas` | the canvas document, commands, and renderer |
| `media` | footage and audio through FFmpeg's C API |
| `video` | the video document, commands, and timeline |
| `program` | a video's frames and sound, drawn from its files, and the threads that play and export them |
| `bench` | times footage, audio, and video editing against the budgets, without a window |
| `revisions` | the `.spectrum` revision store |
| `document` | a document with undo, sessions, and files |
| `library` | the library index |
| `assets` | the service the app and CLI save through |
| `net` | reading from the web through the operating system |
| `velopack` | installs, their startup hooks, and applying a release |
| `cli` | the `spectrum` command |
| `flex` | the layout, GPUI's |
| `window` | the window, input, text, and drawing; the only C++ and Objective-C++. [Its README](window/README.md) |
| `app` | the app: [app/README.md](app/README.md) |
| `bsqlite` | our copy of Blood's SQLite package: [its README](bsqlite/README.md) says what we changed |
| `repo` | checks this repository's documents, tasks, and file sizes |

## Style

Files stay under 1,000 lines, split by responsibility. No semicolons. Comments
say why, in plain words, and only where it isn't clear. Public items get one
`///` line. Errors are `fails { sp.base.Fault }` with a message a person can
act on. Mark helpers `priv`. Tests sit in `<name>/<name>_tests.blood`, named as
sentences.

When several people work at once, each adds `--db .blood/<name>` so their builds
do not wait on each other. Never build with `--lto full`.

## Drawing a canvas

`render_document_region_with` and the other `_with` functions keep decoded photos, layers, and text
in the `sp.canvas.Pictures` they are given, and drop what has not been used lately. An open canvas
holds one `Pictures.interactive()` for as long as it is open. The functions without `_with` start
afresh each time. While a stroke is being drawn, `preview_paint_command` gives the canvas to show.

`document/files.blood` checks an unpacked file against its hash once, then writes what the file
was (length, times, and number on disk) beside it in `.<hash>.<ext>.checked`. The file is read
again only when that no longer matches.

## Language notes

Learned writing Spectrum in 0.0.22. The compiler's hints are good: read them.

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
  WAL databases with SQLite on Windows, so a file may be open here and in a
  Spectrum from before Blood at once. Open with `open_waiting` or `open_rw_waiting`, which wait
  their turn; the plain ones fail with `Busy` at once.
- Files Blood opens can be deleted or replaced by others while they are open;
  those older Spectrums open cannot. They remove a document's working copy,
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
- `a * b + c` is never fused; `std.simd.f32x8.fma` rounds once. Exports keep
  the same pixels from release to release only when that choice stays as it is.

## Camera RAW

`sp.raw.decode` gives the samples, `develop` a picture, `info` the metadata, and
`thumbnail` and `preview` what the camera stored. Files pick their reader by
content, as in rawler. Everything else opens photos through `Image.photo`,
`Image.pixels`, and `Image.proxy` in `sp.image`, which know RAW from the rest;
`read_picture` with a path does not.

Results equal those of rawler, which it was ported from, to the last bit.

Why a file cannot be opened is said in the words of `raw/refusals.blood` and
`image/tiff_refusals.blood`.

## Playing, previewing, and exporting video

`sp.program.run` starts the engine's threads and lends the app's loop an
`Engine`: `player`, `previews`, `copies`, `exports`, and `waveforms`. Nothing
called on it waits. `program/engine.blood` shows the loop; `sp.assets.LibraryFiles`
gives the engine a library's files, `sp.program.Loop` wakes the app when a paused
frame is ready, and `Service.clip_to_play` what the player
opens. `bench/` times it without a window or sound, against the app's
budgets: `bench [--window] <new folder> <footage> <photo> <song> [scenario...]`.
Give `--window` on a busy machine: Windows gives a program without a window its
processor turns several times later, so timings without one say little.

Direct3D decoders get one thread: every further one adds a full-size surface to
the pool (4K: about 1 GB in all) and decodes nothing faster. Playback copies (MPEG-2)
decode on eight: a scrub decodes up to eight of their frames for each picture, and
gains nothing past that. swscale working on a picture in bands puts brightness in
the wrong rows when its output has color at half the height (4:2:0), so those
pictures go to FFmpeg's own threads as one (`media/convert.blood`).

## Two systems

HarfBuzz is compiled in from `third_party`. On a Mac everything else is a
framework of the system's, named in each `package.blood` under `macos`; on Windows
`LINK` names FFmpeg's libraries, as `LIBRARY_PATH` does on a Mac. `pack.sh` makes
the Velopack release and the disk image.

From another system, `blood build sp.app.main --emit ir --target macos-arm64`
checks all Blood code for a Mac, down to calls that only Windows has. It refuses
`fonts/harfbuzz.cc`, whose include leaves the package: try it on a copy where that
file is empty. A foreign call is left out only behind `if std.os.target() is .MacOs`
itself, not behind a constant with that value.

Known limits: macOS 15 or later and no Intel Macs, as Blood's programs run on
nothing older; no Linux, which has no window layer yet. Scripts find a window's
buttons at 18, 19 on a Mac, and 86 px stay free for them (`TRAFFIC_LIGHTS` in
`app/titlebar.blood`).

The language source, standard library, and packages are readable in a clone of the
Blood repository (`std/`, `pkg/`); its `skills/blood` folder explains the language
and its traps, and `blood guide` tells the most of it.
