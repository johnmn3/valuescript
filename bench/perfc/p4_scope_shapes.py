#!/usr/bin/env python3
"""P4 (wave 8) hand-shape gate: what a scope costs, timed in-wasm over the shipped kernel.wasm.

Tooling, not pipeline (the kernel rigs' form: wasm-threads/tests/kernel_*.py). One kernel instance over a shared memory,
a LEG module standing where program_runtime's leg:r.so / leg:r.sc stand (one call layer: program -> leg -> kernel, as
the compiled frame reaches the kernel), and a DRIVER whose loops are the shapes the emitter would emit. Each arm runs
N iterations inside wasm; the host times the one call. Prints ns an iteration, minus the empty loop.

  A0 empty loop                                        — the floor
  A1 today, empty scope:   r.so · r.sc(imm)            — a scope that logs nothing, its value an immediate
  A2 (a)(ii) shape:        the same decision inline     — depth bump; at the close, 4 global reads + a branch, no call
  A3 today, one box:       r.so · box · r.sc(imm)        — a scope whose form makes one boxed long (logged) and lets it go
  A4 today, two boxes:     r.so · box · box · r.sc(imm)
  A5 (b) data stack, one box:  sp saved · box bumped and written · sp restored     — no allocator, no log, no count
  A6 (b) data stack, two boxes
  A7 (b) one box that ESCAPES: bumped, then copied out at the close (a logged block) and kept into the parent scope
  A8 today, one box that escapes: r.so · box · r.sc(box) — kept into the parent scope (the protocol / closure answer)
  A9 the box alone, no scope (its allocation's price; never freed)
  A11 (b) a callee's box returned to the caller's scope: slid down the data stack (one 32-B copy), no allocator
  A10 one raw logged block (alloc_block 3) in a scope, freed at the toss
  A7 and A8 run under a parent scope tossed every 1,024 iterations (what keeps a returned box alive, then frees it).

usage: p4_scope_shapes.py [--kernel K] [--n N] [--reps R]
"""
import argparse, hashlib, os, subprocess, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.join(HERE, "..", "..", "src", "vs", "kernel", "wasm")

LEG_WAT = r"""
(module
  (import "env" "memory" (memory 1 32768 shared))
  (import "k" "tally_scope_open" (func $open (result i32)))
  (import "k" "tally_scope_close" (func $close (param i32 i32) (result i32)))
  (import "k" "tally_scope_toss" (func $toss (param i32) (result i32)))
  (import "k" "ec_box_i32" (func $box (param i32) (result i32)))
  (import "k" "alloc_block" (func $alloc (param i32) (result i32)))
  (import "k" "claim_region" (func $creg (result i32)))
  (import "k" "alloc_set_current_thread_id" (func $tid (param i32) (result i32)))
  (func (export "so") (result i32) (call $open))
  (func (export "sc") (param $v i32) (param $s i32) (result i32) (call $close (local.get $s) (local.get $v)))
  (func (export "toss") (param $d i32) (result i32) (call $toss (local.get $d)))
  (func (export "box") (param $v i32) (result i32) (call $box (local.get $v)))
  (func (export "alloc") (param $c i32) (result i32) (call $alloc (local.get $c)))
  (func (export "region") (result i32) (call $creg))
  (func (export "tid") (param i32) (drop (call $tid (local.get 0)))))
"""

DRIVER_WAT = r"""
(module
  (import "env" "memory" (memory 1 32768 shared))
  (export "memory" (memory 0))   ;; WASI's clock writes through the caller's exported memory
  (import "leg" "so" (func $so (result i32)))
  (import "leg" "sc" (func $sc (param i32 i32) (result i32)))
  (import "leg" "toss" (func $toss (param i32) (result i32)))
  (import "leg" "box" (func $box (param i32) (result i32)))
  (import "leg" "alloc" (func $alloc (param i32) (result i32)))
  (import "leg" "region" (func $region (result i32)))
  (import "leg" "tid" (func $tid (param i32)))
  (import "wasi_snapshot_preview1" "clock_time_get" (func $clock (param i32 i64 i32) (result i32)))
  (global $T (mut i32) (i32.const 0))   ;; an 8-B clock cell (a kernel block)
  (global $ready (mut i32) (i32.const 0))
  (func $setup (local $i i32)
    (if (global.get $ready) (then (return)))
    ;; the slab's salt at 592 (the rigs' World writes 32 random bytes there before the first allocation)
    (loop $l (i32.store8 (i32.add (i32.const 592) (local.get $i)) (i32.add (i32.mul (local.get $i) (i32.const 37)) (i32.const 11)))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (i32.const 32))))
    (call $tid (i32.const 1))
    (global.set $T (call $alloc (i32.const 3)))
    (global.set $SP (call $region))
    (global.set $ready (i32.const 1)))
  (func $now (result i64) (drop (call $clock (i32.const 1) (i64.const 1) (global.get $T))) (i64.load (global.get $T)))
  ;; stand-ins for the kernel's per-thread globals the inline close would read (exported mutable globals in a real ABI)
  (global $DEPTH (mut i32) (i32.const 0))
  (global $SDEPTH (mut i32) (i32.const 0))
  (global $RMASK (mut i32) (i32.const 0))
  (global $FLR (mut i32) (i32.const 0))
  ;; the (b) data stack: a ThreadUnsafe per-thread region (rule 12 (a)); its base given by the host
  (global $SP (mut i32) (i32.const 0))
  (global $sink (mut i32) (i32.const 0))

  (func $a0 (param $n i32) (local $i i32)
    (loop $l (global.set $sink (i32.add (global.get $sink) (local.get $i)))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  (func $a1 (param $n i32) (local $i i32) (local $d i32)
    (loop $l (local.set $d (call $so))
             (global.set $sink (i32.add (global.get $sink) (call $sc (i32.const 5) (local.get $d))))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  ;; (a)(ii): open = a depth bump; close = immediate? and not materialized and no read mark and no floor -> depth back,
  ;; else the kernel call (never taken in this shape)
  (func $a2 (param $n i32) (local $i i32) (local $d i32) (local $v i32)
    (loop $l (global.set $DEPTH (i32.add (global.get $DEPTH) (i32.const 1))) (local.set $d (global.get $DEPTH))
             (local.set $v (i32.const 5))
             (if (i32.and (i32.and (i32.lt_u (local.get $v) (i32.const 65536)) (i32.lt_s (global.get $SDEPTH) (local.get $d)))
                          (i32.eqz (i32.or (global.get $RMASK) (global.get $FLR))))
               (then (global.set $DEPTH (i32.sub (local.get $d) (i32.const 1))))
               (else (local.set $v (call $sc (local.get $v) (local.get $d)))))
             (global.set $sink (i32.add (global.get $sink) (local.get $v)))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  ;; A11 (b), a callee's answer returned to the caller's scope: the caller's scope saves SP; the callee's saves SP, bumps
  ;; its box; the callee's close slides the 32-B answer down to its own base (one copy) and leaves SP above it — the
  ;; caller's scope now owns it; the caller reads it and its close restores SP (one store)
  (func $a11 (param $n i32) (local $i i32) (local $s0 i32) (local $s1 i32) (local $b i32)
    (loop $l (local.set $s0 (global.get $SP))
             (local.set $s1 (global.get $SP))
             (drop (call $sbox (i32.const 1)))
             (local.set $b (call $sbox (i32.add (local.get $i) (i32.const 70000))))
             (memory.copy (local.get $s1) (local.get $b) (i32.const 32))
             (global.set $SP (i32.add (local.get $s1) (i32.const 32)))
             (global.set $sink (i32.add (global.get $sink) (i32.load offset=16 (local.get $s1))))
             (global.set $SP (local.get $s0))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  ;; A9: the box alone, no scope open (the run's scope: logged by nothing, never freed — the allocation's own price)
  (func $a9 (param $n i32) (local $i i32)
    (loop $l (global.set $sink (i32.add (global.get $sink) (call $box (i32.add (local.get $i) (i32.const 70000)))))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  ;; A10: one raw logged block (alloc_block 3, no CID stores) in a scope — the scope's share without the box's stores
  (func $a10 (param $n i32) (local $i i32) (local $d i32)
    (loop $l (local.set $d (call $so))
             (drop (call $alloc (i32.const 3)))
             (global.set $sink (i32.add (global.get $sink) (call $sc (i32.const 5) (local.get $d))))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  (func $a3 (param $n i32) (local $i i32) (local $d i32)
    (loop $l (local.set $d (call $so))
             (drop (call $box (i32.add (local.get $i) (i32.const 70000))))
             (global.set $sink (i32.add (global.get $sink) (call $sc (i32.const 5) (local.get $d))))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  (func $a4 (param $n i32) (local $i i32) (local $d i32)
    (loop $l (local.set $d (call $so))
             (drop (call $box (i32.add (local.get $i) (i32.const 70000))))
             (drop (call $box (i32.add (local.get $i) (i32.const 90000))))
             (global.set $sink (i32.add (global.get $sink) (call $sc (i32.const 5) (local.get $d))))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  ;; a box on the data stack: the 24 B the kernel box carries (a 16-B CID word image + the value + a tag word), every
  ;; field written by its builder (rule 12 (c): fully overwritten before any read, never zeroed)
  (func $sbox (param $v i32) (result i32) (local $b i32)
    (local.set $b (global.get $SP)) (global.set $SP (i32.add (local.get $b) (i32.const 32)))
    (i64.store (local.get $b) (i64.const 0x0000000132335449))
    (i64.store offset=8 (local.get $b) (i64.const 0))
    (i32.store offset=16 (local.get $b) (local.get $v))
    (i32.store offset=20 (local.get $b) (i32.const 0))
    (local.get $b))
  (func $a5 (param $n i32) (local $i i32) (local $s i32)
    (loop $l (local.set $s (global.get $SP))
             (drop (call $sbox (i32.add (local.get $i) (i32.const 70000))))
             (global.set $SP (local.get $s))
             (global.set $sink (i32.add (global.get $sink) (i32.const 5)))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  (func $a6 (param $n i32) (local $i i32) (local $s i32)
    (loop $l (local.set $s (global.get $SP))
             (drop (call $sbox (i32.add (local.get $i) (i32.const 70000))))
             (drop (call $sbox (i32.add (local.get $i) (i32.const 90000))))
             (global.set $SP (local.get $s))
             (global.set $sink (i32.add (global.get $sink) (i32.const 5)))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n)))))
  ;; escape under (b): the stack box is copied out at the close — a logged kernel block (ec_box_i32 of its value: the
  ;; allocation + the CID words, the shape "already in eve shape, zipped into place") — and kept into the parent scope
  ;; by the close of the iteration's (then empty) scope
  (func $a7 (param $n i32) (local $i i32) (local $s i32) (local $b i32) (local $p i32) (local $d i32)
    (local.set $p (call $so))
    (loop $l (local.set $d (call $so)) (local.set $s (global.get $SP))
             (local.set $b (call $sbox (i32.add (local.get $i) (i32.const 70000))))
             (global.set $SP (local.get $s))
             (global.set $sink (i32.add (global.get $sink)
                                        (call $sc (call $box (i32.load offset=16 (local.get $b))) (local.get $d))))
             (if (i32.eqz (i32.and (local.get $i) (i32.const 1023)))
               (then (drop (call $toss (local.get $p))) (local.set $p (call $so))))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n))))
    (drop (call $toss (local.get $p))))
  (func $a8 (param $n i32) (local $i i32) (local $p i32) (local $d i32)
    (local.set $p (call $so))
    (loop $l (local.set $d (call $so))
             (global.set $sink (i32.add (global.get $sink)
                                        (call $sc (call $box (i32.add (local.get $i) (i32.const 70000))) (local.get $d))))
             (if (i32.eqz (i32.and (local.get $i) (i32.const 1023)))
               (then (drop (call $toss (local.get $p))) (local.set $p (call $so))))
             (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $l (i32.lt_u (local.get $i) (local.get $n))))
    (drop (call $toss (local.get $p))))
  (func (export "a0") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a0 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a0 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a1") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a1 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a1 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a2") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a2 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a2 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a3") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a3 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a3 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a4") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a4 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a4 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a5") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a5 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a5 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a6") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a6 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a6 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a7") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a7 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a7 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a8") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a8 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a8 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a11") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a11 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a11 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a9") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a9 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a9 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b))
  (func (export "a10") (param $n i32) (param $reps i32) (result i64) (local $t i64) (local $b i64) (local $k i32)
    (call $setup) (call $a10 (i32.div_u (local.get $n) (i32.const 10)))
    (local.set $b (i64.const 0x7fffffffffffffff))
    (loop $l (local.set $t (call $now)) (call $a10 (local.get $n)) (local.set $t (i64.sub (call $now) (local.get $t)))
             (if (i64.lt_u (local.get $t) (local.get $b)) (then (local.set $b (local.get $t))))
             (local.set $k (i32.add (local.get $k) (i32.const 1))) (br_if $l (i32.lt_u (local.get $k) (local.get $reps))))
    (local.get $b)))
"""


MEM_WAT = '(module (memory (export "memory") 4096 32768 shared))'


def wat(src, d, name):
    p = os.path.join(d, name)
    open(p + ".wat", "w").write(src)
    subprocess.check_call(["wat2wasm", "--enable-threads", p + ".wat", "-o", p + ".wasm"])
    return p + ".wasm"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", default=os.path.join(KDIR, "kernel.wasm"))
    ap.add_argument("--n", type=int, default=2_000_000)
    ap.add_argument("--reps", type=int, default=5)
    ap.add_argument("--passes", type=int, default=1)
    a = ap.parse_args()
    et = lambda: time.strftime("%Y-%m-%d %H:%M ET", time.localtime())
    os.environ["TZ"] = "America/New_York"; time.tzset()
    load = lambda: open("/proc/loadavg").read().split()[:3]
    kh = hashlib.sha256(open(a.kernel, "rb").read()).hexdigest()[:16]
    head = subprocess.run(["git", "-C", HERE, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    print("# P4 scope shapes — box %s, %s, kernel %s sha256 %s… at tree %s; n %d, best of %d an arm, one process an arm, %d passes; started %s, load %s"
          % (os.uname().nodename, subprocess.run(["wasmtime", "--version"], capture_output=True, text=True).stdout.strip(),
             os.path.relpath(a.kernel), kh, head, a.n, a.reps, a.passes, et(), " ".join(load())))
    for p in range(a.passes):
        print("## pass %d" % (p + 1))
        one(a)
    print("# ended %s, load %s" % (et(), " ".join(load())))


def one(a):
    d = tempfile.mkdtemp(prefix="p4-shapes-")
    mem, leg, drv = wat(MEM_WAT, d, "env"), wat(LEG_WAT, d, "leg"), wat(DRIVER_WAT, d, "drv")
    arms = ["a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7", "a8", "a9", "a10", "a11"]
    res = {}
    for arm in arms:
        r = subprocess.run(["wasmtime", "run", "-W", "threads=y,shared-memory=y,exceptions=y",
                                       "--preload", "env=" + mem, "--preload", "k=" + a.kernel, "--preload", "leg=" + leg,
                                       "--invoke", arm, drv, str(a.n), str(a.reps)], capture_output=True, text=True)
        if r.returncode != 0:
            raise SystemExit("arm %s: wasmtime exit %d\n%s" % (arm, r.returncode, "\n".join(r.stderr.splitlines()[:6])))
        res[arm] = int(r.stdout.strip().splitlines()[-1]) / a.n
    for arm in arms:
        print("%-3s %8.2f ns/iter  (%+8.2f over A0)" % (arm, res[arm], res[arm] - res["a0"]), flush=True)


if __name__ == "__main__":
    main()
