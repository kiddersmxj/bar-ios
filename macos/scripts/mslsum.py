# mslsum.py FILE PATTERN...: total live MB of the frames whose text matches each pattern
# (a frame matched again deeper on the same stack is counted once: outermost wins)
import re, sys
f = sys.argv[1]; pats = [re.compile(p) for p in sys.argv[2:]]
unit = {'K': 1/1024, 'M': 1, 'G': 1024}
rx = re.compile(r'^([ +!:|]*)(\d+) \(([\d.]+)([KMG]?)\) (.*)$')
tot = {p.pattern: [0.0, 0] for p in pats}; active = {p.pattern: None for p in pats}; started = False
for line in open(f, errors='replace'):
    if not started:
        started = line.startswith('Call graph:'); continue
    m = rx.match(line.rstrip('\n'))
    if not m: continue
    d = len(m.group(1)); mb = float(m.group(3)) * (unit[m.group(4)] if m.group(4) else 1/1048576)
    for p in pats:
        a = active[p.pattern]
        if a is not None and d <= a: active[p.pattern] = None
        if active[p.pattern] is None and p.search(m.group(5)):
            tot[p.pattern][0] += mb; tot[p.pattern][1] += int(m.group(2)); active[p.pattern] = d
for k, (mb, n) in tot.items(): print(f"{mb:8.1f} MB {n:8d} blocks  {k}")
