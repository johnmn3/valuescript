"""Spike relink (blocker 4): a session record's leaves are absolute producer-heap addresses (`i32.const A`, the d<n>.rec
stream lists (A, bytes)); the per-record ABI load relocates only `l.<bytes>` global imports (vs.load.intern at boot). Rewrite
each m<i>.wasm so every listed leaf address becomes `global.get` of an imported `l`.<bytes> global. Scratch only."""
import sys, os, re, glob, subprocess
sys.path.insert(0, os.path.dirname(__file__)); from drec import parse
src, dst = sys.argv[1], sys.argv[2]; os.makedirs(dst, exist_ok=True)
def esc(b): return ''.join(chr(c) if 32 <= c < 127 and c not in (34, 92) else '\\%02x' % c for c in b)
n = 0
for d in sorted(glob.glob(f'{src}/d*.rec')):
    for r in parse(d)[0]:
        m = f'{src}/m{r["i"]}.wasm'
        if not os.path.exists(m): continue
        leaves = {}
        for a, t in r['leaves']: leaves.setdefault(a, t)
        wat = subprocess.run(['wasm2wat', '--enable-all', m], capture_output=True, text=True, check=True).stdout
        imps = ''.join(f'  (import "l" "{esc(t)}" (global $lv{a} i32))\n' for a, t in leaves.items())
        cnt = [0]
        def sub(mo):
            a = int(mo.group(1))
            if a in leaves: cnt[0] += 1; return f'global.get $lv{a}'
            return mo.group(0)
        wat = re.sub(r'i32\.const (-?\d+)\b', sub, wat)
        lines = wat.split('\n'); last = max(i for i, l in enumerate(lines) if l.lstrip().startswith('(import'))
        lines.insert(last + 1, imps.rstrip('\n'))
        open(f'{dst}/m{r["i"]}.wat', 'w').write('\n'.join(lines))
        subprocess.run(['wat2wasm', '--enable-all', f'{dst}/m{r["i"]}.wat', '-o', f'{dst}/m{r["i"]}.wasm'], check=True)
        print(f'reloc m{r["i"]}: {len(leaves)} leaves, {cnt[0]} sites'); n += 1
print('RELOC', n, 'records')
