# Building

Everything builds on one Apple Silicon Mac. Third-party source, downloads and build
output go under `BAR_BUILD_ROOT` (default `~/build/bar`), never into the repo. With
`BAR_MAC` set, `make` copies the scripts and sources to that Mac with rsync and builds
there over ssh instead.

## Tools

- Xcode with the iOS SDK and a Simulator runtime. Deployment target iOS 17.0. Tested
  with Xcode 27.0 on macOS 27.0.
- Homebrew: `cmake ninja pkgconf bison flex llvm python` for the engine build (its
  first step checks for them and names what is missing), `xcodegen` for the app. Meson
  and Mesa's Python packages are installed into a venv under `BAR_BUILD_ROOT` at the
  versions in `ios/pins.sh`. All at once:
  `brew install cmake ninja pkgconf bison flex llvm python xcodegen uv`.
- For the lobby art: `python3` with Pillow, or `uv` (the script then runs Pillow
  through it). Homebrew's Python has no Pillow, so `uv` is the easy way.
- Optional: the Mac test engine takes its libraries from Homebrew (SDL2, OpenAL Soft,
  MoltenVK, the Vulkan loader and Recoil's other desktop dependencies), and
  `content/astc` needs `7z` for maps.
- Install with `HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1`, or `brew install` may upgrade
  unrelated packages as dependents.
- `luajit` for the off-engine widget tests.

## local.conf

Copy `local.conf.example` to `local.conf` at the repo root. It is gitignored. The
Makefiles, the Xcode settings and the scripts all read it, so write `KEY=value` with no
spaces around `=` and no quotes. Every key is optional; the example file documents each
one.

| Key | What | Empty means |
|---|---|---|
| `BAR_BUILD_ROOT` | Where third-party trees, builds and test data go | `~/build/bar` on the Mac that builds |
| `BAR_MAC` | An ssh host (an Apple Silicon Mac) that runs the builds; `make` copies the sources there | Build on this Mac |
| `BAR_WRAP` | A command the heavy steps run under, called as `$BAR_WRAP KIND -- COMMAND...` (KIND is `build`, `app-build`, `sync-test` or `sim-game`) | Run them directly |
| `BAR_BUNDLE_ID` | The app's bundle id, unique to your team. Register it with the increased memory limit and extended virtual addressing capabilities before making a profile | `com.example.bar` |
| `BAR_APP_ICON` | An icon of your own, a 1024 x 1024 PNG; a relative path is from `local.conf`'s directory | BAR's icon, fetched at build time |
| `BAR_ART_AT_RUNTIME` | `1`: no BAR art in the app; it fetches the lobby art on first launch, and the icon is the project's own (Art at run time, below) | Empty: the art is in the app |
| `BAR_TEAM_ID` | Your Apple team id, for phone builds | `make device` refuses (use `UNSIGNED=1`) |
| `BAR_LOBBY_HOST`, `BAR_LOBBY_PORT` | A lobby of your own, offered besides BAR's ([lobby.md](lobby.md), Another Spring lobby) | BAR's official lobby only; port 8200 |
| `BAR_CONTENT_URL` | A content server's manifest URL (Content server mode, [content.md](content.md)) | BAR's mirrors only |
| `BAR_PUSH_URL` | Base URL that takes the app's push tokens | Push off, no push entitlement |
| `BAR_GAME_HOST` | A game host for the debug join screen and `sync/live-join` | None |
| `BAR_DEPLOY_HOST`, `BAR_DEPLOY_DATA` | An ssh host and its engine data dir, where `game/` and `content/astc/` deploy archives for a server of your own | Build only; deploy targets refuse |
| `BAR_DEPLOY_SLOT` | A command prefix the deploy host runs its heavy steps under; it is given the step's name, then `--` and the command | None |
| `BAR_TEST_DEVICE` | A phone's device id: `make device` installs on it, and device test scripts of your own use it | Build only, no install |

`BAR_WRAP` wraps each heavy step once, at the finest level: the scripts wrap their inner
steps (xcodebuild, each ninja or cmake run), so never run a script that wraps its own
steps (`build.sh`, `build-engine.sh`) under `BAR_WRAP`. The wrap helpers run the command with
`BAR_WRAPPED=1` and run directly when it is already set; a wrapper of your own can check
it too, so a nested call does not queue behind the step that holds it.

## Engine

One script builds the whole engine side from pinned sources, on an Apple Silicon Mac:

```
make -C ios engine                    # ios/build-engine.sh, or on BAR_MAC with BAR_MAC set
make -C ios engine STEPS="deps mesa"  # only those steps
make -C ios engine FORCE=1            # redo steps already done
ios/build-engine.sh mesa              # the script directly, one step
```

Steps, in order: `check` (tools), `fetch` (pinned tarballs into `dl/`, SHA-256 checked),
`recoil`, `source`, `deps`, `mesa`, `engines`. Each step records a key made from its
inputs and is skipped next time while they are unchanged. Every pin lives in
`ios/pins.sh` and nowhere else; a tarball whose hash differs stops the fetch.

What it fetches, into `BAR_BUILD_ROOT`:

| Part | Pin |
|---|---|
| Recoil | [`macos/release-2026.09.03`](https://github.com/tomjn/RecoilEngine/tree/macos/release-2026.09.03) at `70e7a4779a`, with submodules (no skirmish AIs but BARb) |
| Mesa | 26.3.1 release tarball |
| MoltenVK | 1.4.2 iOS release (static) |
| SDL2 | 2.30.12 |
| DevIL | 1.8.0 (IL and ILU, PNG and JPEG only) |
| libpng, libjpeg-turbo | 1.6.44, 3.0.4 |
| FreeType | 2.13.3 |
| libogg, libvorbis | 1.3.5, 1.3.7 |
| OpenAL Soft | 1.24.3 |
| curl | 8.11.1 (no TLS; linked by pr-downloader, unused on the phone) |
| Meson and Mesa's Python packages | Exact versions in `pins.sh`, into a venv |

astcenc 5.7.1, bcdec and the LZMA SDK's 7z decoder are not fetched: they are vendored in
`ios/BarContent/Sources/CAstc/vendor/` and build with the app.

What the steps run, each a script you can run alone (they read `local.conf` through
`ios/env.sh`):

1. **Recoil** (`recoil` step). A shallow fetch of the pinned commit and its submodules
   into `recoil/`, the `patches/recoil/base/` fixes committed on top, tagged
   `2026.09.03`.
2. **Engine source** (`ios/prepare-source.sh PATCH_DIR`). Exports that checkout's
   committed HEAD and every submodule into a fresh git repo (`ios/recoil-gfx`) and
   applies the patch series (below). `AI=1` also exports the BARb submodule. `DST=`
   picks the output tree.
3. **Dependencies** (`ios/build-deps.sh`, `PLAT=sim|dev`). Static libraries into
   `ios/prefix-sim` and `ios/prefix-dev`. Homebrew is kept out of every search
   (`CMAKE_IGNORE_PREFIX_PATH`, `PKG_CONFIG_LIBDIR`). zlib and libunwind are the SDK's.
4. **Mesa for iOS** (`ios/mesa/`, `sim` or `dev`): `cross-ios.sh` writes the meson
   cross file (system `darwin`, subsystem `ios`), `setup.sh` configures Zink only, EGL
   (surfaceless) and no Vulkan driver of its own (MoltenVK is linked into the app) with
   LLVM off, `build.sh` compiles (the final dylib links fail, as expected), `static.sh`
   packs the EGL and gallium objects into one `ios-mesa-<plat>/lib/libbar-mesa.a`. The
   Mesa 26.3.1 tarball is patched with every patch in `patches/mesa/`.
5. **Engines** (`ios/engine.sh`, `PLAT=sim|dev`, `GFX=1` for the graphical engine, `AI=1`
   for BARb). The `engines` step builds the graphical engine with BARb and
   `spring-headless`, for both platforms. `configure` wipes and configures the build
   tree, `build` resumes it, `all` does both. CMake with `CMAKE_SYSTEM_NAME=iOS`, arm64, RelWithDebInfo flags as `-O2
   -DNDEBUG` without `-g`. With `AI=1` it also relinks the C AI interface and BARb as
   dylibs and wraps them as frameworks.
6. **Mac engine** (for the sync replays and the live widget suites; not part of
   `build-engine.sh`). Every patch except
   `ios-*` (plus `syncdbg-*` with `SYNCDBG=1`), `MAC_EGL_ZINK=OFF`, `AI_TYPES=NATIVE`
   without CppTestAI, NullAI and CircuitAI. The Mac Mesa build (`macos/scripts/build-mesa.sh`)
   and the EGL shim (`macos/sdl-egl/`) let it draw through Zink on MoltenVK or
   KosmicKrisp. Optional for app work.

### Patch series

`prepare-source.sh` applies `patches/recoil/` in this order, each group in name order:

| Order | Group | What |
|---|---|---|
| 0 | `base/` | Upstream fixes, committed into the checkout before the rest: [#3818](https://github.com/beyond-all-reason/RecoilEngine/pull/3818), [#3529](https://github.com/beyond-all-reason/RecoilEngine/pull/3529), [#3724](https://github.com/beyond-all-reason/RecoilEngine/pull/3724) (without its base content change), [#3880](https://github.com/beyond-all-reason/RecoilEngine/pull/3880) |
| 1 | `0*` | macOS GL through SDL, build fixes |
| 2 | `ios-*` | iOS only: no OpenGL or legacy target at configure, no child processes, no `wordexp`, `libproc`, IOKit or AppKit, no compiled-in data dir, no buffer swaps while hidden, AI from frameworks, render scale in pixels, OpenAL names |
| 3 | `touch-*` | Touch call-ins, haptics, touch v2 (`Spring.GetTouches`, touch to mouse, no cursor, config caps, `Spring.TouchKey` and `Spring.TouchKeyboard` for chat) |
| 4 | `mem-*` | Memory cuts ([graphics.md](graphics.md), Memory) |
| 5 | `astc-*` | ASTC DDS textures, ETC2 tiles, overlays |
| 6 | `cache-*` | Archive cache written after hashing |
| 7 | `net-*` | Heartbeat through the first draw, one way link check, quit waits for acks, the wait while hidden in every drawing loop (game, loading, pregame, splash) with the heartbeat running, reported to the app through a weak hook |
| 8 | `perf-*` | Unsynced rings for model and render buffers, GL debug calls only with `debuggl` |
| 9 | `restart-*` | A second game in the same process |
| Mac only | `syncdbg-*` | `SPRING_DUMP_STATE_RANGE` for desync hunts. Never in a phone build |

`net-0004` comes after `net-0001`, whose `StartHeartbeat` it uses; its code is for
iOS only and compiles out elsewhere. `touch-v2-0001` comes after `touch-callins` and
`touch-haptic-0001`: it moves the finger handling into `TouchInput.cpp` and extends the
haptics lines. `touch-v2-0002` follows `touch-v2-0001`, next to whose
`Spring.SetTouchRegions` it registers. Every group applies with and without `ios-*`.

To make a new iOS patch, edit the prepared tree and save `git diff -- <files>` there as
`patches/recoil/<group>-NNNN-<name>.patch`.

### Upstream

Patches that open Recoil pull requests cover, and what to do when the Recoil pin moves
past them:

| Ours | Upstream | When it merges |
|---|---|---|
| `net-0001` | [#4067](https://github.com/beyond-all-reason/RecoilEngine/pull/4067) | Drop ours. `net-0004` uses only `StartHeartbeat` and `StopHeartbeat` and checks `HeartbeatRunning`, so it keeps working |
| `syncdbg-0001` | [#4070](https://github.com/beyond-all-reason/RecoilEngine/pull/4070) | Drop ours |
| `cache-0001` | Part of [#4068](https://github.com/beyond-all-reason/RecoilEngine/pull/4068) | Keep ours: it saves the cache after every archive hash, and iOS ends apps without an exit |
| `perf-0003` | Part of [#4069](https://github.com/beyond-all-reason/RecoilEngine/pull/4069) | Rebase; ours could shrink to the VBO `glGetError` part |
| `base/upstream-3880` | Merged [#4035](https://github.com/beyond-all-reason/RecoilEngine/pull/4035), open [#4042](https://github.com/beyond-all-reason/RecoilEngine/pull/4042) | Port 3880 again when the base moves. #4042 changes the float to int helpers: take it only as the x86 players' engine has it, or phones desync |

### Measured

A clean clone built from nothing on an Apple Silicon Mac (Xcode 27.0), 2027-01-01,
`local.conf` with only `BAR_BUILD_ROOT` and `BAR_WRAP` set (times without queueing):

| Step | Time | Disk after |
|---|---|---|
| `make -C ios engine` | 33 min (fetch 37 s, recoil 49 s, deps 2 min, mesa 13 min, engines 17 min) | 3.0 GB in `BAR_BUILD_ROOT` |
| `ios/App/scripts/lobby-art.sh` | 27 s | 33 MB in `BAR_CACHE` |
| `make -C ios/App build` | 95 s | |
| `make -C ios/App sim` | 34 s | |
| First Play offline: BAR's game and Red Comet from BAR's mirrors, then textures | 3 min 20 s download (2.0 GB), 21 s conversion | 2.2 GB app data |
| `make -C ios/App device UNSIGNED=1` | 14 min | 3.7 GB in `BAR_BUILD_ROOT` |

The Simulator device held 4.0 GB at the end. Keep about 10 GB free.

### Engine gotchas

- The engine takes its version from `git describe`. An untagged commit reports
  `2026.09.03-1-g<hash>` and BAR's hosts refuse it at connect. Tag the commit you build;
  after moving the tag, delete `build/VERSION` and rerun cmake.
- Old CMake files ask for a minimum below 3.5, which CMake 4 refuses: every configure
  passes `CMAKE_POLICY_VERSION_MINIMUM=3.5`.
- iOS turns `CMAKE_MACOSX_BUNDLE` on by default, and pr-downloader's install then fails.
  It is set off.
- libjpeg-turbo needs `CMAKE_SYSTEM_PROCESSOR=aarch64`, which CMake leaves empty for iOS.
  DevIL's ILU is hard coded shared; the build makes it static and skips ILUT.
- Two engine installs whose `base/` is the same files give "duplicate base content".
  Keep test engine dirs apart, or link only the binaries.
- `mem-0002` touches the mimalloc submodule; `git apply` on the export handles it as
  plain files.

## App

`ios/App` is an XcodeGen project; the `.xcodeproj` is generated and never committed.

```
ios/App/scripts/lobby-art.sh     # BAR's lobby art, when any of it is missing
make -C ios/App build            # Simulator build (scripts/build.sh sim)
make -C ios/App sim              # install on the Simulator
make -C ios/App seed             # copy a game content folder into the Simulator app
make -C ios/App device           # iPhone build, signed for BAR_TEAM_ID (scripts/build.sh device)
make -C ios/App ipa              # unsigned prebuilt app without BAR's art (experimental, below)
make -C ios/App run ARGS="-BarQuality low"
make -C ios/App build ENGINE=headless
```

`build.sh sim` builds for the Simulator, signed ad hoc; `build.sh device` builds for an
iPhone. Either way it links the engine (`engine-config.sh`), fetches the lobby art when missing, writes the settings from
`local.conf` into `Config/Local.generated.xcconfig`, generates `Bar.xcodeproj` and runs
`xcodebuild`. The Simulator scripts use a Simulator device named `bar-headless`: make
one (`xcrun simctl create bar-headless "iPhone 15"`) or pass `SIM_DEVICE=<name>`.
Without it `make sim` stops with `Invalid device: bar-headless`.

`make seed` copies a game content folder into the Simulator app's data container, so
the app skips its first download: by default `content-test` under `BAR_BUILD_ROOT` on
the Mac that builds, a folder laid out as `bar-content-sync --dest` writes it. Pass
another folder to `scripts/sim.sh seed DIR`.

For a phone, `make device` (`build.sh device`) needs the iPhone engine from
`build-engine.sh` and an Apple account of `BAR_TEAM_ID`'s team signed in to Xcode on
the Mac that builds. It signs with Xcode's automatic signing for that team, which
registers `BAR_BUNDLE_ID` and turns on the capabilities the entitlements ask for, then
installs on `BAR_TEST_DEVICE` when that is set. It refuses when `BAR_TEAM_ID` is empty.
`UNSIGNED=1` builds for the iPhone without signing (a compile and link check) and
installs nothing; `DRY_RUN=1` prints the `xcodebuild` command and stops. The signed path
has only been tried on the author's own setup so far.

- **Lobby art.** `ios/App/scripts/lobby-art.sh` fetches Chobby's package from BAR's
  public rapid repository and BAR's icon from BAR's lobby repository at a fixed commit
  (hash checked), into `~/Library/Caches/bar-ios` (`BAR_CACHE`), and `lobby-assets.py`
  makes `ios/App/Resources/Lobby/` from them, as listed in `sources.tsv`. BAR's icon,
  scaled to 1024 px, also becomes the app icon
  (`Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`). It does nothing when
  every file is there. The fonts, tips and `sources.tsv` are committed; the art and the
  icon are BAR's and are not. An Xcode pre-build step runs `lobby-art.sh --check` and
  stops the build with a message saying how to fetch them when any is missing.
- **Art at run time.** With `BAR_ART_AT_RUNTIME=1`, `lobby-art.sh` removes BAR's art
  and icon from `Resources` and writes `Resources/Lobby/art-manifest.tsv` instead
  (`art-manifest.py`, from `lobby-assets.py --plan` and the package index of the same
  pinned Chobby build, about 0.1 MB). Each row names one art file: its rapid pool URL
  (or bar-lobby's icon URL), the MD5 of its contents (the icon's SHA-256) and the
  processing `lobby-assets.py` does. The app fetches and makes them on first launch
  ([lobby.md](lobby.md), Art at run time). The `--check` step then refuses a build that
  still has BAR's art in it. The icon is the project's own, `ios/App/Art/prebuilt-icon-1024.png`,
  unless `BAR_APP_ICON` is set. A later build without the setting fetches the art again
  from the cache.
- **Touch overlay.** An Xcode post-build step runs `scripts/touch-overlay.sh`, which
  builds `bar-touch.sdz` from `widgets/` and `game/overrides/` into the bundle's
  `engine/games/`. It needs the index of BAR's rapid package for the build named in
  `game/mobile.conf` (about 0.5 MB), fetched once into the same cache.
- **Icon.** The app icon is BAR's own (see Lobby art). With `BAR_APP_ICON` set, the build
  makes a generated asset catalog from that PNG (checked to be 1024 x 1024) and uses it
  in place of BAR's icon. A `BAR_ART_AT_RUNTIME` build without it uses the project's own
  icon the same way: `ios/App/Art/prebuilt-icon-1024.png`, original art made for this
  project, generated by an image model from a text-only prompt with no BAR art as input
  or reference. It is not BAR's art, is not endorsed by BAR, and only resembles BAR's
  sci-fi style; it is under the project's licence (GPL-2.0-or-later).
- **Engine link.** `scripts/engine-lib.sh` turns an engine build tree into what Xcode
  links: the engine objects with `main` renamed (`llvm-objcopy --redefine-sym`), the rest
  of the CMake link line, a copy of SDL with the replaced window and GL functions renamed
  `BARSDL_*`, Mesa and the static MoltenVK, and the portable install as `engine/`.
  `scripts/engine-config.sh` remakes these when the engine is newer and writes
  `Config/Engine.generated.xcconfig`.
- **Signing.** `make device` signs automatically for `BAR_TEAM_ID`, bundle id from
  `BAR_BUNDLE_ID`; the project's own setting is manual, for builds from Xcode. The
  Simulator build signs ad hoc. Entitlements: increased memory
  limit, extended virtual addressing, and `aps-environment` only when `BAR_PUSH_URL` is
  set (added after the project is generated; a free account cannot sign push). Both
  memory capabilities must be on the App ID before the profile is made. A paid
  developer account is known to work; whether a free one can sign the two memory
  entitlements is not yet confirmed.
- **Strip.** Archives keep global symbols (`STRIP_STYLE = non-global`). The engine
  replaces `operator new` and `delete` with mimalloc and the system libc++ uses them
  only while the app exports them. With the default strip the app aborts before `main`.
  Check an archive with `dyld_info -exports Bar.app/Bar | grep __Znwm`.
- **One scheme, one config.** Every scheme action points at `Release`; XcodeGen crashes
  looking for a debug config otherwise.
- **Dead code stripping** on, `ENABLE_DEBUG_DYLIB = NO` so the engine finds itself next
  to `engine/` with `dladdr`.

### Sideloading a prebuilt app (experimental)

`make -C ios/App ipa` (`build.sh ipa`) makes `ios/App/build/Bar.ipa`: an iPhone build
with `BAR_ART_AT_RUNTIME=1`, the project's own icon, bundle id `com.example.bar`
(`IPA_BUNDLE_ID=...` for another), and none of `local.conf`'s servers, team or icon. It
is not signed with any identity. The app and its frameworks lose their debug and local
symbols (the debug map names the build machine's paths). `Payload/Bar.app` is signed ad hoc with the app's
entitlements, so a tool that re-signs with the user's own Apple ID (SideStore, AltStore)
sees which ones it asks for, then zipped. It needs the iPhone engine, as `make device`
does. It carries none of BAR's art, so it can be shared; the app fetches the art from
BAR's public sources on first launch.

The engine keeps its source file paths, so an IPA built under a home folder names that
user. For a build you will publish, put `BAR_BUILD_ROOT` and the checkout under a path
that names no one (for example `/Users/Shared/bar-release`), and build there on the Mac.

Whether a free Apple ID can sign the increased memory limit and extended virtual
addressing entitlements is not confirmed. Without them the app runs under the normal
memory limit, and phones with less memory may run out of memory in a game.

### Simulator

The app runs in an iPhone Simulator (iOS 26.2 runtime tested). It proves flow and
logic; it is not a performance or memory figure. Useful launch arguments:

| Argument | Does |
|---|---|
| `-BarLocalLobby YES` | In-memory lobby with made-up players, no network |
| `-BarLobbyHost H -BarLobbyPort P` | Another lobby, for a scripted test lobby |
| `-BarAllowLiveLobby YES` | Allow BAR's real lobby and mirrors from the Simulator. Play offline needs it for its first download |
| `-BarTestMirror URL` | Point BAR's rapid repo and map search at a test mirror |
| `-BarArtSource URL` | A runtime-art build fetches the art from this scheme, host and port (an unreachable one tests the fallback); BAR's own sources need `-BarAllowLiveLobby YES` |
| `-BarTestArtContinue YES` | Press Continue when the art fetch fails |
| `-BarQuality low\|medium\|high` | Force a quality tier |
| `-BarFakeAvailableMB N` | Pretend the phone has N MB available (the Simulator reports 0) |
| `-BarSkipContent YES` | Skip the launch downloads |
| `-BarSkirmishWatch YES` | Offline BARb against BARb |
| `-BarTestSteps "5:room-2,25:ready"` | Scripted actions, each that many seconds after launch |
| `-BarTestOffline YES` | Go to the offline home at launch, as Play offline does |
| `-BarTestSkirmishStart YES` | Press Start on the skirmish screen once it loads |
| `-BarTestTaps "AT:X,Y ..."` | Tap at X,Y points AT seconds after the game screen appears, as a finger |
| `-BarConvertTextures YES` | Convert textures on the phone even where the GPU samples BC (the Simulator does) |

Pass each argument as its own word; zsh does not split a quoted string.

An offline game from a fresh install, with no clicks before the game:

```
make -C ios/App run ARGS="-BarAllowLiveLobby YES -BarTestOffline YES -BarTestSteps 10:skirmish -BarTestSkirmishStart YES -BarConvertTextures YES -BarFakeAvailableMB 3000"
```

The game then waits in BAR's pregame: click in your start box to place the commander,
then Ready. The Simulator often freezes the picture once the game draws, so
`app.log` and `infolog.txt` in the app's data container (`ios/App/scripts/sim.sh
container`) are the check. `widgets/tests/offline_pregame_test.lua`, copied into its
`LuaUI/Widgets/`, places and readies by itself and logs `[offpre]` lines.

### Device runs and performance

`make -C ios/App perf DEVICE=<id> NAME=<run>` runs `scripts/perf-run.sh` against the
app already installed on that phone (or `SIM=<device>` in the Simulator, plumbing
only). It copies the bench widget and the reference demo into the app's container with
`devicectl`, replays fixed segments at real speed, collects `app.log` and
`infolog.txt`, and prints GO or NO-GO against the frame time and memory targets.
`MODE=live` joins a BARb game on a test host instead of replaying the demo; it needs a
test host script of your own, `scripts/testhost.sh`, that starts that game, and stops
with a message without one.

## Texture overlays on the Mac

The phone converts textures itself ([content.md](content.md)). For Mac test runs and for
a server of your own, `content/astc/` builds the same converter natively (`make tools`:
astcenc and bcdec at the same pins, cloned into its work dir) and writes the ASTC
overlays from a BAR data dir (`make textures-any`, `make maps`; `DATA=` picks the data
dir, default `BAR_BUILD_ROOT/data`). `game/` builds the Touch overlay from `widgets/`
(`make overlay-any`). With `BAR_DEPLOY_HOST` and `BAR_DEPLOY_DATA` set, the build runs on
that host and the `deploy*` targets copy the archives into its `games/`; without them
the deploy targets refuse.

## Tests

| Test | Command |
|---|---|
| Widgets, off engine | `luajit widgets/tests/<name>_test.lua` from the repo root |
| Lobby client | `swift test` in `ios/App/Lobby` (scripted Teiserver and SPADS on loopback, no network) |
| Content and conversion | `swift test` in `ios/BarContent` (fake mirror in process) |
| Live widget suites, Mac engine | `macos/scripts/ui-test/all-user.sh` (user widget path) and `all.sh` (overlay path); usage in each header |
| Sync | `sync/replay ENGINE DATA DEMO OUT` ([sync.md](sync.md)) |

Live tests against BAR's real lobby (`BAR_LIVE=1 swift test --filter SpringLobbyBarLiveTests`
in `ios/App/Lobby`) read a test account from `~/.bar-test.env` (`BAR_TEST_NAME`,
`BAR_TEST_PASSWORD`, `BAR_TEST_USER_ID`), never from the environment, and only sign in,
list rooms and sign out. BAR allows 4 sign-ins per user a minute: run them alone and
rarely.
