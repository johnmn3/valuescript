#!/usr/bin/env python3
# cross-compile leg: 60 core records (every 54th); ModC C (split 1, one file) in work/bake/xc/r<i>.c, the same record's fn.wasm beside it.
# clang.wasm (the box's only clang: LLVM 22.1.6 X86;WebAssembly) per target, host gcc -O2 on the same C, wasmtime compile --target on the wasm.
import subprocess, os, time, glob, statistics, sys
R = '/workspace/image-runner-spike'; X = R + '/work/bake/xc'; CW = '/home/box/.cache/vs/cc-wasm'; V = R + '/vs/src/engine/aot'
CWASM = glob.glob(CW + '/llvm-x86_64-o2.*.cwasm')[0]; STUB = R + '/work/bake/xstub'
recs = sorted(glob.glob(X + '/r*.c'), key=lambda p: int(os.path.basename(p)[1:-2])); out = '/tmp/xcb'; os.makedirs(out, exist_ok=True)
def clang(t, c, o):
    if t == 'x86_64-unknown-linux-gnu': inc = ['-I' + CW + '/resource/include', '-I/usr/include', '-I/usr/include/x86_64-linux-gnu']
    else: inc = ['-ffreestanding', '-nostdinc', '-I' + STUB, '-I' + CW + '/resource/include']
    return ['wasmtime', 'run', '--allow-precompiled', '-W', 'max-wasm-stack=8388608', '--dir', '/::/', '--argv0', 'clang', CWASM, '-O2', '-w', '-g0', '--target=' + t] + inc + ['-I' + V, '-x', 'c', '-c', c, '-o', o]
def timeit(cmd, o=None):
    t = time.perf_counter(); r = subprocess.run(cmd, capture_output=True); ms = (time.perf_counter() - t) * 1e3
    return ms, r.returncode, (os.path.getsize(o) if o and r.returncode == 0 and os.path.exists(o) else 0), r.stderr[:160].decode(errors='replace').strip().splitlines()[-1:] 
def leg(label, mk, ext):
    ms = []; sz = 0; fail = 0; why = ''
    for c in recs:
        o = f'{out}/{os.path.basename(c)}{ext}'; m, rc, b, e = timeit(mk(c, o), o)
        ms.append(m); sz += b
        if rc: fail += 1; why = why or str(e)
    ms2 = sorted(ms); print(f'XC {label}: records {len(recs)} ok {len(recs)-fail} refused {fail} · ms/record mean {sum(ms)/len(ms):.1f} median {ms2[len(ms2)//2]:.1f} p90 {ms2[int(len(ms2)*.9)]:.1f} · total {sum(ms)/1e3:.1f} s · object bytes {sz}' + (f' · first refusal: {why}' if fail else ''), flush=True)
for t in ('x86_64-unknown-linux-gnu', 'x86_64-apple-macos11', 'x86_64-pc-windows-gnu', 'aarch64-apple-darwin'):
    leg(f'clang.wasm -O2 --target={t}' + ('' if t.startswith('x86_64-unknown') else ' (stub libc headers: codegen only)'), lambda c, o, t=t: clang(t, c, o), '.' + t + '.o')
leg('host gcc -O2 x86_64-linux (same C)', lambda c, o: ['gcc', '-O2', '-g0', '-w', '-I' + V, '-x', 'c', '-c', c, '-o', o], '.gcc.o')
for t in ('x86_64-unknown-linux-gnu', 'aarch64-apple-darwin', 'aarch64-unknown-linux-gnu'):
    leg(f'wasmtime compile --target {t} (Cranelift, fn.wasm)', lambda c, o, t=t: ['wasmtime', 'compile', '-W', 'threads=y,shared-memory=y,exceptions=y', '--target', t, '-o', o, c[:-2] + '.wasm'], '.' + t + '.cwasm')
leg('wasmtime compile (host default) baseline', lambda c, o: ['wasmtime', 'compile', '-W', 'threads=y,shared-memory=y,exceptions=y', '-o', o, c[:-2] + '.wasm'], '.def.cwasm')
# link/load of the x86_64-linux clang.wasm objects: one shared object from all 60, dlopen'd lazily (vs_* come from the loader at run time)
objs = [f'{out}/{os.path.basename(c)}.x86_64-unknown-linux-gnu.o' for c in recs]
r = subprocess.run(['gcc', '-shared', '-o', out + '/all.so'] + objs, capture_output=True)
print('XC link x86_64-linux clang.wasm objects into one .so with host gcc: rc', r.returncode, (r.stderr[:200].decode(errors='replace') if r.returncode else f'{os.path.getsize(out + "/all.so")} bytes'), flush=True)
import ctypes
try: ctypes.CDLL(out + '/all.so', mode=ctypes.RTLD_LAZY); print('XC dlopen(RTLD_LAZY) of that .so: OK')
except OSError as e: print('XC dlopen(RTLD_LAZY) of that .so:', str(e)[:200])
for ext in ('apple-macos11', 'pc-windows-gnu'):
    b = open(f'{out}/r0.c.x86_64-{ext}.o', 'rb').read(4).hex(); print(f'XC object magic x86_64-{ext}: {b} (cffaedfe = Mach-O 64, 6486 = COFF x86_64) — not linkable/loadable on this box: no Mac or Windows host here')
subprocess.run(['rm', '-rf', out])
