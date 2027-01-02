# Spectrum CLI

One executable, `spectrum`, controls the library and every editor. Successful
commands print JSON to stdout; failures print `{"ok": false, "error": ...}` to
stderr and exit nonzero. `--help` works at every level. Help, schemas, and
benchmarks do not create a library.

`--library <directory>` or `SPECTRUM_LIBRARY` selects a library; otherwise the
default library in Spectrum's application-data directory is used. In packages,
`spectrum` is the desktop executable started under that name. A dev build (of
a pull request) keeps its own library. `spectrum library` reports the
library's storage `format`; a library saved by a newer Spectrum is refused
unless `--open-newer-library` is given.

## Agents and history

Every asset's history is a tree of revisions; the person and each agent have
their own place in it, and nothing is overwritten. By default the CLI works
**together** with the person: it starts from the revision the person is on,
and the person (and the open asset in the app) follows its edits until they
edit something themselves. Their edit branches, and the CLI's next command
starts again from it. Before starting, ask the person whether to work together
or separately.

```sh
spectrum agent start <asset> --mode separate --name "Claude"   # prints a session
spectrum images --asset <image> --session <session> edit --exposure 0.5
spectrum agent status <asset> --session <session>
spectrum canvas --asset <canvas> history          # revisions, sessions, names
spectrum canvas --asset <canvas> history --search "warm"   # adds "matches"
spectrum canvas --asset <canvas> history-jump <revision>
spectrum canvas --asset <canvas> history-jump --to-session <session>
spectrum canvas --asset <canvas> history-name <revision> "Warm look"   # or --clear
spectrum canvas --asset <canvas> history-preview <revision> [--size 256]
```

A separate session never moves the person. `SPECTRUM_SESSION` can stand in for
`--session`. `history-jump` moves only the session running the command; with
`--to-session` it goes to where that session is, and editing there branches.
`history-name` names the branch holding the revision: the name goes on the
revision that began it, so it names the branch however long it grows. Naming
is not an edit, so it adds no revision. Search matches names, edit descriptions, and
who made them. `history-preview` renders a revision once, without moving
anyone, and prints the file. The same commands work on `images`.

## Library commands

These take asset UUIDs as arguments.

```sh
spectrum library [--unassigned]
spectrum import <files...> [--project <uuid> | --new-project "Trip"]   # images, footage, audio
spectrum images import <files...> [--project <uuid> | --new-project "Trip"]
spectrum imports
spectrum projects list|create|show|rename|delete|add|remove
spectrum projects export <project> <file.spectrum>   # one file outside the library
spectrum projects import <file.spectrum> [--name "Trip"]   # as a new project with new asset UUIDs
spectrum rename <asset> "New name"
spectrum copy <asset>           # a canvas copy also copies its images
spectrum delete <asset>         # to the trash for 30 days
spectrum trash list|restore <asset>|empty
spectrum images list
spectrum images adjust <image> '{"exposure":0.4,"vibrance":12}'
spectrum images apply-edits <from-image> <image>...   # crop included
spectrum images command <image> '{"action":"reset"}'
spectrum images export <image> out.jpg [--quality 90] [--max-size 3200]
spectrum canvas list
spectrum canvas new "Poster" [--width 1920 --height 1080 --background 18191dff --project <uuid>]
spectrum canvas place <canvas> <image>
spectrum canvas command <canvas> '[{"command":"add_text","text":"Hi","name":null,"font_size":48,"color":[255,255,255,255],"x":0,"y":0}]'
spectrum canvas export <canvas> out.png [--max-size 2048]
spectrum footage list | info <footage>
spectrum footage frame <footage> out.png --at 00:00:01:12 [--max-size 1920]   # or 1.5, 36f
spectrum footage prepare <footage>   # the playback copy the app makes on its own
spectrum footage export <footage> out.mp4   # the imported file, unchanged
spectrum audio list | info <audio> | export <audio> out.wav
spectrum video new "Cut" [--like <footage> | --width 3840 --height 2160 --rate 59.94] [--project <uuid>]
spectrum video add <video> <asset> [--at 00:00:02:00] [--track <id>] [--insert]
spectrum video speed <video> <clip> --velocity "0=100,1s=25,2s=-100" [--curve smooth] [--interpolate motion] [--sound follow]
spectrum video speed <video> <clip> --remap "0=2s,1s=2s,3s=0" | --normal
spectrum video speed <video> <clip> --freeze 1s [--hold 2s] | --reverse | --as velocity|remap
spectrum video command <video> '[{"command":"split","at":705600000,"clips":[]}]'
spectrum video inspect | frame <video> out.png --at 3s | export <video> out.mp4 [--codec h264|hevc|prores] [--width --height --rate --bitrate --from --to]
spectrum video settings <video> [--width 3840 --height 2160 --rate 59.94 --background 101010]
spectrum video fade <video> <clip> [--in 1s] [--out 15f]   # picture and sound
spectrum video copy <video> 3,4 --at 10s   # with their linked sound, onto tracks with room
spectrum video marker <video> --at 1:05 --name Chorus | --id <marker> [--name --at | --delete]
spectrum schema
```

Footage (video with its sound) and audio are copied into the library's media
store on import, so the originals can be deleted. `info` lists the picture's
size, exact frame rate, frame count, codec, and every sound track. A video's
commands (`spectrum video schema`) place, move, trim, ripple, roll, slip,
slide, cut, paste, and delete clips, freeze or reverse them, and add, rename,
move, or delete markers; JSON times are flicks (1/705,600,000 s).

`projects export` moves a project to another library, such as the one dev
builds open. It writes the project's assets, and any asset its canvases and
videos use that is not in it (footage a video cuts, say), to one `.spectrum`
file outside the library (added when the name lacks it): an uncompressed tar
that any tar program opens, of `project.json` first, `documents/` with each
one's current document, and `files/` with its originals, named by content. The
library is only read, and its history stays behind. `projects import` adds the
file to the library it runs on as a new project (a taken name gets a number)
whose assets get new UUIDs, which canvases and videos now use; `was` lists
each old UUID in the same order. A damaged file imports nothing.

A placed image stays linked: editing the image updates every canvas that uses
it, and canvas exports render its current edits. Exports must be outside the
library. `command` takes one command object or an array; a canvas array applies
as one revision.

## Editor commands

These edit one asset chosen with `--asset <uuid>`. Canvas layer IDs are local to
the canvas.

```sh
spectrum images --asset <image> inspect
spectrum images --asset <image> edit --exposure -0.35 --highlights -28
spectrum images --asset <image> crop --x 0.05 --y 0.05 --width 0.9 --height 0.85
spectrum images --asset <image> curve master --points '0,0;0.4,0.55;1,1'
spectrum images --asset <image> hsl blue --saturation -20
spectrum images --asset <image> grade shadows --hue 210 --saturation 15
spectrum images --asset <image> rotate | flip --vertical | reset
spectrum images --asset <image> undo | redo | history | history-jump <revision>
spectrum canvas --asset <canvas> inspect
spectrum canvas --asset <canvas> add-text "Hello" --x 100 --y 100
spectrum canvas --asset <canvas> selection magic-wand 40 30 --tolerance 24
spectrum canvas --asset <canvas> run '{"command":"undo"}'
spectrum canvas --asset <canvas> history
```

Image commands: inspect, edit, crop, hsl, curve, grade, spot, rotate, flip,
reset, undo, redo, history, history-jump, and run. Canvas commands cover text,
images, shapes, paths, painting and Clone Stamp, selections, masks, clipping,
blend modes, layer styles and gradients, transforms, alignment, guides,
typography and fonts (`font-list --system` finds installed fonts to embed with
`font-import`), `sample` (the color at a pixel), layer copy and paste, history,
and raw `run`. `spectrum images schema` and `spectrum canvas schema` describe
each command protocol with examples.

## Benchmarks

```sh
spectrum images benchmark --strict
spectrum canvas benchmark --strict
```

Both accept `--profile hosted-ci` for shared-runner budgets. Reports separate
targets from regression budgets; `--strict` exits nonzero when a budget is missed.
