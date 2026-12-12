#!/usr/bin/env python3
"""Check the urg coverage dashboard against minimum thresholds.

Usage: check_coverage.py [report_dir]
Defaults are intentionally a little below the current baseline so the check
catches real regressions, not noise.
"""
import os
import sys

THRESHOLDS = {
    "total": 75.0,
    "line": 90.0,
    "cond": 70.0,
    "toggle": 50.0,
    "fsm": 50.0,
    "branch": 85.0,
    "group": 80.0,
}


def main() -> int:
    report_dir = sys.argv[1] if len(sys.argv) > 1 else "build/uvm_top/cov_report"
    path = os.path.join(report_dir, "dashboard.txt")
    try:
        lines = open(path).read().splitlines()
    except OSError:
        print(f"coverage dashboard not found: {path}", file=sys.stderr)
        return 2

    scores = None
    for i, line in enumerate(lines):
        if line.strip().startswith("Total Coverage Summary"):
            for follow in lines[i + 1:i + 5]:
                parts = follow.split()
                if len(parts) >= 7 and all(_is_number(p) for p in parts[:7]):
                    scores = [float(p) for p in parts[:7]]
                    break
            break

    if scores is None:
        print("could not parse Total Coverage Summary", file=sys.stderr)
        return 2

    names = ["total", "line", "cond", "toggle", "fsm", "branch", "group"]
    failed = []
    print("coverage check (minimum -> actual):")
    for name, value in zip(names, scores):
        limit = THRESHOLDS[name]
        status = "ok" if value >= limit else "FAIL"
        print(f"  {name:7s} {limit:6.2f} -> {value:6.2f}  [{status}]")
        if value < limit:
            failed.append(name)

    if failed:
        print("coverage below threshold: " + ", ".join(failed), file=sys.stderr)
        return 1
    return 0


def _is_number(text: str) -> bool:
    try:
        float(text)
        return True
    except ValueError:
        return False


if __name__ == "__main__":
    sys.exit(main())
