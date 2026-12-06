#!/usr/bin/env python3
"""u1_exports.py <in.wat> <out.wat> — unit-1 PROTOTYPE (spike, scratch only): give a linked dev image the two exports
dynamic-link-abi.md §3's leaf relocation reads (THE LEAF RELOCATION; chicory-selfhost/STATUS.md blocker 2):
  ThreadUnsafeLoadScratch  an i32 global: the address of this instance's scratch block (rule 12: per instance/thread)
  vs.load.intern(len)      leaf.intern (the symtab slot 5 = program_runtime leg!intern) over (scratch, len)
The scratch block is taken from leaf.buf (slot 4 = leg!buf, the allocator) the first time the image reaches fd_read —
its read point, where the embedder loads the manifest — so it exists before any bind. Function indices come from the
image's symtab slots (read by the caller, passed as env BUF/INTERN; FDREAD = the fd_read import's index).
Post-link text surgery over wasm2wat output; the source-level unit is program_runtime.vs (§11 unit 1)."""
import os, re, sys
src, dst = sys.argv[1], sys.argv[2]
BUF, INTERN, FDREAD = os.environ['BUF'], os.environ['INTERN'], os.environ['FDREAD']
SCRATCH = os.environ.get('SCRATCH', '65536')
pat = re.compile(r'^(\s*)call ' + FDREAD + r'$')
add = f'''  (global $vs_tuls (mut i32) (i32.const 0))
  (func $vs_fdread (param i32 i32 i32 i32) (result i32)
    global.get $vs_tuls
    i32.eqz
    if
      i32.const {SCRATCH}
      call {BUF}
      global.set $vs_tuls
    end
    local.get 0
    local.get 1
    local.get 2
    local.get 3
    call {FDREAD})
  (func $vs_load_intern (param i32) (result i32)
    global.get $vs_tuls
    local.get 0
    call {INTERN})
  (export "ThreadUnsafeLoadScratch" (global $vs_tuls))
  (export "vs.load.intern" (func $vs_load_intern))
'''
n = 0; done = False
with open(src) as f, open(dst, 'w') as o:
    for line in f:
        m = pat.match(line)
        if m: o.write(f'{m.group(1)}call $vs_fdread\n'); n += 1; continue
        if not done and line.lstrip().startswith('(elem'):
            o.write(add); done = True
        o.write(line)
assert done, 'no (elem field to insert before'
print(f'U1-EXPORTS call-sites redirected {n} · buf {BUF} · intern {INTERN} · scratch {SCRATCH} B')
