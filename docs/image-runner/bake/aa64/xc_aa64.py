#!/usr/bin/env python3
# AArch64 clang.wasm leg (John 1:14 PM ET): the stored r8-artifacts/llvm-wasm module (sha checked against PIN.md), precompiled
# once with wasmtime, then the same 60 ModC C records as xc_bake.py compiled --target=aarch64-apple-darwin (stub libc headers).
import subprocess, os, time, glob, sys
R = '/workspace/image-runner-spike'; X = R + '/work/bake/xc'; CW = '/home/box/.cache/vs/cc-wasm'; V = R + '/vs/src/engine/aot'
STUB = R + '/work/bake/xstub'; A = R + '/work/aa64'
recs = sorted(glob.glob(X + '/r*.c'), key=lambda p: int(os.path.basename(p)[1:-2])); out = A + '/obj'; os.makedirs(out, exist_ok=True)
for mod in sys.argv[1:]:
    cw = f'{A}/{mod}.cwasm'
    if not os.path.exists(cw):
        t = time.perf_counter(); r = subprocess.run(['wasmtime', 'compile', '-o', cw, f'{A}/{mod}.wasm'], capture_output=True)
        print(f'AA64 precompile {mod}.wasm -> cwasm: rc {r.returncode} {(time.perf_counter()-t):.1f} s {os.path.getsize(cw) if r.returncode==0 else r.stderr[:200]}', flush=True)
    for t in ('aarch64-apple-darwin', 'aarch64-unknown-linux-gnu', 'x86_64-unknown-linux-gnu'):
        ms = []; sz = 0; fail = 0; why = ''
        for c in recs:
            o = f'{out}/{os.path.basename(c)}.{mod}.{t}.o'
            inc = ['-I' + CW + '/resource/include', '-I/usr/include', '-I/usr/include/x86_64-linux-gnu'] if t.startswith('x86_64') else ['-ffreestanding', '-nostdinc', '-I' + STUB, '-I' + CW + '/resource/include']
            cmd = ['wasmtime', 'run', '--allow-precompiled', '-W', 'max-wasm-stack=8388608', '--dir', '/::/', '--argv0', 'clang', cw, '-O2', '-w', '-g0', '--target=' + t] + inc + ['-I' + V, '-x', 'c', '-c', c, '-o', o]
            s = time.perf_counter(); r = subprocess.run(cmd, capture_output=True); ms.append((time.perf_counter() - s) * 1e3)
            if r.returncode: fail += 1; why = why or r.stderr[:200].decode(errors='replace').strip().splitlines()[-1:]
            else: sz += os.path.getsize(o)
        m2 = sorted(ms)
        print(f'AA64 {mod} --target={t}: records {len(recs)} ok {len(recs)-fail} refused {fail} · ms/record mean {sum(ms)/len(ms):.1f} median {m2[len(m2)//2]:.1f} p90 {m2[int(len(m2)*.9)]:.1f} · total {sum(ms)/1e3:.1f} s · object bytes {sz}' + (f' · first refusal: {why}' if fail else ''), flush=True)
    o = f'{out}/r0.c.{mod}.aarch64-apple-darwin.o'
    if os.path.exists(o): print('AA64 object magic', mod, open(o, 'rb').read(8).hex(), '(cffaedfe0c000001 = Mach-O 64 arm64)', subprocess.run(['file', o], capture_output=True, text=True).stdout.strip().split(': ',1)[-1])
