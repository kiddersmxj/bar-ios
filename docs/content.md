# Content

The BAR game is about 2 GB and maps 5 to 60 MB each, and every room names its own game
build and map. Nothing of BAR's is bundled in the app. The phone downloads what a room
or a skirmish needs from BAR's own mirrors, the same files the PC launcher fetches, and
makes the few things it needs on top of them itself.

## From BAR's mirrors

`OfficialContent` in `ios/BarContent` (Foundation, Compression and CryptoKit only)
fetches a game and a map by their exact names, laid out as pr-downloader lays them out,
in the engine's write dir (`Library/Application Support/bar/`), which the engine also
reads as a data dir.

| What | Where from | Written to |
|---|---|---|
| Game index | `https://repos-cdn.beyondallreason.dev/byar/versions.gz` | `rapid/repos-cdn.beyondallreason.dev/byar/versions.gz` |
| Game package (the list of files in one build) | The rapid repo's `packages/<hash>.sdp` | `packages/<hash>.sdp` |
| Game files | The rapid repo's `pool/xx/yyyy.gz` | `pool/xx/yyyy.gz` |
| Map | BAR's file search, `https://files-cdn.beyondallreason.dev/find`, by exact name, then the first `https` mirror it lists | `maps/<filename>` |

- Only pool files not already on the phone are fetched. BAR builds share almost all their
  files: moving from one build to the next fetched 365 files (2.6 MB) of 18,574.
- Each pool file is checked against the MD5 in its name (of its decompressed contents)
  before it is renamed into place; a map by its size and whole-file MD5. The `.sdp` goes
  into `packages/` last, so the engine never sees half a game.
- 12 files at once, 4 retries each. Cancelling keeps partial files in
  `.bar-official/partial/`; the next try resumes with `Range: bytes=N-`.
- Before writing anything but the index, free space must cover the estimate (0.65 of the
  missing files' uncompressed size, plus the map) and 500 MB more, or it stops with
  "Needs about X GB free, the phone has Y GB".
- `.bar-official/index.json` records each finished game (name to package hash) and map
  (name to file). `has(game:)` and `has(map:)` answer the lobby's sync bit.
- Names with `/` or a leading dot are refused.

The room screen offers the download when a room's game or map is missing
([lobby.md](lobby.md)). `bar-official-fetch` is a CLI on the same code, for the Mac:

```
bar-official-fetch --dest DIR --game "Beyond All Reason test-NNNNN-hash" --map "Red Comet Remake 1.8"
bar-official-fetch --plan ...          # look up only
```

Not handled yet: old packages and pool files are never deleted, and the first load of a
new build makes the engine hash its archive (seconds on a phone; the result is cached).

### Offline skirmish

An offline game needs a game and a map on the phone. With no content server the
skirmish screen offers BAR's starter maps (`config/phone/starter-maps.json`: Red Comet
Remake 1.8, Quicksilver Remake 1.24 and Fallendell_V4, with their lobby data) beside any
other maps on the phone. Start fetches what is missing first from BAR's mirrors: the
chosen map, and the first time BAR's current game (the build `byar:test` points at in
`versions.gz`). That game is then kept as the offline game until it is gone from the
phone. With a content server the skirmish plays the synced game and its maps.

## What the phone makes itself

### Texture conversion

iPhones before the A17 Pro cannot sample BC (DXT) textures, and Mesa's fallback costs
about 0.6 GB more than ASTC copies on such a phone ([graphics.md](graphics.md),
Textures). BAR's art is not ours to republish, so converted copies are never hosted
anywhere: each phone converts the files it downloaded.

`PhoneTextures.swift` in the app runs the conversion; the code is in `ios/BarContent`
(`AstcOverlays.swift`, and the `CAstc` target with `content/astc/ddsastc.cpp`, astcenc
5.7.1, bcdec and the LZMA SDK's 7z decoder for `.sd7` maps). `bar-astc` is the same code
as a Mac CLI. After the launch steps, and after a room's or a skirmish's download, the
app converts the new DXT textures to ASTC once, on a background thread, maps first, and
stores them as the overlays the engine mounts:

| Overlay | Name | Holds |
|---|---|---|
| `games/bar-astc.sdz` | `Beyond All Reason ASTC` | Every converted game texture (`unittextures/`, `luaui/`, `icons/`) stored as `md5/<MD5 of the DXT file>/<path>`, so one overlay serves every BAR build and a texture is used only over the exact file it came from |
| `games/<map>_astc.sdz` | `<map name> ASTC` | The map's DXT DDS files (detail normal, specular, splat, feature textures) and its SMF minimap as `astc-overlay/minimap.dds` |

- Only textures a new BAR build changed or added are converted again; the rest are
  copied from the old overlay by MD5. Between two recent BAR builds, 2 of BAR's 1052 DXT
  textures changed.
- Skipped on GPUs that sample BC (`supportsBCTextureCompression`, the A17 Pro and
  later). `-BarConvertTextures YES|NO` forces it on or off; `-BarTextureThreads N` sets
  astcenc's threads (default 3).
- It pauses while a game runs (the texture in hand finishes first). When the app leaves
  the foreground it asks for background time and stops. Each texture is kept in
  `.bar-astc/work/` until its overlay is renamed into `games/`, so a kill loses one
  texture and the engine never sees half an overlay.
- A content server's overlay of the same file name wins: the phone makes none and
  deletes its own.
- Progress shows as a panel ("Preparing the game's textures") on Home, the skirmish
  screen and the room.
- The converter (`content/astc/ddsastc.cpp`, with [bcdec](https://github.com/iOrange/bcdec)
  and [astcenc](https://github.com/ARM-software/astc-encoder) 5.7.1): decodes each DXT1,
  3 or 5 level, drops the top level when the smaller side is 512 or more (the size
  `TextureDetail` 1 loads anyway), keeps BAR's lower mips, flips each level (the engine
  flips DDS on load and cannot flip ASTC blocks), and encodes ASTC 4x4 at the medium
  preset. The output is a DDS with FourCC `AS44` and the source size in the header.
  Cube maps and textures under 4 pixels stay DXT.
- A texture with no converted copy loads as BAR's DXT through Mesa's fallback, with
  more memory. On a phone that needs conversion, games wait for it: an offline start
  waits until the game's and the map's textures are converted, and in a BAR room the
  phone does not ready up until they are.
- For scale: BAR's game overlay is about 83 MB. Measured in the Simulator (M4): BAR's
  1018 textures in 16 to 24 s, a map in 1 to 7 s. Not yet measured on a phone.

Conversion happens after the download, not at map load. Converting at load was rejected
earlier: it needs the whole decoded 8192 x 8192 map texture in memory (256 MB) at the
most memory-starved moment of the game.

### Touch overlay and user widgets

The touch widgets ship inside the app: the build puts the `Beyond All Reason Touch`
overlay at `engine/games/bar-touch.sdz` in the bundle, which the engine reads as a data
dir. Before a game the app sets `ArchiveOverlays` for the chosen touch path and, for the
user widget path, copies the widget files out of that overlay into the write dir's
`LuaUI/` ([touch.md](touch.md)). An own content server's Touch overlays
(`games/*-touch.sdz`) are ignored: the sync never downloads them and the app deletes any
on disk before each game, so the engine always mounts the bundled one. Its ASTC overlays
are used as before.

### Settings, start scripts and logs

- `springsettings.cfg`: the phone profile (`config/phone/springsettings.cfg`) copied on
  first start; later starts add keys the profile gained and leave the player's values.
  The quality tier's values are written over it at every start ([quality.md](quality.md)).
- Start scripts: the room's address, port and script password for an online game;
  `IsHost=1`, BARb and the phone game options (`config/phone/modoptions.conf`) for an
  offline one.
- `bar-memory.txt`: footprint and available memory once a second, for the governor.
- `app.log` and `infolog.txt` (the previous one kept as `infolog.prev.txt`).

## Content server mode

For a server of your own, `BAR_CONTENT_URL` points the app at a JSON manifest (path,
size and sha256 per file) served with the files. `ContentSync` in `ios/BarContent`
brings `Library/Application Support/bar/content/` in line with it in the launch's Game
content step. The skirmish screen then plays the synced game offline, and its lobby data
comes from `lobby/` beside the manifest.

- A subdirectory of its own, because the syncer deletes files the manifest does not
  list. It only scans the top level directories manifest paths name. Paths that are
  absolute, contain `..` or start with a dot are refused.
- Quick check: if the last completed manifest id matches and every file is there at its
  size, nothing else happens. Otherwise files recorded with the same size and mtime are
  trusted, files of the right size with no record are hashed, the rest downloaded (12 at
  once, largest first, sha256 checked before an atomic rename, 4 retries, resume with
  Range).
- Stale files are deleted only after every download succeeds.
- `fetch(paths:)` brings single files up to date, for example a room's map, without
  deletes.
- Pool files the official downloader finds in `content/` are hard linked, not fetched
  again.

`bar-content-sync` is a CLI on the same code. The server side is not in this repo.

## Tests

`swift test` in `ios/BarContent`: an in-process fake server and fake mirror cover resume
with Range, a server ignoring Range, hash mismatches, dropped connections, cancellation,
a changed manifest, stale files, the rapid index and package formats, gzip, the pool
plan, a bad pool file kept out, map resume, not found, no space, a wrong map, zip
archives, the map overlay name, and the converter leaving non-DXT textures alone.
