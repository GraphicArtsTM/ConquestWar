#!/usr/bin/env python3
"""Queue lab (stage 8e): plays matchmaking queues with tests/queue.luau and prints a report.

    python3 scripts/queuelab.py                         # every queued mode, every rate, live rules
    python3 scripts/queuelab.py --mode ranked_duel      # one mode
    python3 scripts/queuelab.py --rates 0.25,0.5,1      # thin queues only
    python3 scripts/queuelab.py --compare old           # live rules next to a named variant
    python3 scripts/queuelab.py --set rankedTwoWait=120 # try one rule change against the live rules
    python3 scripts/queuelab.py --check                 # exit 1 when a target in TARGETS is missed

Rates are searches per minute into one mode's queue (0.5 = a quiet hour of a new game,
16 = a busy evening). Every cell is averaged over several seeds of many simulated hours.
Needs lune on PATH; run from anywhere.
"""

import argparse
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODES = ["ranked_duel", "ranked_ffa", "quick_ffa", "quick_2v2"]
RATES = [0.25, 0.5, 1, 2, 4, 8, 16]

# Rule sets to compare with the live Matchmaking.rules (only the keys that differ).
VARIANTS = {
    # the rules before stage 8e
    "old": {
        "ratingWindowStart": 100,
        "ratingWindowStep": 25,
        "ratingWindowEvery": 10,
        "ratingWindowMax": 500,
        "ratingWindowAnyAfter": 360,
        "rankedThreeWait": 40,
        "rankedTwoWait": 240,
        "rankedThreeWaitAlone": 40,
        "rankedTwoWaitAlone": 240,
        "ratingWindowThinSpeed": 1,
    },
}

# What a healthy queue looks like. Ranked: few people give up and matches stay fair where
# there are people to be fair with. Quick: a match within half a minute, always.
TARGETS = {
    "ranked_duel": {"quit": {0.5: 0.12, 2: 0.03, 8: 0.015}, "spread": {2: 125, 8: 80}},
    "ranked_ffa": {"quit": {0.5: 0.15, 2: 0.04, 8: 0.02}, "spread": {2: 230, 8: 160}},
    "quick_ffa": {"p90": {0.25: 30, 16: 30}},
    "quick_2v2": {"p90": {0.25: 30, 16: 30}},
}


def run_one(mode, rate, hours, seed, overrides):
    cmd = ["lune", "run", "tests/queue.luau", mode, str(rate), str(hours), str(seed)]
    cmd += [f"{k}={v}" for k, v in overrides.items()]
    out = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=False)
    lines = [line for line in out.stdout.splitlines() if line.startswith("{")]
    if out.returncode != 0 or not lines:
        sys.stderr.write(out.stderr)
        raise SystemExit(f"queue.luau failed: {' '.join(cmd)}")
    return json.loads(lines[-1])


def merge(rows):
    """One cell from several seeds: counts add up, rates weigh by people or matches."""
    arrived = sum(r["arrived"] for r in rows)
    matched = sum(r["matched"] for r in rows)
    lineups = sum(r["lineups"] for r in rows)

    def by(key, weight):
        total = sum(r[weight] for r in rows)
        return sum(r[key] * r[weight] for r in rows) / total if total else 0

    return {
        "arrived": arrived,
        "quit": sum(r["quit"] for r in rows) / arrived if arrived else 0,
        "median": by("waitMedian", "matched"),
        "p90": by("waitP90", "matched"),
        "spread": by("spreadMean", "lineups"),
        "spreadP90": by("spreadP90", "lineups"),
        "bots": by("botsPerMatch", "lineups"),
        "botShare": by("botMatchShare", "lineups"),
        "upset": by("upsetMean", "lineups"),
        "matched": matched,
    }


def grid(modes, rates, overrides, hours, seeds, jobs):
    tasks = [(m, r, s) for m in modes for r in rates for s in range(1, seeds + 1)]
    with ThreadPoolExecutor(jobs) as pool:
        results = list(pool.map(lambda t: run_one(t[0], t[1], hours, t[2], overrides), tasks))
    cells = {}
    for (m, r, _), res in zip(tasks, results):
        cells.setdefault((m, r), []).append(res)
    return {k: merge(v) for k, v in cells.items()}


def secs(x):
    x = int(round(x))
    return f"{x // 60}:{x % 60:02d}"


def table(title, modes, rates, cells):
    print(f"\n== {title}")
    for m in modes:
        ranked = m.startswith("ranked")
        print(f"\n{m}")
        head = "  rate/min  quit   median   p90"
        head += "   spread  spr90" if ranked else ""
        head += "   bots  bot%" if m != "ranked_duel" else "   even"
        print(head)
        for r in rates:
            c = cells[(m, r)]
            line = f"  {r:>8}  {c['quit']:>4.0%}  {secs(c['median']):>7}  {secs(c['p90']):>5}"
            if ranked:
                line += f"  {c['spread']:>7.0f}  {c['spreadP90']:>5.0f}"
            if m == "ranked_duel":
                line += f"  {c['upset']:>5.2f}"
            else:
                line += f"  {c['bots']:>5.2f}  {c['botShare']:>4.0%}"
            print(line)


def check(modes, cells):
    misses = []
    for m in modes:
        for metric, limits in TARGETS.get(m, {}).items():
            for rate, limit in limits.items():
                c = cells.get((m, rate))
                if c and c[metric] > limit:
                    misses.append(f"{m} at {rate}/min: {metric} {c[metric]:.2f} > {limit}")
    return misses


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--mode", choices=MODES)
    p.add_argument("--rates", help="comma-separated searches per minute")
    p.add_argument("--hours", type=float, default=24, help="simulated hours per seed")
    p.add_argument("--seeds", type=int, default=4)
    p.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    p.add_argument("--compare", choices=sorted(VARIANTS), help="also run a named rule variant")
    p.add_argument("--set", action="append", default=[], help="rule override key=value (repeatable)")
    p.add_argument("--check", action="store_true")
    a = p.parse_args()

    modes = [a.mode] if a.mode else MODES
    rates = [float(x) if "." in x else int(x) for x in a.rates.split(",")] if a.rates else RATES
    custom = {}
    for item in a.set:
        k, _, v = item.partition("=")
        custom[k] = float(v)

    live = grid(modes, rates, {}, a.hours, a.seeds, a.jobs)
    table("live rules", modes, rates, live)
    if a.compare:
        table(f"variant {a.compare}", modes, rates, grid(modes, rates, VARIANTS[a.compare], a.hours, a.seeds, a.jobs))
    if custom:
        table(f"with {custom}", modes, rates, grid(modes, rates, custom, a.hours, a.seeds, a.jobs))
    misses = check(modes, live)
    if misses:
        print("\nmissed targets:")
        for line in misses:
            print("  " + line)
    if a.check and misses:
        sys.exit(1)


if __name__ == "__main__":
    main()
