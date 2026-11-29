#!/usr/bin/env python3
"""membudget-tex.py TRACE [T0 T1]: GL texture and buffer allocations from an SDLEGL_GLTRACE
log, grouped by what the engine made them for (the symbolised engine frames). The trace
logs allocations, not frees, so these are bytes allocated in the time window [T0, T1]
(seconds from engine start), with the call count; a kind with many calls re-allocates."""
import collections, sys

KINDS = [
    ("units and features (S3O)", ("S3OTextureHandler", "C3DOTextureHandler")),
    ("projectile atlas", ("CProjectileDrawer", "CTextureAtlas", "LegacyAtlasAlloc")),
    ("map", ("SMFReadMap", "SMFGroundTextures", "SMFRenderState", "CSMF", "CBasicMeshDrawer", "MapTexture", "InfoTexture")),
    ("shadow map", ("ShadowHandler",)),
    ("unit icons", ("IconHandler", "CIcon")),
    ("fonts", ("CFontTexture", "CglFont")),
    ("sky and cube maps", ("ISky", "CubeMap", "SkyBox", "CSky")),
    ("water", ("Water",)),
    ("load screen", ("LoadScreen", "ShowSplashScreen")),
    ("Lua FBOs and textures", ("LuaFBO", "LuaTextures", "LuaRBO")),
    ("Lua file textures (named)", ("CNamedTextures", "LuaOpenGLUtils")),
    ("engine FBOs", ("FBO", "GeometryBuffer", "CGlobalRendering")),
    ("model buffers", ("S3DModelVAO", "ModelsMemStorage", "TransformsUploader", "ModelUniformsUploader")),
    ("render and stream buffers", ("TypedRenderBuffer", "IStreamBuffer", "RenderBuffer")),
    ("Lua VBOs", ("LuaVBO", "LuaVAO")),
]

tr = sys.argv[1]
t0 = float(sys.argv[2]) if len(sys.argv) > 2 else 0
t1 = float(sys.argv[3]) if len(sys.argv) > 3 else 1e9
tex = collections.defaultdict(lambda: [0, 0])
buf = collections.defaultdict(lambda: [0, 0])
last = None
for l in open(tr, errors="replace"):
    head, _, frames = l.partition(" | ")
    f = head.split()
    if len(f) < 3 or f[1].startswith("MTL"):
        continue
    try:
        t = float(f[0]); b = float(f[2])
    except ValueError:
        continue
    if not (t0 <= t <= t1):
        continue
    fr = frames.split()
    # the innermost frame that names a kind decides; a line with no frames is a
    # further mip level of the texture before it
    kind = next((k for x in fr for k, keys in KINDS if any(y in x for y in keys)), None)
    if kind is None:
        kind = last if not fr and last else "other: " + (fr[1][:60] if len(fr) > 1 else "no frames")
    last = kind
    d = buf if "Buffer" in f[1] and "Renderbuffer" not in f[1] else tex
    d[kind][0] += b; d[kind][1] += 1
for name, d in (("textures", tex), ("buffers", buf)):
    print(f"== {name}: {sum(v[0] for v in d.values()) / 1048576:.0f} MB")
    for k, (b, n) in sorted(d.items(), key=lambda x: -x[1][0])[:14]:
        print(f"{b / 1048576:8.1f} MB {n:6} calls  {k}")
