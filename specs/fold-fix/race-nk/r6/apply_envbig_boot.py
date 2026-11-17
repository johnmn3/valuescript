#!/usr/bin/env python3
"""R6 ENVBIG (race-nk, 2026-11-16): boot.vs enc-policy! read the environment only when it fit the staging block's
fixed areas (a pointer array <= 2032 B, the strings <= 4080 B) and skipped the WHOLE walk otherwise, so in an ordinary
shell (MEASURED: 9,707 B / 181 entries) VS_SLAB_ENCRYPT, VS_EVE_DOORBELL, VS_CACHE_PATH and THE SWITCHES were silently
ignored (VS_TALLY_FLUSH_T=77 in the full environment left header cell 964 at 1024; under env -i it took). Now an
environment past those areas is read into a block of its own size (alloc_or_die up to the largest bitmap class, a
coalescing-region block past it — kb_alloc's path), walked the same way, and freed after the walk. The block's
bytes are written by environ_get before any is read (rule 12: no zeroing; every byte the walk reads is the host's).
Usage: apply_envbig_boot.py <boot.vs>"""
import sys
p = sys.argv[1]
s = open(p).read()
if 'ENVBIG' in s:
    sys.exit('apply_envbig_boot: already applied')
def edit(old, new):
    global s
    c = s.count(old)
    if c != 1:
        sys.exit(f'apply_envbig_boot: expected 1 of {old[:80]!r}, found {c}')
    s = s.replace(old, new)
edit('''     (wasm/defn- enc-policy! {:return :none} []
       (wasm/let [stg 0 cnt 0 sz 0 i 0 e 0 sw 0 door 0 cachep 0 root 0 st 0 r 0]''',
     '''     (wasm/defn- enc-policy! {:return :none} []
       (wasm/let [stg 0 cnt 0 sz 0 i 0 e 0 sw 0 door 0 cachep 0 root 0 st 0 r 0 ptrs 0 strs 0 big 0 need 0 pg 0]''')
edit('''           (wasm/when (wasm/bit-and (wasm/<=u (wasm/* cnt 4) 2032) (wasm/<=u sz 4080))
             (wasm/when (wasm/zero? (wasi_snapshot_preview1/environ_get (wasm/+ stg 16) (wasm/+ stg 4112)))''',
     '''           ;; ENVBIG (race-nk R6): the pointer array and the strings in the staging block when they fit its areas,
           ;; else in a block of their own size (freed after the walk); a walk is never skipped for size
           (wasm/set! ptrs (wasm/+ stg 16))
           (wasm/set! strs (wasm/+ stg 4112))
           (wasm/when (wasm/zero? (wasm/bit-and (wasm/<=u (wasm/* cnt 4) 2032) (wasm/<=u sz 4080)))
             (wasm/set! need (wasm/+ (wasm/+ (wasm/* cnt 4) sz) 8))
             (wasm/if (wasm/<=u need 10240)
               (wasm/set! big (alloc_or_die need))
               (wasm/do (wasm/set! pg (kernel/alloc_coalesc_page 0))   ;; kb_alloc's path: a region, then its block
                        (wasm/when (wasm/< pg 0) (die 70))
                        (wasm/set! big (kernel/coalesc_alloc_in_page pg need))))
             (wasm/when (wasm/< big 0) (die 70))
             (wasm/set! ptrs big)
             (wasm/set! strs (wasm/+ big (wasm/* cnt 4))))
           (wasm/do
             (wasm/when (wasm/zero? (wasi_snapshot_preview1/environ_get ptrs strs))''')
edit('''                   (wasm/set! e (wasm/i32-load (wasm/+ (wasm/+ stg 16) (wasm/* i 4))))''',
     '''                   (wasm/set! e (wasm/i32-load (wasm/+ ptrs (wasm/* i 4))))''')
edit("""                   (wasm/set! i (wasm/+ i 1))
                   (wasm/br sl))))))
         (wasm/when (wasm/< sw 0)""",
     """                   (wasm/set! i (wasm/+ i 1))
                   (wasm/br sl))))
             (wasm/when big (wasm/drop (kernel/free_block_off big)))))
         (wasm/when (wasm/< sw 0)""")
open(p, 'w').write(s)
print('apply_envbig_boot: applied (enc-policy!: the environ in a block of its own size past the staging areas)')
