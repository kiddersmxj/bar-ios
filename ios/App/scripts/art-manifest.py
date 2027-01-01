# SPDX-License-Identifier: GPL-2.0-or-later
"""The art manifest a BAR_ART_AT_RUNTIME build carries in place of BAR's art.

One row per art file the app makes (lobby-assets.py --plan): its app path, where it is
fetched from (a file in BAR's rapid pool, or bar-lobby's icon on GitHub), the hash it
must have (the MD5 of a pool file's contents, which names it in the pool, or the icon's
SHA-256) and the processing. The app reads it on first launch (LobbyArt in BarContent,
docs/lobby.md). lobby-art.sh runs this.

  python3 -I art-manifest.py LIST PLAN OUT PIN ICON_URL ICON_SHA256
    LIST   rapid.py ... --list output for the Chobby package
    PLAN   lobby-assets.py --plan output
    PIN    the first line, naming the package and icon it was made for
"""
import sys

POOL = 'https://repos-cdn.beyondallreason.dev/byar-chobby/pool/'
ICON_SRC = 'bar-lobby/buildResources/icon.png'


def main():
    if len(sys.argv) != 7:
        sys.exit(__doc__.strip())
    lst, plan, out, pin, icon_url, icon_sha = sys.argv[1:]
    pool = {}
    for line in open(lst, encoding='latin1'):
        p = line.rstrip('\n').split('\t')
        if len(p) == 2:
            pool[p[0]] = p[1]
    rows = []
    for line in open(plan):
        dst, src, op = line.rstrip('\n').split('\t')
        if src == ICON_SRC:
            rows.append((dst, icon_url, 'sha256:' + icon_sha, op))
        elif src in pool:
            h = pool[src]
            rows.append((dst, '%s%s/%s.gz' % (POOL, h[:2], h[2:]), 'md5:' + h, op))
        else:
            sys.exit('art-manifest.py: %s is not in the package' % src)
    with open(out, 'w') as f:
        f.write(pin + '\n')
        f.write('# app path\tsource URL (a .gz is a rapid pool file)\thash (md5: of the contents)\tprocessing\n')
        for r in rows:
            f.write('\t'.join(r) + '\n')
    print('[lobby-art] %d files in the art manifest' % len(rows))


if __name__ == '__main__':
    main()
