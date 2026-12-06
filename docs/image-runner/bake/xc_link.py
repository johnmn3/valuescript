#!/usr/bin/env python3
# link/load check: first 10 sampled records' x86_64-linux objects from clang.wasm, each linked on its own (-shared, as vs-aot does per module) with host gcc, dlopen'd RTLD_LAZY
import subprocess, os, glob, sys
sys.argv = ['x']; exec(open('/workspace/image-runner-spike/work/bake/xc_bake.py').read().split("for t in ('x86_64-unknown-linux-gnu', 'x86_64-apple-macos11'")[0])
ok = 0; fails = []
for c in recs[:10]:
    o = f'{out}/{os.path.basename(c)}.o'; r = subprocess.run(clang('x86_64-unknown-linux-gnu', c, o), capture_output=True)
    l = subprocess.run(['gcc', '-shared', '-o', o + '.so', o], capture_output=True)
    try: os.RTLD_LAZY; import ctypes; ctypes.CDLL(o + '.so', mode=os.RTLD_LAZY); ok += 1
    except OSError as e: fails.append(str(e)[:160])
    if r.returncode or l.returncode: fails.append((r.stderr[:100], l.stderr[:100]))
print(f'XC link+load: 10 records compiled by clang.wasm (x86_64-linux-gnu), gcc -shared each, dlopen(RTLD_LAZY): {ok}/10 ok' + (f' · fails {fails[:2]}' if fails else ''))
subprocess.run(['rm', '-rf', out])
