(module $strings-clang.wasm
  (type $t0 (func (param i32) (result i32)))
  (type $t1 (func (param i32)))
  (type $t2 (func (param i32 i32) (result i32)))
  (type $t3 (func (result i32)))
  (type $t4 (func (param i32) (result i64)))
  (func $malloc (type $t0) (param $p0 i32) (result i32)
    (local $l1 i32)
    (i32.store offset=1040
      (i32.const 0)
      (i32.add
        (local.tee $l1
          (i32.and
            (i32.add
              (i32.load offset=1040
                (i32.const 0))
              (i32.const 7))
            (i32.const -8)))
        (local.get $p0)))
    (i32.add
      (local.get $l1)
      (i32.const 1056)))
  (func $free (type $t1) (param $p0 i32))
  (func $shout (type $t0) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32)
    (local.set $l1
      (i32.const -1))
    (loop $L0
      (local.set $l2
        (i32.add
          (local.get $p0)
          (local.get $l1)))
      (local.set $l1
        (local.tee $l3
          (i32.add
            (local.get $l1)
            (i32.const 1))))
      (br_if $L0
        (i32.load8_u
          (i32.add
            (local.get $l2)
            (i32.const 1)))))
    (local.set $l1
      (i32.const 0))
    (i32.store offset=1040
      (i32.const 0)
      (i32.add
        (local.tee $l4
          (i32.add
            (local.tee $l2
              (i32.and
                (i32.add
                  (i32.load offset=1040
                    (i32.const 0))
                  (i32.const 7))
                (i32.const -8)))
            (local.get $l3)))
        (i32.const 1)))
    (local.set $l5
      (i32.add
        (local.get $l2)
        (i32.const 1056)))
    (block $B1
      (br_if $B1
        (i32.eqz
          (local.get $l3)))
      (local.set $l6
        (i32.and
          (local.get $l3)
          (i32.const 1)))
      (block $B2
        (br_if $B2
          (i32.eq
            (local.get $l3)
            (i32.const 1)))
        (local.set $l7
          (i32.and
            (local.get $l3)
            (i32.const -2)))
        (local.set $l1
          (i32.const 0))
        (loop $L3
          (i32.store8
            (local.tee $l3
              (i32.add
                (local.get $l5)
                (local.get $l1)))
            (select
              (i32.add
                (local.tee $l2
                  (i32.load8_u
                    (local.tee $l8
                      (i32.add
                        (local.get $p0)
                        (local.get $l1)))))
                (i32.const -32))
              (local.get $l2)
              (i32.lt_u
                (i32.and
                  (i32.add
                    (local.get $l2)
                    (i32.const -97))
                  (i32.const 255))
                (i32.const 26))))
          (i32.store8
            (i32.add
              (local.get $l3)
              (i32.const 1))
            (select
              (i32.add
                (local.tee $l2
                  (i32.load8_u
                    (i32.add
                      (local.get $l8)
                      (i32.const 1))))
                (i32.const -32))
              (local.get $l2)
              (i32.lt_u
                (i32.and
                  (i32.add
                    (local.get $l2)
                    (i32.const -97))
                  (i32.const 255))
                (i32.const 26))))
          (br_if $L3
            (i32.ne
              (local.get $l7)
              (local.tee $l1
                (i32.add
                  (local.get $l1)
                  (i32.const 2)))))))
      (br_if $B1
        (i32.eqz
          (local.get $l6)))
      (i32.store8
        (i32.add
          (local.get $l5)
          (local.get $l1))
        (select
          (i32.add
            (local.tee $l1
              (i32.load8_u
                (i32.add
                  (local.get $p0)
                  (local.get $l1))))
            (i32.const -32))
          (local.get $l1)
          (i32.lt_u
            (i32.and
              (i32.add
                (local.get $l1)
                (i32.const -97))
              (i32.const 255))
            (i32.const 26)))))
    (i32.store8
      (i32.add
        (local.get $l4)
        (i32.const 1056))
      (i32.const 0))
    (local.get $l5))
  (func $count_vowels (type $t0) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32)
    (local.set $l1
      (i32.const 0))
    (loop $L0 (result i32)
      (block $B1
        (block $B2
          (br_if $B2
            (i32.gt_u
              (local.tee $l3
                (i32.add
                  (local.tee $l2
                    (i32.load8_u
                      (local.get $p0)))
                  (i32.const -97)))
              (i32.const 20)))
          (br_if $B2
            (i32.eqz
              (i32.and
                (i32.shl
                  (i32.const 1)
                  (local.get $l3))
                (i32.const 1065233))))
          (local.set $l1
            (i32.add
              (local.get $l1)
              (i32.const 1)))
          (br $B1))
        (br_if $B1
          (local.get $l2))
        (return
          (local.get $l1)))
      (local.set $p0
        (i32.add
          (local.get $p0)
          (i32.const 1)))
      (br $L0)))
  (func $sum_bytes (type $t2) (param $p0 i32) (param $p1 i32) (result i32)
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
        (local.set $p1
          (i32.const 0))
        (br $B1))
      (local.set $l4
        (i32.and
          (local.get $p1)
          (i32.const 2147483644)))
      (local.set $l3
        (i32.const 0))
      (local.set $p1
        (i32.const 0))
      (loop $L3
        (local.set $p1
          (i32.add
            (i32.add
              (i32.add
                (i32.add
                  (local.get $p1)
                  (i32.load8_u
                    (local.tee $l5
                      (i32.add
                        (local.get $p0)
                        (local.get $l3)))))
                (i32.load8_u
                  (i32.add
                    (local.get $l5)
                    (i32.const 1))))
              (i32.load8_u
                (i32.add
                  (local.get $l5)
                  (i32.const 2))))
            (i32.load8_u
              (i32.add
                (local.get $l5)
                (i32.const 3)))))
        (br_if $L3
          (i32.ne
            (local.get $l4)
            (local.tee $l3
              (i32.add
                (local.get $l3)
                (i32.const 4)))))))
    (block $B4
      (br_if $B4
        (i32.eqz
          (local.get $l2)))
      (local.set $l5
        (i32.add
          (local.get $p0)
          (local.get $l3)))
      (loop $L5
        (local.set $p1
          (i32.add
            (local.get $p1)
            (i32.load8_u
              (local.get $l5))))
        (local.set $l5
          (i32.add
            (local.get $l5)
            (i32.const 1)))
        (br_if $L5
          (local.tee $l2
            (i32.add
              (local.get $l2)
              (i32.const -1))))))
    (local.get $p1))
  (func $greeting (type $t3) (result i32)
    (i32.const 1024))
  (func $fib (type $t4) (param $p0 i32) (result i64)
    (local $l1 i32) (local $l2 i64) (local $l3 i64) (local $l4 i64)
    (block $B0
      (br_if $B0
        (local.get $p0))
      (return
        (i64.const 0)))
    (local.set $l1
      (i32.and
        (local.get $p0)
        (i32.const 7)))
    (block $B1
      (block $B2
        (br_if $B2
          (i32.ge_u
            (local.get $p0)
            (i32.const 8)))
        (local.set $l2
          (i64.const 1))
        (local.set $l3
          (i64.const 0))
        (br $B1))
      (local.set $p0
        (i32.and
          (local.get $p0)
          (i32.const -8)))
      (local.set $l2
        (i64.const 1))
      (local.set $l3
        (i64.const 0))
      (loop $L3
        (local.set $l2
          (i64.add
            (local.tee $l3
              (i64.add
                (local.tee $l3
                  (i64.add
                    (local.tee $l2
                      (i64.add
                        (local.get $l2)
                        (local.tee $l3
                          (i64.add
                            (local.get $l3)
                            (local.get $l2)))))
                    (local.tee $l2
                      (i64.add
                        (local.get $l3)
                        (local.get $l2)))))
                (local.tee $l2
                  (i64.add
                    (local.get $l2)
                    (local.get $l3)))))
            (local.tee $l3
              (i64.add
                (local.get $l2)
                (local.get $l3)))))
        (br_if $L3
          (local.tee $p0
            (i32.add
              (local.get $p0)
              (i32.const -8))))))
    (block $B4
      (br_if $B4
        (i32.eqz
          (local.get $l1)))
      (local.set $l4
        (local.get $l3))
      (loop $L5
        (local.set $l2
          (i64.add
            (local.get $l4)
            (local.tee $l3
              (local.get $l2))))
        (local.set $l4
          (local.get $l3))
        (br_if $L5
          (local.tee $l1
            (i32.add
              (local.get $l1)
              (i32.const -1))))))
    (local.get $l3))
  (memory $memory 3)
  (global $__stack_pointer (mut i32) (i32.const 132128))
  (export "memory" (memory $memory))
  (export "malloc" (func $malloc))
  (export "free" (func $free))
  (export "shout" (func $shout))
  (export "count_vowels" (func $count_vowels))
  (export "sum_bytes" (func $sum_bytes))
  (export "greeting" (func $greeting))
  (export "fib" (func $fib))
  (data $.rodata (i32.const 1024) "hello from C\00"))
