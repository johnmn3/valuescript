;; register bytecode: 4 i32 words an instruction (op d a b) at code base; 8 i32 registers a frame (32 B); dispatch = br_table
(module (memory (export "memory") 128)
  ;; code at 0x500000 (fib at 0x500000, sum at 0x500100); frames from 0x600000; array data from 0
  (func $run (export "run") (param $pc i32) (param $fp i32) (result i32) (local $op i32) (local $d i32) (local $a i32) (local $b i32)
    (loop $next
      (local.set $op (i32.load (local.get $pc))) (local.set $d (i32.load offset=4 (local.get $pc)))
      (local.set $a (i32.load offset=8 (local.get $pc))) (local.set $b (i32.load offset=12 (local.get $pc)))
      (local.set $pc (i32.add (local.get $pc) (i32.const 16)))
      (block $jmp (block $brltr (block $addi (block $load (block $ret (block $call (block $brlt (block $subi (block $add (block $ldi
        (br_table $ldi $add $subi $brlt $call $ret $load $addi $brltr $jmp (local.get $op)))
        ;; 0 LDI d imm
        (i32.store (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2))) (local.get $a)) (br $next))
        ;; 1 ADD d a b
        (i32.store (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2)))
          (i32.add (i32.load (i32.add (local.get $fp) (i32.shl (local.get $a) (i32.const 2)))) (i32.load (i32.add (local.get $fp) (i32.shl (local.get $b) (i32.const 2)))))) (br $next))
        ;; 2 SUBI d a imm
        (i32.store (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2)))
          (i32.sub (i32.load (i32.add (local.get $fp) (i32.shl (local.get $a) (i32.const 2)))) (local.get $b))) (br $next))
        ;; 3 BRLT d(reg) a(imm) b(target index): if r[d] < a goto code+16b (relative to fn base in a reg-less way: absolute word addr)
        (if (i32.lt_s (i32.load (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2)))) (local.get $a)) (then (local.set $pc (local.get $b)))) (br $next))
        ;; 4 CALL d a b(entry pc): callee frame fp+32, its r0 = r[a]
        (i32.store (i32.add (local.get $fp) (i32.const 32)) (i32.load (i32.add (local.get $fp) (i32.shl (local.get $a) (i32.const 2)))))
        (i32.store (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2))) (call $run (local.get $b) (i32.add (local.get $fp) (i32.const 32)))) (br $next))
        ;; 5 RET d
        (return (i32.load (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2))))))
        ;; 6 LOAD d a : r[d] = mem[r[a]*4]
        (i32.store (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2)))
          (i32.load (i32.shl (i32.load (i32.add (local.get $fp) (i32.shl (local.get $a) (i32.const 2)))) (i32.const 2)))) (br $next))
        ;; 7 ADDI d a imm
        (i32.store (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2)))
          (i32.add (i32.load (i32.add (local.get $fp) (i32.shl (local.get $a) (i32.const 2)))) (local.get $b))) (br $next))
        ;; 8 BRLTR d a b: if r[d] < r[a] goto b
        (if (i32.lt_s (i32.load (i32.add (local.get $fp) (i32.shl (local.get $d) (i32.const 2)))) (i32.load (i32.add (local.get $fp) (i32.shl (local.get $a) (i32.const 2)))))
          (then (local.set $pc (local.get $b)))) (br $next))
      ;; 9 JMP d
      (local.set $pc (local.get $d)) (br $next))
    (unreachable))
  (func (export "fib") (param $n i32) (result i32) (i32.store (i32.const 0x600000) (local.get $n)) (call $run (i32.const 0x500000) (i32.const 0x600000)))
  (func (export "sum") (param $n i32) (result i32) (i32.store (i32.const 0x600000) (local.get $n)) (call $run (i32.const 0x500100) (i32.const 0x600000))))
