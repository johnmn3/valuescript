#!/usr/bin/env python3
# JIT bake-off legs (a) host gcc and (b) R8 clang.wasm: compile a deterministic sample of the cached emitted-C record texts
# (aot-cache/.c-text, every K-th by name) object-only, one process per file.  usage: cc_bake.py <tool> <opt> <jobs> <K>
import sys, os, subprocess, time, glob, tempfile
from concurrent.futures import ThreadPoolExecutor
tool, opt, jobs, K = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
R = '/workspace/image-runner-spike'; AOT = R + '/vs/src/engine/aot'; CT = R + '/aot-cache/.c-text'
CW = '/home/box/.cache/vs/cc-wasm'
files = [l.strip() for l in open(R + '/work/bake/c-sample.list')][::max(1, K // 28)]
out = tempfile.mkdtemp(prefix='ccb-', dir='/tmp')
if tool == 'gcc': base = ['gcc', f'-{opt}', '-g0', '-w', '-I' + AOT, '-x', 'c', '-c']
elif tool == 'clangwasm':
    cw = glob.glob(CW + '/llvm-x86_64-o2.*.cwasm')[0]
    base = ['wasmtime', 'run', '--allow-precompiled', '-W', 'max-wasm-stack=8388608', '--dir', '/::/', '--argv0', 'clang', cw, '--target=x86_64-unknown-linux-gnu', f'-{opt}', '-g0', '-w', '-I' + AOT, '-I' + CW + '/resource/include', '-I/usr/include/x86_64-linux-gnu', '-x', 'c', '-c']
def one(i_f):
    i, f = i_f; t = time.perf_counter()
    r = subprocess.run(base + [f'{CT}/{f}', '-o', f'{out}/{i}.o'], capture_output=True)
    return (time.perf_counter() - t) * 1e3, r.returncode, os.path.getsize(f'{out}/{i}.o') if r.returncode == 0 else 0, os.path.getsize(f'{CT}/{f}'), r.stderr[:200]
c0 = os.times(); t0 = time.perf_counter()
with ThreadPoolExecutor(jobs) as ex: res = list(ex.map(one, enumerate(files)))
wall = time.perf_counter() - t0; c1 = os.times()
ok = [r for r in res if r[1] == 0]; bad = [r for r in res if r[1] != 0]; ms = sorted(r[0] for r in ok)
cpu = (c1.children_user + c1.children_system) - (c0.children_user + c0.children_system)
print(f'BAKE {tool} -{opt} jobs {jobs} files {len(res)} ok {len(ok)} failed {len(bad)} · ms/file mean {sum(ms)/max(1,len(ms)):.1f} median {ms[len(ms)//2] if ms else 0:.1f} p90 {ms[int(len(ms)*.9)] if ms else 0:.1f} · wall {wall:.1f} s · child cpu {cpu:.1f} s · C bytes median {sorted(r[3] for r in res)[len(res)//2]} · obj bytes sum {sum(r[2] for r in ok)}' + (f' · first fail: {bad[0][4].decode(errors="replace")!r}' if bad else ''))
subprocess.run(['rm', '-rf', out])
