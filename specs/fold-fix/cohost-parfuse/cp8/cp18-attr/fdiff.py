import re, sys, collections
def names(p):
    m = {}
    for l in open(p):
        i, _, n = l.rstrip('\n').partition('\t'); m[int(i)] = n
    return m
def funcs(dis, nm):
    F = {}; cur = None; body = []
    for l in open(dis):
        h = re.match(r'^[0-9a-f]+ func\[(\d+)\]', l)
        if h:
            if cur is not None: F[cur] = body
            cur = int(h.group(1)); body = []; continue
        if cur is None or '|' not in l: continue
        ins = l.split('|', 1)[1].strip()
        c = re.match(r'(call|return_call|ref\.func) (\d+)', ins)
        if c: ins = c.group(1) + ' ' + nm.get(int(c.group(2)), '#')
        ins = re.sub(r'^(global\.(get|set)) \d+', r'\1 G', ins)
        ins = re.sub(r'^(i32|i64)\.const (-?\d+)', lambda m: m.group(0) if abs(int(m.group(2))) < 65536 else m.group(1) + '.const K', ins)
        body.append(ins)
    if cur is not None: F[cur] = body
    return F
n17, n18 = names('p17.names'), names('p18.names')
f17, f18 = funcs('p17n.dis', n17), funcs('p18n.dis', n18)
b17 = {n17[i]: f17[i] for i in f17 if i in n17}; b18 = {n18[i]: f18[i] for i in f18 if i in n18}
# hot set: transitive callees of the probe's own functions
def callees(B, root, depth=4):
    seen = {root}; fr = [root]
    for _ in range(depth):
        nx = []
        for r in fr:
            for ins in B.get(r, []):
                m = re.match(r'(?:call|return_call) (.+)', ins)
                if m and m.group(1) not in seen and m.group(1) != '#': seen.add(m.group(1)); nx.append(m.group(1))
        fr = nx
    return seen
roots = [n for n in b18 if 'speed-probe' in n]
print('probe fns:', roots)
hot = set()
for r in roots: hot |= callees(b18, r) | callees(b17, r)
changed = [n for n in sorted(hot) if b17.get(n) != b18.get(n)]
print('hot', len(hot), 'changed', len(changed))
for n in changed:
    a, b = b17.get(n), b18.get(n)
    print('%-70s cp17 %5s  cp18 %5s' % (n[:70], len(a) if a else '-', len(b) if b else '-'))
print('--- hex direct callees (count cp17 / cp18), * = body changed')
def cc(B, r): return collections.Counter(m.group(1) for ins in B.get(r, []) for m in [re.match(r'(?:call|return_call) (.+)', ins)] if m)
c17, c18 = cc(b17, 'vs.tool.speed-probe/hex'), cc(b18, 'vs.tool.speed-probe/hex')
for n in sorted(set(c17) | set(c18), key=lambda n: -(c18[n] + c17[n])):
    print('%4d %4d %s %s' % (c17[n], c18[n], '*' if b17.get(n) != b18.get(n) else ' ', n[:100]))
