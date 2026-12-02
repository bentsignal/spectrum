"""Compares two builds' interaction benchmark reports, run on one machine.

    python3 compare-releases.py <baseline-name> <candidate-name> \
        <baseline.json>... -- <candidate.json>...

Each timing is the median of its runs. The candidate is slower when its
median is more than 25% and at least 20 ms above the baseline's (faster
likewise), so the machine's speed cancels out and small noise does not count.
The fixed budgets are targets: missing one is reported, never a failure.
Exits 1 when a timing got slower or a feature broke.
"""

import json
import statistics
import sys

RATIO = 1.25
FLOOR_MS = 20.0


def load(paths):
    reports = []
    for path in paths:
        try:
            with open(path) as file:
                reports.append(json.load(file))
        except (OSError, ValueError):
            reports.append(None)
    return reports


def timings(reports):
    """Per scenario, metric, and statistic: each run's value."""
    found = {}
    for report in filter(None, reports):
        for scenario in report.get("scenarios", []):
            for metric, summary in scenario.get("metrics", {}).items():
                stat = "p95" if summary.get("count", 0) >= 5 else "max"
                if summary.get(stat) is not None:
                    key = (scenario["scenario"], metric, stat)
                    found.setdefault(key, []).append(summary[stat])
    return {key: statistics.median(values) for key, values in found.items()}


def targets(reports):
    """Per budgeted check: its budget and the median of its runs."""
    found = {}
    for report in filter(None, reports):
        for scenario in report.get("scenarios", []):
            for check in scenario.get("checks", []):
                key = (scenario["scenario"], check["metric"], check["stat"])
                found.setdefault(key, (check["budget"], []))[1].append(check["value"])
    return {key: (budget, statistics.median(values)) for key, (budget, values) in found.items()}


def broken(reports):
    problems = []
    for run, report in enumerate(reports, 1):
        if report is None:
            problems.append(f"run {run}: the benchmark did not finish")
            continue
        problems += [f"run {run}: {failure}" for failure in report.get("gate_failures", [])]
        for scenario in report.get("scenarios", []):
            if scenario.get("problem"):
                problems.append(f"run {run}: {scenario['scenario']}: {scenario['problem']}")
    return problems


def table(rows, base_name, head_name):
    width = max(len(f"{s} {m} {t}") for (s, m, t), _, _ in rows)
    print(f"  {'':<{width}}  {base_name:>12}  {head_name:>12}  change")
    for (scenario, metric, stat), before, after in rows:
        change = (after - before) / before * 100 if before else 0
        name = f"{scenario} {metric} {stat}"
        print(f"  {name:<{width}}  {before:>9.1f} ms  {after:>9.1f} ms  {change:+.0f}%")


def main():
    base_name, head_name, *rest = sys.argv[1:]
    split = rest.index("--")
    base_reports, head_reports = load(rest[:split]), load(rest[split + 1 :])
    base, head = timings(base_reports), timings(head_reports)
    slower, faster = [], []
    for key in sorted(base.keys() & head.keys()):
        before, after = base[key], head[key]
        if after > before * RATIO and after - before >= FLOOR_MS:
            slower.append((key, before, after))
        elif before > after * RATIO and before - after >= FLOOR_MS:
            faster.append((key, before, after))

    problems = broken(head_reports)
    runs = f"median of {len(head_reports)} runs each"
    if problems:
        print(f"{head_name} has broken features or errors:")
        print("\n".join(f"  {problem}" for problem in problems))
    if slower:
        print(f"\nSLOWER: {len(slower)} timing(s) in {head_name} than {base_name} ({runs}):")
        table(slower, base_name, head_name)
    else:
        print(f"\nNothing in {head_name} is slower than {base_name} "
              f"(more than 25% and 20 ms; {runs}).")
    if faster:
        print(f"\nFaster: {len(faster)} timing(s):")
        table(faster, base_name, head_name)

    base_targets, missed = targets(base_reports), []
    for key, (budget, value) in sorted(targets(head_reports).items()):
        if value > budget:
            missed.append((key, budget, value, base_targets.get(key, (None, None))[1]))
    if missed:
        print("\nTargets not yet met (not a failure):")
        for (scenario, metric, stat), budget, value, before in missed:
            was = f", {base_name} {before:.1f}" if before is not None else ""
            print(f"  {scenario} {metric} {stat} = {value:.1f} (target {budget:.0f}{was})")
    sys.exit(1 if slower or problems else 0)


main()
