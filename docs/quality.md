# Quality

One app for a 4 GB iPhone 12 and larger phones, kept smooth into a late game. Two layers,
no engine patch:

- Settings that take effect only at load (texture size, shadow map, water) are chosen by
  the app before the engine starts: the launch tier.
- Settings with a live command (particles, draw distances, ground detail, shadows on or
  off) are stepped down and back up during the game by an unsynced widget, the governor,
  from the frame rate and the memory left.

Game content is never cut for a phone: no unit cap unless the room sets one, no missing
tech levels, no removed effects on the simulation side.

## Launch tier

`config/phone/tiers.cfg` holds the table: an `[auto]` section with the thresholds, then
`[low]`, `[medium]` and `[high]`, each value with a comment saying why. At every game
start the app writes the chosen tier's values over the write dir's `springsettings.cfg`
(replacing the key, or adding it), so the tier wins over BAR's options menu for these
keys. It logs one line to `app.log`:

```
quality: tier high (chosen; auto picks medium for 4058 MB, GPU family 0, iPhone15,4), 15 settings
```

Auto takes the lower of two answers:

| Input | Low | Medium | High |
|---|---|---|---|
| `os_proc_available_memory` at launch | under 3000 MB | 3000 to 4999 MB | 5000 MB or more |
| Apple GPU family | 7 or lower (A14) | 8 (A15, A16) | 9 or higher (A17 Pro on) |

So an iPhone 12 (2303 MB, family 7) gets Low and an iPhone 15 (4058 MB, family 8) gets
Medium. `-BarQuality low|medium|high` forces a tier.

| Key | Low | Medium | High |
|---|---|---|---|
| `TextureDetail` | 0 | 1 | 1 |
| `ShadowQuality`, `Shadows` | 0, 0 | 1, 1 | 2, 1 |
| `Water` | 0 | 0 | 1 |
| `BarMaxParticles` (governor) | 3000 | 6000 | 10000 |
| `MaxNanoParticles` | 600 | 1200 | 2000 |
| `FeatureDrawDistance`, `FeatureFadeDistance` | 2000, 1600 | 3000, 2400 | 4500, 3600 |
| Unit icon distance | 2000 | 2700 | 3000 |
| `BarGroundDetail` (governor) | 120 | 200 | 200 |
| `ProjectileTextureHalvings` | 1 | 0 | 0 |
| `SoundBufferMemoryMB` | 24 | 64 | no cap |

Every tier also sets the memory patches' switches (`RenderBufferMaxInitialVerts`,
`ReleaseModelGeometry`, `PreloadBuildableModelsOnly`, `ModelsToGPUOnFirstDraw`,
`ROAMInitialPoolSize` and the rest; [graphics.md](graphics.md), Memory) and
`AdvMapShading = 1`, which BAR's radar coverage view needs.

`TextureDetail` 2 is on no tier: full size textures were 5.7 GB in game on the Mac, more
than any phone allows. BAR raises `MaxParticles` and `GroundDetail` at game start, so the
tier gives the governor its own budget keys (`Bar*`), which it applies as its level 0.

### Memory file

From engine start the app writes `bar-memory.txt` in the write dir once a second:
`<phys_footprint MB> <os_proc_available_memory MB>`, atomically (temp file and rename).
A game widget reads it with `VFS.LoadFile`; a user widget reads the copy in
`LuaUI/Config/bar-memory.txt`, the only place BAR lets a user widget read. No engine call
was added for it.

## Governor

`widgets/quality_governor.lua`. Unsynced only: every lever is a graphics setting BAR
players already set differently in the same game. The particle budget is read by sim code
only to choose how many effect particles to spawn, with the unsynced random generator,
so per-player budgets do not touch sync.

Level 0 is the tier; each level adds one cut:

| Level | Cut |
|---|---|
| 1 | Shadows off |
| 2 | Particles and nano particles to 60 percent of the tier's budget |
| 3 | BAR effect widgets off (deferred rendering, bloom, SSAO, distortion, decals, grass, snow, clouds, depth of field), only those that were on |
| 4 | Costly Lua widgets off (commander name tags, build ETA, converter usage) |
| 5 | Units turn to icons at 70 percent of the tier's distance |
| 6 | Feature distances and ground mesh detail to 60 percent |
| 7 | Particles to 30 percent, icons at 50 percent |

A step passes over a level whose cut would change nothing. On the Low tier shadows start
off and the effect widgets are off, so a step down goes 0, 2, 5, 6, 7.

As a BAR user widget the governor cannot switch widgets (BAR's proxy handler has none),
so levels 3 and 4 are passed over and Phone Widget Set keeps those widgets off from the
load with `replaces` instead.

Range rings, radar and sonar coverage and BAR's line of sight view are never cut, at any
level or tier. They are game information.

Rules, checked once a second:

| Rule | Value | Override key |
|---|---|---|
| Warm-up | First 20 s of game time ignored | |
| Frame rate | Mean of the last 5 s, restarted after every step | |
| Step down | Mean under 25 FPS, at most once per 6 s | `BarGovFpsLow` |
| Step down for memory | Under 400 MB available for 3 s in a row, or under 200 MB at once; at most once per 10 s | `BarGovMemLowMB`, `BarGovMemCriticalMB` |
| Step up | Mean over 40 FPS for 30 s, and at least 700 MB available | `BarGovFpsHigh`, `BarGovMemSafeMB` |
| Bounce guard | A step down within 60 s of a step up doubles the 30 s, up to 240 s | |

No drawing cut gives memory back, so each memory step also runs a full LuaUI garbage
collection and halves the decoded sound the engine may keep (down to 16 MB). The 3 s hold
is there because single one-second spikes of about 150 MB were seen in long games and
were gone at the next sample.

Each step goes to `infolog.txt`:

```
Quality governor: down to level 2 (particles to 60%, passing level 1 (nothing to cut); fps under 25): ...
```

`/qgov` prints the state; `/qgov down`, `/qgov up` and `/qgov <level>` hold a level;
`/qgov auto` lets go. The tier's values are put back at shutdown.

There is no thermal step. One that cut the radar coverage animation at thermal state
serious saved no GPU time on a hot iPhone 12 and was removed.

## Results

iPhone 12, Low tier, governor as shipped, public BAR replays on the phone's game build,
each skipped to a mid-game point and to the last minutes, then played at 1x:

| Replay | Most units | FPS median, 10th percentile | Footprint, most | Kept real time |
|---|---|---|---|---|
| 1v1, Red Comet, late fight | 412 | 56.9, 54.9 | 1488 MB | yes |
| 4v4, Quicksilver, late fight | 423 | 56.7, 54.5 | 1819 MB | yes |
| 2v2, Fallendell, late, whole map | 404 | 57.9, 56.0 | 1555 MB | yes |
| BARb 2v2, Fallendell, 30 min fight | 583 | 56.8, 54.6 | 1672 MB | yes |

- The governor stayed at level 0 in every window. The least memory left was 528 MB, in
  the 4v4.
- Public games carry fewer units than their size suggests: the 4v4 peaked at about the
  1v1's count.
- The simulation is far from its limit: skipping, the phone simulated the 4v4 at 13 times
  real time and the 1v1 at 20 times.
- A live 44 minute BARb 2v2 on the same phone kept pace with the x86 host, stayed under
  2 GB, with 0 sync errors.

Room sizes this implies: 1v1 to 4v4 on maps the phone has. 8v8 is not measured yet;
memory is the first margin to watch there. The iPhone 15 figures (Medium tier) are still to be measured in a full game.

## Tests

- `luajit widgets/tests/quality_governor_test.lua`: warm-up, cooldown, steps both ways,
  the bounce guard, memory steps and the sound cap, the 3 s hold, Low passing over levels,
  the user widget path, shutdown.
- Simulator: it reports 0 MB available and no GPU family, so `-BarFakeAvailableMB 2303`
  or `4058` stands in for a phone when checking the auto tier.
