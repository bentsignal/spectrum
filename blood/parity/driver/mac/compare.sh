#!/usr/bin/env bash
# Runs scripts in the Rust app and in this one on a Mac, each on a fresh copy of the library, and says
# where their pictures differ: compare.sh LIBRARIES OUT NAMES... RUST and EXE are the two apps, and
# PYTHON the one that has what real.py needs. SPECTRUM, the command line program, is for scripts that
# have someone else edit meanwhile. mac/scripts has those only a Mac runs. Pictures go to OUT/{rust,blood,diff}/NAME.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
libraries=$1 out=$2; shift 2
mkdir -p "$out"
for name in "$@"; do
  script="$here/../scripts/$name.txt"; [ -f "$script" ] || script="$here/scripts/$name.txt"
  demo=$(sed -n 's/^#.*DEMO=out\/\([a-z]*\).*/\1/p' "$script" | head -1)
  beside=$(sed -n 's/^#.*BESIDE=\([a-z_.]*\).*/\1/p' "$script" | head -1)
  for who in rust blood; do
    work="$(mktemp -d)"
    cp -R "$libraries/${demo:-demo}" "$work/library"
    app=$RUST; [ $who = blood ] && app=$EXE
    other=
    if [ -n "$beside" ]; then "$PYTHON" "$here/../$beside" "$work/library" "$out/$who/$name/said.txt" > "$out/$name.$who.beside.txt" 2>&1 & other=$!; fi
    SPECTRUM_CACHE="$work/cache" "$PYTHON" "$here/real.py" "$app" "$work/library" "$script" "$out/$who/$name" > "$out/$name.$who.txt" 2>&1 ||
      { echo "$name: $who failed: $(tail -3 "$out/$name.$who.txt" | tr '\n' ' ')"; tail -5 "$out/$who/$name/app.txt"; }
    if [ -n "$other" ]; then kill "$other"; wait "$other" 2>/dev/null; fi
    rm -rf "$work"
  done
  "$PYTHON" "$here/../diff.py" "$out/rust/$name" "$out/blood/$name" "$out/diff/$name" > "$out/$name.txt" 2>&1
  echo "== $name"; cat "$out/$name.txt"
done
