;; hot-loop — one hot function, for promotion (STATUS.md, "Interpreter tier (M6)", M3). _start calls $mix N times
;; (argv[1] in decimal, default 2000), each call 1000 rounds of xorshift32 on an accumulator, and prints the final
;; value in hex. $mix crosses any promotion threshold in its first call's loop; the calls after its swap run compiled.
(module
  (import "wasi_snapshot_preview1" "args_sizes_get" (func $args_sizes_get (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "args_get" (func $args_get (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (memory (export "memory") 1)
  (data (i32.const 0) "0123456789abcdef")
  (func $mix (param $x i32) (param $n i32) (result i32)
    (loop $l
      (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
      (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
      (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
      (br_if $l (local.tee $n (i32.sub (local.get $n) (i32.const 1)))))
    (local.get $x))
  (func $count (result i32)
    (local $p i32) (local $v i32) (local $c i32)
    (drop (call $args_sizes_get (i32.const 16) (i32.const 20)))
    (if (i32.lt_u (i32.load (i32.const 16)) (i32.const 2)) (then (return (i32.const 2000))))
    (drop (call $args_get (i32.const 32) (i32.const 256)))
    (local.set $p (i32.load (i32.const 36)))
    (block $end
      (loop $d
        (local.set $c (i32.load8_u (local.get $p)))
        (br_if $end (i32.lt_u (i32.sub (local.get $c) (i32.const 48)) (i32.const 0)))
        (br_if $end (i32.gt_u (i32.sub (local.get $c) (i32.const 48)) (i32.const 9)))
        (local.set $v (i32.add (i32.mul (local.get $v) (i32.const 10)) (i32.sub (local.get $c) (i32.const 48))))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (br $d)))
    (local.get $v))
  (func (export "_start")
    (local $i i32) (local $n i32) (local $acc i32) (local $k i32)
    (local.set $n (call $count))
    (local.set $acc (i32.const 1))
    (block $done
      (br_if $done (i32.eqz (local.get $n)))
      (loop $l
        (local.set $acc (call $mix (i32.xor (local.get $acc) (local.get $i)) (i32.const 1000)))
        (br_if $l (i32.ne (local.tee $i (i32.add (local.get $i) (i32.const 1))) (local.get $n)))))
    ;; the accumulator in hex at 1000..1007, then a newline
    (local.set $k (i32.const 0))
    (loop $h
      (i32.store8 (i32.add (i32.const 1000) (local.get $k))
        (i32.load8_u (i32.and (i32.shr_u (local.get $acc) (i32.sub (i32.const 28) (i32.shl (local.get $k) (i32.const 2)))) (i32.const 15))))
      (br_if $h (i32.lt_u (local.tee $k (i32.add (local.get $k) (i32.const 1))) (i32.const 8))))
    (i32.store8 (i32.const 1008) (i32.const 10))
    (i32.store (i32.const 8) (i32.const 1000))
    (i32.store (i32.const 12) (i32.const 9))
    (drop (call $fd_write (i32.const 1) (i32.const 8) (i32.const 1) (i32.const 24)))))
