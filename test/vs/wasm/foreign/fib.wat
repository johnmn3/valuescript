(module $fib.wasm
  (type $t0 (func))
  (type $t1 (func (param i32) (result i32)))
  (type $t2 (func (param i32 i32) (result i32)))
  (type $t3 (func (result i32)))
  (type $t4 (func (param i64 f64) (result i64)))
  (func $__wasm_call_ctors (type $t0))
  (func $fib (type $t1) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32)
    (local.set $l1
      (i32.const 1))
    (block $B0
      (br_if $B0
        (i32.ge_s
          (local.get $p0)
          (i32.const 1)))
      (return
        (i32.const 0)))
    (local.set $l2
      (i32.and
        (local.get $p0)
        (i32.const 7)))
    (block $B1
      (block $B2
        (br_if $B2
          (i32.ge_u
            (local.get $p0)
            (i32.const 8)))
        (local.set $p0
          (i32.const 0))
        (br $B1))
      (local.set $l3
        (i32.and
          (local.get $p0)
          (i32.const 2147483640)))
      (local.set $l1
        (i32.const 1))
      (local.set $p0
        (i32.const 0))
      (loop $L3
        (local.set $l1
          (i32.add
            (local.tee $p0
              (i32.add
                (local.tee $p0
                  (i32.add
                    (local.tee $l1
                      (i32.add
                        (local.get $l1)
                        (local.tee $p0
                          (i32.add
                            (local.get $p0)
                            (local.get $l1)))))
                    (local.tee $l1
                      (i32.add
                        (local.get $p0)
                        (local.get $l1)))))
                (local.tee $l1
                  (i32.add
                    (local.get $l1)
                    (local.get $p0)))))
            (local.tee $p0
              (i32.add
                (local.get $l1)
                (local.get $p0)))))
        (br_if $L3
          (local.tee $l3
            (i32.add
              (local.get $l3)
              (i32.const -8))))))
    (block $B4
      (br_if $B4
        (i32.eqz
          (local.get $l2)))
      (local.set $l3
        (local.get $p0))
      (loop $L5
        (local.set $l1
          (i32.add
            (local.get $l3)
            (local.tee $p0
              (local.get $l1))))
        (local.set $l3
          (local.get $p0))
        (br_if $L5
          (local.tee $l2
            (i32.add
              (local.get $l2)
              (i32.const -1))))))
    (local.get $p0))
  (func $classify (type $t1) (param $p0 i32) (result i32)
    (local $l1 i32)
    (local.set $l1
      (i32.const -1))
    (block $B0
      (br_if $B0
        (i32.gt_u
          (local.get $p0)
          (i32.const 3)))
      (local.set $l1
        (i32.load
          (i32.add
            (i32.shl
              (local.get $p0)
              (i32.const 2))
            (i32.const 1024)))))
    (local.get $l1))
  (func $sum (type $t2) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32)
    (block $B0
      (br_if $B0
        (i32.ge_s
          (local.get $p1)
          (i32.const 1)))
      (return
        (i32.const 0)))
    (local.set $l2
      (i32.and
        (local.get $p1)
        (i32.const 3)))
    (block $B1
      (block $B2
        (br_if $B2
          (i32.ge_u
            (local.get $p1)
            (i32.const 4)))
        (local.set $l3
          (i32.const 0))
        (local.set $l4
          (i32.const 0))
        (br $B1))
      (local.set $l5
        (i32.and
          (local.get $p1)
          (i32.const 2147483644)))
      (local.set $l3
        (i32.const 0))
      (local.set $p1
        (local.get $p0))
      (local.set $l4
        (i32.const 0))
      (loop $L3
        (local.set $l4
          (i32.add
            (i32.load
              (i32.add
                (local.get $p1)
                (i32.const 12)))
            (i32.add
              (i32.load
                (i32.add
                  (local.get $p1)
                  (i32.const 8)))
              (i32.add
                (i32.load
                  (i32.add
                    (local.get $p1)
                    (i32.const 4)))
                (i32.add
                  (i32.load
                    (local.get $p1))
                  (local.get $l4))))))
        (local.set $p1
          (i32.add
            (local.get $p1)
            (i32.const 16)))
        (br_if $L3
          (i32.ne
            (local.get $l5)
            (local.tee $l3
              (i32.add
                (local.get $l3)
                (i32.const 4)))))))
    (block $B4
      (br_if $B4
        (i32.eqz
          (local.get $l2)))
      (local.set $p1
        (i32.add
          (local.get $p0)
          (i32.shl
            (local.get $l3)
            (i32.const 2))))
      (loop $L5
        (local.set $l4
          (i32.add
            (i32.load
              (local.get $p1))
            (local.get $l4)))
        (local.set $p1
          (i32.add
            (local.get $p1)
            (i32.const 4)))
        (br_if $L5
          (local.tee $l2
            (i32.add
              (local.get $l2)
              (i32.const -1))))))
    (local.get $l4))
  (func $greeting_len (type $t3) (result i32)
    (i32.add
      (i32.load offset=1040
        (i32.const 0))
      (i32.const 12)))
  (func $mix (type $t4) (param $p0 i64) (param $p1 f64) (result i64)
    (i32.store offset=1040
      (i32.const 0)
      (i32.add
        (i32.load offset=1040
          (i32.const 0))
        (i32.const 1)))
    (local.set $p0
      (i64.mul
        (local.get $p0)
        (i64.const 3)))
    (block $B0
      (br_if $B0
        (i32.eqz
          (f64.lt
            (f64.abs
              (local.tee $p1
                (f64.add
                  (local.get $p1)
                  (local.get $p1))))
            (f64.const 0x1p+63 (;=9.22337e+18;)))))
      (return
        (i64.add
          (local.get $p0)
          (i64.trunc_f64_s
            (local.get $p1)))))
    (i64.add
      (local.get $p0)
      (i64.const -9223372036854775808)))
  (memory $memory 2)
  (global $__stack_pointer (mut i32) (i32.const 66592))
  (global $__dso_handle i32 (i32.const 1024))
  (global $__data_end i32 (i32.const 1044))
  (global $__stack_low i32 (i32.const 1056))
  (global $__stack_high i32 (i32.const 66592))
  (global $__global_base i32 (i32.const 1024))
  (global $__heap_base i32 (i32.const 66592))
  (global $__heap_end i32 (i32.const 131072))
  (global $__memory_base i32 (i32.const 0))
  (global $__table_base i32 (i32.const 1))
  (export "memory" (memory $memory))
  (export "__wasm_call_ctors" (func $__wasm_call_ctors))
  (export "fib" (func $fib))
  (export "classify" (func $classify))
  (export "sum" (func $sum))
  (export "greeting_len" (func $greeting_len))
  (export "mix" (func $mix))
  (export "__dso_handle" (global $__dso_handle))
  (export "__data_end" (global $__data_end))
  (export "__stack_low" (global $__stack_low))
  (export "__stack_high" (global $__stack_high))
  (export "__global_base" (global $__global_base))
  (export "__heap_base" (global $__heap_base))
  (export "__heap_end" (global $__heap_end))
  (export "__memory_base" (global $__memory_base))
  (export "__table_base" (global $__table_base))
  (data $.rodata (i32.const 1024) "\0a\00\00\00\14\00\00\00#\00\00\00/\00\00\00")
  (data $.data (i32.const 1040) "\07\00\00\00"))
