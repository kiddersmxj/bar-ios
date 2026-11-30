#!/usr/bin/env python3
"""s3ocount.py SDP POOL MODELUSE: vertex and index counts of every .s3o in a rapid package,
then totals for models seen in a game against all models of its defs (bar-modeluse.txt)."""
import gzip, struct, sys, os
sdp, pool, use = sys.argv[1:4]
d = gzip.open(sdp).read(); i = 0; files = {}
while i < len(d):
    n = d[i]; name = d[i+1:i+1+n].decode(errors="replace"); i += 1 + n
    md5 = d[i:i+16].hex(); i += 16 + 4 + 4
    files[name.lower()] = md5
def counts(buf):
    def piece(off):
        (no, nch, cto, nv, vto, vt, pt, nvt, vtto, cd, x, y, z) = struct.unpack_from("<10i3f", buf, off)
        v, ix = nv, nvt
        for c in range(nch):
            co, = struct.unpack_from("<i", buf, cto + 4 * c)
            a, b = piece(co); v += a; ix += b
        return v, ix
    if buf[:11] != b"Spring unit": return None
    root, = struct.unpack_from("<i", buf, 12 + 4 + 4 * 5)
    return piece(root)
cache = {}
def model(path):
    p = path.lower()
    if not p.startswith("objects3d/"): p = "objects3d/" + p
    if p in cache: return cache[p]
    md5 = files.get(p); r = None
    if md5:
        f = os.path.join(pool, md5[:2], md5[2:] + ".gz")
        try: r = counts(gzip.open(f).read())
        except Exception as e: r = None
    cache[p] = r; return r
tot = {"seen": [0, 0, 0], "all": [0, 0, 0]}; miss = 0; seenModels = set(); allModels = set()
for l in open(use):
    p = l.split()
    if len(p) < 4: continue
    s, kind, name, mp = p[:4]
    if mp in ("nil", ""): continue
    c = model(mp)
    if not c: miss += 1; continue
    (seenModels if s == "seen" else allModels).add(mp.lower())
seenOnly = seenModels; allOnly = allModels - seenModels
for label, ms in (("seen", seenOnly), ("never seen", allOnly)):
    v = sum(model(m)[0] for m in ms); ix = sum(model(m)[1] for m in ms)
    print("%-10s models %4d vertices %8d (%.1f MB at 80 B) indices %8d (%.1f MB)" % (label, len(ms), v, v * 80 / 2**20, ix, ix * 4 / 2**20))
print("defs whose model was not found as s3o:", miss)
