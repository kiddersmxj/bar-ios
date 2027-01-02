# Roadmap

What is left, roughly in order. Facts about each part are in its doc.

## Next

- **Account requirements.** A paid Apple developer account is known to work. Confirm
  whether a free account can sign the increased memory limit and extended virtual
  addressing entitlements, and update the README either way.
- **Sideload test.** Install `Bar.ipa` on a phone through SideStore or AltStore and play a
  game.
- **Return in early loading.** Leaving in the first second of loading gives no return
  line or banner ([architecture.md](architecture.md), Leaving the app).
- **Screenshots.** A few curated game and lobby shots for the README.
- **User widget path on phones.** Play the user widget path in real BAR rooms, fix what
  turns up, then make it the default in BAR rooms if it holds.
- **Publish the touch widgets** in BAR's usual channel for user widgets, and offer the
  engine touch layer (`touch-v2-0001`) upstream.
- **Public rooms** within the sizes the phone keeps pace with ([quality.md](quality.md)):
  1v1 to 4v4 so far.

## Lobby

- Bots in SPADS rooms (`!aiprofile`) and private rooms (`!privatehost`).
- A catching-up percentage in game while watching a running room.
- Chat input for languages that type through composition (Chinese, Japanese, Korean):
  the keyboard's key view needs marked text ([touch.md](touch.md), Chat).
- Known limits that need a change on BAR's side: BAR's lobby has no TLS listener, and a
  client not on Teiserver's `:partial` list gets no player counts or friends' rooms for
  rooms it is not in ([lobby.md](lobby.md)).

## Content

- Prune old BAR builds and their unused pool files.
- Measure texture conversion on a phone before the A17 Pro: time, memory and heat, and
  a game on a map only the phone converted.
- Add more maps to the offline set, including 8v8 maps.

## Performance

- A full game on an iPhone 15, then tune the Medium tier's thresholds.
- An 8v8 replay on an iPhone 12; memory is the first margin.
- Set pieces (a nuke landing, a tech 3 fight, endgame artillery) and unit count against
  frame time up to BAR's 2000 unit cap.
- Re-profile main-thread Lua now that the GPU wait is gone (Mesa `perf-0002`).
- Try the stream buffer wait change another macOS port made (short waits in place of
  1 ns polls, a deeper model upload ring) on MoltenVK.

## Offline

- Saved games. Recoil's saves cover the synced state, synced Lua and BARb, and BAR on a
  PC ships Save and Load. In order: save and load on the Mac, an autosave when the app
  leaves (inside the background time, before the engine thread stops), Continue on the
  offline home, BAR's save menu offline, then memory checks on an iPhone 12.

## Later

- A replay viewer on the phone.
- Engine-native gestures (one finger as stock SDL, two finger camera, long press as right
  click) for rooms with user widgets off, only if BAR agrees that counts as input.
- A left-handed mirror of the phone layout.
- Map pings with preset messages, camera bookmarks.
- Thermal state logged with frame times on long games.
