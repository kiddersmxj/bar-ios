# AGENTS.md

Rules for anyone changing this repo: contributors and coding agents alike. Read it
before the first change. What the project is: [README.md](README.md). How it fits
together: [docs/architecture.md](docs/architecture.md).

## Layout

| Path | Holds |
|---|---|
| `patches/recoil/` | Patches on the Recoil engine, applied in series (Patches, below). `base/` holds upstream fixes committed under the series |
| `patches/mesa/` | Patches on Mesa, applied in name order |
| `ios/` | Engine and dependency build scripts for iOS and the Simulator; `pins.sh` holds every third-party pin |
| `ios/mesa/` | Mesa cross-build for iOS and the static archive |
| `ios/App/` | The iOS app: XcodeGen spec, Swift sources, Makefile, and `scripts/` (build, Simulator, lobby art, touch overlay, performance runs) |
| `ios/App/Lobby/` | Swift package `BarLobby`: the lobby client layer and its tests |
| `ios/BarContent/` | Swift package: content downloads, texture conversion (`CAstc`, with astcenc, bcdec and the LZMA SDK's 7z decoder vendored), CLIs, tests |
| `widgets/` | Touch control LuaUI widgets. `Include/` maps to the game's `luaui/Include/`, `user/` holds widgets only the user widget path runs, `tests/` the widget tests |
| `game/` | Builds the Touch overlay archive from `widgets/` (the app build runs it); `overrides/` holds modified copies of BAR widgets |
| `content/astc/` | DXT to ASTC converter (`ddsastc.cpp`, also compiled into the app) and a desktop build of the texture overlays |
| `config/phone/` | Phone engine profile, quality tiers, phone game options, offline starter maps |
| `sync/` | Sync test scripts: replays, live host and join, demo checksums |
| `fixtures/demos/` | Reference demos for sync and performance runs |
| `macos/` | Mac build and run scripts, the EGL shim, the Mac test harness (`scripts/ui-test/`) |
| `art/` | App icon and its sources |
| `docs/` | Design and facts, one doc per subsystem |
| `local.conf.example` | Every local setting, documented. Copy to `local.conf` (gitignored) |

Third-party source (Recoil, Mesa, MoltenVK, SDL and the rest), BAR's content and all
build output live under `BAR_BUILD_ROOT`, outside the repo. Never commit them.

## Build and test

Full steps: [docs/building.md](docs/building.md).

Work in this order, and stop at the first level that proves the change:

1. Off-engine tests. Fast, no build needed.
   - Widgets: `luajit widgets/tests/<name>_test.lua` from the repo root. Each test stubs
     the engine and BAR's sandbox. The ones that run off engine say so in their header.
   - Lobby client: `swift test` in `ios/App/Lobby`.
   - Content and texture conversion: `swift test` in `ios/BarContent`.
2. Mac engine. The live widget suites run in a real BAR game at the phone's resolution
   on the Mac build (`macos/scripts/ui-test/`, usage in each script's header). Sync
   replays run on the Mac `spring-headless` (`sync/replay`).
3. iOS Simulator. `make -C ios/App build sim run`. The Simulator reports no available
   memory (pass `-BarFakeAvailableMB`), its GPU samples BC textures, and it refuses some
   draws a phone accepts, so it proves flow and logic, not performance or memory.
4. A phone. Memory, frame rate, heat and touch feel are only real on a device. Test on
   the smallest phone the change affects; an iPhone 12 is the floor.

Test runs never sign in to BAR's real lobby or fetch from BAR's real mirrors unless the
test is meant to. The Simulator build refuses the live lobby without
`-BarAllowLiveLobby YES`, and points BAR's mirrors at an `.invalid` host without
`-BarTestMirror` or that flag. Live lobby tests are rare and use a clearly named test
account, never a player's own: BAR limits sign-ins per minute.

Heavy build steps (compiles, the app build, replays, Simulator games) run under
`BAR_WRAP` when `local.conf` sets it. It is called as `$BAR_WRAP KIND -- COMMAND...`,
where KIND names the step (`build`, `app-build`, `sync-test`, `sim-game`), so a wrapper
can queue or lower the priority of each kind. Empty runs the commands directly.

## Sync safety

Every client runs the whole simulation. An ARM64 phone that computes one synced value
differently from an x86-64 PC desyncs and drops out of the game. So:

- Any change to engine code that the simulation can reach (anything under `rts/Sim`,
  synced Lua, `streflop`, the path finder, random number use, float to int conversion,
  compiler flags) is a sync change. Treat it as one even if it looks harmless.
- A sync change must replay the x86 reference demo and a set of public replays to the
  end with 0 desync warnings before it merges ([docs/sync.md](docs/sync.md)). Say in the
  pull request which replays ran.
- Never take an upstream engine fix that changes a synced result while BAR's release
  engine computes it the old way, even if the new way is more correct. The phone has to
  match the PCs, not be right.
- Keep `-ffp-contract=off`, `-frounding-math` and no `-ffast-math`. Do not turn on the
  `SSE2NEON_PRECISE_*` options.
- The engine's version string must be exactly BAR's (`2026.09.03`): tag the commit you
  build. A client with another version is refused at connect.
- Never change `springcontent.sdz` or anything else that counts in a game's checksum.
  Touch and phone changes go in unsynced code, in overlays (which no checksum sees) or in
  user widgets.
- Widgets are unsynced. They may give orders, as any player does, but never change game
  state another way.

## Conventions

### Docs

- Docs hold facts and decisions: how it works, what was measured, why it is this way.
  Not tutorials, not session logs.
- Short sentences, concrete nouns. No em or en dashes. Each fact lives in one doc; link
  to it from others rather than repeating it.
- When you change how something works, update its doc in the same commit.
- Measured results give the device, the build or patch, and the number. Generic device
  names only ("iPhone 12").

### Patches

- One patch, one change. Name it `<group>-<NNNN>-<what-it-does>.patch`, for example
  `mem-0016-models-to-gpu-on-first-draw.patch`.
- Recoil groups apply in this order, each in name order: `0*`, `ios-*` (iOS trees only),
  `touch-*`, `mem-*`, `astc-*`, `cache-*`, `net-*`, `perf-*`, `restart-*`. `syncdbg-*` is
  for Mac replay builds only and never ships in a phone build. `base/` is upstream fixes,
  applied before all of them.
- A patch that must follow another in a different group says so in
  [docs/building.md](docs/building.md), Patch series.
- Every patch applies with and without the `ios-*` group. Check both with
  `git apply --check` before committing.
- Keep the header: what it does, why, and for code taken from elsewhere the original
  author in `From:` and the upstream PR or commit it came from. Prefer the upstream PR
  over a port's copy, so the patch can drop out when upstream has it.
- New engine settings default to the stock behaviour, so a desktop build with the patch
  behaves as before.

### Widgets

- Lua 5.1, as the engine runs it. No LuaJIT features in widget code (the off-engine tests
  run under LuaJIT, so take care).
- Each widget starts with a comment that says what it does and which doc describes it.
- The same files run two ways: as game widgets from the Touch overlay, and as BAR user
  widgets. Pick the path from what BAR gives: check the emulate functions with
  `rawget(debug, name)`, never a plain lookup (BAR answers that with a stub). See
  [docs/touch.md](docs/touch.md).
- On the user widget path: no `EnableWidget`, `DisableWidget` or `FindWidget`, no
  emulated input, nothing BAR's sandbox refuses. Use `replaces` to stand in for a BAR
  widget.
- Use BAR's own art, icons and unit pictures. Copy BAR's real interactions rather than
  inventing new ones. Lay out for the physical screen: the Dynamic Island on either side
  in landscape, rounded corners, the home indicator.
- Add or extend an off-engine test with every behaviour change.

### Licence headers

New files carry `SPDX-License-Identifier: GPL-2.0-or-later` in their first comment.
Files copied or adapted from BAR or another project keep their original header and
authors. `LICENSE` lists every third-party part; add yours there.

### Git

- One commit per finished change, with the doc line that records it.
- Stage paths by name. Build output and local files stay out (`.gitignore`).
- No secrets, account ids, host names or device ids in commits, code, docs or messages.
  Local values go in `local.conf`, which is gitignored.

## Where things live

- Design and the reasoning behind it: the subsystem doc in `docs/` (architecture,
  graphics, sync, touch, lobby, content, quality).
- How to build: [docs/building.md](docs/building.md).
- What is left: [docs/roadmap.md](docs/roadmap.md).
- Local settings: `local.conf.example`.
