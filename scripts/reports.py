#!/usr/bin/env python3
"""Error reports and player feedback of the live game (stage 8d).

The game (Server/ErrorReports) writes one record a day to the DataStore "reports_v1":
  errors:YYYY-MM-DD    script errors of servers and clients, grouped, with counts
  feedback:YYYY-MM-DD  "report a problem / idea" messages from the settings window

This script reads the last days through Open Cloud and prints them, most frequent errors
first. It needs an Open Cloud API key with DataStore read access for the universe, sent in
the x-api-key header (ROBLOX_API_KEY in the environment; never put the key in the repo; where a
proxy adds the key itself, any placeholder value will do).

    python3 scripts/reports.py            # the last 7 days
    python3 scripts/reports.py --days 2
    python3 scripts/reports.py --json     # raw records
"""

import argparse
import datetime as dt
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

UNIVERSE = 10783162404
STORE = "reports_v1"
BASE = "https://apis.roblox.com/cloud/v2/universes/{u}/data-stores/{s}/entries/{e}"


def fetch(entry, key):
    url = BASE.format(u=UNIVERSE, s=STORE, e=urllib.parse.quote(entry, safe=""))
    req = urllib.request.Request(url, headers={"x-api-key": key})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            body = json.load(r)
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise SystemExit(f"{entry}: HTTP {e.code} {e.read()[:200]!r}")
    value = body.get("value")
    if isinstance(value, str):
        value = json.loads(value)
    return value


def when(unix):
    return dt.datetime.fromtimestamp(unix, dt.timezone.utc).strftime("%m-%d %H:%M")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--days", type=int, default=7)
    p.add_argument("--json", action="store_true")
    a = p.parse_args()
    key = os.environ.get("ROBLOX_API_KEY", "")
    if not key:
        sys.exit("set ROBLOX_API_KEY (an Open Cloud key with DataStore read access)")

    today = dt.datetime.now(dt.timezone.utc).date()
    days = [(today - dt.timedelta(days=i)).isoformat() for i in range(a.days)]
    errors, feedback = {}, []
    for day in days:
        rec = fetch("errors:" + day, key)
        if rec and isinstance(rec.get("entries"), dict):
            for k, e in rec["entries"].items():
                old = errors.get(k)
                if old:
                    old["n"] += e["n"]
                    old["first"] = min(old["first"], e["first"])
                    if e["last"] > old["last"]:
                        old["last"], old["ver"] = e["last"], e["ver"]
                else:
                    errors[k] = dict(e)
        rec = fetch("feedback:" + day, key)
        if rec and isinstance(rec.get("items"), list):
            feedback.extend(rec["items"])

    if a.json:
        print(json.dumps({"errors": errors, "feedback": feedback}, ensure_ascii=False, indent=1))
        return

    print(f"== errors, last {a.days} days: {len(errors)} different, {sum(e['n'] for e in errors.values())} in all")
    for e in sorted(errors.values(), key=lambda e: -e["n"]):
        print(
            f"\n[{e['n']}x] {e['side']}/{e['place']}  v{e['ver']}  {when(e['first'])} .. {when(e['last'])}\n"
            f"  {e['m']}"
        )
        if e.get("s"):
            print("  " + e["s"].strip().replace("\n", "\n  "))
    print(f"\n== feedback, last {a.days} days: {len(feedback)}")
    for f in sorted(feedback, key=lambda f: f["at"]):
        mode = f" {f['mode']}" if f.get("mode") else ""
        print(f"\n{when(f['at'])}  {f['kind']}  user {f['u']}  {f['place']}{mode} v{f['ver']}\n  {f['t']}")


if __name__ == "__main__":
    main()
