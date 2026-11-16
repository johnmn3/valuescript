# Unit 0 measurer: per-function instruction and call counts in a wasm2wat file (one built from a module with its .names
# attached), for the functions whose name contains a given substring. Used to compare bench_mmap's scan-rows (with the
# key compare) against bench_mmap_p's (without). Tooling. usage: scanrows_calls.py <file.wat> <substring>...
import re, sys, collections
wat = open(sys.argv[1]).read().split('\n')
want = sys.argv[2:]
cur = None; counts = {}
for ln in wat:
    m = re.match(r'\s*\(func \$(\S+)', ln)
    if m:
        cur = m.group(1) if any(w in m.group(1) for w in want) else None
        if cur: counts[cur] = [0, collections.Counter()]
        continue
    if cur is None: continue
    s = ln.strip()
    if not s or s.startswith(('(param', '(result', '(local', '(type')) or s == ')': continue
    counts[cur][0] += 1
    c = re.match(r'(?:return_)?call \$(\S+)', s)
    if c: counts[cur][1][c.group(1)] += 1
for f, (n, cs) in counts.items():
    print(f"{f}: instrs={n} calls={sum(cs.values())} " + ' '.join(f"{k}x{v}" for k, v in cs.most_common()))
