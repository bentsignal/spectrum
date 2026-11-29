#!/usr/bin/env bash
# Posts the timing summary on a pull request, replacing the previous one.
#
#   bash scripts/post-timing.sh <pull-request-number> <summary.md>
set -euo pipefail
number="${1:?}"
summary="${2:?}"
[[ -s "$summary" ]] || printf '<!-- spectrum-timing -->\n### Timing\n\nThe timing comparison did not run to the end; see the CI log.\n' > "$summary"
repo="${GITHUB_REPOSITORY:?}"
existing="$(gh api "repos/$repo/issues/$number/comments" --paginate \
  --jq '.[] | select(.body | startswith("<!-- spectrum-timing -->")) | .id' | tail -n 1)"
if [[ -n "$existing" ]]; then
  gh api -X PATCH "repos/$repo/issues/comments/$existing" -F "body=@$summary" >/dev/null
else
  gh api -X POST "repos/$repo/issues/$number/comments" -F "body=@$summary" >/dev/null
fi
