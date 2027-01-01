"""Fetch a package from BAR's public rapid repositories into a data dir layout.

The cache is laid out as the engine's data dir is: rapid/<host>/<repo>/versions.gz,
packages/<md5>.sdp and pool/<xx>/<rest>.gz, so game/build-archive --data can read it.
NAME is the package's name ("Beyond All Reason test-32096-66fbac2") or its tag
("byar-chobby:test").

  python3 -I rapid.py CACHE REPO NAME                 the package index; prints its path
  python3 -I rapid.py CACHE REPO NAME REGEX OUTDIR    also writes the files whose archive
                                                      path matches REGEX under OUTDIR
  python3 -I rapid.py CACHE REPO NAME --list          prints each file's archive path and
                                                      pool MD5, tab separated
"""
import gzip, hashlib, os, re, sys, urllib.request

HOST = 'repos-cdn.beyondallreason.dev'


def fetch(url, dest):
    if os.path.exists(dest):
        return dest
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    tmp = dest + '.part'
    with urllib.request.urlopen(url, timeout=60) as r, open(tmp, 'wb') as f:
        while chunk := r.read(1 << 16):
            f.write(chunk)
    os.replace(tmp, dest)
    return dest


def find(versions, name):
    with gzip.open(versions, 'rt') as f:
        for line in f:
            p = line.rstrip('\n').split(',', 3)
            if len(p) >= 4 and name in (p[0], p[3]):
                return p[1]
    return None


def main():
    if len(sys.argv) not in (4, 5, 6) or (len(sys.argv) == 5 and sys.argv[4] != '--list'):
        sys.exit(__doc__.strip())
    cache, repo, name = sys.argv[1:4]
    base = 'https://%s/%s' % (HOST, repo)
    versions = os.path.join(cache, 'rapid', HOST, repo, 'versions.gz')
    md5 = find(versions, name) if os.path.exists(versions) else None
    if md5 is None:
        # not cached, or a package newer than the cached list: fetch the list again
        if os.path.exists(versions):
            os.remove(versions)
        fetch(base + '/versions.gz', versions)
        md5 = find(versions, name)
    if md5 is None or not re.fullmatch(r'[0-9a-f]{32}', md5):
        sys.exit('rapid.py: no package %r in %s' % (name, base))
    sdp = fetch('%s/packages/%s.sdp' % (base, md5), os.path.join(cache, 'packages', md5 + '.sdp'))
    if len(sys.argv) == 5:
        data, i = gzip.open(sdp).read(), 0
        while i < len(data):
            k = data[i]; i += 1
            path = data[i:i + k].decode('latin1'); i += k
            print('%s\t%s' % (path, data[i:i + 16].hex())); i += 24
        return
    if len(sys.argv) == 6:
        pat, out = re.compile(sys.argv[4]), os.path.abspath(sys.argv[5])
        data, i, n = gzip.open(sdp).read(), 0, 0
        while i < len(data):
            k = data[i]; i += 1
            path = data[i:i + k].decode('latin1'); i += k
            h = data[i:i + 16].hex(); i += 24
            if not pat.search(path):
                continue
            dest = os.path.abspath(os.path.join(out, path))
            if not dest.startswith(out + os.sep):
                sys.exit('rapid.py: bad archive path %r' % path)
            pool = fetch('%s/pool/%s/%s.gz' % (base, h[:2], h[2:]),
                         os.path.join(cache, 'pool', h[:2], h[2:] + '.gz'))
            content = gzip.open(pool).read()
            if hashlib.md5(content).hexdigest() != h:
                os.remove(pool)
                sys.exit('rapid.py: %s does not match its pool hash %s' % (path, h))
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            with open(dest, 'wb') as f:
                f.write(content)
            n += 1
        print('rapid.py: %d files from %s' % (n, name), file=sys.stderr)
    print(sdp)


if __name__ == '__main__':
    main()
