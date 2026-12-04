;; tablecopy — table.copy, table.init and elem.drop over passive, active and declarative element segments (STATUS.md,
;; "Interpreter tier (M6)", M4; the C emitter's since 2026-11-24). Compared with wasmtime on every tier.
;;
;; Without an argument: copies (between tables, overlapping in both directions, zero-length at the end), table.init
;; (an offset into the segment, ref.null entries, zero-length at the segment's end, after elem.drop), each table's
;; entries dumped as one line per entry: the entry called with 50, or eeeeeeee for a null.
;; With one: argv[1]'s first letter picks a trap, printed as "<letter>\n" first (so the trap comes after it):
;;   a  table.copy past the destination   b  table.copy past the source      c  table.init past its segment
;;   d  table.init past the table         e  table.init after elem.drop      f  table.init of an active segment
;;   g  table.init of a declarative one   h  table.copy, d + n past 2^32     i  a zero-length copy at size + 1
;;   j  a zero-length init at len + 1     k  an in-range init, its table printed, then a copy whose source runs
;;                                           past $t: the trap ends the run before the second print
;; wasmtime ends a trap with 134.
(module
  (import "wasi_snapshot_preview1" "args_sizes_get" (func $args_sizes_get (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "args_get" (func $args_get (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (memory (export "memory") 1)
  (data (i32.const 0) "0123456789abcdef")
  (type $ii (func (param i32) (result i32)))
  (table $t 8 funcref)
  (table $u 4 funcref)
  (elem $act (table $t) (i32.const 0) func $dbl $inc)
  (elem $pe func $inc $dbl $sq)
  (elem $pk func $k0 $k1 $k2 $k3 $k4 $k5 $k6 $k7)
  (elem $pn funcref (ref.null func) (ref.func $sq) (ref.null func))
  (elem $dc declare func $sq)
  (func $dbl (type $ii) (i32.mul (local.get 0) (i32.const 2)))
  (func $inc (type $ii) (i32.add (local.get 0) (i32.const 1)))
  (func $sq (type $ii) (i32.mul (local.get 0) (local.get 0)))
  (func $k0 (type $ii) (i32.add (local.get 0) (i32.const 0x000)))
  (func $k1 (type $ii) (i32.add (local.get 0) (i32.const 0x100)))
  (func $k2 (type $ii) (i32.add (local.get 0) (i32.const 0x200)))
  (func $k3 (type $ii) (i32.add (local.get 0) (i32.const 0x300)))
  (func $k4 (type $ii) (i32.add (local.get 0) (i32.const 0x400)))
  (func $k5 (type $ii) (i32.add (local.get 0) (i32.const 0x500)))
  (func $k6 (type $ii) (i32.add (local.get 0) (i32.const 0x600)))
  (func $k7 (type $ii) (i32.add (local.get 0) (i32.const 0x700)))
  (func $h32 (param $v i32)
    (local $k i32)
    (local.set $k (i32.const 0))
    (loop $l
      (i32.store8 (i32.add (i32.const 1000) (local.get $k))
        (i32.load8_u (i32.and (i32.shr_u (local.get $v) (i32.sub (i32.const 28) (i32.shl (local.get $k) (i32.const 2)))) (i32.const 15))))
      (br_if $l (i32.lt_u (local.tee $k (i32.add (local.get $k) (i32.const 1))) (i32.const 8))))
    (i32.store8 (i32.const 1008) (i32.const 32))
    (i32.store (i32.const 32) (i32.const 1000))
    (i32.store (i32.const 36) (i32.const 9))
    (drop (call $fd_write (i32.const 1) (i32.const 32) (i32.const 1) (i32.const 40))))
  (func $nl
    (i32.store8 (i32.const 1000) (i32.const 10))
    (i32.store (i32.const 32) (i32.const 1000))
    (i32.store (i32.const 36) (i32.const 1))
    (drop (call $fd_write (i32.const 1) (i32.const 32) (i32.const 1) (i32.const 40))))
  ;; every entry of $t, then a newline: called with 50, or eeeeeeee for a null
  (func $dump_t
    (local $k i32)
    (block $out
      (loop $l
        (br_if $out (i32.ge_u (local.get $k) (table.size $t)))
        (if (ref.is_null (table.get $t (local.get $k)))
          (then (call $h32 (i32.const 0xeeeeeeee)))
          (else (call $h32 (call_indirect $t (type $ii) (i32.const 50) (local.get $k)))))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $l)))
    (call $nl))
  (func $dump_u
    (local $k i32)
    (block $out
      (loop $l
        (br_if $out (i32.ge_u (local.get $k) (table.size $u)))
        (if (ref.is_null (table.get $u (local.get $k)))
          (then (call $h32 (i32.const 0xeeeeeeee)))
          (else (call $h32 (call_indirect $u (type $ii) (i32.const 50) (local.get $k)))))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $l)))
    (call $nl))
  (func $trap (param $c i32)
    (block $done
      (block $k (block $j (block $i (block $h (block $g (block $f (block $e (block $d (block $cc (block $b (block $a
        (br_table $a $b $cc $d $e $f $g $h $i $j $k $done (i32.sub (local.get $c) (i32.const 97))))
        (table.copy $t $t (i32.const 7) (i32.const 0) (i32.const 2)) (br $done))
      (table.copy $t $u (i32.const 0) (i32.const 3) (i32.const 2)) (br $done))
      (table.init $t $pk (i32.const 0) (i32.const 5) (i32.const 4)) (br $done))
      (table.init $t $pk (i32.const 4) (i32.const 0) (i32.const 5)) (br $done))
      (elem.drop $pk) (table.init $t $pk (i32.const 0) (i32.const 0) (i32.const 1)) (br $done))
      (table.init $t $act (i32.const 0) (i32.const 0) (i32.const 1)) (br $done))
      (table.init $t $dc (i32.const 0) (i32.const 0) (i32.const 1)) (br $done))
      (table.copy $t $t (i32.const 0xffffffff) (i32.const 0) (i32.const 2)) (br $done))
      (table.copy $t $t (i32.const 9) (i32.const 0) (i32.const 0)) (br $done))
      (table.init $t $pn (i32.const 0) (i32.const 4) (i32.const 0)) (br $done))
    ;; k: an in-range init, its effect printed, then a copy whose source range runs past $t: nothing after it prints
    (table.init $t $pk (i32.const 0) (i32.const 0) (i32.const 8))
    (call $dump_t)
    (table.copy $t $t (i32.const 0) (i32.const 1) (i32.const 8))
    (call $dump_t)))
  (func (export "_start")
    (local $c i32)
    (drop (call $args_sizes_get (i32.const 2000) (i32.const 2004)))
    (drop (call $args_get (i32.const 2016) (i32.const 2256)))
    (if (i32.ge_u (i32.load (i32.const 2000)) (i32.const 2))
      (then
        (local.set $c (i32.load8_u (i32.load (i32.const 2020))))
        (i32.store8 (i32.const 1000) (local.get $c))
        (i32.store8 (i32.const 1001) (i32.const 10))
        (i32.store (i32.const 32) (i32.const 1000))
        (i32.store (i32.const 36) (i32.const 2))
        (drop (call $fd_write (i32.const 1) (i32.const 32) (i32.const 1) (i32.const 40)))
        (call $trap (local.get $c))
        (return)))
    ;; the first case: copies within $t, an init from $pe at an offset, a copy across tables, elem.drop
    (table.copy $t $t (i32.const 2) (i32.const 0) (i32.const 2))
    (call $h32 (call_indirect $t (type $ii) (i32.const 50) (i32.const 3)))
    (table.copy $t $t (i32.const 1) (i32.const 2) (i32.const 3))
    (call $h32 (call_indirect $t (type $ii) (i32.const 50) (i32.const 1)))
    (table.init $t $pe (i32.const 5) (i32.const 1) (i32.const 2))
    (call $h32 (call_indirect $t (type $ii) (i32.const 50) (i32.const 6)))
    (table.copy $u $t (i32.const 0) (i32.const 5) (i32.const 2))
    (call $h32 (call_indirect $u (type $ii) (i32.const 50) (i32.const 1)))
    (elem.drop $pe)
    (table.init $t $pe (i32.const 0) (i32.const 0) (i32.const 0))
    (call $h32 (table.size $u))
    (call $nl)
    (call $dump_t)
    (call $dump_u)
    ;; overlap, source above the destination (a forward copy is right): 0..4 <- 2..6
    (table.init $t $pk (i32.const 0) (i32.const 0) (i32.const 8))
    (call $dump_t)
    (table.copy $t $t (i32.const 0) (i32.const 2) (i32.const 5))
    (call $dump_t)
    ;; overlap, source below the destination (a forward copy would smear): 3..7 <- 1..5
    (table.init $t $pk (i32.const 0) (i32.const 0) (i32.const 8))
    (table.copy $t $t (i32.const 3) (i32.const 1) (i32.const 5))
    (call $dump_t)
    ;; overlap by one, both directions
    (table.init $t $pk (i32.const 0) (i32.const 0) (i32.const 8))
    (table.copy $t $t (i32.const 1) (i32.const 0) (i32.const 7))
    (call $dump_t)
    (table.init $t $pk (i32.const 0) (i32.const 0) (i32.const 8))
    (table.copy $t $t (i32.const 0) (i32.const 1) (i32.const 7))
    (call $dump_t)
    ;; an init with ref.null entries, from an offset into the segment; zero-length at both ends
    (table.init $t $pn (i32.const 5) (i32.const 0) (i32.const 3))
    (table.init $t $pn (i32.const 8) (i32.const 3) (i32.const 0))
    (table.copy $t $t (i32.const 8) (i32.const 8) (i32.const 0))
    (table.copy $u $t (i32.const 4) (i32.const 0) (i32.const 0))
    (call $dump_t)
    ;; a grown table: copy into the new entries
    (drop (table.grow $u (ref.null func) (i32.const 3)))
    (table.copy $u $t (i32.const 4) (i32.const 1) (i32.const 3))
    (call $dump_u)
    ;; elem.drop twice is allowed; an init of length 0 at offset 0 after it too
    (elem.drop $pk)
    (elem.drop $pk)
    (table.init $t $pk (i32.const 8) (i32.const 0) (i32.const 0))
    (call $h32 (table.size $t))
    (call $h32 (table.size $u))
    (call $nl)))
