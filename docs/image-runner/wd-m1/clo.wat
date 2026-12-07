;; closure compilation: a tree of nodes [handler, a, b, c] (16 B) at 0x500000; each node runs by call_indirect of its
;; precompiled handler (node, fp) -> i32; frames of 8 i32 slots (32 B) from 0x600000
(module (memory (export "memory") 128)
  (type $h (func (param i32 i32) (result i32)))
  (table 16 funcref)
  (elem (i32.const 0) $const $get $set $add $subi $iflt $callself $seq $whilelt $load)
  (global $root (mut i32) (i32.const 0))
  (func $ev (param $n i32) (param $fp i32) (result i32) (call_indirect (type $h) (local.get $n) (local.get $fp) (i32.load (local.get $n))))
  (func $const (type $h) (i32.load offset=4 (local.get 0)))
  (func $get (type $h) (i32.load (i32.add (local.get 1) (i32.shl (i32.load offset=4 (local.get 0)) (i32.const 2)))))
  (func $set (type $h) (local $v i32) (local.set $v (call $ev (i32.load offset=8 (local.get 0)) (local.get 1)))
    (i32.store (i32.add (local.get 1) (i32.shl (i32.load offset=4 (local.get 0)) (i32.const 2))) (local.get $v)) (local.get $v))
  (func $add (type $h) (i32.add (call $ev (i32.load offset=4 (local.get 0)) (local.get 1)) (call $ev (i32.load offset=8 (local.get 0)) (local.get 1))))
  (func $subi (type $h) (i32.sub (call $ev (i32.load offset=4 (local.get 0)) (local.get 1)) (i32.load offset=8 (local.get 0))))
  ;; IFLT e imm then else -> uses a=e, b=imm, c=pair node [then else] at c
  (func $iflt (type $h) (if (result i32) (i32.lt_s (call $ev (i32.load offset=4 (local.get 0)) (local.get 1)) (i32.load offset=8 (local.get 0)))
    (then (call $ev (i32.load offset=4 (i32.load offset=12 (local.get 0))) (local.get 1)))
    (else (call $ev (i32.load offset=8 (i32.load offset=12 (local.get 0))) (local.get 1)))))
  ;; CALLSELF e: new frame, slot0 = e, run the root
  (func $callself (type $h) (local $nf i32) (local.set $nf (i32.add (local.get 1) (i32.const 32)))
    (i32.store (local.get $nf) (call $ev (i32.load offset=4 (local.get 0)) (local.get 1))) (call $ev (global.get $root) (local.get $nf)))
  (func $seq (type $h) (drop (call $ev (i32.load offset=4 (local.get 0)) (local.get 1))) (call $ev (i32.load offset=8 (local.get 0)) (local.get 1)))
  ;; WHILELT slotA slotB body: while s[a] < s[b] run body
  (func $whilelt (type $h) (block $d (loop $l
    (br_if $d (i32.ge_s (i32.load (i32.add (local.get 1) (i32.shl (i32.load offset=4 (local.get 0)) (i32.const 2))))
                       (i32.load (i32.add (local.get 1) (i32.shl (i32.load offset=8 (local.get 0)) (i32.const 2))))))
    (drop (call $ev (i32.load offset=12 (local.get 0)) (local.get 1))) (br $l))) (i32.const 0))
  (func $load (type $h) (i32.load (i32.shl (call $ev (i32.load offset=4 (local.get 0)) (local.get 1)) (i32.const 2))))
  (func (export "setroot") (param i32) (global.set $root (local.get 0)))
  (func (export "run") (param $node i32) (param $arg i32) (result i32) (i32.store (i32.const 0x600000) (local.get $arg)) (call $ev (local.get $node) (i32.const 0x600000))))
