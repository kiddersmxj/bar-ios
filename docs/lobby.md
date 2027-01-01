# Lobby

The app is a native lobby client for BAR's official lobby server, Teiserver, speaking
the Spring lobby protocol as Chobby (BAR's PC lobby) does. It names itself honestly as
"BAR Mobile" and never claims to be Chobby.

## Client layer: `BarLobby`

A Swift package in `ios/App/Lobby`, Foundation only, so `swift test` runs it on the Mac
with no Simulator.

- `LobbyService` is the one protocol between the screens and a server, shaped on BAR's
  lobby model: sign in and out; list, host, join and leave rooms; battle status; bots; the
  autohost's map, options, start boxes, force, kick, start and boss commands; votes; chat;
  friends. Every change also arrives as a `LobbyEvent`, so a screen can draw from events
  alone. Errors are `LobbyError`, each with a line fit to show.
- The service says what it can do (`knowsWhereUsersAre`, `hasRoomInvites`, `hasParties`)
  and the screens offer only that.
- `SpringLobby` is the real client: an actor on `Network.framework` TCP with line
  framing. `LocalLobby` is an in-memory lobby with made-up players for screen work and
  tests (`-BarLocalLobby YES`).
- `PhoneEngine.version` is the one place the phone engine's version is written
  (`2026.09.03`). Rooms on another engine are hidden, counted in the rooms header, and
  refused on join, as Chobby does.

| Type | Spring protocol counterpart |
|---|---|
| `User` | A client and its status |
| `Battle`, `BattleSummary` | BATTLEOPENED, UPDATEBATTLEINFO, script tags, start boxes |
| `BattleStatus` | MYBATTLESTATUS, CLIENTBATTLESTATUS |
| `BattleBot` | ADDBOT |
| `ChatTarget` | SAYBATTLE, SAY, SAYPRIVATE |
| `GameLaunch` | The room's address and port and our script password, when the founder goes in game |

## On BAR's server

### Connection and sign-in

- Plain TCP to port 8200, as Chobby. BAR has no TLS listener, so the password crosses the
  network as an unsalted MD5, the same as from Chobby. The client never sends `STLS`.
- `LOGIN <name> <base64 MD5 of password> 0 * BAR Mobile\t<user ID>\tb sp`. Nothing else
  about the phone is sent.
- The user ID (BAR's "lobby hash", used against smurfs) is `<uint32> <16 hex>`, made once
  at random and kept in the Keychain, so a reinstall keeps it. Never `0`.
- The name, password and user ID live in the Keychain. The password is kept once BAR
  accepts it, forgotten on DENIED or sign out, and never logged.
- An unverified account gets AGREEMENT; the app asks for the emailed code and sends
  CONFIRMAGREEMENT, which also accepts BAR's terms. QUEUED is waited out with BAR's
  heartbeat. DENIED is never retried by itself: BAR allows 4 sign-ins per user a minute.
- `register(name:password:email:)` sends REGISTER after TASSERVER, so a new player can make
  an account in the app.
- Signing in replaces the player's other session on BAR, newest wins. "Logged out" from
  the server stops reconnecting and says the account signed in elsewhere.
- Keepalive PING every 20 s. Reconnects at least 20 s apart, doubling to 5 minutes. At
  most 150 commands a minute (Teiserver cuts a client at 200).

### What BAR sends a client like this

Teiserver sends full data for every room only to clients on its `:partial` list (Chobby
is). Any other client name gets `:full` data: members and script tags only for rooms it is
in. So:

- Other rooms show `?` for players and spectators; the app never treats such a room as
  full. Their unit cap is not sent.
- A friend outside our own room shows only as Online: BAR sends no room or in-game state
  for them, and has no room invites. Join a friend's room by its name.
- Start times are known only for games the app saw start; a room already running at
  sign-in gets its age from the autohost's welcome line when joined.

### Rooms and autohosts

BAR's rooms are SPADS autohosts. Only bot accounts may open rooms on Teiserver, so the
phone never founds one. Create room takes the first empty SPADS room on our engine,
checks it is empty inside, and asks `!boss`; the room keeps the autohost's title.

Commands go to the founder privately, at least 0.3 s apart. `!boss`, `!unboss` and
`!kick` are said in the room, where SPADS takes them. A call returns on SPADS's success
line and throws SPADS's own words otherwise, or `voteStarted` when SPADS put it to a
vote.

| Call | Sent |
|---|---|
| Join, leave, status | JOINBATTLE, LEAVEBATTLE, MYBATTLESTATUS |
| Map, options | `!map`, `!bset key value` |
| Start boxes | `!addbox l t r b team`, `!clearbox team` |
| Teams, spectators | `!force name team n`, `!force name spec` |
| Start | `!start`, `!forcestart`, or `!cv start` as a vote |
| Vote | `!vote y` or `!vote n` |
| Boss | `!boss name`, `!unboss *` |
| Watch a running game | `!joinas spec`, then the game hand-off as a spectator |

Votes are read from SPADS's lines and from its BarManager JSON (`BattleStateChanged`,
`onVoteStart`, `currentVote`, `onVoteStop`), which also gives the room's boss, lock and
team layout. The sync bit follows whether the room's exact game and map are on the phone.

### Watching a running game

A late client gets every packet from the game's start and simulates as fast as it can.
On `!joinas spec` SPADS sends the host `/adduser` with our script password, and the app
starts the engine with the room's address. On an iPhone 12 the simulation runs at 13 to
20 times real time, so the app estimates the catch-up from the game's age and starts by
itself only when that takes a minute or less. Otherwise the room says how long it would
take and the player decides.

### Not playable by touch

BAR turns user widgets off, or stops them giving orders, on three room options:
`allowuserwidgets` 0, `allowunitcontrolwidgets` 0, or `teamcolors_anonymous_mode` other
than `disabled`. `TouchBlock.check` reads them from the room's script tags. Such a room is
marked "Not playable by touch" in the list (for rooms the phone has seen inside) and in the
room, and Ready is blocked with the reason. Spectating stays open: BAR gives spectators
user widgets always.

### Conduct

- One account per person, as BAR's code of conduct says. Automated tests use a clearly
  named test account that only signs in and lists rooms, never plays.
- The phone has to keep pace. BAR's game speed follows the slowest player, so the app
  warns when a room is bigger than the phone's tier handles ([quality.md](quality.md)).
  "Fits a phone" filters the list to rooms with no warning that the phone can enter.
- Touch in a room goes through means BAR allows, or the room is marked not playable.

## Another Spring lobby

`BAR_LOBBY_HOST` and `BAR_LOBBY_PORT` (default 8200) in `local.conf` build in a lobby of
your own, offered besides BAR's: the first launch asks which server to use, and Settings
switches between them. Without them the app uses BAR's lobby only and asks nothing. On
that server the app signs in by player name with no password, and its rooms follow an
uberserver lobby with a room bot of its own, not SPADS. Neither server is in this
repo.

## App screens

SwiftUI, hosted in one UIKit view controller, drawn in Chobby's Armada Blues skin: each
skin image is cut into nine slices with the skin's tile sizes and tinted with its colours,
with Poppins (Chobby) and Exo 2 (the game). No system list styles. The art comes from
BAR's and Chobby's archives at build time ([building.md](building.md), App), or at
first launch (Art at run time, below).

- **Launch.** One window over a random BAR loading picture, with the steps Server,
  Account (sign in, make an account, email code) and Game content. A build with a lobby
  of its own first asks which server. The sign-in form has Play offline, which goes to
  the offline home, as does a failed step when offline play is possible.
- **Tabs.** Play, Rooms, Friends, Chat, with badges.
- **Home.** Create room, Skirmish on this phone, and Quick games on a lobby of your own.
- **Rooms.** Each row: open or running time, password and lock icons, spectators, the
  room's shape ("2 v 2", "4 FFA"), and a pace warning or "Not playable by touch". Filter
  chip "Fits a phone". Header: open count and rooms hidden for another engine.
- **Room.** Player rows by team, the map, options. Bottom bar: Spectate, Ready, then Start
  (boss) or Vote start. A vote panel with Yes and No while one is open. Room and Chat
  switch. While the room's game runs: Watch for a spectator, Rejoin for a player.
- **Room download.** When the room's game or map is missing, a panel offers Download
  (a whole game is about 2 GB); Ready waits for it. Progress by phase, Cancel keeps what
  came down. After it the phone sends its status again as synced. On a phone that
  converts textures, Ready also waits until the room's game and map are converted.
- **Skirmish.** Map cards for maps on the phone, BARb at five difficulties (Beginner to
  Expert), faction, Start ([content.md](content.md), Offline).
- **Settings.** Server, account and sign out, "Touch in BAR rooms".
- **Game hand-off.** The game screen is landscape; when the engine returns the app comes
  back to the room in portrait, and the next game runs in the same process.
- **Lost game.** A BAR window over the game when it can no longer play: "Disconnected
  from the game", "You were away too long" or "This game has ended", with one button,
  Back to room, as on PC.
- **Deep links.** `bar://room/<id>`, `bar://play|rooms|friends|chat|settings`.

## Art at run time

A build made with `BAR_ART_AT_RUNTIME=1` carries no BAR art, so the app file can be
shared ([building.md](building.md), Sideloading). It carries the art manifest instead.

- On first launch a "BAR's art" step comes before Server, with the download bar. The
  app fetches each file from BAR's rapid pool (and BAR's icon from bar-lobby), checks
  its MD5 or SHA-256 against the manifest, and does what `lobby-assets.py` does
  (resize, JPEG, portrait strip) with ImageIO (`LobbyArt` in BarContent). Six at a time;
  all 129 files took 3.7 s in the Simulator.
- The files go to `Application Support/lobby-art/<manifest hash>/`, not backed up. A
  `.complete` file written last marks them whole; later launches read them there and
  show no step. A build with another manifest fetches into a new directory and removes
  the old one once complete.
- A failed fetch keeps the files it made and shows the reason, Retry (fetches only the
  missing ones) and Continue. Until the art is there every image has a plain stand-in
  drawn in code (`ArtFallback`): navy windows with a blue edge, blue-grey button faces
  the skin's tints colour, gradients for the pictures, system symbols for the icons, the
  game's name in Exo 2 for the logo. Fonts and tips are always in the app.
- When the art arrives, the lobby is drawn again from the top.
- The Simulator fetches from BAR's real sources only with `-BarAllowLiveLobby YES`, or
  from `-BarArtSource` for a test.

## Tests

`swift test` in `ios/App/Lobby`, no network:

- `SpringLobbyBarTests`: a scripted Teiserver on loopback replaying Teiserver's sign-in
  order in `:full` style, and a scripted SPADS founder answering with SPADS's own lines:
  sign-in, email code, queue, DENIED with no retry, register, room summaries, engine
  filter, Create room, map, options, refusals, votes, start to `gameStarting`, watching a
  running room.
- `TouchCheckTests`, `PaceTests`, `CatchUpTests`, `FriendActionTests`.
- Live tests against BAR's real lobby run only with `BAR_LIVE=1` and a test account from a
  file outside the repo; they sign in, list and sign out.

The Simulator refuses BAR's real lobby unless launched with `-BarAllowLiveLobby YES`, and
tests point the room downloads at a fake mirror (`-BarTestMirror`).
