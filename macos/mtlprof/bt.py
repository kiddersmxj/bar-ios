#!/usr/bin/env python3
# bt.py FILE [N]: symbolise the "b" lines of mtlprof.dylib (MTLPROF_BT=1) or rptrace with atos,
# summed over the run (or from the "s" line at epoch FROM on), and print the N most
# common stacks, innermost frame first. Usage: bt.py FILE [N] [FROM] [KIND]
import collections, re, subprocess, sys

path = sys.argv[1]
top = int(sys.argv[2]) if len(sys.argv) > 2 else 25
images = {"spring": "engine/spring"}
since = float(sys.argv[3]) if len(sys.argv) > 3 else 0
kind = sys.argv[4] if len(sys.argv) > 4 else None
counts = collections.Counter()
now = 0
for l in open(path):
    if l.startswith("s "):
        now = float(l.split()[1])
    if l.startswith("b ") and now >= since and (not kind or l.split()[2] == kind):
        _, n, key = l.rstrip("\n").split(" ", 2)
        counts[key] += int(n)
addrs = collections.defaultdict(set)   # (image, base) -> {addr}
for key in counts:
    for fr in key.split()[1:]:
        m = re.match(r"(.+)@([0-9a-f]+)\+([0-9a-f]+)$", fr)
        addrs[(m[1], m[2])].add(int(m[2], 16) + int(m[3], 16))
import os
mesa = (os.environ.get("BAR_BUILD_ROOT") or "~/build/bar") + "/mesa/lib/"
where = {"libgallium-26.3.1.dylib": mesa, "libEGL.1.dylib": mesa,
         "spring": "engine/", "libMoltenVK.dylib": "/opt/homebrew/lib/",
         "libsdlegl.dylib": mesa}
sym = {}
for (img, base), s in addrs.items():
    d = where.get(img)
    if not d:
        continue
    f = os.path.expanduser(d + img)
    al = sorted(s)
    out = subprocess.run(["atos", "-o", f, "-l", "0x" + base] + ["0x%x" % a for a in al], capture_output=True, text=True).stdout.splitlines()
    for a, o in zip(al, out):
        sym[(img, a)] = re.sub(r" \(in [^)]*\)", "", o)[:110]
total = collections.Counter()
for key, n in counts.items():
    total[key.split()[0]] += n
print("totals:", dict(total))
# grouped: the first engine frame and the Mesa call that led there
groups = collections.Counter()
for key, n in counts.items():
    fr = key.split()
    names = []
    for f in fr[1:]:
        m = re.match(r"(.+)@([0-9a-f]+)\+([0-9a-f]+)$", f)
        a = int(m[2], 16) + int(m[3], 16)
        names.append((m[1], sym.get((m[1], a), "?")))
    gl = next((s.split(" + ")[0] for i, s in names if i.startswith("libgallium") and ("_mesa_" in s or "st_" in s[:3]) and "glthread" not in s and "unmarshal" not in s), "?")
    eng = next((s.split(" (")[0] for i, s in names if i == "spring" and "GL::" not in s and "DebugGroup" not in s), "?")
    groups[(fr[0], eng[:70], gl[:40])] += n
print("\nby engine function and GL call:")
for (k, e, g), n in groups.most_common(40):
    print(f"{n:7d} {k:<14} {e:<72} {g}")
for key, n in (counts.most_common(top) if top else []):
    fr = key.split()
    print(f"\n{n:7d} {fr[0]}")
    for f in fr[1:]:
        m = re.match(r"(.+)@([0-9a-f]+)\+([0-9a-f]+)$", f)
        a = int(m[2], 16) + int(m[3], 16)
        s = sym.get((m[1], a))
        if s is None:
            continue
        print(f"          {m[1][:14]:<14} {s}")
