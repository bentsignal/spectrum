# Screens

Runs scripts of clicks and typing in the app and compares what it shows.

| File | What it does |
| --- | --- |
| `screens.sh SPECTRUM APP OUT [window]` | Pictures of every part of the app, on a small library it makes. CI runs it |
| `update.py PACKAGES VERSION OUT` | Installs the stable release, updates it, and checks the library is as it was. Only for throwaway computers; the release workflow runs it |
| `compare.sh NAME` | Runs `scripts/NAME.txt` in two builds, `BEFORE` and `AFTER`, each on a fresh copy of a library, and says how many pixels differ in each picture and where |
| `all.sh LIBRARIES [NAMES...]` | The same for every script |
| `real.py` | Sends one app the messages Windows sends for a mouse and a keyboard. The window is off the screen and nothing goes to any other |
| `measure.py` | How much memory an app holds and how long things take while it runs a script. Windows only |
| `history_library.py`, `long.py` | Make the libraries some scripts name, from the demo library |
| `history_beside.py` | Edits the photo from the command line while `history-watch` runs |
| `sheet.py OUT.png PICTURE...` | Puts many pictures on one sheet |

`app/script.blood` lists a script's commands. `compare.sh` leaves both pictures and
the difference side by side in `out/compare/diff/NAME`. What moves by itself always
differs a little: selection outlines, a stroke half painted, preview progress.

Never press what opens a system dialog ("Import assets", "From your computer…", a
"Choose…" button) without the script's `dialog` command: it would show on the
person's screen.

The scripts use a demo library, which is kept on the build machine and not in Git,
with these assets for `open KIND ID` after `project ID`:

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
