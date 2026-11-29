#!/usr/bin/env python3
# steps.py NAME [TOP]: per bisect step, from NAME.gpu (gpu_bisect.lua) and NAME.prof
# (mtlprof.dylib): frames per second, GPU busy ms per frame, render passes and draws per
# frame, and the TOP pass classes by GPU ms per frame. A step's window is from its
# "from" to "to" (Mac epoch); "luaoff" runs from its start to the end of the profile.
# Step times are seconds after the widget's start wall clock (one second steps).
import re, sys, time

name = sys.argv[1]
top = int(sys.argv[2]) if len(sys.argv) > 2 else 0

secs = []   # (t, presents, gpu_ms, passes, draws, {class: [n, draws, ms]})
for l in open(name + ".prof"):
    if l.startswith("s "):
        f = l.split()
        kv = dict(x.split("=") for x in f[2:])
        secs.append([float(f[1]), int(kv["presents"]), float(kv["gpu_ms"]), int(kv["passes"]), int(kv["draws"]), {}])
    elif l.startswith("p ") and secs:
        m = re.match(r"p (.*) n=(\d+) draws=(\d+) ms=([\d.]+)", l)
        if m:
            secs[-1][5][m[1]] = [int(m[2]), int(m[3]), float(m[4])]

steps = []
base = 0
for l in open(name + ".gpu"):
    m = re.match(r"start wall=(\d{14})", l)
    if m:
        base = time.mktime(time.strptime(m[1], "%Y%m%d%H%M%S"))
    m = re.match(r"step (\d+) (\S+) from=([\d.]+) to=([\d.]+) frames=(\d+) ft_ms=([-\d.]+)", l)
    if m:
        steps.append((m[2], base + float(m[3]), base + float(m[4]), float(m[6])))
    m = re.match(r"event luaoff from=([\d.]+)", l)
    if m:
        steps.append(("luaoff", base + float(m[1]), secs[-1][0] - 1 if secs else 0, -1))

print(f"{'step':<48}{'fps':>6}{'gpu/fr':>8}{'pass/fr':>9}{'draw/fr':>9}")
for st, a, b, ft in steps:
    # an "s" line at time t covers the second before t
    w = [s for s in secs if a + 1 <= s[0] <= b]
    if not w:
        print(f"{st:<48} no data"); continue
    fr = sum(s[1] for s in w)
    dur = len(w)
    g = sum(s[2] for s in w)
    pa = sum(s[3] for s in w)
    dr = sum(s[4] for s in w)
    fr = fr or 1
    print(f"{st:<48}{fr / dur:6.1f}{g / fr:8.2f}{pa / fr:9.1f}{dr / fr:9.0f}")
    if top:
        cl = {}
        for s in w:
            for k, v in s[5].items():
                c = cl.setdefault(k, [0, 0, 0.0])
                c[0] += v[0]; c[1] += v[1]; c[2] += v[2]
        for k, v in sorted(cl.items(), key=lambda kv: -kv[1][2])[:top]:
            print(f"    {k:<44}{v[0] / fr:6.1f} passes {v[1] / fr:6.0f} draws {v[2] / fr:7.2f} ms")
