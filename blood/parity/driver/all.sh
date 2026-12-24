#!/usr/bin/env bash
# Compares every script's pictures: all.sh LIBRARIES [NAMES...]. LIBRARIES holds the libraries the
# scripts name in `DEMO=out/NAME`: demo, branched (history_library.py), and long (long.py). Rust's
# pictures are taken once; REDO=1 takes them again. EXE, RUST, and BASE are compare.sh's. What each
# script found goes to BASE/NAME.txt; the pictures that differ by more than SOME pixels are listed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
libraries=$1; shift
cd "$here/../.."
export BASE="${BASE:-$PWD/out/compare}"
[ $# -gt 0 ] || set -- $(cd "$here/scripts" && ls *.txt | sed 's/\.txt$//')
for name in "$@"; do
  script="$here/scripts/$name.txt"
  demo=$(sed -n 's/^#.*DEMO=out\/\([a-z]*\).*/\1/p' "$script" | head -1)
  beside=$(sed -n 's/^#.*BESIDE=\([a-z_.]*\).*/\1/p' "$script" | head -1)
  only=blood
  { [ "${REDO:-}" = 1 ] || [ ! -d "$BASE/rust/$name" ] || [ "$script" -nt "$BASE/rust/$name/script.txt" ]; } && only=
  ONLY=$only DEMO="$libraries/${demo:-demo}" BESIDE=$beside "$here/compare.sh" "$name" > "$BASE/$name.txt" 2>&1
  awk -v name="$name" -v some="${SOME:-400}" '
    /px differ/ { n++; if ($2 > some) { bad++; line = line "\n    " $0 } next } { other = other "\n    " $0 }
    END { printf "%-20s %3d pictures, %3d differ%s%s\n", name, n, bad, line, other }' "$BASE/$name.txt"
done
