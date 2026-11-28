"""Summarizes how a change moved the interaction benchmark's timings.

    python3 compare-timing.py <base-name> <base.json>... -- <head.json>...

Each side keeps its best run of every statistic, so one slow moment on a
shared machine does not count. A timing is slower when it rose by more than
25% and by at least 5 ms.
"""

import json
import sys

RATIO = 1.25
FLOOR_MS = 5.0


def best(paths):
    """Per scenario, metric, and statistic: the lowest value across runs."""
    found = {}
    for path in paths:
        try:
            report = json.load(open(path))
        except (OSError, ValueError):
            continue
        for scenario in report.get("scenarios", []):
            for metric, summary in scenario.get("metrics", {}).items():
                stat = "p95" if summary.get("count", 0) >= 5 else "max"
                value = summary.get(stat)
                if value is None:
                    continue
                key = (scenario["scenario"], metric, stat)
                found[key] = min(value, found.get(key, value))
    return found


def main():
    base_name, *rest = sys.argv[1:]
    split = rest.index("--")
    base, head = best(rest[:split]), best(rest[split + 1 :])
    print("<!-- spectrum-timing -->")
    print(f"### Timing compared with `{base_name}`\n")
    if not base or not head:
        print("The benchmark did not finish for both builds, so nothing was compared.")
        return
    slower, faster = [], []
    for key in sorted(base.keys() & head.keys()):
        before, after = base[key], head[key]
        if after > before * RATIO and after - before >= FLOOR_MS:
            slower.append((key, before, after))
        elif before > after * RATIO and before - after >= FLOOR_MS:
            faster.append((key, before, after))
    if slower:
        print(f"**{len(slower)} timing(s) got slower.** Tell the person before merging.\n")
        table(slower)
    else:
        print("Nothing got slower (more than 25% and 5 ms).\n")
    if faster:
        print(f"<details><summary>{len(faster)} timing(s) got faster</summary>\n")
        table(faster)
        print("</details>")
    print("\nBest of two interleaved runs each, on one shared Linux runner.")


def table(rows):
    print("| Scenario | Measure | Before | After | Change |")
    print("| --- | --- | ---: | ---: | ---: |")
    for (scenario, metric, stat), before, after in rows:
        change = (after - before) / before * 100 if before else 0
        print(f"| {scenario} | {metric} {stat} | {before:.1f} | {after:.1f} | {change:+.0f}% |")


main()
