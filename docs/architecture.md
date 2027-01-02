# Architecture

## The shape

```
  iPhone app (one process)
  +---------------------------------------------------------------+
  | SwiftUI lobby (portrait)          game screen (landscape)     |
  |   BarLobby: Spring protocol  -->  Recoil engine, own thread   |
  |   BarContent: downloads,          full lockstep simulation    |
  |   texture conversion              LuaUI: BAR + touch widgets  |
  |                                   GL -> Zink -> MoltenVK      |
  |                                        -> Metal               |
  +---------------------------------------------------------------+
        |  TCP 8200                     |  UDP, engine protocol
        v                               v
  BAR's lobby (Teiserver)         a BAR autohost (SPADS) running
                                  the game with PCs and phones
        BAR's rapid CDN and map mirrors  <--  HTTPS downloads
```

Offline, the same app runs the game server and BARb inside its own process and nothing
goes on the network.

## Engine

- Recoil at BAR's release engine, `2026.09.03`, built from the upstream macOS branch
  [`macos/release-2026.09.03`](https://github.com/tomjn/RecoilEngine/tree/macos/release-2026.09.03)
  (that tag plus BAR's upstream macOS work) with a few upstream fixes in
  `patches/recoil/base/`. It reports version `2026.09.03`, so BAR's hosts accept it.
- Our own patches (`patches/recoil/`) add iOS support, the touch layer, memory cuts,
  ASTC textures and overlays, network fixes for a phone, and running more than one game
  per process. None changes a synced result.
- Built with CMake for `CMAKE_SYSTEM_NAME=iOS`, arm64, deployment target 17.0. Every
  dependency is static and linked into the app binary: SDL2 2.30.12, DevIL, libpng,
  libjpeg-turbo, FreeType, Ogg and Vorbis, OpenAL Soft 1.24.3 (CoreAudio), Mesa and
  MoltenVK. fontconfig is left out.
- The engine's `main` is renamed `bar_engine_main` and its objects are packed into one
  static archive the app links with `-force_load` (config variables and creg classes
  register from static initialisers nothing references).
- One engine per binary: the graphical engine (`spring`) by default, `spring-headless`
  for headless tests.
- BARb (CircuitAI's BAR branch) and the C AI interface build for iOS unchanged. They are
  relinked as dylibs and embedded as `AIInterface.framework` and `BARb.framework`, since
  iOS only loads signed code from the app's `Frameworks/`. Recoil
  `ios-0006-ai-libraries-from-frameworks` points the engine's AI lookup there.

## iOS constraints and what the port does about them

| Constraint | What the port does |
|---|---|
| No OpenGL, only Metal | Zink (Mesa's GL on Vulkan) on MoltenVK (Vulkan on Metal), both static ([graphics.md](graphics.md)) |
| No child processes (`fork`, `exec` refused) | `ios-0002`: the engine's restart path returns an error. Lua `io.popen` and `os.execute` are already disabled |
| No JIT | None needed: Recoil's Lua is plain interpreted Lua 5.1 |
| No `wordexp`, `libproc`, IOKit, AppKit | `ios-0003`, `ios-0007`, `ios-0008` |
| A compiled-in data dir path means nothing on a phone | `ios-0004`: the app passes its data dirs in `SPRING_DATADIR` |
| Memory limit (the iPhone 12 gives an app about 2.3 GB) | The increased memory limit and extended virtual addressing entitlements, the `mem-*` patches and quality tiers ([graphics.md](graphics.md), [quality.md](quality.md)) |
| No BC (DXT) textures before the A17 Pro | ASTC copies made on the phone, mounted as overlays ([content.md](content.md)) |
| iOS suspends an app a few seconds after it leaves | See Leaving the app, below |
| Touch, not a mouse | A touch layer in the engine plus Lua widgets ([touch.md](touch.md)) |

## The app

UIKit app delegate and scene delegate, with the lobby in SwiftUI inside one UIKit view
controller. Portrait outside a game, landscape (either side) in it.

- **Launch steps.** Server, Account (sign in to BAR, make an account, the email code),
  Game content. With no content server the content step downloads nothing: each room's
  game and map come down from the room screen. After the steps, texture conversion
  starts for what is on the phone. "Play offline" on the sign-in form or after a failed
  step goes to the offline home. A build that names a lobby of its own asks on first
  launch which server to use.
- **Lobby.** Home, Rooms, Room and game setup, Friends, Chat ([lobby.md](lobby.md)).
- **Game.** `GameViewController` turns the scene to landscape, writes the start script
  and the engine settings, and starts the engine on its own thread with a 64 MB stack.
  The view's layer is a `CAMetalLayer`; `BarDisplay.m` replaces SDL's window and GL calls
  with an EGL context on that layer and turns touches into SDL finger events;
  `BarKeyboard.m` shows the iOS keyboard while the engine asks for text input.
- **Playing again.** When the engine returns the app goes back to the room, and the next
  game runs in the same process (Recoil `restart-0001`). About 600 to 700 MB stays
  resident between games on an iPhone 12.
- **Audio.** The session category is ambient: game sound mixes with the player's music
  and the silent switch mutes it.

### Files on the phone

| Path | Role |
|---|---|
| `Library/Application Support/bar/` | Engine write dir and working directory: settings, `infolog.txt`, `app.log`, start scripts, demos, caches. Also a data dir: games and maps downloaded from BAR's mirrors, the texture overlays |
| `Library/Application Support/bar/content/` | Content synced from an optional content server (`BAR_CONTENT_URL`), a second data dir for the engine |
| `Bar.app/engine/` | Engine base content (`base/`, `LuaUI/`, fonts), the AI data and the Touch overlay (`games/bar-touch.sdz`) |

Both data dirs are excluded from iCloud backup. Not `Caches` (iOS purges it) and not
`Documents` (it shows in the Files app). The app unsets `SPRING_ISOLATED` and
`SPRING_WRITEDIR` before the engine starts.

`app.log` is the app's own log: launch, available memory, downloads, engine start and
exit, every background and foreground step, and each 5 s FPS line with the thermal
state.

### Leaving the app

Lockstep means every client must keep simulating, and iOS suspends an app soon after it
leaves the foreground.

- While the app is hidden the engine thread waits (Recoil `net-0004`) in every loop
  that draws: `CGame::Draw` in a game, between loading steps while loading, `CPreGame`
  (archive checks, connecting) and the splash screen before it. No drawing and no GL
  work, because iOS refuses GPU work from the background and MoltenVK then loses the
  device. `ios-0005` also skips the buffer swap and its fences. A loop that kept
  drawing with the swap skipped would run unthrottled and never reset its render
  buffers: on an iPhone 12, 500 MB to 1.9 GB in 1.6 s before the game, then iOS ended
  the app. The game state is kept; on return the client catches up from the host.
- During the wait the network heartbeat runs once the host has answered, as during
  loading: it acks and queues what the host sends, so the host keeps hearing from us
  for as long as iOS lets the app run. Nothing is read or simulated until the app is
  back.
- A background GPU gate in the app (`BarDisplay.m`) holds every Vulkan queue submit
  and present from `didEnterBackground` until the app is active again, for a thread
  that was inside GL when the app left (a long loading step, the first frame).
  `engine-lib.sh` renames MoltenVK's two proc address calls so the app's wrappers
  stand in for them.
- The app asks for background time (about 26 s on an iPhone 12) and posts a local
  notification telling the player to come back.
- On return the engine tells the app how long it waited, how many packets from the host
  are waiting and how long ago the last came, through `bar_engine_shown`, a weak hook
  the app defines (the infolog line says the same but reaches its file minutes late).
  The game screen words its banner from that at once:
  the host kept us and how far behind we are, or, when the host has sent nothing for
  10 s, the lost notice with the way back to the room and its Rejoin. Rejoining
  replays the game from the start, so a client that is only behind catches up instead.
- Known gap: leaving in about the first second of loading gives no return line and no
  banner. The GPU gate holds a GL step there, so no wait runs.
- Measured on an iPhone 12: 20 s and 45 s away both caught up with 0 sync errors. After
  the host's network timeout (about 2 minutes in game) the host drops the player.
- Recoil `net-0002`: a client whose host keeps sending but acknowledges nothing for 20 s
  counts the link as lost and ends the game, so the player sees "Disconnected from the
  game" instead of a frozen pregame. `net-0003`: on leaving, the engine waits up to 1.5 s
  for the host to acknowledge the quit.
- Offline games pause instead (BAR's pause, sent by a small widget the app installs),
  with no time limit.

## Lobby

`BarLobby` is a Swift package (Foundation only) with one protocol, `LobbyService`,
shaped on BAR's lobby model. `SpringLobby` speaks the Spring lobby protocol over
`Network.framework` TCP. The server is BAR's own (Teiserver); a build can also offer a
lobby of its own (`BAR_LOBBY_HOST`), chosen on first launch and in Settings. Detail:
[lobby.md](lobby.md).

## Content

The game and maps are about 2 GB, too big to bundle and different for every room. The
app downloads each room's exact game and map from BAR's rapid CDN and map mirrors, then
converts their DXT textures to ASTC once, on the phone, for GPUs that cannot sample BC.
Offline skirmish with no content server offers a few starter maps and fetches BAR's
current game the first time. Detail: [content.md](content.md).

## Touch

Touch is split between a small engine layer (raw fingers for Lua, touch to mouse on BAR's
own interface, no cursor) and Lua widgets that draw the phone interface and give orders.
The widgets ship in the app and run either as game widgets from an overlay or as BAR user
widgets. Detail: [touch.md](touch.md).

## Optional self-hosted parts

Everything above runs against BAR's servers, or offline, with nothing of your own. A
build can also offer a lobby of your own (`BAR_LOBBY_HOST`, `BAR_LOBBY_PORT`), sync from
a content server that serves a file manifest (`BAR_CONTENT_URL`), and send its push
token to an endpoint for invites (`BAR_PUSH_URL`). None of those servers is in this
repo. With no push endpoint set, the app never registers for push and the push
entitlement is left out of the build.
