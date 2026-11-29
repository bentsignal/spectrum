"""Summarizes how a change moved the interaction benchmark's timings.

    python3 compare-timing.py <base-name> <base.json>... -- <head.json>...

A timing counts as slower only when every run of the change was slower than
every run of the base, by more than 25% and at least 5 ms (faster likewise),
so one uneven moment on a shared machine does not count either way. Only
measures sampled at least five times are compared, by their 95th
percentile; the maximum of a few samples swings too much to judge.
"""

import json
import sys

RATIO = 1.25
FLOOR_MS = 5.0


def ranges(paths):
    """Per scenario, metric, and statistic: the lowest and highest value
    across runs."""
    found = {}
    for path in paths:
        try:
            report = json.load(open(path))
        except (OSError, ValueError):
            continue
        for scenario in report.get("scenarios", []):
            for metric, summary in scenario.get("metrics", {}).items():
                if summary.get("count", 0) < 5:
                    continue
                stat = "p95"
                value = summary.get(stat)
                if value is None:
                    continue
                key = (scenario["scenario"], metric, stat)
                low, high = found.get(key, (value, value))
                found[key] = (min(low, value), max(high, value))
    return found


def main():
    base_name, *rest = sys.argv[1:]
    split = rest.index("--")
    base, head = ranges(rest[:split]), ranges(rest[split + 1 :])
    print("<!-- spectrum-timing -->")
    print(f"### Timing compared with `{base_name}`\n")
    if not base or not head:
        print("The benchmark did not finish for both builds, so nothing was compared.")
        return
    slower, faster = [], []
    for key in sorted(base.keys() & head.keys()):
        (base_low, base_high), (head_low, head_high) = base[key], head[key]
        if head_low > base_high * RATIO and head_low - base_high >= FLOOR_MS:
            slower.append((key, base_high, head_low))
        elif base_low > head_high * RATIO and base_low - head_high >= FLOOR_MS:
            faster.append((key, base_low, head_high))
    if slower:
        print(f"**{len(slower)} timing(s) got slower.** Tell the person before merging.\n")
        table(slower)
    else:
        print("Nothing got slower in every run (more than 25% and 5 ms).\n")
    if faster:
        print(f"<details><summary>{len(faster)} timing(s) got faster</summary>\n")
        table(faster)
        print("</details>")
    print("\nTwo interleaved runs each on one shared Linux runner; a change counts only")
    print("when every run agrees. Before and After are the closest runs.")


def table(rows):
    print("| Scenario | Measure | Before | After | Change |")
    print("| --- | --- | ---: | ---: | ---: |")
    for (scenario, metric, stat), before, after in rows:
        change = (after - before) / before * 100 if before else 0
        print(f"| {scenario} | {metric} {stat} | {before:.1f} | {after:.1f} | {change:+.0f}% |")


main()
