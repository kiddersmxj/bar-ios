#!/usr/bin/env python3
"""One-screen verdict for a performance run (docs/ios-app.md, Performance runs).

  perf-report.py RUN_DIR [--min-fps 20]

RUN_DIR holds what perf-run.sh pulled: bar-perf.log (perf_bench.lua), app.log,
infolog.txt, console.txt (each line led by the Mac's epoch time) and shot-*.png.
Exit 0 GO, 1 NO-GO, 2 no data.
"""
import argparse
import os
import re
import statistics
import sys

p = argparse.ArgumentParser()
p.add_argument("run")
p.add_argument("--min-fps", type=float, default=20)
a = p.parse_args()
R = a.run


def read(name):
    try:
        with open(os.path.join(R, name), errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def kv(line):
    return dict(m.groups() for m in re.finditer(r"(\w+)=(\S+)", line))


def num(d, k, default=-1.0):
    try:
        return float(d.get(k, default))
    except ValueError:
        return default


def pct(xs, q):
    if not xs:
        return float("nan")
    xs = sorted(xs)
    return xs[max(0, min(len(xs) - 1, int(round(q * (len(xs) - 1)))))]


# perf_bench lines: its own file, else the "[perf]" lines in infolog.txt
lines = read("bar-perf.log").splitlines()
if not any(l.startswith("start ") for l in lines):
    lines = [l.split("[perf] ", 1)[1] for l in read("infolog.txt").splitlines() if "[perf] " in l]
starts = [i for i, l in enumerate(lines) if l.startswith("start ")]
if not starts:
    print(f"NO DATA: no perf_bench output in {R} (bar-perf.log or [perf] lines in infolog.txt)")
    sys.exit(2)
lines = lines[starts[-1]:]           # the last run in the file
head = kv(lines[0])
plan = [kv(l) for l in lines if l.startswith("plan ")]
rows = [kv(l) for l in lines if l.startswith("t=")]
events = [l for l in lines if l.startswith("event ")]
done = any(l.startswith("event done") for l in events)

app = read("app.log")
infolog = read("infolog.txt")
console = read("console.txt")

print(f"== {os.path.basename(os.path.normpath(R))}: {head.get('run', '?')}, mode {head.get('mode')}, "
      f"{head.get('map', '?').replace('_', ' ')}, tier {head.get('tier')}, "
      f"{head.get('vsx')}x{head.get('vsy')} px")
print(f"   GL: {head.get('gl', '?').replace('_', ' ')}")

# GPU time from MoltenVK's performance summaries (MVK_CONFIG_PERFORMANCE_TRACKING), by
# the Mac time each console line arrived; totals are cumulative, so take differences.
mvk = []   # (time, name, avg_ms, count)
rx = re.compile(r"^(\d+\.\d+) .*?(Execute a MTLCommandBuffer on GPU|Frame interval)\s+avg: ([\d.]+) ms.*count: (\d+)")
for l in console.splitlines():
    m = rx.match(l)
    if m:
        mvk.append((float(m.group(1)), m.group(2), float(m.group(3)), int(m.group(4))))
epoch = num(head, "epoch", -1)


def gpu_for(t0, t1):
    """GPU ms per frame and frame interval ms in [t0, t1] (Mac epoch seconds)."""
    out = {}
    for name in ("Execute a MTLCommandBuffer on GPU", "Frame interval"):
        pts = [(t, avg * n, n) for t, nm, avg, n in mvk if nm == name]
        inside = [x for x in pts if t0 <= x[0] <= t1]
        before = [x for x in pts if x[0] < t0]
        if not inside:
            continue
        b = before[-1] if before else (t0, 0.0, 0)
        e = inside[-1]
        if e[2] < b[2]:          # counters were reset
            b = (t0, 0.0, 0)
        if e[2] > b[2]:
            out[name] = ((e[1] - b[1]), (e[2] - b[2]))
    gpu = out.get("Execute a MTLCommandBuffer on GPU")
    fi = out.get("Frame interval")
    if not gpu:
        return None
    frames = fi[1] if fi else None
    per_frame = gpu[0] / frames if frames else None
    return per_frame, gpu[0] / gpu[1], (fi[0] / fi[1] if fi else None)


# Screenshots: is the world drawn (not magenta, not black), and does the picture change.
def shot_stats(path):
    try:
        from PIL import Image
    except ImportError:
        return None
    im = Image.open(path).convert("RGB")
    small = im.resize((160, 90))
    px = list(small.getdata())
    n = len(px)
    mag = sum(1 for r, g, b in px if r > 180 and g < 80 and b > 180) / n
    dark = sum(1 for r, g, b in px if r + g + b < 30) / n
    # The world area, clear of the minimap, top bar, build buttons and the overlay.
    w, h = im.size
    world = list(im.convert("L").crop((int(w * .25), int(h * .2), int(w * .8), int(h * .75)))
                 .resize((64, 40)).getdata())
    return mag, dark, world


def wdiff(a, b):
    return sum(abs(x - y) for x, y in zip(a, b)) / len(a)


shots = {}
for f in sorted(os.listdir(R)):
    m = re.match(r"shot-(.+)-(\d+)\.png$", f)
    if m:
        shots.setdefault(m.group(1), []).append(os.path.join(R, f))
stats = {seg: [x for x in (shot_stats(f) for f in fs) if x] for seg, fs in shots.items()}
# A segment is FROZEN when its world area matches a shot from another segment: a
# different game time and camera must give a different picture (the iOS Simulator
# keeps showing the first seconds of the game while frames are still presented).
frozen = set()
for seg, st in stats.items():
    for other, ot in stats.items():
        if other != seg and any(wdiff(x[2], y[2]) < 2.0 for x in st for y in ot):
            frozen.add(seg)

verdict_ok = True
reasons = []
print()
print(f"{'segment':<10}{'secs':>5}{'fps med':>9}{'p10':>6}{'min':>6}{'present':>9}"
      f"{'ft99 ms':>9}{'sim x':>7}{'gov':>5}{'mem MB':>8}{'avail':>7}{'units':>7}{'gpu ms':>8}  world")
for s in plan:
    name = s["seg"]
    rs = [r for r in rows if r.get("seg") == name and r.get("phase") == "measure"]
    if not rs:
        print(f"{name:<10}  not reached")
        verdict_ok = False
        reasons.append(f"{name} not measured")
        continue
    fps = [num(r, "fps") for r in rs]
    pres = [num(r, "present") for r in rs if num(r, "present") >= 0]
    ft99 = [num(r, "ft99") for r in rs if num(r, "ft99") >= 0]
    sim = [num(r, "sim") for r in rs]
    gov = sorted({int(num(r, "gov")) for r in rs})
    mem = max(num(r, "mem") for r in rs)
    avail = min(num(r, "avail") for r in rs)
    units = int(statistics.median(num(r, "units") for r in rs))
    med, p10 = statistics.median(fps), pct(fps, 0.10)
    gpu = None
    if epoch > 0:
        t0, t1 = epoch + num(rs[0], "t") - 1, epoch + num(rs[-1], "t")
        gpu = gpu_for(t0, t1)
    world = "no shot"
    if name not in shots:
        verdict_ok = False
        reasons.append(f"{name}: no screenshot, so no proof the world drew")
    if stats.get(name):
        st = stats[name]
        mag = max(x[0] for x in st)
        dark = max(x[1] for x in st)
        state = "MAGENTA" if mag > 0.05 else "BLACK" if dark > 0.9 else "drawn"
        world = state + (", FROZEN" if name in frozen else "") + f" ({mag:.0%} magenta, {len(st)} shots)"
        if state != "drawn" or name in frozen:
            verdict_ok = False
            reasons.append(f"{name}: world {world}")
    govs = ",".join(str(g) for g in gov)
    gpus = f"{gpu[0]:.1f}" if gpu and gpu[0] is not None else "-"
    print(f"{name:<10}{len(rs):>5}{med:>9.1f}{p10:>6.1f}{min(fps):>6.1f}"
          f"{(statistics.median(pres) if pres else float('nan')):>9.1f}"
          f"{(statistics.median(ft99) if ft99 else float('nan')):>9.1f}{statistics.median(sim):>7.2f}"
          f"{govs:>5}{mem:>8.0f}{avail:>7.0f}{units:>7}{gpus:>8}  {world}")
    if med < a.min_fps:
        verdict_ok = False
        reasons.append(f"{name}: median {med:.1f} FPS under {a.min_fps:.0f}")
    if len(rs) < 0.8 * num(s, "secs", 0):
        verdict_ok = False
        reasons.append(f"{name}: only {len(rs)} of {s.get('secs')} s measured")
    if abs(statistics.median(sim) - 1) > 0.1:
        reasons.append(f"{name}: sim at {statistics.median(sim):.2f}x, not real speed")
        verdict_ok = False

# Whole run
peaks = [int(x) for x in re.findall(r"memory peak (\d+) MB", app)]
peaks += [int(num(r, "mem")) for r in rows]
avails = [int(x) for x in re.findall(r"available (\d+) MB", app)]
sync_live = infolog.count("Sync error for")
sync_demo = infolog.count("DESYNC WARNING")
skipped = any("event skip" in e for e in events)
print()
print(f"peak footprint {max(peaks) if peaks else -1} MB, least available "
      f"{min(avails) if avails else -1} MB (app.log)")
if head.get("mode") == "demo":
    note = " (the check is off after a skip, docs/sync.md)" if skipped else ""
    print(f"demo desync warnings {sync_demo}{note}")
else:
    print(f"sync errors {sync_live}")
if sync_live or sync_demo:
    reasons.append("sync errors")
mvk_errs = len(re.findall(r"vkEndCommandBuffer failed|VK_ERROR_DEVICE_LOST|DEVICE LOST", console))
pipe_errs = console.count("vkCreateGraphicsPipelines failed")
print(f"console: {mvk_errs} refused command buffers or device loss, {pipe_errs} failed pipelines"
      + ("" if mvk else ", no MoltenVK timing lines (MVKPERF off or not logged)"))
if mvk_errs:
    verdict_ok = False
    reasons.append(f"{mvk_errs} refused command buffers or device loss: frames' work was dropped")
if not done:
    verdict_ok = False
    last = rows[-1] if rows else {}
    reasons.append(f"run did not finish (last record t={last.get('t')} seg={last.get('seg')} "
                   f"mem {last.get('mem')} MB avail {last.get('avail')} MB)")
if "engine exit" not in app and not done:
    reasons.append("app ended without an engine exit line: killed (jetsam?) or crashed")

print()
word = "GO" if verdict_ok else "NO-GO"
print(f"VERDICT: {word} (GO needs a median of {a.min_fps:.0f} drawn FPS or more in every segment at 1x, the world drawn and moving, no refused command buffers, the run finished)")
for r in reasons:
    print(f"  - {r}")
sys.exit(0 if verdict_ok else 1)
