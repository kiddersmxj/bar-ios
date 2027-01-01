# Sync

Recoil is lockstep: every client runs the whole simulation and only orders cross the
network. BAR's hosts and most players run the official x86-64 builds, made with GCC. The
phone runs an ARM64 build made with Apple clang. If the phone computes any synced value
differently, it desyncs and drops out. This doc is how that is checked and what was
found.

Verdict so far: the ARM64 builds (macOS, the iOS Simulator and iPhones) stay in sync
with the x86-64 release engine `2026.09.03` in every test run.

## How Recoil checks sync

- Builds with `SYNCCHECK` (the default, and in official builds) keep a running hash of
  every write to a synced variable, reset every 4096 frames.
- In a live game each client sends its checksum for each frame to the server, which
  compares them with its own client (a headless host) or by majority. A mismatch logs
  `Sync error for <names> in frame <N>` in the host's log and in chat.
- The server echoes each player's checksum every 60 frames, and demos record the echoes.
  A replaying client compares its own checksum with each recorded echo and logs
  `[DESYNC WARNING] checksum ... does not match our checksum ... for frame-number <N>`.
  So a demo recorded on x86 and replayed on ARM64 checks ARM64 against x86 every 2 s of
  game time, for the whole game.
- A replay does not run the AIs: their orders are in the demo. It checks the engine and
  the game's synced Lua, which is what has to match across architectures.

## Method

Replays are the main check. `sync/replay` runs `spring-headless` on a demo at 100x:

- It points the engine at a tiny local autohost (`sync/autohost-speed`, UDP on
  127.0.0.1) that sets the speed to 100x once playback starts.
- Exit 0 in sync, 1 desync (prints the first warning), 2 did not finish.
- Never use `/skip` for a sync check. It makes the server read the whole demo at once,
  and the client only compares checksums while the demo reader exists. A skipped replay
  of a deliberately corrupted demo reported nothing.
- Every harness run has a control: `sync/demo-checksums --corrupt FRAME` flips one
  recorded checksum, and the replay must report exactly that frame. On x86, macOS ARM64
  and the iOS Simulator the corrupted reference demo reports frame 90000 and nothing
  else, and the ARM64 checksum for that frame (`8dbf3a4e`) is bit for bit the one x86
  computed.
- Path cache warnings (`path-checksum for <player> is 0`) come before frame 0 when the
  recording client had no writable cache. They are not a simulation check and are
  counted apart.

Live games are the second check: `sync/live-host` runs an x86 headless host with a
reference client and BARb, and `sync/live-join` joins from the ARM64 build with a BARb
of its own, so each side simulates orders computed on the other.

Two separate games from the same script do not play the same game: the start script
sets no fixed seed, and BARb is not deterministic run to run. Compare replays and live
games, never two runs.

## Results

| Test | Build | Result |
|---|---|---|
| x86 reference demo (`fixtures/demos/redcomet-barb-vs-barb-x86.sdfz`, BARb against BARb, 82 min, 2606 echoes) | x86-64 release | 0 warnings (control for the harness) |
| Same demo | macOS ARM64 | 0 warnings |
| Same demo | iOS Simulator `spring-headless` | 0 warnings |
| Live, x86 host against macOS ARM64 client, BARb each side, 10x | macOS ARM64 | Two games of 38 and 39 min game time, 0 sync errors, 0 missing checksums |
| Live, x86 host against the app in the Simulator, headless and graphical engines | iOS Simulator | 0 sync errors |
| 40 public BAR games recorded on 2026.09.03: 10 1v1, 10 8v8, 12 Scavengers, 8 Raptors, 21 maps, 990 min of game, 1,677,420 checksummed frames | macOS ARM64, upstream macOS base with #3880 | 40 of 40 to the last echo, 0 warnings |
| Live games on an iPhone 12 and an iPhone 15 against an x86 host, up to a 44 min 2v2 against BARb | iPhone | 0 sync errors, checksums equal to the host's |
| Texture and touch overlays mounted, x86 host without them, 39 min | macOS ARM64 phone profile | 0 sync errors; game and map checksums equal to the host's |

## What we found

- **Fused multiply add.** Clang on arm64 contracts `a*b+c` into an FMA by default; x86
  SSE builds have no FMA. The engine's CMake adds `-ffp-contract=off` for ARM64. Keep it.
- **Float to int.** ARM64 and x86 convert out-of-range floats differently. Upstream
  [#3880](https://github.com/beyond-all-reason/RecoilEngine/pull/3880) makes the synced
  conversions behave as x86 does. An early partial cherry-pick of it desynced the
  reference demo from frame 6120 on: BAR sets each unit's position error timer to
  `math.huge`, and with the partial fix clang folded the timer's decrement so ARM64 took
  an extra draw from the synced random generator. The full PR adds a guard for exactly
  that and replays clean. The port carries the full PR in `patches/recoil/base/`.
- **Base content in the checksum.** A game's checksum is the XOR of its archive and every
  archive it depends on, the engine's `springcontent.sdz` included. An early touch patch
  changed two files in the base gadget handler inside `springcontent.sdz`, so every
  phone's game checksum differed from the host's even while the game stayed in sync. The
  touch call-ins now leave the gadget handler alone; upstream #3724 is taken without its
  base content change for the same reason.
- **Memory patches.** `mem-0004` first freed every index of a model piece. Explosions ask
  whether a piece has geometry, and the replay desynced at frame 13260. It now keeps the
  3 indices and 2 vertices the simulation reads. `mem-0005` changes QTPFS's free list but
  hands out the same indices in the same order.
- **Compilers.** The x86 release uses GCC with `-fsingle-precision-constant`, which makes
  every unsuffixed float literal a float; clang has no such flag. It would matter only
  where synced code mixes a float with an unsuffixed literal or calls a double libm
  function. No replay has shown it.
- **NaN.** A NaN reaching synced state would desync ARM64 whatever else is done: x86
  sets the sign bit of a generated NaN and ARM64 clears it. None has been seen.

## Rules that follow

- `-ffp-contract=off`, `-frounding-math`, no `-ffast-math`. The engine leaves the
  `SSE2NEON_PRECISE_*` options off on purpose.
- An upstream fix that changes a synced result stays out while BAR's release engine
  computes it the old way.
- Nothing the phone adds may change a checksummed archive: phone textures and touch
  widgets come as overlays mounted after the checksums, or as user widgets.
- Every engine change the simulation can reach runs the reference demo and a set of
  public replays before it ships.

## Finding the drift

For the next desync, on the Mac headless build:

- **State dump.** `syncdbg-0001` (Mac builds with `SYNCDBG=1` only, never a phone
  build) adds `SPRING_DUMP_STATE_RANGE=FROM:TO`: during a demo replay the engine writes
  the full synced state for each frame in the range. Dump the 60 frames before the first
  warning, make the same dump on an x86 build with the same patch, and diff. The first
  differing line names the object. The switch comes from the unofficial macOS port
  [Tellurion](https://github.com/qant-au/tellurion), by way of
  [benbreen/RecoilEngine-AppleSilicon](https://github.com/benbreen/RecoilEngine-AppleSilicon).
- **Sanitizer replay.** Tellurion's method: build `spring-headless` with
  `-fsanitize=float-cast-overflow` and replay a public demo; every report from synced
  code is a candidate. That is how the `math.huge` timer was found.
- **Finer checksums.** `Spring.GetPrevFrameSyncChecksum()` gives a widget every frame's
  checksum, finer than the 60 frame echo.

## Scripts

| Script | What |
|---|---|
| `sync/replay ENGINE DATA DEMO OUT [PORT]` | Replay at 100x; exit 0, 1 or 2. `REPLAY_EXTRA=FILE` adds engine settings |
| `sync/autohost-speed PORT` | Used by `replay` |
| `sync/demo-checksums DEMO [--summary \| --diff B \| --corrupt FRAME OUT]` | Read, compare or corrupt a demo's checksum echoes |
| `sync/determinism ENGINE DATA SCRIPT OUT [SEED]` | Two local games with a fixed seed, then diff their echoes |
| `sync/live-host ENGINE DATA OUT HOST_IP PORT`, `sync/live-join ENGINE DATA OUT [HOST_IP] PORT` | The two sides of a live test: an x86 host with a local reference client, and the ARM client joining as a spectator within about 20 s. An empty `HOST_IP` on the join side means `BAR_GAME_HOST` |
| `sync/live-script`, `sync/live-verdict` | Start scripts for the live test; sync summary of an infolog |
| `sync/replay-batch LIST ENGINE DATA DEMO_DIR OUT` | `replay` over a list of demos, with a summary; resumes where it stopped |

Public replays for a given engine version can be listed from BAR's public replay API
(`api.bar-rts.com`). No lister is in this repo. A replay's exact game and map can be
fetched with `bar-official-fetch` ([content.md](content.md)), which takes pool files one
by one from the rapid repo's static `pool/` URLs.
