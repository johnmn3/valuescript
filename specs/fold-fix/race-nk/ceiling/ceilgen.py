#!/usr/bin/env python3
"""ceilgen.py <in.threads.wasm> <in.names> <out.threads.wasm> — THE SCAN-CEILING PROBE (race-nk Step 2; measuring aid).

The ROW scan (analyzer.vs's __row-scan text) compiled by the builder is one `loop` state machine of ten loop-carried
i64 values. This probe keeps its algorithm byte for byte — the same SWAR words, hash, branchless tenths parse, open
addressing over the same 32-byte slots, the same answers (rows, -1 malformed, -2 window full) — written as nested WAT
loops with i32 addresses, and routes the scan's typed entry (the function the names give for __row-scan whose body
unboxes four longs into its locals) to it after the unbox. The generic entry and everything else are untouched; the
output must still equal cfast's. What it measures: the scan's speed when the same algorithm gets hand-shaped wasm."""
import re, subprocess, sys, shutil, os
src, names, out = sys.argv[1:4]
W = os.path.expanduser('~/.local/opt/wabt-1.0.39/bin'); F = ['--enable-threads', '--enable-exceptions']
wat = subprocess.run([f'{W}/wasm2wat', *F, src], check=True, capture_output=True, text=True).stdout
idx = [int(l.split('\t')[0]) for l in open(names) if l.rstrip('\n').endswith('\t' + sys.argv[4] if len(sys.argv) > 4 else '/__row-scan')]
L = wat.split('\n')
def s64(x): x &= (1 << 64) - 1; return x - (1 << 64) if x >> 63 else x
KMUL = s64((((40503 << 16) | 31161) << 32) | 2135587861); ONES = s64(0x0101010101010101); HIGH = s64(0x8080808080808080)
SEMI = s64(0x3B3B3B3B3B3B3B3B); NLS = s64(0x0A0A0A0A0A0A0A0A); PAT = s64((10 << 32) | 808333360)
OKM = s64((16773375 << 16) | 61680)
target = None
for fi in idx:
    s = next(i for i, l in enumerate(L) if l.startswith(f'  (func (;{fi};) '))
    e = next(i for i in range(s + 1, len(L)) if L[i].startswith('  ('))
    hits = [i for i in range(s, e) if L[i].strip() == 'local.set 110']
    if 'i32.load offset=16' in '\n'.join(L[s:s + 200]) and hits:
        target = (fi, hits[0])
if not target: sys.exit(f'snapgen: no typed __row-scan entry among {idx}')
fi, at = target
ind = re.match(r'\s*', L[at]).group(0)
L[at + 1:at + 1] = [ind + x for x in ['local.get 107', 'local.get 108', 'local.get 109', 'local.get 110',
                                       'call $scan_ceiling', 'call 2152' if False else 'call $box_rows', 'return']]
box = None
for l in L:
    pass
FN = f'''  (func $scan_ceiling (param $b0 i64) (param $start i64) (param $end i64) (param $w0 i64) (result i32)
    (local $b i32) (local $w i32) (local $tb i32) (local $mask i32) (local $ecap i32) (local $ncap i32) (local $ents i32)
    (local $names i32) (local $ls i32) (local $p i32) (local $endl i32) (local $h i64) (local $wd i64) (local $t i64)
    (local $u i64) (local $tu i64) (local $lb i64) (local $pos i32) (local $hw i64) (local $hk i32) (local $ts i32)
    (local $tw i64) (local $sgn i64) (local $sh i64) (local $d1 i64) (local $n i64) (local $v i64) (local $temp i32)
    (local $namelen i32) (local $nl i32) (local $idx i32) (local $slot i32) (local $cpk i32) (local $d i64) (local $rk i32)
    (local $rows i32) (local $ntop i32) (local $cnt i32) (local $x i64) (local $y i64) (local $k i32)
    (local.set $b (i32.wrap_i64 (local.get $b0)))
    (local.set $w (i32.wrap_i64 (local.get $w0)))
    (local.set $tb (i32.add (local.get $w) (i32.const 128)))
    (local.set $mask (i32.wrap_i64 (i64.load (local.get $w))))
    (local.set $ecap (i32.wrap_i64 (i64.load offset=24 (local.get $w))))
    (local.set $ncap (i32.wrap_i64 (i64.load offset=32 (local.get $w))))
    (local.set $ents (i32.add (local.get $w) (i32.wrap_i64 (i64.load offset=40 (local.get $w)))))
    (local.set $names (i32.add (local.get $w) (i32.wrap_i64 (i64.load offset=48 (local.get $w)))))
    (local.set $ls (i32.wrap_i64 (local.get $start)))
    (local.set $endl (i32.wrap_i64 (local.get $end)))
    (local.set $ntop (i32.wrap_i64 (i64.load offset=8 (local.get $w))))
    (block $done
      (loop $row
        (br_if $done (i32.ge_s (local.get $ls) (local.get $endl)))
        (local.set $p (local.get $ls))
        (local.set $h (i64.const 0))
        (block $found
          (loop $word
            (local.set $wd (i64.load (i32.add (local.get $b) (local.get $p))))
            (local.set $x (i64.xor (local.get $wd) (i64.const {SEMI})))
            (local.set $t (i64.and (i64.and (i64.sub (local.get $x) (i64.const {ONES})) (i64.xor (local.get $x) (i64.const -1))) (i64.const {HIGH})))
            (local.set $y (i64.xor (local.get $wd) (i64.const {NLS})))
            (local.set $u (i64.and (i64.and (i64.sub (local.get $y) (i64.const {ONES})) (i64.xor (local.get $y) (i64.const -1))) (i64.const {HIGH})))
            (local.set $tu (i64.or (local.get $t) (local.get $u)))
            (br_if $found (i64.ne (local.get $tu) (i64.const 0)))
            (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $wd)) (i64.const {KMUL})))
            (local.set $p (i32.add (local.get $p) (i32.const 8)))
            (br $word)))
        (local.set $lb (i64.and (local.get $tu) (i64.sub (i64.const 0) (local.get $tu))))
        (if (i64.eqz (i64.and (local.get $t) (local.get $lb))) (then (return (i32.const -1))))
        (local.set $pos (i32.wrap_i64 (i64.sub (i64.shr_u (i64.mul (i64.and (i64.sub (local.get $lb) (i64.const 1)) (i64.const {ONES})) (i64.const {ONES})) (i64.const 56)) (i64.const 1))))
        (local.set $hw (i64.mul (i64.xor (local.get $h) (i64.and (local.get $wd) (i64.sub (i64.shl (i64.const 1) (i64.extend_i32_u (i32.shl (local.get $pos) (i32.const 3)))) (i64.const 1)))) (i64.const {KMUL})))
        (local.set $hk (i32.wrap_i64 (i64.xor (local.get $hw) (i64.shr_u (local.get $hw) (i64.const 29)))))
        (local.set $ts (i32.add (local.get $p) (i32.add (local.get $pos) (i32.const 1))))
        (local.set $tw (i64.load (i32.add (local.get $b) (local.get $ts))))
        (local.set $sgn (i64.shr_s (i64.shl (i64.xor (local.get $tw) (i64.const -1)) (i64.const 59)) (i64.const 63)))
        (local.set $sh (i64.shr_u (local.get $tw) (i64.and (local.get $sgn) (i64.const 8))))
        (local.set $d1 (i64.and (i64.shr_u (i64.xor (local.get $sh) (i64.const -1)) (i64.const 12)) (i64.const 1)))
        (local.set $n (i64.or (i64.shl (local.get $sh) (i64.shl (local.get $d1) (i64.const 3))) (i64.mul (local.get $d1) (i64.const 48))))
        (local.set $v (i64.xor (local.get $n) (i64.const {PAT})))
        (if (i64.ne (i64.or (i64.and (local.get $v) (i64.const {OKM}))
                            (i64.or (i64.and (i64.add (local.get $v) (i64.const 100664838)) (i64.const 268439568))
                                    (i64.and (local.get $sgn) (i64.xor (i64.and (local.get $tw) (i64.const 255)) (i64.const 45)))))
                    (i64.const 0))
          (then (return (i32.const -1))))
        (local.set $temp (i32.wrap_i64 (i64.sub (i64.xor (i64.add (i64.add (i64.mul (i64.and (local.get $v) (i64.const 15)) (i64.const 100))
                                                                      (i64.mul (i64.and (i64.shr_u (local.get $v) (i64.const 8)) (i64.const 15)) (i64.const 10)))
                                                              (i64.and (i64.shr_u (local.get $v) (i64.const 24)) (i64.const 15)))
                                                      (local.get $sgn))
                                             (local.get $sgn))))
        (local.set $namelen (i32.sub (i32.add (local.get $p) (local.get $pos)) (local.get $ls)))
        (local.set $nl (i32.add (local.get $ts) (i32.wrap_i64 (i64.sub (i64.add (i64.and (local.get $sgn) (i64.const 1)) (i64.const 4)) (local.get $d1)))))
        (local.set $idx (i32.and (local.get $hk) (local.get $mask)))
        (block $placed
          (loop $probe
            (local.set $slot (i32.add (local.get $tb) (i32.shl (local.get $idx) (i32.const 5))))
            (if (i32.eqz (i32.load offset=12 (local.get $slot)))
              (then
                (local.set $cnt (i32.wrap_i64 (i64.load offset=16 (local.get $w))))
                (if (i32.ge_s (local.get $cnt) (local.get $ecap)) (then (return (i32.const -2))))
                (if (i32.ge_s (i32.add (local.get $ntop) (local.get $namelen)) (local.get $ncap)) (then (return (i32.const -2))))
                (i32.store (local.get $slot) (local.get $hk))
                (i32.store offset=4 (local.get $slot) (local.get $temp))
                (i32.store offset=8 (local.get $slot) (local.get $temp))
                (i32.store offset=12 (local.get $slot) (i32.const 1))
                (i32.store offset=16 (local.get $slot) (local.get $namelen))
                (i32.store offset=20 (local.get $slot) (local.get $ntop))
                (i64.store offset=24 (local.get $slot) (i64.extend_i32_s (local.get $temp)))
                (i32.store (i32.add (local.get $ents) (i32.shl (local.get $cnt) (i32.const 2))) (local.get $idx))
                (i64.store offset=16 (local.get $w) (i64.extend_i32_u (i32.add (local.get $cnt) (i32.const 1))))
                (memory.copy (i32.add (local.get $names) (local.get $ntop)) (i32.add (local.get $b) (local.get $ls)) (local.get $namelen))
                (local.set $ntop (i32.add (local.get $ntop) (local.get $namelen)))
                (br $placed)))
            (if (i32.eq (i32.load (local.get $slot)) (local.get $hk))
              (then
                (if (i32.eq (i32.load offset=16 (local.get $slot)) (local.get $namelen))
                  (then
                    (local.set $cpk (i32.const 0))
                    (local.set $k (i32.add (local.get $names) (i32.load offset=20 (local.get $slot))))
                    (block $nomatch
                      (block $match
                        (loop $cmp
                          (local.set $d (i64.xor (i64.load (i32.add (local.get $b) (i32.add (local.get $ls) (local.get $cpk))))
                                                 (i64.load (i32.add (local.get $k) (local.get $cpk)))))
                          (local.set $rk (i32.sub (local.get $namelen) (local.get $cpk)))
                          (if (i32.gt_s (local.get $rk) (i32.const 8))
                            (then (br_if $nomatch (i64.ne (local.get $d) (i64.const 0)))
                                  (local.set $cpk (i32.add (local.get $cpk) (i32.const 8)))
                                  (br $cmp)))
                          (local.set $x (i64.extend_i32_u (i32.shl (i32.sub (i32.const 8) (local.get $rk)) (i32.const 2))))
                          (br_if $match (i64.eqz (i64.shl (i64.shl (local.get $d) (local.get $x)) (local.get $x))))
                          (br $nomatch)))
                      (if (i32.lt_s (local.get $temp) (i32.load offset=4 (local.get $slot))) (then (i32.store offset=4 (local.get $slot) (local.get $temp))))
                      (if (i32.gt_s (local.get $temp) (i32.load offset=8 (local.get $slot))) (then (i32.store offset=8 (local.get $slot) (local.get $temp))))
                      (i32.store offset=12 (local.get $slot) (i32.add (i32.load offset=12 (local.get $slot)) (i32.const 1)))
                      (i64.store offset=24 (local.get $slot) (i64.add (i64.load offset=24 (local.get $slot)) (i64.extend_i32_s (local.get $temp))))
                      (br $placed))))))
            (local.set $idx (i32.and (i32.add (local.get $idx) (i32.const 1)) (local.get $mask)))
            (br $probe)))
        (local.set $rows (i32.add (local.get $rows) (i32.const 1)))
        (local.set $ls (i32.add (local.get $nl) (i32.const 1)))
        (br $row)))
    (i64.store offset=8 (local.get $w) (i64.extend_i32_u (local.get $ntop)))
    (local.get $rows))'''
nm = {l.split('\t')[1].rstrip('\n'): int(l.split('\t')[0]) for l in open(names) if '\t' in l and l.split('\t')[0].isdigit()}
bx = nm.get('program/leg:runtime.box-i32')
if bx is None: sys.exit('ceilgen: no box-i32 in names')
FN += f'\n  (func $box_rows (param i32) (result i32) (call {bx} (local.get 0)))'
last = max(i for i, l in enumerate(L) if l.strip())
L2 = L[:last] + [L[last].rstrip()[:-1]] + FN.split('\n') + [')']
tw_ = out + '.ceil.wat'; open(tw_, 'w').write('\n'.join(L2))
subprocess.run([f'{W}/wat2wasm', *F, tw_, '-o', out], check=True); os.remove(tw_)
shutil.copy(src + '.tcb.json', out + '.tcb.json')
print(f'ceilgen: {out}: typed __row-scan entry func {fi} routed to $scan_ceiling after its unbox (line {at}); box-i32 = {bx}')
