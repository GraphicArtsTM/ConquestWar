#!/usr/bin/env python3
"""Balance lab (stage 8c): runs tests/balance.luau on every core and prints a report.

    python3 scripts/balance.py styles -n 24          # the three bot styles, quick FFA
    python3 scripts/balance.py levels -n 40          # one bot of each level vs three Soldiers
    python3 scripts/balance.py seats -n 24 --map frost
    python3 scripts/balance.py duel -n 12            # isthmus, two bots
    python3 scripts/balance.py teams -n 12           # 2 v 2
    python3 scripts/balance.py novice -n 40          # a beginner stand-in vs three bots of a level
    python3 scripts/balance.py all -n 24             # every test above, short summary

--check makes the run fail (exit 1) when a target in TARGETS is missed, so it can gate a
balance change. Needs lune on PATH; run from anywhere.
"""

import argparse
import json
import os
import subprocess
import sys
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TICKS_PER_SECOND = 10

# What a healthy bot field looks like (GDD section 13: a bot of the player's level takes place
# 2.5 on average). Average places of a group of seats, best place is 1.
TARGETS = {
    "styles": {"place": (2.1, 2.9), "win share": (0.12, 0.45)},
    "seats": {"place": (2.15, 2.85)},
    "levels": {"Soldier": (2.2, 2.8)},
}


def run_part(test, matches, part, parts, game_map):
    cmd = ["lune", "run", "tests/balance.luau", test, str(matches), str(part), str(parts)]
    if game_map:
        cmd.append(game_map)
    out = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=False)
    if out.returncode != 0:
        sys.stderr.write(out.stderr)
        raise SystemExit(f"balance.luau failed: {' '.join(cmd)}")
    return [json.loads(line) for line in out.stdout.splitlines() if line.startswith("{")]


def collect(test, matches, jobs, game_map):
    jobs = max(1, min(jobs, matches))
    with ThreadPoolExecutor(jobs) as pool:
        futures = [pool.submit(run_part, test, matches, p, jobs, game_map) for p in range(1, jobs + 1)]
        rows = []
        for f in futures:
            rows.extend(f.result())
    return rows


def clock(ticks):
    s = int(ticks / TICKS_PER_SECOND)
    return f"{s // 60}:{s % 60:02d}"


def group(rows, key):
    groups = defaultdict(list)
    for r in rows:
        groups[r[key]].append(r)
    return groups


def summary(rows, key, order=None, seats_per_match=4):
    groups = group(rows, key)
    names = order or sorted(groups)
    print(f"\n{key:<8} seats  wins  win%  place  elim  score  gathered  kills  lost  razed  capt  upgr  1st attack")
    stats = {}
    for name in names:
        g = groups.get(name)
        if not g:
            continue
        n = len(g)
        wins = sum(1 for r in g if r["place"] == 1)
        place = sum(r["place"] for r in g) / n
        attacks = [r["firstAttack"] for r in g if r["firstAttack"] >= 0]

        def avg(field):
            return sum(r[field] for r in g) / n

        stats[name] = {"place": place, "win share": wins / n, "seats": n}
        print(
            f"{str(name):<8} {n:5d}  {wins:4d}  {100 * wins / n:3.0f}%  {place:5.2f}  "
            f"{sum(1 - r['alive'] for r in g):4d}  {avg('score'):5.1f}  {avg('gathered'):8.0f}  "
            f"{avg('kills'):5.1f}  {avg('lost'):4.1f}  {avg('razed'):5.2f}  {avg('captures'):4.1f}  "
            f"{avg('upgrades'):4.1f}  {clock(sum(attacks) / len(attacks)) if attacks else '-'}"
        )
    return stats


def header(test, rows):
    matches = {r["match"]: r for r in rows}
    n = len(matches)
    full = sum(r["full"] for r in matches.values())
    length = sum(r["ticks"] for r in matches.values()) / max(1, n)
    ms = sum(r["ms"] for r in matches.values()) / max(1, n)
    maps = sorted({r["map"] for r in rows})
    print(
        f"\n== {test}: {n} matches on {', '.join(maps)}; average length {clock(length)}, "
        f"{n - full} ended early; simulation {ms:.2f} ms per tick (bots included)"
    )


def check(test, stats):
    failures = []
    targets = TARGETS.get(test, {})
    for name, s in stats.items():
        if test == "levels":
            if name in targets:
                lo, hi = targets[name]
                if not lo <= s["place"] <= hi:
                    failures.append(f"{name}: place {s['place']:.2f} outside {lo}-{hi}")
            continue
        for field, (lo, hi) in targets.items():
            if not lo <= s[field] <= hi:
                failures.append(f"{name}: {field} {s[field]:.2f} outside {lo}-{hi}")
    if test == "levels":
        order = [lv for lv in LEVELS if lv in stats]
        places = [stats[lv]["place"] for lv in order]
        for a, b, pa, pb in zip(order, order[1:], places, places[1:]):
            # a level may not place clearly worse than the one below it (20 seats a level
            # leave about +-0.25 of noise, hence the slack)
            if pb > pa + 0.15:
                failures.append(f"{b} ({pb:.2f}) places worse than {a} ({pa:.2f})")
    return failures


LEVELS = ["Recruit", "Soldier*", "Soldier", "Veteran", "Master", "Warlord"]  # Soldier*: eased (8s)
STYLES = ["Rush", "Boom", "Control"]
NOVICE = ["Recruit", "Soldier", "Veteran", "Master", "Warlord"]


def report(test, rows):
    header(test, rows)
    if test == "levels":
        tested = [r for r in rows if r["tested"] == 1]
        print("one bot of the level against three Soldiers (place 2.5 = even):")
        return summary(tested, "level", LEVELS)
    if test == "seats":
        return summary(rows, "seat")
    if test == "novice":
        tested = [r for r in rows if r["tested"] == 1]
        print("a beginner stand-in against three bots of the level (place 2.5 = even, 1 = wins):")
        return summary(tested, "against", NOVICE)
    stats = summary(rows, "style", STYLES)
    if test in ("duel", "teams"):
        summary(rows, "seat")
    return stats


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("test", choices=["styles", "levels", "seats", "duel", "teams", "novice", "all"])
    p.add_argument("-n", "--matches", type=int, default=24)
    p.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 4)
    p.add_argument("--map", default=None, help="valley, frost or isthmus (default: the mode's own)")
    p.add_argument("--check", action="store_true", help="exit 1 when a target is missed")
    a = p.parse_args()

    tests = ["styles", "seats", "levels", "duel", "teams"] if a.test == "all" else [a.test]
    failures = []
    cache = {}
    for test in tests:
        # seats replays the very matches of styles (same seeds and rotation): read it by seat
        source = "styles" if test == "seats" else test
        if source not in cache:
            cache[source] = collect(source, a.matches, a.jobs, a.map)
        rows = cache[source]
        stats = report(test, rows)
        for f in check(test, stats):
            failures.append(f"{test}: {f}")
    if failures:
        print("\nmissed targets:")
        for f in failures:
            print("  - " + f)
    else:
        print("\nall targets met")
    if a.check and failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
