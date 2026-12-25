;; traps — how a run ends (STATUS.md, "Interpreter tier (M6)", M4). argv[1]'s first letter picks the case; each
;; prints "<letter>\n" first (so a trap is checked to come after the output it follows), then:
;;   a  integer divide by zero          b  i32.div_s INT_MIN / -1       c  unreachable
;;   d  call_indirect type mismatch      e  call_indirect of a null entry f  call_indirect past the table
;;   g  i32.load past memory             h  i64.store past memory         i  memory.fill past memory
;;   j  memory.copy past memory          k  memory.init past its segment  l  i32.trunc_f64_s of NaN
;;   m  i64.trunc_f32_u of -1.0          n  table.get past the table      o  an unaligned atomic
;;   p  recursion without end            q  an uncaught exception         r  a trap inside a try_table
;;   s  proc_exit(3)                     t  falls off _start (exit 0)
;;   u  i32.atomic.load just past memory, its value dropped      v  i64.atomic.load8_u far past it, through the offset
;; wasmtime ends a trap with 134, an uncaught exception with 1, proc_exit with its code.
(module
  (import "wasi_snapshot_preview1" "args_sizes_get" (func $args_sizes_get (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "args_get" (func $args_get (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "proc_exit" (func $proc_exit (param i32)))
  (memory (export "memory") 1 1 shared)
  (data $seg "abc")
  (tag $e (param i32))
  (type $ii (func (param i32) (result i32)))
  (type $v (func))
  (table 4 funcref)
  (elem (i32.const 0) func $id $void)
  (func $id (type $ii) (local.get 0))
  (func $void (type $v))
  (func $deep (param $n i32) (result i32) (i32.add (call $deep (i32.add (local.get $n) (i32.const 1))) (i32.const 1)))
  (func $div (param $a i32) (param $b i32) (result i32) (i32.div_s (local.get $a) (local.get $b)))
  (func (export "_start")
    (local $c i32) (local $big i32)
    (drop (call $args_sizes_get (i32.const 0) (i32.const 4)))
    (drop (call $args_get (i32.const 16) (i32.const 256)))
    ;; argv[1]'s first byte, or 't' when there is none
    (local.set $c (i32.const 116))
    (if (i32.ge_u (i32.load (i32.const 0)) (i32.const 2)) (then (local.set $c (i32.load8_u (i32.load (i32.const 20))))))
    (i32.store8 (i32.const 1000) (local.get $c))
    (i32.store8 (i32.const 1001) (i32.const 10))
    (i32.store (i32.const 8) (i32.const 1000))
    (i32.store (i32.const 12) (i32.const 2))
    (drop (call $fd_write (i32.const 1) (i32.const 8) (i32.const 1) (i32.const 2000)))
    (local.set $big (i32.const 65530))
    (block $done
      (block $v (block $u (block $t (block $s (block $r (block $q (block $p (block $o (block $n (block $m (block $l (block $k
      (block $j (block $i (block $h (block $g (block $f (block $e (block $d (block $cc (block $b (block $a
        (br_table $a $b $cc $d $e $f $g $h $i $j $k $l $m $n $o $p $q $r $s $t $u $v $t (i32.sub (local.get $c) (i32.const 97))))
        (drop (call $div (i32.const 1) (i32.const 0))) (br $done))
      (drop (call $div (i32.const 0x80000000) (i32.const -1))) (br $done))
      (unreachable))
      (drop (call_indirect (type $ii) (i32.const 1) (i32.const 1))) (br $done))
      (call_indirect (type $v) (i32.const 3)) (br $done))
      (call_indirect (type $v) (i32.const 9)) (br $done))
      (drop (i32.load offset=4 (local.get $big))) (br $done))
      (i64.store (i32.add (local.get $big) (i32.const 2)) (i64.const 1)) (br $done))
      (memory.fill (local.get $big) (i32.const 0) (i32.const 7)) (br $done))
      (memory.copy (i32.const 0) (local.get $big) (i32.const 7)) (br $done))
      (memory.init $seg (i32.const 0) (i32.const 1) (i32.const 3)) (br $done))
      (drop (i32.trunc_f64_s (f64.const nan))) (br $done))
      (drop (i64.trunc_f32_u (f32.const -1))) (br $done))
      (drop (table.get (i32.const 4))) (br $done))
      (drop (i32.atomic.load (i32.const 2))) (br $done))
      (drop (call $deep (i32.const 0))) (br $done))
      (throw $e (i32.const 1)))
      (block $h2 (try_table (catch_all $h2) (unreachable))) (br $done))
      (call $proc_exit (i32.const 3))) (br $done))
      (drop (i32.atomic.load (i32.add (local.get $big) (i32.const 6)))) (br $done))
      (drop (i64.atomic.load8_u offset=0xfffffff0 (local.get $big))) (br $done))))
