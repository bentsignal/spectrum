#!/usr/bin/env bash
# Runs a script in the Rust app and in this one, each on a fresh copy of the demo library, and says
# where their pictures differ: compare.sh NAME, for scripts/NAME.txt. Pictures go to
# blood/out/compare/{rust,blood,diff}/NAME.
#   ONLY=blood   keeps Rust's pictures of the last run
#   EXE, RUST    the two apps; out/app.exe and out/driver/spectrum-rust.exe unless given
#   DEMO         the library to copy; out/demo unless given
#   BASE         the folder for pictures and copies; out/compare unless given
#   BESIDE       a program of this folder to run meanwhile, given the library and the app's log
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/../.."
name=$1
base="${BASE:-$PWD/out/compare}"
RUST="${RUST:-out/driver/spectrum-rust.exe}" EXE="${EXE:-out/app.exe}" DEMO="${DEMO:-out/demo}"
[ -n "${FFMPEG_DIR:-}" ] && export PATH="$(cygpath "$FFMPEG_DIR")/bin:$PATH"

run() { # rust|blood command...
  local who=$1; shift
  rm -rf "$base/lib-$who/$name" "$base/$who/$name"
  mkdir -p "$base/lib-$who/$name" "$base/$who/$name"
  cp -r "$DEMO" "$base/lib-$who/$name/library"
  python "$here/slow.py" "$here/scripts/$name.txt" "$(cygpath -m "$base/$who/$name")" > "$base/$who/$name/script.txt"
  local library; library="$(cygpath -w "$base/lib-$who/$name/library")"
  local beside=
  if [ -n "${BESIDE:-}" ]; then python "$here/$BESIDE" "$library" "$base/$who/$name/log.txt" & beside=$!; fi
  SPECTRUM_LIBRARY="$library" SPECTRUM_CACHE="$(cygpath -w "$base/cache-$who/$name")" \
    timeout "${T:-300}" "$@" --library "$library" --script "$(cygpath -m "$base/$who/$name/script.txt")" \
    > "$base/$who/$name/log.txt" 2>&1 || { echo "$who failed:"; tail -8 "$base/$who/$name/log.txt"; }
  if [ -n "$beside" ]; then kill "$beside"; wait "$beside" 2>/dev/null; fi
}

[ "${ONLY:-}" = blood ] || run rust "$RUST"
[ "${ONLY:-}" = rust ] || run blood "$EXE"
rm -rf "$base/lib-rust/$name" "$base/lib-blood/$name" "$base/cache-rust/$name" "$base/cache-blood/$name"
python "$here/diff.py" "$base/rust/$name" "$base/blood/$name" "$base/diff/$name"
