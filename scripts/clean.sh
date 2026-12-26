#!/usr/bin/env bash
# Keeps build output from filling the disk: clean.sh [--dry-run] [--days N].
#
# For each Git worktree of this repository it removes the build output when the
# worktree's branch is already in origin/main (its pull request merged), or when
# nothing was built there for N days (3 unless told). That is blood/.blood,
# blood/out, and target/, which older branches have. It never touches source.
set -euo pipefail
cd "$(dirname "$0")/.."
dry= days=3
while [ $# -gt 0 ]; do
  case "$1" in
  --dry-run) dry=1 ;;
  --days) days="${2:?--days needs a number}"; shift ;;
  *) echo "unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done
git fetch --quiet origin main || true

clean() { # WORKTREE BRANCH
  local output why=
  if [ -n "$2" ] && [ "$2" != main ] && git merge-base --is-ancestor "$2" origin/main; then why="its branch is merged"; fi
  for output in "$1/blood/.blood" "$1/blood/out" "$1/target"; do
    [ -d "$output" ] || continue
    # A build touches the folders directly inside.
    if [ -n "$why" ]; then echo "$output: remove ($why)"
    elif [ -z "$(find "$output" -maxdepth 2 -mtime "-$days" -print -quit)" ]; then echo "$output: remove (nothing was built there for $days days)"
    else echo "$output: keep"; continue
    fi
    [ -n "$dry" ] || rm -rf -- "$output"
  done
}

worktree= branch=
while IFS= read -r line; do
  case "$line" in
  "worktree "*) worktree="${line#worktree }" ;;
  "branch refs/heads/"*) branch="${line#branch refs/heads/}" ;;
  "") [ -z "$worktree" ] || clean "$worktree" "$branch"; worktree= branch= ;;
  esac
done < <(git worktree list --porcelain; echo)
