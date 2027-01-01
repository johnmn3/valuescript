;; flag — THE OPEN VERSIONS (emit-c modc-vs/names.vs): with names files (VS_TEST_NAMED=1) an unnamed function that tests the
;; keystream flag (memory word 480, or the global $mirror that $sync copies it into) and can run nothing that writes the
;; flag gets a second version with the tests folded to "off", chosen at its entry. Each reader here prints what every one
;; of its tests saw, before and after the flag changes: from outside a function ($read, $long), by its own direct call
;; ($turns) and by an indirect one ($indirect), where a version chosen at entry would answer the old flag. The names file
;; leaves every fifth function unnamed, so the readers are functions 4, 9, 14 and 19. $turns and $indirect are long
;; because a short function keeps its own body for callers without an open version (OPEN_SMALL): with the analysis broken
;; on purpose both print the old flag after the change, and this case fails. Compared with wasmtime.
(module
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))   ;; 0
  (memory (export "memory") 1 1 shared)
  (type $set_t (func (param i32)))
  (table 2 funcref)
  (elem (i32.const 0) $set $mirror_only)
  (global $p (mut i32) (i32.const 8192))
  (global $FLAG i32 (i32.const 480))
  (global $mirror (mut i32) (i32.const 0))
  (func $flush   ;; 1
    (i32.store (i32.const 16) (i32.const 8192))
    (i32.store (i32.const 20) (i32.sub (global.get $p) (i32.const 8192)))
    (drop (call $fd_write (i32.const 1) (i32.const 16) (i32.const 1) (i32.const 24)))
    (global.set $p (i32.const 8192)))
  (func $ch (param $c i32)   ;; 2
    (i32.store8 (global.get $p) (local.get $c))
    (global.set $p (i32.add (global.get $p) (i32.const 1))))
  (func $bits (param $v i32) (param $n i32)   ;; 3: the low n bits, highest first, and a space
    (loop $l
      (local.set $n (i32.sub (local.get $n) (i32.const 1)))
      (call $ch (i32.add (i32.const 48) (i32.and (i32.shr_u (local.get $v) (local.get $n)) (i32.const 1))))
      (br_if $l (local.get $n)))
    (call $ch (i32.const 32)))
  (func $read (result i32)   ;; 4, unnamed and short: bit 1 the word, bit 0 the mirror
    (i32.or (if (result i32) (i32.load offset=480 (i32.const 0)) (then (i32.const 2)) (else (i32.const 0)))
            (if (result i32) (global.get $mirror) (then (i32.const 1)) (else (i32.const 0)))))
  (func $sync   ;; 5: ks.vs ks_sync
    (global.set $mirror (i32.atomic.load (global.get $FLAG))))
  (func $set (param $v i32)   ;; 6: ks_enable, ks_disable
    (i32.atomic.store (global.get $FLAG) (local.get $v))
    (call $sync))
  (func $mirror_only (param $v i32) (global.set $mirror (local.get $v)))   ;; 7: a thread behind the word
  (func $f8)
  (func $long (param $n i32) (result i32)   ;; 9, unnamed and past OPEN_SMALL lines: its tests and $read's, n rounds
    (local $r i32)
    (loop $l
      (local.set $r (i32.shl (local.get $r) (i32.const 1)))
      (if (i32.load (i32.const 480)) (then (local.set $r (i32.or (local.get $r) (i32.const 1)))))
      (local.set $r (i32.shl (local.get $r) (i32.const 1)))
      (if (global.get $mirror) (then (local.set $r (i32.or (local.get $r) (i32.const 1)))))
      (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 2)) (call $read)))
      (local.set $r (i32.shl (local.get $r) (i32.const 1)))
      (if (i32.load offset=472 (i32.const 8)) (then (local.set $r (i32.or (local.get $r) (i32.const 1)))))
      (local.set $n (i32.sub (local.get $n) (i32.const 1)))
      (br_if $l (local.get $n)))
    (local.get $r))
  (func $f10) (func $f11) (func $f12) (func $f13)
  (func $turns (param $v i32) (result i32)   ;; 14, unnamed and long: the flag set by a direct call between its tests
    (local $r i32)
    (local.set $r (call $long (i32.const 1)))
    (call $set (local.get $v))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 5)) (call $long (i32.const 1))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (i32.load (i32.const 480)) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (global.get $mirror) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (i32.load (i32.const 480)) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (global.get $mirror) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (i32.load (i32.const 480)) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (global.get $mirror) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (i32.load (i32.const 480)) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (global.get $mirror) (i32.const 0))))
    (local.get $r))
  (func $f15) (func $f16) (func $f17) (func $f18)
  (func $indirect (param $v i32) (param $k i32) (result i32)   ;; 19, unnamed and long: by an indirect one
    (local $r i32)
    (local.set $r (call $long (i32.const 1)))
    (call_indirect (type $set_t) (local.get $v) (local.get $k))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 5)) (call $long (i32.const 1))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (i32.load (i32.const 480)) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (global.get $mirror) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (i32.load (i32.const 480)) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (global.get $mirror) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (i32.load (i32.const 480)) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (global.get $mirror) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (i32.load (i32.const 480)) (i32.const 0))))
    (local.set $r (i32.or (i32.shl (local.get $r) (i32.const 1)) (i32.ne (global.get $mirror) (i32.const 0))))
    (local.get $r))
  (func (export "_start")
    (call $bits (call $read) (i32.const 2)) (call $bits (call $long (i32.const 3)) (i32.const 15))
    (call $set (i32.const 1))
    (call $bits (call $read) (i32.const 2)) (call $bits (call $long (i32.const 3)) (i32.const 15))
    (call $mirror_only (i32.const 0))   ;; the word on, the mirror off, and the other way
    (call $bits (call $read) (i32.const 2)) (call $bits (call $long (i32.const 2)) (i32.const 10))
    (call $set (i32.const 0)) (call $mirror_only (i32.const 1))
    (call $bits (call $read) (i32.const 2)) (call $bits (call $long (i32.const 2)) (i32.const 10))
    (call $set (i32.const 0))
    (call $ch (i32.const 10))
    (call $bits (call $turns (i32.const 1)) (i32.const 18)) (call $bits (call $turns (i32.const 0)) (i32.const 18))
    (call $bits (call $indirect (i32.const 1) (i32.const 0)) (i32.const 18))
    (call $bits (call $indirect (i32.const 0) (i32.const 0)) (i32.const 18))
    (call $bits (call $indirect (i32.const 1) (i32.const 1)) (i32.const 18))
    (call $ch (i32.const 10))
    (call $flush)))
