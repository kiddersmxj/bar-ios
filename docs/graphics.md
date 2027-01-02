# Graphics

Recoil draws with OpenGL 3.0 compatibility and up. iOS has only Metal, and Apple's
OpenGL on macOS stops at 4.1 core with no compatibility profile. The port runs Zink
(Mesa's OpenGL on Vulkan) on MoltenVK (Vulkan on Metal), both linked statically into the
app.

## Driver choice

Both Vulkan-on-Metal drivers run BAR under Zink with the same EGL and present path, so
switching is a link-time choice.

| | MoltenVK 1.4.2 (chosen) | KosmicKrisp (Mesa 26.3.1) |
|---|---|---|
| iPhone build | Static iOS library in the release | Builds with `ios-0001` to `ios-0004`, never run on a phone |
| Simulator build | Yes | No: the Simulator SDK lacks Metal 4 |
| Minimum iOS | Any we target | iOS 26 (Metal 4) |
| FPS on an M4, direct present, 1280x720 | 49 to 87 | 41 to 59 |
| What Zink misses | robustness2 `nullDescriptor` (Mesa `0002` skips the check) | none fatal |

MoltenVK has a Simulator build for the daily loop, has shipped iOS games, and was as fast
or faster in every paired run. KosmicKrisp stays buildable as the fallback.

## How a frame gets to the screen

- The engine's SDL window and GL calls are replaced in the app (`BarDisplay.m`): SDL runs
  its `dummy` video driver, and the app makes an EGL context on Mesa's surfaceless
  platform with an EGL window surface on the game view's `CAMetalLayer`.
- Mesa `present-0001` gives the surfaceless platform window surfaces on Apple. Kopper
  (Zink's swapchain) makes a `VK_EXT_metal_surface` swapchain on the layer, so Zink
  renders into the layer's drawables and presents with no copy. The first spike read
  every frame back and blitted it; direct present was 30 to 65 percent faster.
- `present-0002` asks for three drawables, not MoltenVK's minimum of two.
- Zink offers only GL 2.1 on these drivers, so the app sets
  `MESA_GL_VERSION_OVERRIDE=4.6COMPAT` and `MESA_GLSL_VERSION_OVERRIDE=460`, plus
  `MESA_LOADER_DRIVER_OVERRIDE=zink` and `ZINK_ALLOW_NO_NULL_DESCRIPTOR=1`.
- There is no Vulkan loader. Mesa `ios-0004` and `ios-gfx-0001` find
  `vkGetInstanceProcAddr` in the process; the link keeps MoltenVK's entry points with
  `-Wl,-u,_vkGetInstanceProcAddr -Wl,-u,_vkGetDeviceProcAddr`.

### Render scale

The engine sizes its viewport from the window size. Recoil `ios-gfx-0002` makes it take
the drawable's pixel size on iOS and adds the setting `RenderScale` (0.25 to 1). The app
sets the layer's `contentsScale` to native scale times render scale. The phone profile
uses 0.5: on an iPhone 15 (852 x 393 points at 3x) the engine renders 1278 x 590, a
quarter of native fill cost, and BAR's UI scales with the view.

## What the drivers lack

With the version override these gaps remain:

| Missing | Effect in BAR |
|---|---|
| Geometry shaders | Every BAR user has a no-GS path. Mesa `0003` reports no GS output when the feature is missing, so BAR takes those paths (health bars, decals, nano particles, unit stencil and the rest) |
| `VK_EXT_transform_feedback` | None: BAR does not use it |
| robustness2 `nullDescriptor` (MoltenVK) | Skipped by Mesa `0002`; nothing visibly wrong in many games |
| `logicOp` (MoltenVK) | The engine's inverted DeathWait box draws solid. Rarely used |
| Wide lines, line stipple | Lines are 1 px and solid. Range rings and command lines are thinner |
| `fillModeNonSolid` (KosmicKrisp) | Outlines fill solid. BAR's selection box was affected; the touch widgets draw their own box |

### The sampler name clash

Mesa's blit shader names its texture `sampler`. SPIRV-Cross keeps the name, and the MSL
it writes then hides Metal's `sampler` type, so MoltenVK failed to compile 2 to 8
pipelines a game and some draws were skipped (the map came out magenta under the phone
profile). Mesa `sampler-0001` writes the debug name as `sampler_`. Once that compiles, a
blit from the window samples a swapchain image, which stalls MoltenVK in `nextDrawable`;
`sampler-0002` copies the region to a plain image first.

### A refused command buffer

If MoltenVK refuses to end a command buffer, Zink treats it as a lost device and never
starts a new batch, so every later frame piles into one dead batch (1 GB a second in the
Simulator, which refuses some draws). Mesa `devlost-0001` loses the device only on
`VK_ERROR_DEVICE_LOST` and drops the batch's work for any other failure. Phones have the
features the Simulator lacks; none has logged a refused buffer.

## Mesa patches

In `patches/mesa/`, applied in name order with `patch -p1`:

| Patch | Does |
|---|---|
| `0001` | EGL surfaceless platform loads Zink with no DRM device |
| `0002` | `ZINK_ALLOW_NO_NULL_DESCRIPTOR=1` lets Zink start on MoltenVK |
| `0003` | Zink reports no geometry shader output when the Vulkan feature is missing |
| `devlost-0001` | A refused command buffer drops the batch instead of losing the device |
| `ios-0001` | KosmicKrisp: `vm_remap` and `vm_map` in place of `mach_vm_*` |
| `ios-0002` | Metal WSI: no `displaySyncEnabled` on iOS |
| `ios-0003` | Zink: `VK_USE_PLATFORM_IOS_MVK` before `vulkan.h` |
| `ios-0004` | Zink with no Vulkan loader: `ZINK_VULKAN_LIB` names a driver, or `self` |
| `ios-gfx-0001` | Zink takes `vkGetInstanceProcAddr` from the linked driver (weak reference) |
| `perf-0001` | Zink's push descriptor template counts from the uniform buffers, not the whole context: MoltenVK copies about 3 KB a push instead of most of the context |
| `perf-0002` | Zink skips its implicit sync at present on MoltenVK: no CPU wait for the GPU before each present |
| `present-0001` | EGL window surfaces on a `CAMetalLayer`, presented by Kopper |
| `present-0002` | Three drawables on Metal |
| `sampler-0001` | SPIR-V debug name `sampler` written as `sampler_` |
| `sampler-0002` | A blit from a swapchain image samples a copy |

## Frame time

On phones the late game was bound by waiting, not by work:

- Zink waited on the CPU for the GPU to finish every frame before presenting, so CPU and
  GPU never overlapped. `perf-0002` removed the wait. iPhone 12, late fight replay on the
  Low tier: 44 to 60 FPS in the fight, 40.5 to 53 to 59 FPS on the whole map.
- Buffer uploads inside a frame ended Vulkan render passes: about 75 passes a frame, 39
  of them from units being built uploading one instance each. On a tile GPU each split of
  the main frame loads and stores about 13 MB at 1278 x 590. Recoil `perf-0001` (model
  instances) and `perf-0002` (typed render buffers for fonts and Lua drawing) write
  through unsynchronized maps into rings, which took the Mac profile from 202 Metal
  passes a frame to about 100.
- Recoil `perf-0003` drops GL debug groups and labels unless `/debuggl` is on. glthread
  ran each one synchronously, about 8 percent of the main thread late in a game.
- GPU settings barely move the late frame: on an iPhone 12, resolution, hidden models
  and the other GPU settings each changed it by 1 ms or less. Shadows were the one large
  lever (27 percent of GPU time on the Mac profile), so the Low tier starts without them
  and the governor cuts them first ([quality.md](quality.md)).

Measured on an iPhone 12 with all of the above: 54 to 57 FPS (10th percentile) late in
public 1v1, 2v2 and 4v4 replays, and about 57 FPS in a 583 unit BARb 2v2. The simulation
took 50 to 73 ms of each second at 1x; while skipping, the phone simulated a 4v4 at 13
times real time. Heat matters more than settings: the same late replay ran at 32 to 38
FPS on a phone still hot from earlier runs and at 56 FPS on a cool one.

## Shader caches

A GL program goes GLSL to NIR to SPIR-V to MSL to a Metal library and pipeline. Mesa's
disk cache (`Library/Caches/mesa`, capped at 64 MB) keeps the GL side and Zink's
pipeline cache data, in which MoltenVK stores the MSL. Metal's own per-app cache keeps
the compiled libraries and is the one that saves time: a cold load on an M4 spent 2 to
5 s compiling Metal libraries, a warm one 0.14 s.

## Memory

The budget that drove this work: an iPhone 12, which gives an app about 2.3 GB, in a
late 2v2 on a small or medium map, under 2.0 GB in game and under 2.2 GB at the load
peak. Figures below are `phys_footprint`, the number iOS kills on; on Apple GPUs it
includes Metal memory.

Where memory went with the stock engine and the phone profile on the Mac (a phone-like
run with BC hidden): 4.45 GB at the end of the load, then climbing to 8.35 GB within
four minutes of a late fight. With the cuts below: 2.9 to 3.0 GB at the end of the load
and a flat 3.2 GB in the fight on the Mac, and on an iPhone 12 a 17.5 minute live game
peaked at 1446 MB.

| Patch or setting | What | Saved (Mac unless noted) |
|---|---|---|
| `UseLuaMemPools = 0` (stock setting) | No 128 MB allocator pool per Lua state | Whole load peak 6.1 to 5.2 GB, in game 6.7 to 5.8 GB |
| `mem-0001`, `TextureDetail` | File textures halved (1) or quartered (0) on load | At 1: whole load peak 5.1 to 3.9 GB |
| `mem-0002`, `TextureMemPoolSize = 0` | mimalloc returns freed memory at once and reclaims pages of finished threads; no fixed texture pool | In game 4.47 to 3.95 GB |
| `mem-0003`, `RenderBufferMaxInitialVerts = 65536` | Engine render buffers start at 64K vertices, not 1M, and grow when needed. Zink replaced the 24 MB buffers on every rewrite and the copies piled up | Ends the in-game climb (4 GB in 4 minutes) |
| `mem-0004`, `ReleaseModelGeometry` | Free each model piece's CPU vertices once on the GPU, keeping the 2 vertices and 3 indices the simulation reads | 0.2 to 0.3 GB |
| `mem-0005` | QTPFS free node list as a counter and a stack, smaller node chunks. Same indices in the same order | 183 to 56 MB |
| `mem-0011`, `ProjectileAtlasReloadable = 0` | No CPU copy of the projectile atlases | 24 MB |
| `mem-0012`, `PreloadBuildableModelsOnly` | Preload only models the teams can build | 0.1 to 0.2 GB at the load peak |
| `mem-0013`, `ROAMInitialPoolSize` | Terrain mesh pools start at 256K nodes and grow | Most of 192 MB |
| `mem-0014`, `mem-0015` | Font buffers start at 16K vertices; model piece pools (3DO, S3O, Assimp, glTF) grow on demand | Small; measured together with `mem-0011` to `mem-0013` |
| `mem-0016`, `ModelsToGPUOnFirstDraw` | Models reach the GPU buffers when first drawn | 0.2 GB in game, 0.44 GB at the load peak |
| `mem-0017` | Lua model previews work before the model's first draw | Needed by `mem-0016` |
| `mem-snd-0001`, `SoundBufferMemoryMB` | Cap on decoded sound; least recently played sounds are dropped | 73 MB uncapped in a late 2v2 |
| MoltenVK command pools off | | 0.11 GB |

Every setting that the simulation could reach (`ReleaseModelGeometry`, `mem-0005`) was
checked with the sync replays. A first version of `mem-0004` that kept no indices
desynced: `UnitScript::Explode` asks whether a piece has geometry.

The projectile atlas stays at 4096: 2048 fails to pack and 8192 costs 460 MB. The engine
touch layer caps Lua writes to it (`TouchConfigCaps`).

Lua is the largest part left: about 135 MB of Lua heaps and 52 MB of Lua VBOs from
BAR's widgets and gadgets. The phone widget set switches off desktop widgets that cost
memory or frame time and show nothing useful on a phone ([touch.md](touch.md)).

## Textures

iPhones before the A17 Pro cannot sample BC (S3TC, DXT) textures. MoltenVK reports
`textureCompressionBC` false, yet Mesa still advertises S3TC to GL, so nothing fails: Mesa
stores each DXT texture as RGBA8 on the GPU (8 times DXT1, 4 times DXT5) and keeps a CPU
copy of the compressed data for the texture's life. An 8192 x 4096 DXT1 map normal texture
becomes 135 MB.

ASTC and ETC2 are native on every Apple GPU. So the phone uses ASTC 4x4 copies of BAR's
DXT textures, made on the phone after download ([content.md](content.md), Texture
conversion):

- Recoil `astc-0001` reads DDS files with FourCC `AS44` as `GL_COMPRESSED_RGBA_ASTC_4x4_KHR`,
  unflipped, and counts `TextureDetail` halvings from the source size in the header.
- Recoil `astc-overlay-0001` mounts overlay archives after the join checksums, so the
  phone and the PCs run exactly the same game and map archives. Setting `ArchiveOverlays`
  lists tags (`ASTC Touch` in the phone profile). For each archive the game and map load,
  an archive named `<that archive> <tag>` is mounted if one is on disk. Only DDS files
  the base archive still serves, UI Lua under `luaui/`, `luaintro/` and `anims/` on the
  game itself, and the SMF minimap are taken from an overlay. Nothing the simulation
  reads can be shadowed, and overlays are never hashed.
- Recoil `astc-overlay-0002` adds overlays for any build: when no overlay for the exact
  build exists, `Beyond All Reason ASTC` is used, and a file stored as
  `md5/<MD5>/<path>` replaces `<path>` only while the base serves that path with that
  MD5. Official rooms run many BAR builds at once; one overlay serves them all.
- The `ASTC` tag is skipped when GL lacks `KHR_texture_compression_astc_ldr`.
- Map tiles (SMT) stay DXT1 and are decoded as squares stream in: ASTC 4x4 would be
  twice the size. `astc-0002` can recompress them to ETC2 (`SMFRecompressTiles`); on an
  iPhone 12 that changed no FPS, saved up to 80 MB and cost 4 s of load, so it is off.

Measured on the Mac with BC hidden (the profile of an iPhone before the A17 Pro): the
ASTC game textures save 0.63 GB through the load and 0.62 GB in game, the same memory as
a Mac with native BC. Map overlays save 0.15 to 0.28 GB more. Without converted textures
a phone before the A17 Pro needs about 0.6 GB more, which takes an iPhone 12 past its
limit.
