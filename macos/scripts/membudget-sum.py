#!/usr/bin/env python3
"""membudget-sum.py NAME...: the budget lines for runs of membudget-run.sh, from
NAME.fp (footprint each second), NAME.acct (mtlacct, if present) and NAME.lua (mem_log).
Points: peak of the load, end of load (first game frame), early (first frame >= 9000),
late (last sample). Sizes in MB."""
import re, sys

def fp_rows(name):
    rows = []
    for l in open(name + ".fp", errors="replace"):
        m = re.match(r"(\d+) (\d+) mi=(\d+) ioacc=(\d+) gfx=(\d+) malloc=(\d+) f=(-?\d*)", l)
        if not m or m[2] == "0":
            continue
        f = int(m[7]) if m[7] not in ("", "-") else -1
        rows.append(dict(t=int(m[1]), fp=int(m[2]), mi=int(m[3]), gfx=int(m[5]), malloc=int(m[6]), f=f))
    return rows

def acct_at(name, t):
    best = None
    try:
        for l in open(name + ".acct", errors="replace"):
            if l.startswith("=== t="):
                tt = float(l.split()[1][2:])
                if tt <= t + 1:
                    best = l
    except OSError:
        return {}
    if not best:
        return {}
    d = {}
    for k, _, mb in re.findall(r"([\w-]+)=(?:(\d+)/)?(\d+)MB", best):
        d[k] = int(mb)
    return d

def lua_at(name, frame):
    best = None
    try:
        for l in open(name + ".lua"):
            p = l.split()
            if len(p) >= 7 and int(p[0]) <= frame:
                best = p
    except OSError:
        pass
    return best

for name in sys.argv[1:]:
    rows = fp_rows(name)
    load = [r for r in rows if r["f"] < 0]
    game = [r for r in rows if r["f"] >= 0]
    pts = {"peak load": max(load, key=lambda r: r["fp"]) if load else None,
           "end of load": game[0] if game else None,
           "early (f 9000)": next((r for r in game if r["f"] >= 9000), None),
           "late": game[-1] if game else None,
           "peak in game": max(game, key=lambda r: r["fp"]) if game else None}
    print(f"== {name}")
    for k, r in pts.items():
        if not r:
            continue
        a = acct_at(name, r["t"])
        lu = lua_at(name, max(r["f"], 0))
        mtl = (f" metal: tex {a.get('tex-private', 0)} heap-shared {a.get('heap-shared', 0)}"
               f" heap-private {a.get('heap-private', 0)} pooled {a.get('IOGPU-pooled', 0)}"
               f" buf {a.get('buf-shared', 0) + a.get('buf-private', 0)} total {a.get('dev', 0)}") if a else ""
        lua = f" lua: ui {int(lu[3])//1024} unsynced {int(lu[5])//1024} synced {int(lu[6])//1024} units {lu[1]}" if lu else ""
        print(f"{k:15} t={r['t']:4} f={r['f']:6} fp {r['fp']:5} heap {r['mi']:5} gfx {r['gfx']:5} malloc {r['malloc']:4}{mtl}{lua}")
