#!/usr/bin/env bash
# Checks that a build is not slower than a baseline, on this machine:
#
#   bash scripts/compare-releases.sh [--runs N] [<baseline> [<candidate>]]
#
# Each side is a release tag (its macOS download is fetched) or a path to a
# spectrum-desktop executable or .app. The baseline defaults to the latest
# stable release and the candidate to the newest nightly; to measure work in
# progress, pass `v0.1.N target/release/spectrum-desktop`.
#
# Runs the interaction benchmark N times per side (default 3), alternating
# sides, and compares medians: a timing more than 25% and 20 ms slower, or a
# broken feature, fails. The fixed budgets are shown as targets only. Run it
# with nothing else heavy on the machine; the user's Mac decides promotions.
set -euo pipefail
repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
runs=3
if [[ "${1:-}" == --runs ]]; then
  runs="${2:?--runs needs a count}"
  shift 2
fi
repo=bentsignal/spectrum
baseline="${1:-$(gh release view -R "$repo" --json tagName -q .tagName)}"
candidate="${2:-$(gh release list -R "$repo" --limit 50 --json tagName -q \
  '[.[] | select(.tagName | endswith("-nightly"))][0].tagName')}"

work="$(mktemp -d "${TMPDIR:-/tmp}/spectrum-compare.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT

# Prints the executable for a tag or path, fetching a tag's macOS download.
executable() {
  local side="$1" name="$2"
  if [[ -d "$side" && "$side" == *.app ]]; then
    echo "$side/Contents/MacOS/spectrum-desktop"
  elif [[ -f "$side" ]]; then
    echo "$side"
  else
    [[ "$(uname -s)" == Darwin ]] || { echo "Release tags need macOS; pass a path." >&2; exit 2; }
    gh release download "$side" -R "$repo" -p '*-macOS.dmg' -D "$work/$name" >&2
    local mount="$work/$name/mount"
    hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$work/$name"/*-macOS.dmg >/dev/null
    ditto "$mount"/*.app "$work/$name/app.app"
    hdiutil detach "$mount" >/dev/null
    echo "$work/$name/app.app/Contents/MacOS/spectrum-desktop"
  fi
}
base_app="$(executable "$baseline" base)"
head_app="$(executable "$candidate" head)"

echo "Comparing $candidate with $baseline, $runs runs each." >&2
for round in $(seq "$runs"); do
  for side in base head; do
    app="$head_app"
    [[ "$side" == base ]] && app="$base_app"
    echo "Run $round: $side" >&2
    SPECTRUM_DESKTOP="$app" bash scripts/interaction-benchmark.sh --report-only \
      --report "$work/$side-$round.json" >/dev/null 2>&1 || true
  done
done
python3 -I scripts/compare-releases.py "$baseline" "$candidate" \
  "$work"/base-*.json -- "$work"/head-*.json
