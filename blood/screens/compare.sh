#!/usr/bin/env bash
# Runs a script in two builds of the app, each on a fresh copy of the demo library, and says
# where their pictures differ: compare.sh NAME, for scripts/NAME.txt. Both get the messages Windows
# sends for a mouse and a keyboard, from real.py. Pictures go to blood/out/compare/{before,after,diff}/NAME.
#   ONLY=after   keeps the older pictures of the last run
#   BEFORE       the build to compare with
#   AFTER        the newer one; out/spectrum/spectrum-desktop.exe unless given
#   DEMO         the library to copy; out/demo unless given
#   BASE         the folder for pictures and copies; out/compare unless given
#   BESIDE       a program of this folder to run meanwhile, given the library and the app's log
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/.."
name=$1
base="${BASE:-$PWD/out/compare}"
BEFORE="${BEFORE:?names the build to compare with}" AFTER="${AFTER:-out/spectrum/spectrum-desktop.exe}" DEMO="${DEMO:-out/demo}"
[ -n "${FFMPEG_DIR:-}" ] && export PATH="$(cygpath "$FFMPEG_DIR")/bin:$PATH"

run() { # before|after command...
  local who=$1; shift
  rm -rf "$base/lib-$who/$name" "$base/$who/$name"
  mkdir -p "$base/lib-$who/$name" "$base/$who/$name"
  cp -r "$DEMO" "$base/lib-$who/$name/library"
  local library; library="$(cygpath -w "$base/lib-$who/$name/library")"
  local beside=
  if [ -n "${BESIDE:-}" ]; then python "$here/$BESIDE" "$library" "$base/$who/$name/log.txt" & beside=$!; fi
  SPECTRUM_CACHE="$(cygpath -w "$base/cache-$who/$name")" timeout "${T:-600}" \
    python "$here/real.py" "$(cygpath -w "$1")" "$library" "$here/scripts/$name.txt" "$(cygpath -w "$base/$who/$name")" \
    || { echo "$who failed:"; tail -8 "$base/$who/$name/app.txt"; }
  if [ -n "$beside" ]; then kill "$beside"; wait "$beside" 2>/dev/null; fi
}

[ "${ONLY:-}" = after ] || run before "$BEFORE"
[ "${ONLY:-}" = before ] || run after "$AFTER"
rm -rf "$base/lib-before/$name" "$base/lib-after/$name" "$base/cache-before/$name" "$base/cache-after/$name"
python "$here/diff.py" "$base/before/$name" "$base/after/$name" "$base/diff/$name"
