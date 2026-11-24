import re, sys, collections
exec(open('fdiff.py').read().split("n17, n18 =")[0])
n17, n18 = names('p17.names'), names('p18.names')
f17, f18 = funcs('p17n.dis', n17), funcs('p18n.dis', n18)
b17 = {n17[i]: f17[i] for i in f17 if i in n17}; b18 = {n18[i]: f18[i] for i in f18 if i in n18}
# raw (unnormalized) call targets by index, for unnamed callees
def raw(dis):
    F = {}; cur = None
    for l in open(dis):
        h = re.match(r'^[0-9a-f]+ func\[(\d+)\]', l)
        if h: cur = int(h.group(1)); F[cur] = []; continue
        if cur is not None and '|' in l: F[cur].append(l.split('|',1)[1].strip())
    return F
r17, r18 = raw('p17n.dis'), raw('p18n.dis')
i17 = {v: k for k, v in n17.items()}; i18 = {v: k for k, v in n18.items()}
def show(name, d=0, seen=set()):
    a, b = i17.get(name), i18.get(name)
    la, lb = len(r17.get(a, [])), len(r18.get(b, []))
    print('  ' * d + '%s %s  cp17 %d / cp18 %d' % ('*' if b17.get(name) != b18.get(name) else ' ', name, la, lb))
    if d >= 3 or name in seen: return
    seen.add(name)
    tg = []
    for ins in r18.get(b, []):
        m = re.match(r'(?:call|return_call) (\d+)', ins)
        if m: tg.append(int(m.group(1)))
    for t in dict.fromkeys(tg):
        nm = n18.get(t)
        if nm: show(nm, d + 1, seen)
        else: print('  ' * (d+1) + '  #%d (unnamed, %d instr)' % (t, len(r18.get(t, []))))
for r in sys.argv[1:]: show(r)
