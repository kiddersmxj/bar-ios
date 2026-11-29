# msltree.py FILE [MINMB]: a malloc_history -callTree report as a pruned tree. Single-child
# chains of the same size are folded into one line (first ... last frame).
import re, sys
f = sys.argv[1]; minmb = float(sys.argv[2]) if len(sys.argv) > 2 else 8
unit = {'K': 1/1024, 'M': 1, 'G': 1024}
rx = re.compile(r'^([ +!:|]*)(\d+) \(([\d.]+)([KMG]?)\) (.*)$')
def clean(n):
    n = re.sub(r'\s+\[0x[0-9a-f]+\]', '', n)
    n = re.sub(r'\(in ([^)]+)\) \+ \d+', r'[\1]', n)
    n = re.sub(r'std::__1::|std::', '', n); n = re.sub(r'basic_string<char>', 'string', n)
    n = re.sub(r'<[^<>]*(<[^<>]*>[^<>]*)*>', '<>', n)
    return n[:120]
root = {'n': 'ROOT', 'mb': 0, 'c': []}; stack = [(-1, root)]; started = False
for line in open(f, errors='replace'):
    if not started:
        started = line.startswith('Call graph:'); continue
    m = rx.match(line.rstrip('\n'))
    if not m:
        if line.strip() == '': break
        continue
    d = len(m.group(1)); mb = float(m.group(3)) * (unit[m.group(4)] if m.group(4) else 1/1048576)
    while stack and stack[-1][0] >= d: stack.pop()
    node = {'n': clean(m.group(5)), 'mb': mb, 'cnt': m.group(2), 'c': []}
    if mb >= minmb: stack[-1][1]['c'].append(node)
    stack.append((d, node))
def show(node, depth):
    chain = [node]
    while len(chain[-1]['c']) == 1 and chain[-1]['c'][0]['mb'] > chain[-1]['mb'] * 0.95:
        chain.append(chain[-1]['c'][0])
    last = chain[-1]
    label = chain[0]['n'] if len(chain) == 1 else chain[0]['n'] + '  ...  ' + last['n']
    print(f"{'  '*depth}{node['mb']:7.1f} {label}")
    for c in sorted(last['c'], key=lambda x: -x['mb']): show(c, depth + 1)
for c in root['c']: show(c, 0)
