# Touch controls

How BAR is played on a 6.1 inch phone in landscape (iPhone 15: 852 x 393 points). The
controls are BAR's own interface and interactions shrunk to a phone, not a new game
interface: the same grid menu positions, the same order names, the same art.

Two parts:

- **An engine touch layer** (`patches/recoil/touch-*`): raw fingers for Lua, touch to
  mouse on BAR's own interface, haptics, no cursor.
- **Lua widgets** (`widgets/`): the phone panels, gestures and orders.

## Design

### Screen

The safe area is 59 pt in from both sides (the Dynamic Island can be on either side in
landscape) and 21 pt up from the bottom. Every cell is 44 pt with 3 pt gaps. Panels sit on
the edges and cover about 13 percent of the screen with nothing selected, 20 to 28 percent
with a builder selected.

| Panel | Where | Shown |
|---|---|---|
| Top bar | Top centre to right, hanging from the edge | Always: metal and energy (stored, storage, income, spend), wind, speed (against AI), Chat, Menu. A tap on a resource opens BAR's tooltip figures, with share and conversion sliders |
| Minimap | Top left | Always. A tap moves the camera, or gives the armed order there |
| Banner | Under the top bar, one line | While something is armed, or a builder goes idle |
| Bottom strip | Bottom left | Control groups with nothing selected; unit type cards and the queue with a selection; BAR's pregame queue before the start |
| Command row | Bottom edge | Any selection: Queue first, then the common orders, Stop, More (BAR's full order menu as a sheet) |
| Build grid | Bottom right, on the command row | A builder or factory selected: BAR's grid menu, 3 x 4 cells over BAR's category tabs and its home page, at BAR's cell positions |
| Placing strip | Replaces the grid | A building armed: the building, Queue or Direct, Snap, Rotate |
| Menu | Centre | Speed (against AI), Resume, Players, Chat, Settings (BAR's options window), Resign, Leave |

### Map gestures

A gesture is classified once, in its first 10 pt or 0.3 s, by how many fingers and whether
the first one waited. It does not change until every finger lifts.

| Touch | Nothing armed | Order armed | Building armed |
|---|---|---|---|
| Tap own unit | Select it (9 pt forgiving). On a nanoframe with builders selected: repair, as BAR's right click | The order on it | Nothing |
| Tap ground or enemy | With a selection: the context order (move, attack, reclaim, assist); factory: rally | The order there | Park the ghost; a tap on the parked ghost queues it |
| Double tap own unit | All of that type on screen | | |
| One finger moving at once | Pan | Move, Fight, Patrol: formation line. Attack, Reclaim, Repair: area circle | The ghost rides 44 pt above the finger; the lift parks it |
| One finger held 0.3 s, then dragged | Box select (a haptic tick and a gold ring mark the hold) | As moving | A row along the path, queued on lift |
| Two finger tap | Cancel the armed command, else deselect | Disarm | A block between the fingers, parked |
| Two finger pinch | Zoom about the fingers | Same | Same |
| Two fingers together sideways | Pan | Pan | Pan |
| Two fingers together up or down | Tilt | Same | Same |
| Two finger twist past 12 degrees | Rotate (a north marker on the minimap resets it) | Same | Same |

While something is armed, one finger is always the order and the camera needs two.

### Queue

Queue is the first cell of the command row and stands for desktop shift. Builders default
to green (placements and orders queue after the current ones); army and factories default
to red (orders replace). Hold it with one thumb for a one-off, tap to latch. The default
comes back with every new selection. A factory cell: tap +1, hold +5, hold longer +20, as
click, shift+click and ctrl+click.

### Chat

Chat is BAR's own chat line, typed on the iOS keyboard. The top bar's Chat block (BAR's
chat bubble from its player list, with the unread count) opens the line as Return does on
a PC and unfolds the chat log, and the keyboard shows while the line is open. From there
it is BAR's chat as on a PC: the Allies, All or Spectators button in front of the
line (a tap cycles it), BAR's slash commands, history and completion. Return on the
keyboard sends the line and hides the keyboard. While the line is open the block reads
Cancel and closes it unsent, as Escape does. The menu's Chat still folds and unfolds the
log.

The keyboard covers the lower half of the screen in landscape. BAR draws its chat log and
line in the upper part of the screen, under the top bar, so both stay above the keyboard;
nothing moves the game view. Still to be seen on a phone (the Simulator does not draw the
game).

How typing reaches the engine: the app runs SDL with its dummy video driver
([graphics.md](graphics.md)), which has no screen keyboard and takes no keys from UIKit,
so until this nothing typed reached a game. SDL's own text input start is no signal for
the keyboard: BAR calls `Spring.SDLStartTextInput` at load and in many widgets, where a
desktop shows nothing (a first build that followed it had the keyboard up on the loading
screen). So Mobile HUD asks for the keyboard while BAR's line is open
(`WG.chat.isInputActive()`, `Spring.TouchKeyboard`), and the app's
`ios/App/Sources/Engine/BarKeyboard.m` makes a key view on the game view first
responder, which shows the keyboard, or resigns it. Typed text goes to the engine as `SDL_TEXTINPUT`, delete as
Backspace, Return and Tab as their keys; a hardware keyboard adds Escape and the arrows.
Letters arrive as text only, never as key presses, so they do not reach BAR's key
bindings. No autocorrection or automatic capitals. Not yet supported: languages typed
through composition (Chinese, Japanese), which need marked text. Chat is a network
message, not simulation: no sync impact.

### Copied from BAR, not invented

Double tap the extractor cell for area extractors, hold and drag a row for shift+drag, a
two finger tap for shift+alt+drag blocks, tap the armed cell again to drop it, the grid
menu's categories and positions, BAR's order names from its language files, and BAR's own
icons and unit pictures. Range rings and radar coverage are never cut: they are game
information, drawn as on a PC.

Dropped on purpose: hover tooltips and the cursor (the banner says what the next touch
does), keyboard shortcuts, control groups past 6, box select modifiers, blueprints and
map drawing.

## Engine touch layer

### Call-ins (`touch-callins.patch`)

Unpatched Recoil reads only SDL mouse events; SDL on iOS turns the first finger into a
left mouse button and hides the rest. The patch handles `SDL_FINGERDOWN`, `MOTION` and
`UP` and adds three unsynced call-ins:

```
TouchDown(fingerID, x, y, pressure, nx, ny)            -> consumed
TouchMove(fingerID, x, y, dx, dy, pressure, nx, ny)    -> consumed
TouchUp(fingerID, x, y, nx, ny)                        -> consumed
```

`x, y` are pixels in the `MousePress` convention, `dx, dy` pixels with up positive, `nx, ny`
0 to 1 of the device with origin bottom left. Setting `TouchMouseEmulation = 0` turns SDL's
own touch to mouse off (the phone profile sets it). The patch does not touch the base
gadget handler in `springcontent.sdz`, which counts in every game's checksum.

A touch iOS cancels (a notification, the home gesture) arrives as a move with pressure -1
and then the lift; the widgets treat it as a cancel and undo what the finger started.

### Touch v2 (`touch-v2-0001-gettouches-touch-to-mouse.patch`)

For official rooms, where our widgets run as BAR user widgets and BAR refuses user widgets
engine call-in names and input emulation. Unsynced input and config only. Each new
behaviour sits behind a setting that is off by default, except the cursor on iOS.

- `Spring.GetTouches()`: the finger events since the last call, oldest first, each
  `{ type, id, x, y, pressure, nx, ny, t, mouse }` plus `dx, dy` for a move. `type` is
  `down`, `move`, `up` or `cancel`. LuaUI only. BAR's sandbox passes it to user widgets.
- `Spring.SetTouchRegions(rects)`: screen rectangles the touch widgets own. A finger that
  goes down in one never becomes the mouse.
- Touch to mouse (`TouchToMouse 1`): a first finger outside the owned regions that lands
  where a LuaUI widget answers `IsAbove`, on an engine input receiver (the minimap), or
  anywhere before the game starts, becomes a real left press, move and release. It
  becomes a press once it moves 2 percent of the short side or stays 0.35 s. A second
  finger before that gives the first back as a cancel. Nothing in Lua can ask for a click;
  the engine makes one only where a finger is.
- While a building is armed in the engine, presses go to LuaUI alone, so a touch never
  makes the engine place the armed building.
- No cursor on iOS (`TouchHideCursor 1` elsewhere).
- `TouchConfigCaps 1`: Lua may not raise the texture atlas above 4096 or the reflection
  sizes above the profile's. BAR's load code otherwise asks for sizes a phone cannot hold.
- The engine's own allocator and touch log lines stay out of chat.
- `/touchinject down|move|up|tap|hold|drag ...` plays fingers for the Mac test harness,
  only when the engine was started with `BAR_TOUCH_INJECT=1` in its environment.

### Keys and keyboard (`touch-v2-0002`)

`Spring.TouchKey(key)` presses and releases `return` or `escape` through SDL's event
queue, so widgets and the engine see a real key. LuaUI only, and only those two keys:
they open and close BAR's chat line, which BAR opens only on Return. A game widget on an
engine without it emulates the two keys instead.

`Spring.TouchKeyboard(show)` shows or hides the on-screen keyboard: the engine calls a
weak `bar_keyboard(int show)` that does nothing in other builds, and the app defines the
strong one. LuaUI only. BAR's sandbox hands both functions to user widgets like the
other touch functions.

### Haptics (`touch-haptic-0001`)

`Spring.TouchHaptic(kind)` plays haptic feedback: `light`, `medium`, `heavy`, `success`,
`warning` or `select`, nothing when `TouchHaptics` is 0. The engine calls a weak
`bar_haptic(int kind)` that does nothing in other builds; the app defines the strong one
with UIKit's feedback generators, at most 20 a second. Touch Input uses light for buttons
and context orders, medium for a hold, success for a placed building.

## Widgets

| File | What |
|---|---|
| `touch_input.lua` | Finger routing: a finger on a phone panel belongs to it until it lifts; every other finger goes to the gesture recogniser. Context orders, box select, armed shapes |
| `Include/touch_gestures.lua` | The gesture recogniser |
| `Include/touch_orders.lua` | Order geometry: formation points, area circles, building rows |
| `Include/bar_mobile_ui.lua` | The UI kit: BAR's panel look, cells, the panel registry |
| `Include/mobile_safe.lua` | Safe area from the app |
| `touch_camera.lua` | Pan, zoom, tilt and rotate through `SetCameraState` |
| `touch_layout.lua` | BAR's own switches for a phone (tooltips off, UI scale) |
| `mobile_hud.lua` | Top bar, Chat, menu, speed, player list fold |
| `mobile_orders.lua` | Command row and the More sheet |
| `mobile_build.lua` | Build grid, placing strip, ghost, rows, blocks, Snap |
| `mobile_selection.lua` | Bottom strip: type cards and queues |
| `mobile_groups.lua` | Control groups (the engine's own groups) and idle builders |
| `mobile_players.lua` | Folded player list, user widget path only |
| `mobile_start.lua` | Mobile Start: the commander's start position before the game |
| `phone_widget_set.lua` | Switches off or replaces BAR desktop widgets that cost memory or frame time and show nothing useful on a phone |
| `quality_governor.lua` | In-game quality steps ([quality.md](quality.md)) |
| `user/mobile_minimap.lua`, `user/mobile_cache_icons.lua`, `user/mobile_panels.lua` | Stand-ins for BAR widgets on the user widget path |
| `perf_bench.lua` | Performance runs only; never installed for play |

### Two ways to run

The same files run two ways. Each widget picks its path at load by checking BAR's
`debug` table with `rawget` for the emulate functions (BAR answers a plain lookup with a
stub). `TouchDirect 1` forces the direct path for tests.

| | Overlay path | User widget path |
|---|---|---|
| Loaded as | Game widgets, from the Touch overlay mounted over BAR after the checksums | BAR user widgets in the write dir's `LuaUI/Widgets/` and `LuaUI/Include/` |
| Input | Call-ins, emulated mouse and keys through BAR's own widgets | `Spring.GetTouches`, orders given directly (`SelectUnitArray`, `GiveOrderToUnitArray` with the default command, `Pos2BuildPos` for buildings); engine touch to mouse for BAR's panels and the pregame |
| BAR widgets replaced | Modified copies of 14 BAR widgets (`game/overrides/`), keyed by the MD5 of the BAR file they came from, so another build keeps its own file | None modified. `replaces` stands in for the minimap, cache icons and player list |
| Widget switching | Live (`EnableWidget`, `RemoveWidget`) | None: BAR's proxy handler has no switching. Fixed at load with `replaces` |
| Works in | Any room, offline, demos | Rooms that allow user widgets and unit control widgets |

The app picks the path before each game. In a BAR room the default is the Touch overlay;
Settings, "Touch in BAR rooms", switches to User widgets. Offline games and demos always
use the overlay.

The widgets ship inside the app. The app build packs them, with `game/overrides/`, into
the Touch overlay at `engine/games/bar-touch.sdz` in the bundle
(`ios/App/scripts/touch-overlay.sh`), which the engine reads as a data dir. Before a game
the app sets `ArchiveOverlays` (`ASTC Touch` for the overlay path, `ASTC` for user
widgets) and, for the user widget path, copies the widgets and includes out of that
overlay into the write dir's `LuaUI/Widgets/` and `LuaUI/Include/`. The user widget install writes a list of the files it put in
`LuaUI/` (`bar-app-touch-widgets.txt`), and the overlay path removes exactly those, never
a file a player put there. It turns on BAR's user widget switch (`allowUserWidgets` in
`LuaUI/Config/BYAR.lua`) only when it was stored off.

### Within BAR's rules

BAR allows user widgets that give orders directly unless the room's host turns user
widgets or unit control widgets off, or sets anonymous team colours. The app reads those
options from the room and marks such a room not playable by touch; the player can still
watch. Publishing the widgets in BAR's usual channel for user widgets is on the roadmap.

What cannot be done as a user widget: switching BAR widgets during a game, changing BAR's
loading screen, and touch in rooms with user widgets or unit control off. Engine-native
gestures would be the only way to play in those rooms, and only if BAR agrees.

### Installing the widgets on your own

The user widget files work on a PC BAR install with the touch v2 engine patch, for
testing: copy `widgets/*.lua` and `widgets/user/*.lua` to `LuaUI/Widgets/` and
`widgets/Include/*.lua` to `LuaUI/Include/` in the write dir (leave out the dev widget
`perf_bench.lua`), and set `TouchToMouse 1` and `TouchConfigCaps 1`, as the app does on
that path. Without `Spring.GetTouches` in the engine they load but get no fingers: Touch
Input logs that only `/touchsim` works.

Mobile Start helps with BAR's start positions, where a tap the spawn gadget refuses
does nothing and says nothing. It keeps the player's last map tap, moves a tap outside
the start box to the box edge, and asks BAR for that point again until the commander
stands there. In BAR's draft start order a tap before the player's turn is kept and
placed when the turn comes. A banner under the top bar shows whose turn it is.

## Tests

Off engine, from the repo root, each with stubs for the engine and BAR's sandbox:

| Test | Covers |
|---|---|
| `luajit widgets/tests/touch_gestures_test.lua` | The recogniser and order maths, both paths |
| `luajit widgets/tests/direct_orders_test.lua` | Orders, Build and Groups on the direct path |
| `luajit widgets/tests/user_widgets_test.lua` | Each widget under BAR's sandboxed `debug` and proxy handler; the Chat block's keys on both paths |

In the Simulator, `widgets/tests/chat_typing_probe.lua` (a user widget in the write dir)
taps Chat twice with `/touchsim` while the app runs with
`-BarTestKeyboardText 'hello from ios\n|/echo slash works\n'`, which types each piece
through the keyboard's key view once the keyboard shows. It logs `[chatprobe]` lines:
the line opening and closing, and the console lines the text made.
| `luajit widgets/tests/user_minimap_cache_test.lua` | Mobile Minimap and Mobile Cache Icons |
| `luajit widgets/tests/user_panels_test.lua` | Mobile Panels |
| `luajit widgets/tests/quality_governor_test.lua` | The governor |
| `luajit widgets/tests/mobile_start_test.lua` | Mobile Start |

In a real game, on the Mac engine at the iPhone 15's pixels (2556 x 1179) with the phone
profile: `macos/scripts/ui-test/all-user.sh` runs the user widget path on plain BAR with
fingers from `/touchinject` (`user_path_test`, `touch_live_test`, `mobile_build_test`,
`mobile_hud_test`, `mobile_orders_test`, `mobile_groups_test`, `build_ranges_test`,
`phone_menu_test`); `all.sh` runs the overlay path. A full pass is about 9 minutes.
Screenshots come from each test's write dir.

Only a phone shows how drags and holds feel. The Mac tests prove the logic, not the
comfort.
