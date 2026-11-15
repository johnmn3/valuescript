;; tiny.wat — the hand-built fixture of the wasm toolkit (vs/toolchain/README.md). Every reader path the real
;; fixtures do not reach: every import kind, a start function, every element-segment flag, globals whose inits take
;; ref.func / global.get, a name section, two custom sections of one name (the reader keeps the LAST), a vs-calls
;; section, legacy and try_table exceptions, tail calls, bulk memory, atomics, a SIMD body the walk must refuse, and
;; THE LINK's two trampoline layouts (the linear arms of $lk_trampfill, the content buckets of $lk_bkbody) with
;; shadowed, remap, throw, global-operand and rest-packing arms.
;; Assembled with wabt 1.0.39:
;;   wat2wasm --enable-threads --enable-exceptions --enable-tail-call --enable-annotations --debug-names tiny.wat -o tiny.wasm
(module
  (@custom "note" "first")
  (@custom "vs-calls" "\02\00\02\03a/b\05\01\00\0ac/dispatch\0c")
  (type $ii (func (param i32) (result i32)))
  (type $iii (func (param i32 i32) (result i32)))
  (type $v (func))
  (type $multi (func (param i32) (result i32 i32)))
  (import "env" "dispatch" (func $dispatch (type $iii)))
  (import "env" "hash" (func $hash (type $ii)))
  (import "env" "tbl" (table $ti 2 funcref))
  (import "env" "memory" (memory $m 1 4 shared))
  (import "env" "g" (global $gi i32))
  (import "env" "gm" (global $gm (mut i32)))
  (import "env" "oops" (tag $ex (param i32)))
  (table $t 4 8 funcref)
  (tag $e (param i32))
  (global $g0 (mut i32) (i32.const 5))
  (global $gf funcref (ref.func $a))
  (global $gg i32 (global.get $gi))
  (global $g64 i64 (i64.const -9000000000))
  (global $gfl f32 (f32.const 1.5))
  (global $gd f64 (f64.const -2.25))
  (global $gnull funcref (ref.null func))
  (export "a" (func $a))
  (export "a-again" (func $a))
  (export "mem" (memory $m))
  (export "g0" (global $g0))
  (export "t" (table $t))
  (export "e" (tag $e))
  (export "_start" (func $main))
  (start $init)
  (elem (i32.const 0) func $a $b)
  (elem func $c)
  (elem (table $t) (i32.const 1) func $b)
  (elem declare func $leaf)
  (elem (i32.const 1) funcref (ref.func $c) (ref.null func))
  (elem funcref (ref.func $a))
  (elem (table $t) (i32.const 2) funcref (ref.func $simd))
  (elem declare funcref (ref.func $b))
  (data (i32.const 16) "hi")
  (data "xyz")

  (func $init (global.set $g0 (i32.const 6)))
  (func $leaf (param i32) (result i32) (i32.add (local.get 0) (i32.const 1)))
  (func $a (param i32) (result i32) (call $leaf (local.get 0)))
  (func $b (param i32) (result i32) (return_call $a (local.get 0)))
  (func $c (param i32) (result i32)
    (return_call_indirect $t (type $ii) (local.get 0) (i32.const 0)))
  (func $restnew (param i32) (result i32) (local.get 0))
  (func $unused (param i32) (result i32) (call $b (local.get 0)))
  (func $simd (param i32) (result i32)
    (drop (v128.const i32x4 1 2 3 4)) (call $leaf (local.get 0)))

  ;; every opcode family of the walk: blocks with every blocktype form, branches, br_table, locals, globals, tables,
  ;; loads/stores, memory.size/grow, the four consts, numeric ops, sign-ext, references, the 0xfc family, atomics,
  ;; legacy try (catch · catch_all · delegate · rethrow), throw, throw_ref, try_table (all four catch kinds), select
  (func $ops (param i32) (result i32) (local i32 i64 f32 f64 funcref)
    (block $b0
      (loop $l0
        (br_if $b0 (i32.eqz (local.get 0)))
        (local.set 0 (i32.sub (local.get 0) (i32.const 1)))
        (br $l0)))
    (block $b1
      (block $b2
        (br_table $b2 $b2 $b1 (local.get 0))))
    (local.get 0) (block (type $multi) (i32.const 3)) (drop) (drop)
    (if (result i32) (local.get 0) (then (i32.const 1)) (else (i32.const 2)))
    (local.set 1)
    (local.set 1 (local.tee 1 (i32.const 300000)))
    (local.set 2 (i64.const -1234567890123))
    (local.set 3 (f32.const 3.5))
    (local.set 4 (f64.const 6.25))
    (global.set $gm (i32.add (global.get $gm) (global.get $gi)))
    (local.set 5 (table.get $t (i32.const 0)))
    (table.set $t (i32.const 1) (local.get 5))
    (drop (ref.is_null (ref.func $a)))
    (drop (ref.is_null (ref.null func)))
    (i32.store offset=8 (i32.const 0) (i32.load offset=4 align=2 (i32.const 0)))
    (i64.store8 (i32.const 1) (i64.load16_s (i32.const 2)))
    (f64.store (i32.const 8) (f64.load (i32.const 8)))
    (drop (memory.grow (memory.size)))
    (drop (i32.extend8_s (i32.const 255)))
    (drop (i64.extend32_s (i64.const 1)))
    (drop (i32.trunc_sat_f32_s (local.get 3)))
    (drop (i64.trunc_sat_f64_u (local.get 4)))
    (memory.init 1 (i32.const 0) (i32.const 0) (i32.const 1))
    (data.drop 1)
    (memory.copy (i32.const 0) (i32.const 4) (i32.const 2))
    (memory.fill (i32.const 0) (i32.const 0) (i32.const 2))
    (table.init $t 1 (i32.const 0) (i32.const 0) (i32.const 1))
    (elem.drop 1)
    (table.copy $t $t (i32.const 0) (i32.const 1) (i32.const 1))
    (drop (table.grow $t (ref.null func) (i32.const 1)))
    (drop (table.size $t))
    (table.fill $t (i32.const 0) (ref.null func) (i32.const 1))
    (atomic.fence)
    (drop (i32.atomic.load (i32.const 0)))
    (i32.atomic.store (i32.const 0) (i32.const 1))
    (drop (i32.atomic.rmw.add (i32.const 0) (i32.const 1)))
    (drop (i32.atomic.rmw.cmpxchg (i32.const 0) (i32.const 1) (i32.const 2)))
    (drop (memory.atomic.notify (i32.const 0) (i32.const 1)))
    (drop (memory.atomic.wait32 (i32.const 0) (i32.const 0) (i64.const 0)))
    (try $t0
      (do
        (try (do (throw $e (i32.const 1))) (delegate $t0)))
      (catch $e (drop))
      (catch_all (nop)))
    (try (do (nop)) (catch $ex (drop) (rethrow 0)))
    (block $h (result i32)
      (try_table (catch $e $h) (throw $e (i32.const 2)))
      (i32.const 0))
    (drop)
    (block $h2 (result i32 exnref)
      (try_table (catch_ref $e $h2) (nop))
      (unreachable))
    (throw_ref) (drop)
    (block $h4 (result exnref)
      (try_table (catch_all_ref $h4) (nop))
      (unreachable))
    (throw_ref)
    (block $h3
      (try_table (catch_all $h3) (call $a (i32.const 0)) (drop)))
    (drop (select (i32.const 1) (i32.const 2) (local.get 0)))
    (drop (select (result funcref) (ref.func $a) (ref.null func) (local.get 0)))
    (call_indirect $ti (type $ii) (i32.const 1) (i32.const 0)))

  ;; a by-name trampoline in the LINEAR layout ($lk_trampfill): each arm `local.get 0 · <name> · i32.eq · if`
  (func $CALL/utility.call-by-name-0 (param i32 i32) (result i32)
    (if (i32.eq (local.get 0) (i32.const 100)) (then (return (call $a (local.get 1)))))
    (if (i32.eq (local.get 0) (global.get $gi)) (then (return (call $b (local.get 1)))))
    (if (i32.eq (local.get 0) (i32.const 100)) (then (return (call $unused (local.get 1)))))   ;; shadowed
    (if (i32.eq (local.get 0) (i32.const 200)) (then (throw $e (local.get 0))))
    (if (i32.eq (local.get 0) (i32.const 200)) (then (return (call $unused (local.get 1)))))   ;; shadowed by the throw
    (if (i32.eq (local.get 0) (i32.const 300)) (then (local.set 0 (i32.const 100))))          ;; remap: re-opens 100
    (if (i32.eq (local.get 0) (i32.const 100)) (then (return (call $c (local.get 1)))))        ;; live again
    (if (i32.eq (local.get 0) (global.get $gi)) (then (return (call $unused (local.get 1)))))   ;; shadowed
    (if (i32.eq (local.get 0) (i32.const -5)) (then (return (call $a (call $restnew (local.get 1))))))
    (call $dispatch (local.get 0) (local.get 1)))

  ;; a by-name trampoline in the CONTENT-BUCKETED layout ($lk_bkbody): `block $tail` · guard + hash · a block per used
  ;; bucket · `local.get h` · br_table · per bucket its arms and `br $tail` · `end $tail` · the tail
  (func $CALL/utility.call-by-name-1 (param i32 i32) (result i32) (local i32)
    (block $tail
      (br_if $tail (i32.eqz (local.get 0)))
      (local.set 2 (call $hash (local.get 0)))
      (block $k1
        (block $k0
          (br_table $k0 $k1 $k0 $tail (local.get 2)))
        (if (i32.eq (local.get 0) (i32.const 11)) (then (return (call $a (local.get 1)))))
        (if (i32.eq (local.get 0) (i32.const 11)) (then (return (call $unused (local.get 1)))))  ;; shadowed
        (if (i32.eq (local.get 0) (i32.const 13)) (then (return (call $leaf (local.get 1)))))
        (br $tail))
      (if (i32.eq (local.get 0) (i32.const 12)) (then (return (call $b (local.get 1)))))
      (if (i32.eq (local.get 0) (global.get $gi)) (then (return (call $c (local.get 1)))))
      (br $tail))
    (call $dispatch (local.get 0) (local.get 1)))

  ;; a function the walk's callers name as a trampoline although it is in neither layout: read whole
  (func $CALL/utility.call-by-name-2 (param i32 i32) (result i32)
    (call $leaf (call $dispatch (local.get 0) (local.get 1))))

  (func $main
    (drop (call $CALL/utility.call-by-name-0 (i32.const 100) (i32.const 1)))
    (drop (call $CALL/utility.call-by-name-1 (i32.const 11) (i32.const 1)))
    (drop (call $CALL/utility.call-by-name-2 (i32.const 1) (i32.const 1)))
    (drop (call $ops (i32.const 3))))
  (@custom "note" "second"))
