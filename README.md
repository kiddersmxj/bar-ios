# bar-ios

[Beyond All Reason](https://www.beyondallreason.info/) (BAR) running natively on iPhone.
BAR is the open source RTS on the [Recoil](https://github.com/beyond-all-reason/RecoilEngine)
engine. This repo holds the patches, build scripts, touch controls and iOS app that put
the real engine and the real game on a phone.

- The phone runs the full lockstep simulation, the same as a PC. Nothing is streamed and
  no game content is cut: tech 3, nukes, map damage and BAR's default rules all stay.
- It plays on BAR's official servers as an unofficial client. It signs in with a real BAR
  account, lists and joins rooms, downloads each room's game and map from BAR's own
  mirrors, and stays in sync with the PCs in the room.
- It plays offline: a skirmish against BARb, BAR's AI, with the game server and the AI
  running inside the app.

This is an unofficial port. It is not made, endorsed or supported by the BAR team.
Please do not report its bugs to BAR or Recoil.

## Status

- Full games play on an iPhone 12 (4 GB) and an iPhone 15 (6 GB).
- iPhone 12, Low quality tier: 54 to 57 FPS (10th percentile) late in public 1v1, 2v2 and
  4v4 replays, under 1.9 GB of memory; a 44 minute BARb 2v2 stayed in sync with 0 sync
  errors.
- Sync: 40 public BAR replays recorded on x86-64 PCs (990 minutes of game) replay on ARM64
  with 0 desync warnings.
- Official lobby: sign in, make an account, rooms list, room commands and votes, content
  from BAR's mirrors and watching a running game are built. Private rooms with people
  who know it is a phone are the current use. Public rooms are next.
- Rooms where the host has turned off user widgets or unit control widgets are marked not
  playable by touch. The app only spectates there.

[docs/roadmap.md](docs/roadmap.md) has what is left.

## What you need

- A Mac with Apple Silicon. The engine, Mesa and the app all build on it.
- Xcode with the iOS SDK and an iOS Simulator runtime (Xcode 27.0 tested).
- Homebrew: `brew install cmake ninja pkgconf bison flex llvm python xcodegen uv`.
- About 10 GB of free disk: 3.7 GB under `BAR_BUILD_ROOT` (third-party trees, engines,
  app builds), and 2 to 4 GB in the Simulator once BAR's game is downloaded.
- An iPhone with 4 GB of RAM or more (iPhone 12 or newer), or the iOS Simulator.
- An Apple developer account to install on a phone. The app needs the increased memory
  limit and extended virtual addressing entitlements. A paid account is known to work.
  Whether a free account can sign those two entitlements is not yet confirmed. Push is
  off unless you set a push endpoint, so a build without one carries no push entitlement.
- A BAR account to play online. Offline skirmish needs none.

## Quick start

```
git clone https://github.com/kiddersmxj/bar-ios.git
cd bar-ios
cp local.conf.example local.conf
$EDITOR local.conf                 # every key is optional; BAR_BUNDLE_ID and BAR_TEAM_ID for a phone
make -C ios engine                 # runs ios/build-engine.sh: pinned sources, patches, both engines
ios/App/scripts/lobby-art.sh       # BAR's lobby art and icon from BAR's archives (the app build also runs it)
xcrun simctl create bar-headless "iPhone 15"   # the Simulator device the scripts use, once
make -C ios/App build sim run      # Simulator build, install, launch
make -C ios/App run ARGS="-BarAllowLiveLobby YES"   # to play offline in the Simulator
```

A plain `run` reaches BAR's sign-in. The Simulator build refuses BAR's lobby and
mirrors unless launched with `-BarAllowLiveLobby YES`, and Play offline needs the mirrors
for its first download.

The first engine build takes about half an hour (times and disk use from a clean clone
are in [docs/building.md](docs/building.md), Measured): it fetches every pinned source, then builds
Mesa, the libraries and two engines for both the Simulator and the iPhone. A step that
is done is skipped next time. For a phone, set `BAR_TEAM_ID` and run
`make -C ios/App device`: it signs with Xcode's automatic signing for that team and
installs on `BAR_TEST_DEVICE` when set. This signed path has only been tried on the
author's own setup so far. [docs/building.md](docs/building.md) has every step, what
each script does, and how to rebuild one part.

On launch the app signs in to BAR's official lobby. It offers a choice of server only
when the build names a lobby of your own. Nothing large downloads at launch: a room
offers its missing game and map for download, and the first offline skirmish fetches
BAR's current game and the chosen starter map. The game is about 2 GB. On a phone
before the A17 Pro, the app then converts the new textures on the phone before a game
uses them ([docs/content.md](docs/content.md)).

## Sideloading a prebuilt app

Experimental. `make -C ios/App ipa` makes an unsigned `Bar.ipa` with no BAR art in it,
for a tool that re-signs it with your own Apple ID, such as SideStore or AltStore. The
app fetches BAR's lobby art from BAR's public sources on first launch. It has not yet
been installed on a phone through one of those tools. Whether a free
Apple ID can sign the increased memory limit and extended virtual addressing
entitlements is not confirmed; without them, phones with less memory may run out of
memory in a game. Its icon is original art made for this project by an image model from
a text-only prompt, not BAR's art and not endorsed by BAR. See
[docs/building.md](docs/building.md), Sideloading a prebuilt app.

## Docs

| Doc | What it covers |
|---|---|
| [AGENTS.md](AGENTS.md) | Rules for contributors and coding agents |
| [docs/architecture.md](docs/architecture.md) | How the pieces fit: engine, graphics, app, lobby, content |
| [docs/building.md](docs/building.md) | Building the engine and the app, and `local.conf` |
| [docs/graphics.md](docs/graphics.md) | OpenGL on Metal: Zink on MoltenVK, Mesa patches, memory, textures |
| [docs/sync.md](docs/sync.md) | Keeping ARM64 in lockstep with x86-64: method and results |
| [docs/touch.md](docs/touch.md) | Touch controls: design, the engine touch layer, the widgets |
| [docs/lobby.md](docs/lobby.md) | The Spring protocol client on BAR's lobby, and the app's screens |
| [docs/content.md](docs/content.md) | What the phone downloads and what it makes itself |
| [docs/quality.md](docs/quality.md) | Quality tiers and the in-game governor |
| [docs/roadmap.md](docs/roadmap.md) | What is left |

## Licence

The project's own code is GPL-2.0-or-later, as Recoil. See [LICENSE](LICENSE), which
also lists the third-party parts and their own licences.

The app links Arm's ASTC encoder (astcenc 5.7.1, vendored in `ios/BarContent`) and
MoltenVK, both Apache-2.0. Apache-2.0 code can be combined with GPL version 3 but not
version 2, so an app built with them is distributed under the GPL version 3 option of the
licence. OpenAL Soft is linked statically under the LGPL. The
other vendored parts are bcdec (MIT or public domain) and the LZMA SDK's 7z decoder
(public domain).

BAR's game, art, sound and maps are not in this repo and are not ours. The lobby art the
app shows and its icon, which is BAR's own, are fetched from BAR's archives when you
build, and the game and maps are
downloaded by the app from BAR's mirrors. Texture copies the phone needs are made on the
phone from the files it downloaded.
