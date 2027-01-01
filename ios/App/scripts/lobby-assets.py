"""Make the lobby art the app ships, from BAR's own archives, in Resources/Lobby.

The lobby screens draw with Chobby's Armada Blues skin, Chobby's icons, BAR's loading
pictures and the Poppins and Exo 2 fonts (docs/lobby.md). This script takes
them from a directory holding the archives' files at their archive paths and writes the
app's copies, resized where the originals are far bigger than a phone shows them. Each
output's archive path is in Resources/Lobby/sources.tsv.

The art is BAR's and is never committed: scripts/lobby-art.sh fills the directory from
BAR's public sources and runs this with --art, which writes the art only and leaves the
committed fonts, tips and sources.tsv alone. Without --art it also writes those, from a
directory that holds the game package's fonts and language/en/tips.json too.

With --plan it reads and writes nothing and prints, per art file, its app path, its
archive path and what is done to it (copy, width:W, jpeg-width:W, portrait:CX). A build
that fetches the art at run time (BAR_ART_AT_RUNTIME, docs/lobby.md) makes the app's art
manifest from that, and the app does the same work on the phone.

  python -I ios/App/scripts/lobby-assets.py <archives dir> ios/App/Resources/Lobby [--art]
  python -I ios/App/scripts/lobby-assets.py --plan
"""
import os, shutil, subprocess, sys

PLAN = '--plan' in sys.argv[1:]
ART_ONLY = PLAN or '--art' in sys.argv[1:]
SRC, OUT = ([a for a in sys.argv[1:] if a not in ('--art', '--plan')] + ['', ''])[:2]
if not PLAN:
    from PIL import Image

SKIN = 'luamenu/widgets/chili/skins/armada blues/'
IMG = 'luamenu/images/'
BYAR = 'luamenu/configs/gameconfig/byar/'

rows = []

def put(src, dst, how=None):
    if PLAN:
        print('%s\t%s\t%s' % (dst, src, getattr(how, 'op', 'copy')))
        rows.append((dst, src))
        return
    s = os.path.join(SRC, src)
    d = os.path.join(OUT, dst)
    os.makedirs(os.path.dirname(d), exist_ok=True)
    if how is None:
        shutil.copyfile(s, d)
    elif getattr(how, 'raw', False):
        how(s, d)
    else:
        how(Image.open(s), d)
    rows.append((dst, src))

def width(w, quality=None):
    def f(im, d):
        if im.width > w:
            im = im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
        if d.endswith('.jpg'):
            im.convert('RGB').save(d, quality=quality or 85, optimize=True, progressive=True)
        else:
            im.save(d, optimize=True)
    f.op = 'width:%d' % w
    return f

def magick(w):
    """The skirmish JPEGs are ones PIL cannot decode; ImageMagick can, or macOS's sips."""
    def f(src, d):
        if shutil.which('magick'):
            subprocess.run(['magick', src, '-resize', '%dx%d>' % (w, w * 4), '-quality', '85',
                            '-strip', '-interlace', 'Plane', d], check=True)
        else:
            subprocess.run(['sips', '-s', 'format', 'jpeg', '-s', 'formatOptions', '85',
                            '--resampleWidth', str(w), src, '--out', d],
                           check=True, stdout=subprocess.DEVNULL)
    f.op = 'jpeg-width:%d' % w
    return f

def raw(f):
    f.raw = True
    return f

def portrait(cx):
    """A full height portrait strip of a 4K loading picture, centred at cx. Wider than a
    phone (0.46) so the background can be fitted to any iPhone without upscaling."""
    def f(im, d):
        im = im.convert('RGB')
        cw = int(im.height * 0.56)
        x0 = int(max(0, min(im.width - cw, im.width * cx - cw / 2)))
        im.crop((x0, 0, x0 + cw, im.height)).save(d, quality=80, optimize=True, progressive=True)
    f.op = 'portrait:%g' % cx
    return f

# Skin: every image the lobby's controls use, unchanged (Chili's nine slices need the
# exact pixels and tile sizes).
for n in ['tech_mainwindow_cool.png', 'tech_mainwindow_cool_small.png', 'panel2_bg.png',
          'panel2_border.png', 'tech_button_small2_bk.png', 'tech_button_small2_fg.png',
          'tech_button_bright_small_bk.png', 'tech_button_bright_small_fg.png',
          'tech_button_dark_small_bk.png', 'tech_button_dark_small_fg.png',
          'tech_button_bright_small_alt_fg.png', 'editbox_border.png',
          'tech_checkbox_checked.png', 'tech_checkbox_unchecked.png', 'trackbar.png',
          'trackbar_thumb.png', 'combobox_ctrl.png', 'combobox_ctrl_arrow.png',
          'combobox_wnd.png', 'tech_progressbar_empty.png', 'tech_progressbar_full.png',
          'tech_line.png', 'tech_line_vert.png', 'tech_startboxwindow.png',
          'tech_overlaywindow.png', 'tech_scrollbar.png', 'tech_scrollbar_knob.png',
          'tech_tabbaritem_bk.png', 'star_on.png', 'star_off.png']:
    put(SKIN + n, 'skin/' + n)

# Chobby's icons
for n in ['online', 'away', 'offline', 'ingame', 'playing', 'battle', 'spectating', 'ready',
          'unready', 'unknown_sync', 'boss-icon', 'partyinvite', 'runningbattle', 'settings',
          'download', 'downloadready', 'downloadnotready', 'link', 'lock', 'key', 'connecting',
          'mute', 'ignored', 'blocked', 'solo', 'external-website', 'minimapnotfound',
          'gametype_raptors', 'gametype_scavengers', 'startboxsplit_c', 'startboxsplit_c1',
          'startboxsplit_c2', 'startboxsplit_h', 'startboxsplit_v', 'startboxsplit_s',
          'startboxsplit_3v3', 'startboxsplit_add', 'startboxsplit_remove']:
    put(IMG + n + '.png', 'images/' + n + '.png')
for n in [str(i) for i in range(1, 22)] + ['%dm' % i for i in range(1, 9)] + \
         ['19m', '20m', '21m', 'robot', 'friend', 'player', 'moderator']:
    put(IMG + 'ranks/' + n + '.png', 'ranks/' + n + '.png')

# Quick skirmish pictures, game types and difficulties (JPEGs at 1200 px and more)
for n in ['1v1', '2v2', '3v3', 'raptors', 'scavengers']:
    put(IMG + 'skirmish/gametype/' + n + '.jpg', 'gametype/' + n + '.jpg', raw(magick(720)))
for n in ['beginner', 'easy', 'medium', 'hard', 'expert']:
    put(IMG + 'skirmish/difficulty/' + n + '.jpg', 'difficulty/' + n + '.jpg', raw(magick(480)))

# Factions
for n in ['armada', 'cortex', 'legion', 'random']:
    put(BYAR + 'sidepics/' + n + '.png', 'sidepics/' + n + '.png')

# Logo and heading
put(BYAR + 'skinning/logo.png', 'logo/logo.png')
put(BYAR + 'skinning/headinglarge.png', 'logo/headinglarge.png', width(960))

# Loading pictures as portrait strips. cx: where the strip is centred (the mockups' choice).
for n, cx in [(1, 0.42), (2, 0.5), (3, 0.5), (5, 0.5), (7, 0.5), (8, 0.5), (10, 0.55), (11, 0.5)]:
    put(BYAR + 'skinning/loadpictures/bar4k_loadingscreen_%d.jpg' % n,
        'backgrounds/loadingscreen_%d.jpg' % n, portrait(cx))

# BAR's icon, for in-app invite banners: buildResources/icon.png in bar-lobby
put('bar-lobby/buildResources/icon.png', 'logo/bar-icon.png', width(180))

if PLAN:
    sys.exit(0)
if ART_ONLY:
    print('wrote %d files to %s' % (len(rows), OUT))
    sys.exit(0)

# Fonts: Chobby's Poppins, the game's Exo 2
for n in ['poppins-regular.otf', 'poppins-medium.otf', 'exo2-semibold.otf', 'exo2-regular.otf']:
    put('fonts/' + n, 'fonts/' + n)

# BAR's loading screen tips (game archive language/en/tips.json), without the ones about
# keys, the mouse, or links. Needs the game package extracted with '^language/en/tips'.
tips = os.path.join(SRC, 'language/en/tips.json')
if os.path.exists(tips):
    import json, re
    t = json.load(open(tips))['tips']['loadscreen']
    keep = {k: v for k, v in t.items()
            if not re.search(r'(?i)press|ctrl|alt\+|shift|hotkey|click|mouse|key\b|/take|/pause|discord|donat|\(\w\)', v)}
    os.makedirs(os.path.join(OUT, 'text'), exist_ok=True)
    json.dump(keep, open(os.path.join(OUT, 'text/tips.json'), 'w'), indent=1, sort_keys=True)
    rows.append(('text/tips.json', 'language/en/tips.json (tips.loadscreen, filtered)'))

with open(os.path.join(OUT, 'sources.tsv'), 'w') as f:
    f.write('# app path\tsource (Chobby package or game package archive path; bar-lobby repo path)\n')
    for d, s in rows:
        f.write('%s\t%s\n' % (d, s))
print('wrote %d files to %s' % (len(rows), OUT))
