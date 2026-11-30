#!/usr/bin/env python3
"""membudget-grow.py NAME [STEP]: footprint split over a long run, one row per STEP seconds.
fp, mimalloc, graphics, malloc from NAME.fp; Metal kinds from NAME.acct; frame, units,
Lua heaps (MB), projectiles from NAME.lua (mem_log, every 2 s, matched by row order)."""
import re, sys
name = sys.argv[1]; step = int(sys.argv[2]) if len(sys.argv) > 2 else 60
fp = {}
for l in open(name + ".fp", errors="replace"):
    m = re.match(r"(\d+) (\d+) mi=(\d+) ioacc=\d+ gfx=(\d+) malloc=(\d+)", l)
    if m and m[2] != "0": fp[int(m[1])] = tuple(int(x) for x in m.groups()[1:])
acct = []
try:
    for l in open(name + ".acct", errors="replace"):
        if l.startswith("=== t="):
            t = float(l.split()[1][2:]); d = {k: int(v) for k, v in re.findall(r"([\w-]+)=(?:\d+/)?(\d+)MB", l)}
            acct.append((t, d))
except OSError: pass
lua = []
try:
    for l in open(name + ".lua"):
        p = l.split()
        if len(p) >= 7: lua.append([int(x) for x in p])
except OSError: pass
t0 = min(t for t in fp if fp[t][0] > 1000) if fp else 0
print("t      fp   mi  gfx malloc | dev heapSh bufSh bufPr texPr IOsh IOpr | frame units feats luaui unsync synced proj")
for t in sorted(fp):
    if t % step: continue
    a = max((x for x in acct if x[0] <= t + 1), key=lambda x: x[0], default=(0, {}))[1]
    # lua rows every 2 s from the first game frame: approximate by time since load end
    li = (t - t0) // 2 if t >= t0 else -1
    L = lua[min(li, len(lua) - 1)] if lua and li >= 0 else None
    s = "%4d %5d %4d %4d %4d | %4s %4s %4s %4s %4s %4s %4s" % ((t,) + fp[t] + tuple(a.get(k, "-") for k in ("dev", "heap-shared", "buf-shared", "buf-private", "tex-private", "IOGPU-shared", "IOGPU-private")))
    if L: s += " | %6d %4d %4d %5d %5d %5d %s" % (L[0], L[1], L[2], L[3] // 1024, L[5] // 1024, L[6] // 1024, L[7] if len(L) > 7 else "-")
    print(s)
