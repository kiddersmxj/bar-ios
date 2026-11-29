#!/usr/bin/env python3
# cover.py EVLOG FOOTPRINT_V TIME: for each IOAccelerator region in a `footprint -v` dump,
# dirty MB against the bytes covered by Metal resources live at TIME (from mtlacct's event log),
# and which allocation sites last used the uncovered regions.
import sys, re, collections
ev, fv, T = sys.argv[1], sys.argv[2], float(sys.argv[3])
live = {}            # va -> (size, site)
past = collections.defaultdict(list)  # va -> list of (size, site) ever created
for l in open(ev, errors='replace'):
    p = l.rstrip('\n').split(' ', 5)
    if p[0] == 'C':
        t, va, ga, sz, site = float(p[1]), int(p[2], 16), int(p[3], 16), int(p[4]), p[5]
        if t > T: break
        if va: live[va] = (sz, site); past[va].append((sz, site))
    elif p[0] == 'F':
        t, va = float(p[1]), int(p[2], 16)
        if t > T: break
        live.pop(va, None)
regs = []
for l in open(fv, errors='replace'):
    m = re.match(r'\s*([0-9a-f]+) -\s+([0-9a-f]+) \[\s*[0-9a-f]+\]\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(.*)', l)
    if m and 'IOAccelerator' in m.group(7):
        regs.append((int(m.group(1), 16), int(m.group(2), 16), int(m.group(4)) * 16384, m.group(7).strip()))
ivs = sorted((va, va + sz, site) for va, (sz, site) in live.items())
pivs = sorted((va, va + sz, site) for va, lst in past.items() for sz, site in lst)
def cover(a, b, iv):
    tot = 0; sites = collections.Counter()
    for s, e, site in iv:
        if e <= a or s >= b: continue
        o = min(b, e) - max(a, s); tot += o; sites[site.split('|')[1][:150] if '|' in site else site] += o
    return tot, sites
sumd = sumc = 0; orphan = collections.Counter(); bysize = collections.Counter()
for a, b, d, tag in regs:
    c, _ = cover(a, b, ivs)
    c = min(c, b - a)
    sumd += d; sumc += min(c, d)
    if d - c > (4 << 20):
        _, ps = cover(a, b, pivs)
        bysize[(b - a) >> 20] += d - c
        for s, v in ps.most_common(3): orphan[s] += (d - c) * v / max(1, sum(ps.values()))
print(f'IOAccelerator regions {len(regs)}, dirty {sumd>>20} MB, covered by live resources {sumc>>20} MB')
print('uncovered dirty by region size (MB):', dict(sorted(((k, v >> 20) for k, v in bysize.items()), key=lambda x: -x[1])))
print('sites that used the uncovered regions (share of uncovered dirty):')
for s, v in orphan.most_common(15): print(f'  {int(v)>>20:6d} MB  {s}')
