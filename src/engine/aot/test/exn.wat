;; exn — exceptions as VS uses them (STATUS.md, "Interpreter tier (M6)", M4): try_table with every catch kind, tags
;; with several payload values (i32, i64, f64), catch_ref + throw_ref rethrowing to an outer handler, a catch whose
;; label is the function (the payload is the result), a throw through several frames and through call_indirect, a
;; try_table inside a loop left by br and by return, nested try_tables where the inner one does not match, and a
;; catch_all that catches. Each case prints its result in hex; compared with wasmtime byte for byte.
(module
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (memory (export "memory") 1)
  (data (i32.const 0) "0123456789abcdef")
  (tag $e32 (param i32))
  (tag $e64 (param i64 f64))
  (tag $e0)
  (type $ii (func (param i32) (result i32)))
  (table 2 funcref)
  (elem (i32.const 0) func $deep $catch_fn)
  (global $p (mut i32) (i32.const 8192))

  (func $flush
    (i32.store (i32.const 16) (i32.const 8192))
    (i32.store (i32.const 20) (i32.sub (global.get $p) (i32.const 8192)))
    (drop (call $fd_write (i32.const 1) (i32.const 16) (i32.const 1) (i32.const 24)))
    (global.set $p (i32.const 8192)))
  (func $ch (param $c i32)
    (i32.store8 (global.get $p) (local.get $c))
    (global.set $p (i32.add (global.get $p) (i32.const 1))))
  (func $h32 (param $v i32)
    (local $k i32)
    (local.set $k (i32.const 28))
    (loop $l
      (call $ch (i32.load8_u (i32.and (i32.shr_u (local.get $v) (local.get $k)) (i32.const 15))))
      (local.set $k (i32.sub (local.get $k) (i32.const 4)))
      (br_if $l (i32.ge_s (local.get $k) (i32.const 0))))
    (call $ch (i32.const 32)))

  (func $thrower (param $k i32)
    (if (i32.eq (local.get $k) (i32.const 0)) (then (throw $e32 (i32.const 42))))
    (if (i32.eq (local.get $k) (i32.const 1)) (then (throw $e64 (i64.const -5) (f64.const 2.5))))
    (if (i32.eq (local.get $k) (i32.const 2)) (then (throw $e0))))
  ;; three frames deep
  (func $deep (param $k i32) (result i32)
    (call $mid (local.get $k))
    (i32.const 77))
  (func $mid (param $k i32)
    (call $thrower (local.get $k)))

  ;; every catch kind: $e32's payload, $e64's two values, catch_all
  (func $catcher (param $k i32) (result i32)
    (local $f f64) (local $j i64)
    (block $h32 (result i32)
      (block $h64 (result i64 f64)
        (block $hall
          (try_table (catch $e32 $h32) (catch $e64 $h64) (catch_all $hall)
            (drop (call $deep (local.get $k))))
          (return (i32.const -1)))
        (return (i32.const -2)))
      (local.set $f)
      (local.set $j)
      (return (i32.add (i32.wrap_i64 (local.get $j)) (i32.trunc_f64_s (f64.mul (local.get $f) (f64.const 10))))))
    (i32.const 1000)
    (i32.add))

  ;; catch_ref, then throw_ref to an outer try_table
  (func $rethrow (result i32)
    (block $outer (result i32)
      (try_table (catch $e32 $outer)
        (block $inner (result i32 exnref)
          (try_table (catch_ref $e32 $inner)
            (throw $e32 (i32.const 7)))
          (unreachable))
        (throw_ref))
      (unreachable))
    (i32.const 3)
    (i32.mul))

  ;; catch_all_ref and throw_ref of an $e64
  (func $rethrow_all (result i32)
    (block $outer (result i64 f64)
      (try_table (catch $e64 $outer)
        (block $inner (result exnref)
          (try_table (catch_all_ref $inner)
            (call $thrower (i32.const 1)))
          (unreachable))
        (throw_ref))
      (unreachable))
    (drop)
    (i32.wrap_i64))

  ;; the catch's label is the function: the payload is the result
  (func $catch_fn (param $k i32) (result i32)
    (try_table (catch $e32 0)
      (call $thrower (local.get $k)))
    (i32.const -9))

  ;; a try_table in a loop: br out of it, return out of it, and an inner handler that does not match
  (func $loop_try (result i32)
    (local $i i32) (local $s i32)
    (loop $l
      (block $c (result i32)
        (try_table (catch $e32 $c)
          (block $c0
            (try_table (catch $e0 $c0)
              (if (i32.and (local.get $i) (i32.const 1)) (then (throw $e32 (local.get $i))))
              (if (i32.eq (local.get $i) (i32.const 4)) (then (throw $e0)))
              (if (i32.eq (local.get $i) (i32.const 6))
                (then (return (i32.add (local.get $s) (i32.const 0x10000)))))
              (local.set $s (i32.add (local.get $s) (i32.const 100)))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $l))
            (unreachable))
          (local.set $s (i32.add (local.get $s) (i32.const 1000)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $l))
        (unreachable))
      (local.set $s (i32.add (local.get $s)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l))
    (unreachable))

  ;; a throw through call_indirect, caught by catch_all
  (func $via_table (result i32)
    (block $h
      (try_table (catch_all $h)
        (drop (call_indirect (type $ii) (i32.const 2) (i32.const 0))))
      (return (i32.const 0)))
    (i32.const 0x55))

  (func (export "_start")
    (call $h32 (call $catcher (i32.const 0))) (call $h32 (call $catcher (i32.const 1)))
    (call $h32 (call $catcher (i32.const 2))) (call $h32 (call $catcher (i32.const 3)))
    (call $h32 (call $rethrow)) (call $h32 (call $rethrow_all))
    (call $h32 (call_indirect (type $ii) (i32.const 0) (i32.const 1))) (call $h32 (call $catch_fn (i32.const 3)))
    (call $h32 (call $loop_try)) (call $h32 (call $via_table))
    (call $ch (i32.const 10))
    (call $flush)))
