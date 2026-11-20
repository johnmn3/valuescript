#!/usr/bin/env python3
"""bars.py — best-of-N wall timings, process-level (fork..exit via perf_counter), answer hash, MAIN-line fields.
   bars.py N spec... ; spec = label|workers|data|kind(vs:<tree>:<tag> | cfast)|extra args (space sep)
   Rows run interleaved (round-robin) so load drift hits every row alike."""
import hashlib, os, re, subprocess, sys, time
N = int(sys.argv[1]); specs = [s.split('|') for s in sys.argv[2:]]
ENV = dict(PATH=os.path.expanduser('~/.local/bin') + ':' + os.path.expanduser('~/.local/opt/wabt-1.0.39/bin') + ':/usr/local/bin:/usr/bin:/bin', HOME=os.environ['HOME'])
# the C host's own knobs (VS_MESH_*) pass through — VS_MESH_FOLD=0 for the cold tables (race-nk 2026-11-16: dropped before)
ENV.update({k: v for k, v in os.environ.items() if k.startswith('VS_MESH_')})
def cmd(kind, w, data, extra):
    if kind == 'cfast': return ['/home/user/w/bench/cfast', data, '--workers', w]
    host, tree, tag = kind.split(':')
    if host == 'vs':   # THE CLI: `vs mesh <file.vs> --workers N -- …` (bin/vs; the C embedder host, THE MESH RUN CACHE)
        return [f'{tree}/bin/vs', 'mesh', f'/home/user/w/bin/{tag}.vs', '--workers', w, '--', data] + extra.split()
    if host == 'c':   # the C mesh host (term/hosts/c/vs-meshc), no interpreter in the hot path
        return ['/home/user/valuescript/term/hosts/c/vs-meshc', f'/home/user/w/bin/{tag}.threads.wasm', '--workers', w, '--', data] + extra.split()
    assert host == 'py', host
    return ['python3', f'{tree}/term/hosts/wasmtime/vs-mesh', f'/home/user/w/bin/{tag}.threads.wasm', '--workers', w, '--', data] + extra.split()
res = {i: [] for i in range(len(specs))}
for r in range(N):
    for i, (label, w, data, kind, *ex) in enumerate(specs):
        c = cmd(kind, w, data, ex[0] if ex else '')
        l1 = open('/proc/loadavg').read().split()[0]
        a = time.perf_counter(); p = subprocess.run(c, capture_output=True, env=ENV, cwd='/home/user/w/bin', timeout=600); wall = time.perf_counter() - a
        out = p.stdout.decode('utf-8', 'replace')
        h = hashlib.sha256(''.join(l + '\n' for l in out.split('\n') if l.startswith('{') or l.startswith('stations=')).encode()).hexdigest()[:16]
        m = re.search(r'^MAIN .*$', out, re.M); main = m.group(0) if m else ''
        rows = sum(1 for _ in open(data, 'rb'))
        res[i].append((wall, h, p.returncode, main, l1, rows))
        if p.returncode != 0: sys.stderr.write(f'{label} rc={p.returncode}: {p.stderr.decode()[-400:]}\n')
for i, (label, w, data, kind, *ex) in enumerate(specs):
    rs = res[i]; ok = [x for x in rs if x[2] == 0]
    hs = sorted(set(x[1] for x in rs)); best = min(ok, key=lambda x: x[0]) if ok else None
    walls = sorted(x[0] for x in ok)
    if best:
        # Bar 2's quantity: the best of N of the fold itself (vanilla fold-ms / bench_stream workers-ms), its own minimum
        # over the N runs — not the fold of the run whose wall was best
        fk = re.compile(r'(?:fold-ms|workers-ms) (\d+)')
        folds = [int(fk.search(x[3]).group(1)) for x in ok if fk.search(x[3])]
        fmin = f' minfold {min(folds)} medfold {sorted(folds)[len(folds)//2]}' if folds else ''
        print(f'{label:24s} best {best[0]*1000:8.1f} ms  {best[0]*1e9/best[5]:7.1f} ns/row  med {walls[len(walls)//2]*1000:8.1f}  n={len(ok)}/{len(rs)} hash={",".join(hs)} load1@best={best[4]}{fmin} | {best[3][:150]}')
    else:
        print(f'{label:24s} FAILED all {len(rs)} rc={[x[2] for x in rs]}')
