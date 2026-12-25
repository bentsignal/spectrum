#!/usr/bin/env bash
# Pictures of every part of the app on a small library of its own, to look at where the Rust app
# cannot be driven beside it, as on a build machine: screens.sh SPECTRUM APP OUT [window].
#
# SPECTRUM is the command line and APP the app. Nothing shows and nothing is heard. On a Mac,
# `window` also opens the app for real and photographs the screen, which is the only way to see what
# AppKit and Metal make of it. The `ffmpeg` command makes the photo and the clip.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cli=$1 app=$2 out=$3
mkdir -p "$out"
out="$(cd "$out" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/spectrum-screens.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
# Windows' programs want paths of their own kind.
own() { if command -v cygpath > /dev/null; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
library="$(own "$work")/library"
export SPECTRUM_LIBRARY="$library" SPECTRUM_CACHE="$(own "$work")/cache"

ask() { "$cli" --library "$library" "$@"; }
# The part of an answer at a path such as `assets.0.id`.
part() { "${PYTHON:-python3}" -c 'import json, sys
found = json.load(sys.stdin)
for key in sys.argv[1].split("."): found = found[int(key)] if key.isdigit() else found[key]
print(found)' "$1" | tr -d '\r'; }

photo="$(own "$work")/Coast.png" clip="$(own "$work")/Clip.mp4"
ffmpeg -hide_banner -loglevel error -f lavfi -i "gradients=s=1800x1200:c0=0x203a5c:c1=0xe8b27a:c2=0x6a2f3b:n=3:seed=4" -frames:v 1 "$photo"
ffmpeg -hide_banner -loglevel error -f lavfi -i "testsrc2=s=1280x720:r=30:d=4" -f lavfi -i "sine=440:d=4" \
  -pix_fmt yuv420p -c:v mpeg4 -q:v 3 -c:a aac "$clip"
project="$(ask import "$photo" "$clip" --new-project "Reise 🌴 日本 שלום" > "$work/made.json" && part project < "$work/made.json")"
image="$(part assets.0.id < "$work/made.json")"
footage="$(part assets.1.id < "$work/made.json")"
canvas="$(ask canvas new Poster --width 1200 --height 800 --project "$project" | part id)"
ask canvas place "$canvas" "$image" > /dev/null
ask canvas --asset "$canvas" add-text "Hamburg AVATAR fi" --x 80 --y 80 > /dev/null
video="$(ask video new Trailer --like "$footage" --project "$project" | part id)"
ask video add "$video" "$footage" > /dev/null

shots="$(own "$out")"
cat > "$work/script.txt" <<S
size 1280 820
wait 1500
shot $shots/home.png
project $project
wait 1500
shot $shots/project.png
click 500 400 right
wait 400
shot $shots/project-menu.png
key escape
wait 300
key secondary-k
wait 500
shot $shots/palette.png
text pos
wait 300
shot $shots/palette-typed.png
key escape
wait 300
open image $image
wait 2500
shot $shots/photo.png
open canvas $canvas
wait 2500
shot $shots/canvas.png
open video $video
wait 2500
shot $shots/video.png
click 322 471
wait 1500
click 322 471
wait 500
state
shot $shots/video-played.png
S
"$app" --library "$library" --script "$(own "$work")/script.txt" 2>&1 | tee "$out/app.txt"
# Every picture was taken, and nothing else was said about any.
[ "$(grep -c '^shot ' "$work/script.txt")" = "$(tr -d '\r' < "$out/app.txt" | grep -c '^shot .*\.png$')" ]

[ "${4:-}" = window ] || exit 0
"$app" --library "$library" > "$out/window.txt" 2>&1 &
running=$!
sleep 8
screencapture -x "$out/window.png" || echo "no picture of the screen: this computer does not allow it"
if ! kill -0 "$running" 2> /dev/null; then
  echo "the app ended by itself:"
  cat "$out/window.txt"
  exit 1
fi
kill "$running"
wait "$running" 2> /dev/null || true
