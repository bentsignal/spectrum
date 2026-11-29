#!/usr/bin/env bash
# Compares the interaction benchmark's timings of this checkout with a base
# revision on the same machine, so the machine's speed cancels out:
#
#   bash scripts/compare-timing.sh <base-revision> <summary.md>
#
# Builds both with the fast profile, runs them interleaved (base, this,
# base, this), and writes a Markdown summary of what got slower.
set -euo pipefail
repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
base="${1:?usage: compare-timing.sh <base-revision> <summary.md>}"
summary="${2:?usage: compare-timing.sh <base-revision> <summary.md>}"
# Without a Rust or Cargo change the app is the same on both sides.
if git diff --quiet "$base"...HEAD -- '*.rs' '*.toml' Cargo.lock; then
  printf '<!-- spectrum-timing -->\n### Timing compared with `%s`\n\nNo Rust or Cargo change, so nothing to compare.\n' "$base" > "$summary"
  cat "$summary"
  exit 0
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/spectrum-timing.XXXXXX")"
trap 'git worktree remove --force "$work/base" 2>/dev/null || true; rm -rf -- "$work"' EXIT

cargo build --profile fast --locked -p spectrum-desktop
cp target/fast/spectrum-desktop "$work/head"
git worktree add --detach "$work/base" "$base" >/dev/null
# One target directory: only Spectrum's own crates rebuild for the base.
# The fast profile, defined here too for a base that predates it.
fast=(--config 'profile.fast.inherits="release"' --config 'profile.fast.lto=false'
  --config 'profile.fast.codegen-units=16')
(cd "$work/base" && CARGO_TARGET_DIR="$repo_root/target" \
  cargo build "${fast[@]}" --profile fast --locked -p spectrum-desktop)
cp target/fast/spectrum-desktop "$work/base-app"

for round in 1 2; do
  for side in base head; do
    app="$work/head"
    [[ "$side" == base ]] && app="$work/base-app"
    SPECTRUM_DESKTOP="$app" bash scripts/interaction-benchmark.sh --profile ci --report-only \
      --report "$work/$side-$round.json" >/dev/null || true
  done
done
python3 -I scripts/compare-timing.py "$base" "$work"/base-*.json -- "$work"/head-*.json > "$summary"
cat "$summary"
