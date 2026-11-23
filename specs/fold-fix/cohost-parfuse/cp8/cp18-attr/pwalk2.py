import re, sys, difflib, hashlib
exec(open('tree.py').read().split("def show")[0])
def norm(b): return [re.sub(r'call \d+.*', 'call', re.sub(r'^(global\.(get|set)) \d+', r'\1 G', i)) for i in b]
def calls(b): return list(dict.fromkeys(int(m.group(1)) for ins in b for m in [re.match(r'call (\d+)', ins)] if m))
def key(n, r, i): return n.get(i) or ('#' + hashlib.sha1('\n'.join(norm(r.get(i, ["import"]))).encode()).hexdigest()[:8] + ':%d' % len(r.get(i, [])))
diffs = {}; seen = set(); only = []
def walk(a, b, path, d=0):
    if (a, b) in seen or d > 14: return
    seen.add((a, b)); A, B = r17.get(a, ["import %d" % a]), r18.get(b, ["import %d" % b])
    nm = n18.get(b) or '#%d/#%d' % (a, b)
    if norm(A) != norm(B): diffs.setdefault(nm, (len(A), len(B), path))
    ca, cb = calls(A), calls(B)
    ka, kb = [key(n17, r17, x) for x in ca], [key(n18, r18, y) for y in cb]
    sm = difflib.SequenceMatcher(a=ka, b=kb, autojunk=False)
    for op, i1, i2, j1, j2 in sm.get_opcodes():
        if op == 'equal' or (op == 'replace' and i2 - i1 == j2 - j1):
            for x, y in zip(ca[i1:i2], cb[j1:j2]): walk(x, y, path + '>' + (n18.get(y) or '#%d' % y), d + 1)
        else:
            for y in cb[j1:j2]: only.append(('cp18 only', n18.get(y) or '#%d' % y, len(r18.get(y, [])), nm))
            for x in ca[i1:i2]: only.append(('cp17 only', n17.get(x) or '#%d' % x, len(r17.get(x, [])), nm))
for name in sys.argv[1:]: walk(i17[name], i18[name], name)
print('pairs walked', len(seen))
for nm, (la, lb, p) in sorted(diffs.items(), key=lambda kv: kv[1][2]): print('DIFF %-48s %5d -> %5d   via %s' % (nm[:48], la, lb, p[-110:]))
for o in sorted(set(only)): print('%s: %s (%d instr) called by %s' % o)
