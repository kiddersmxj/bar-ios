# Contributing

Thanks for looking. This is a small unofficial port, so keep changes focused.

- Read [AGENTS.md](AGENTS.md) first. Its rules apply to people and coding agents alike,
  above all the sync rules: a change the simulation can reach needs clean replays.
- Open an issue before a large change, so we can agree on the approach.
- One change per pull request. Say what you tested and on what: off-engine tests, the Mac
  engine, the Simulator, or a phone (and which one).
- Update the doc that describes what you changed, in the same pull request.
- Do not commit BAR's art, game files or maps, or anything from your own setup (account
  ids, host names, device ids). Local values go in `local.conf`.
- Optional checks: `git config core.hooksPath scripts/hooks` turns on the commit and
  push checks, which refuse lines, messages and branch names matching a local deny list
  if present. Without one they pass silently.
- Contributions are under GPL-2.0-or-later, the licence of the repo.

Bugs in this port belong here, not with BAR or Recoil. If you find a bug that also
happens in BAR on a PC, report it upstream as a PC bug.
