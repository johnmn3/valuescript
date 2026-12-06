#!/usr/bin/env python3
# JIT bake-off legs (c) Cranelift and (d) Winch: `wasmtime compile` of core's record modules, one process per record (the CLI's unit).
# usage: wt_bake.py <tree> <manifest> <label> <n|all> <jobs> [extra wasmtime flags...]   (prints per-record ms stats and total wall)
import sys, subprocess, time, os, statistics, tempfile
from concurrent.futures import ThreadPoolExecutor
tree, man, label, n, jobs = sys.argv[1:6]; extra = sys.argv[6:]
paths = [l.split(' ')[0] for l in open(man) if l.strip()]
if n != 'all': paths = paths[:int(n)]
base = ['wasmtime', 'compile', '-W', os.environ.get('WFLAGS', 'threads=y,shared-memory=y,exceptions=y')] + extra
out = tempfile.mkdtemp(prefix='wtb-', dir='/tmp')
def one(i_p):
    i, p = i_p; t = time.perf_counter()
    r = subprocess.run(base + ['-o', f'{out}/{i}.cwasm', f'{tree}/{p}'], capture_output=True)
    return (time.perf_counter() - t) * 1e3, r.returncode, os.path.getsize(f'{out}/{i}.cwasm') if r.returncode == 0 else 0, r.stderr[:120]
t0 = time.perf_counter()
with ThreadPoolExecutor(int(jobs)) as ex: res = list(ex.map(one, enumerate(paths)))
wall = (time.perf_counter() - t0) * 1e3
ok = [r for r in res if r[1] == 0]; bad = [r for r in res if r[1] != 0]
ms = sorted(r[0] for r in ok)
print(f'BAKE {label} jobs {jobs} records {len(res)} ok {len(ok)} refused {len(bad)} · per-process ms mean {sum(ms)/max(1,len(ms)):.1f} median {(ms[len(ms)//2] if ms else 0):.1f} p90 {(ms[int(len(ms)*.9)] if ms else 0):.1f} · sum {sum(ms)/1e3:.1f} s · wall {wall/1e3:.1f} s · cwasm bytes {sum(r[2] for r in ok)}' + (f' · first refusal: {bad[0][3].decode(errors="replace")!r}' if bad else ''))
subprocess.run(['rm', '-rf', out])
