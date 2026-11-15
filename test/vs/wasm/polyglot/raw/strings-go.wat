(module $main
  (type $t0 (func (param i32 i32 i32 i32) (result i32)))
  (type $t1 (func (param i32) (result i32)))
  (type $t2 (func))
  (type $t3 (func (param i32 i32 i32) (result i32)))
  (type $t4 (func (param i32 i32) (result i32)))
  (type $t5 (func (result i32)))
  (type $t6 (func (param i32 i32 i32 i32)))
  (type $t7 (func (param i32)))
  (type $t8 (func (param i32 i32)))
  (type $t9 (func (param i32) (result i64)))
  (func $__wasm_call_ctors (type $t2)
    (nop))
  (func $memcpy (type $t3) (param $p0 i32) (param $p1 i32) (param $p2 i32) (result i32)
    (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32)
    (loop $L0
      (local.set $l3
        (i32.add
          (local.get $p0)
          (local.get $l5)))
      (if $I1
        (i32.eqz
          (i32.or
            (i32.eqz
              (i32.and
                (local.tee $l4
                  (i32.add
                    (local.get $p1)
                    (local.get $l5)))
                (i32.const 3)))
            (i32.eq
              (local.get $p2)
              (local.get $l5))))
        (then
          (i32.store8
            (local.get $l3)
            (i32.load8_u
              (local.get $l4)))
          (local.set $l5
            (i32.add
              (local.get $l5)
              (i32.const 1)))
          (br $L0))))
    (local.set $l6
      (i32.sub
        (local.get $p2)
        (local.get $l5)))
    (block $B2
      (block $B3
        (if $I4
          (i32.eqz
            (local.tee $l7
              (i32.and
                (local.get $l3)
                (i32.const 3))))
          (then
            (loop $L5
              (local.set $l4
                (i32.add
                  (local.get $p1)
                  (local.get $l5)))
              (local.set $l3
                (i32.add
                  (local.get $p0)
                  (local.get $l5)))
              (if $I6
                (i32.eqz
                  (i32.lt_u
                    (local.get $l6)
                    (i32.const 16)))
                (then
                  (i32.store
                    (local.get $l3)
                    (i32.load
                      (local.get $l4)))
                  (i32.store
                    (i32.add
                      (local.get $l3)
                      (i32.const 4))
                    (i32.load
                      (i32.add
                        (local.get $l4)
                        (i32.const 4))))
                  (i64.store align=4
                    (i32.add
                      (local.get $l3)
                      (i32.const 8))
                    (i64.load align=4
                      (i32.add
                        (local.get $l4)
                        (i32.const 8))))
                  (local.set $l5
                    (i32.add
                      (local.get $l5)
                      (i32.const 16)))
                  (local.set $l6
                    (i32.sub
                      (local.get $l6)
                      (i32.const 16)))
                  (br $L5))))
            (if $I7
              (i32.ge_u
                (local.get $l6)
                (i32.const 8))
              (then
                (i32.store
                  (local.get $l3)
                  (i32.load
                    (local.get $l4)))
                (i32.store
                  (i32.add
                    (local.get $l3)
                    (i32.const 4))
                  (i32.load
                    (i32.add
                      (local.get $l4)
                      (i32.const 4))))
                (local.set $l4
                  (i32.add
                    (local.get $l4)
                    (i32.const 8)))
                (local.set $l3
                  (i32.add
                    (local.get $l3)
                    (i32.const 8)))))
            (if $I8
              (i32.and
                (local.get $l6)
                (i32.const 4))
              (then
                (i32.store
                  (local.get $l3)
                  (i32.load
                    (local.get $l4)))
                (local.set $l4
                  (i32.add
                    (local.get $l4)
                    (i32.const 4)))
                (local.set $l3
                  (i32.add
                    (local.get $l3)
                    (i32.const 4)))))
            (if $I9
              (i32.and
                (local.get $l6)
                (i32.const 2))
              (then
                (i32.store16 align=1
                  (local.get $l3)
                  (i32.load16_u align=1
                    (local.get $l4)))
                (local.set $l4
                  (i32.add
                    (local.get $l4)
                    (i32.const 2)))
                (local.set $l3
                  (i32.add
                    (local.get $l3)
                    (i32.const 2)))))
            (br_if $B3
              (i32.and
                (local.get $l6)
                (i32.const 1)))
            (br $B2)))
        (block $B10
          (br_if $B10
            (i32.lt_u
              (local.get $l6)
              (i32.const 32)))
          (local.set $l4
            (i32.load
              (local.get $l4)))
          (block $B11
            (block $B12
              (block $B13
                (block $B14
                  (block $B15
                    (block $B16
                      (br_table $B15 $B14 $B16
                        (i32.sub
                          (local.get $l7)
                          (i32.const 2))))
                    (i32.store8
                      (local.get $l3)
                      (local.get $l4))
                    (i32.store8
                      (i32.add
                        (local.get $l3)
                        (i32.const 2))
                      (i32.shr_u
                        (local.get $l4)
                        (i32.const 16)))
                    (i32.store8
                      (i32.add
                        (local.get $l3)
                        (i32.const 1))
                      (i32.shr_u
                        (local.get $l4)
                        (i32.const 8)))
                    (local.set $l6
                      (i32.sub
                        (i32.sub
                          (local.get $p2)
                          (local.get $l5))
                        (i32.const 3)))
                    (loop $L17
                      (local.set $l3
                        (i32.add
                          (local.get $p0)
                          (local.get $l5)))
                      (br_if $B13
                        (i32.lt_u
                          (local.get $l6)
                          (i32.const 17)))
                      (i32.store
                        (i32.add
                          (local.get $l3)
                          (i32.const 3))
                        (i32.or
                          (i32.shl
                            (local.tee $l7
                              (i32.load
                                (i32.add
                                  (local.tee $p2
                                    (i32.add
                                      (local.get $p1)
                                      (local.get $l5)))
                                  (i32.const 4))))
                            (i32.const 8))
                          (i32.shr_u
                            (local.get $l4)
                            (i32.const 24))))
                      (i32.store
                        (i32.add
                          (local.get $l3)
                          (i32.const 7))
                        (i32.or
                          (i32.shl
                            (local.tee $l4
                              (i32.load
                                (i32.add
                                  (local.get $p2)
                                  (i32.const 8))))
                            (i32.const 8))
                          (i32.shr_u
                            (local.get $l7)
                            (i32.const 24))))
                      (i32.store
                        (i32.add
                          (local.get $l3)
                          (i32.const 11))
                        (i32.or
                          (i32.shl
                            (local.tee $l7
                              (i32.load
                                (i32.add
                                  (local.get $p2)
                                  (i32.const 12))))
                            (i32.const 8))
                          (i32.shr_u
                            (local.get $l4)
                            (i32.const 24))))
                      (i32.store
                        (i32.add
                          (local.get $l3)
                          (i32.const 15))
                        (i32.or
                          (i32.shl
                            (local.tee $l4
                              (i32.load
                                (i32.add
                                  (local.get $p2)
                                  (i32.const 16))))
                            (i32.const 8))
                          (i32.shr_u
                            (local.get $l7)
                            (i32.const 24))))
                      (local.set $l5
                        (i32.add
                          (local.get $l5)
                          (i32.const 16)))
                      (local.set $l6
                        (i32.sub
                          (local.get $l6)
                          (i32.const 16)))
                      (br $L17))
                    (unreachable))
                  (i32.store8
                    (local.get $l3)
                    (local.get $l4))
                  (i32.store8
                    (i32.add
                      (local.get $l3)
                      (i32.const 1))
                    (i32.shr_u
                      (local.get $l4)
                      (i32.const 8)))
                  (local.set $l6
                    (i32.sub
                      (i32.sub
                        (local.get $p2)
                        (local.get $l5))
                      (i32.const 2)))
                  (loop $L18
                    (local.set $l3
                      (i32.add
                        (local.get $p0)
                        (local.get $l5)))
                    (br_if $B12
                      (i32.lt_u
                        (local.get $l6)
                        (i32.const 18)))
                    (i32.store
                      (i32.add
                        (local.get $l3)
                        (i32.const 2))
                      (i32.or
                        (i32.shl
                          (local.tee $l7
                            (i32.load
                              (i32.add
                                (local.tee $p2
                                  (i32.add
                                    (local.get $p1)
                                    (local.get $l5)))
                                (i32.const 4))))
                          (i32.const 16))
                        (i32.shr_u
                          (local.get $l4)
                          (i32.const 16))))
                    (i32.store
                      (i32.add
                        (local.get $l3)
                        (i32.const 6))
                      (i32.or
                        (i32.shl
                          (local.tee $l4
                            (i32.load
                              (i32.add
                                (local.get $p2)
                                (i32.const 8))))
                          (i32.const 16))
                        (i32.shr_u
                          (local.get $l7)
                          (i32.const 16))))
                    (i32.store
                      (i32.add
                        (local.get $l3)
                        (i32.const 10))
                      (i32.or
                        (i32.shl
                          (local.tee $l7
                            (i32.load
                              (i32.add
                                (local.get $p2)
                                (i32.const 12))))
                          (i32.const 16))
                        (i32.shr_u
                          (local.get $l4)
                          (i32.const 16))))
                    (i32.store
                      (i32.add
                        (local.get $l3)
                        (i32.const 14))
                      (i32.or
                        (i32.shl
                          (local.tee $l4
                            (i32.load
                              (i32.add
                                (local.get $p2)
                                (i32.const 16))))
                          (i32.const 16))
                        (i32.shr_u
                          (local.get $l7)
                          (i32.const 16))))
                    (local.set $l5
                      (i32.add
                        (local.get $l5)
                        (i32.const 16)))
                    (local.set $l6
                      (i32.sub
                        (local.get $l6)
                        (i32.const 16)))
                    (br $L18))
                  (unreachable))
                (i32.store8
                  (local.get $l3)
                  (local.get $l4))
                (local.set $l6
                  (i32.add
                    (i32.xor
                      (local.get $l5)
                      (i32.const -1))
                    (local.get $p2)))
                (loop $L19
                  (local.set $l3
                    (i32.add
                      (local.get $p0)
                      (local.get $l5)))
                  (br_if $B11
                    (i32.lt_u
                      (local.get $l6)
                      (i32.const 19)))
                  (i32.store
                    (i32.add
                      (local.get $l3)
                      (i32.const 1))
                    (i32.or
                      (i32.shl
                        (local.tee $l7
                          (i32.load
                            (i32.add
                              (local.tee $p2
                                (i32.add
                                  (local.get $p1)
                                  (local.get $l5)))
                              (i32.const 4))))
                        (i32.const 24))
                      (i32.shr_u
                        (local.get $l4)
                        (i32.const 8))))
                  (i32.store
                    (i32.add
                      (local.get $l3)
                      (i32.const 5))
                    (i32.or
                      (i32.shl
                        (local.tee $l4
                          (i32.load
                            (i32.add
                              (local.get $p2)
                              (i32.const 8))))
                        (i32.const 24))
                      (i32.shr_u
                        (local.get $l7)
                        (i32.const 8))))
                  (i32.store
                    (i32.add
                      (local.get $l3)
                      (i32.const 9))
                    (i32.or
                      (i32.shl
                        (local.tee $l7
                          (i32.load
                            (i32.add
                              (local.get $p2)
                              (i32.const 12))))
                        (i32.const 24))
                      (i32.shr_u
                        (local.get $l4)
                        (i32.const 8))))
                  (i32.store
                    (i32.add
                      (local.get $l3)
                      (i32.const 13))
                    (i32.or
                      (i32.shl
                        (local.tee $l4
                          (i32.load
                            (i32.add
                              (local.get $p2)
                              (i32.const 16))))
                        (i32.const 24))
                      (i32.shr_u
                        (local.get $l7)
                        (i32.const 8))))
                  (local.set $l5
                    (i32.add
                      (local.get $l5)
                      (i32.const 16)))
                  (local.set $l6
                    (i32.sub
                      (local.get $l6)
                      (i32.const 16)))
                  (br $L19))
                (unreachable))
              (local.set $l4
                (i32.add
                  (i32.add
                    (local.get $p1)
                    (local.get $l5))
                  (i32.const 3)))
              (local.set $l3
                (i32.add
                  (local.get $l3)
                  (i32.const 3)))
              (br $B10))
            (local.set $l4
              (i32.add
                (i32.add
                  (local.get $p1)
                  (local.get $l5))
                (i32.const 2)))
            (local.set $l3
              (i32.add
                (local.get $l3)
                (i32.const 2)))
            (br $B10))
          (local.set $l4
            (i32.add
              (i32.add
                (local.get $p1)
                (local.get $l5))
              (i32.const 1)))
          (local.set $l3
            (i32.add
              (local.get $l3)
              (i32.const 1))))
        (if $I20
          (i32.ge_u
            (local.get $l6)
            (i32.const 16))
          (then
            (i32.store8
              (local.get $l3)
              (i32.load8_u
                (local.get $l4)))
            (i32.store offset=1 align=1
              (local.get $l3)
              (i32.load offset=1 align=1
                (local.get $l4)))
            (i64.store offset=5 align=1
              (local.get $l3)
              (i64.load offset=5 align=1
                (local.get $l4)))
            (i32.store16 offset=13 align=1
              (local.get $l3)
              (i32.load16_u offset=13 align=1
                (local.get $l4)))
            (i32.store8 offset=15
              (local.get $l3)
              (i32.load8_u offset=15
                (local.get $l4)))
            (local.set $l4
              (i32.add
                (local.get $l4)
                (i32.const 16)))
            (local.set $l3
              (i32.add
                (local.get $l3)
                (i32.const 16)))))
        (if $I21
          (i32.and
            (local.get $l6)
            (i32.const 8))
          (then
            (i64.store align=1
              (local.get $l3)
              (i64.load align=1
                (local.get $l4)))
            (local.set $l4
              (i32.add
                (local.get $l4)
                (i32.const 8)))
            (local.set $l3
              (i32.add
                (local.get $l3)
                (i32.const 8)))))
        (if $I22
          (i32.and
            (local.get $l6)
            (i32.const 4))
          (then
            (i32.store align=1
              (local.get $l3)
              (i32.load align=1
                (local.get $l4)))
            (local.set $l4
              (i32.add
                (local.get $l4)
                (i32.const 4)))
            (local.set $l3
              (i32.add
                (local.get $l3)
                (i32.const 4)))))
        (if $I23
          (i32.and
            (local.get $l6)
            (i32.const 2))
          (then
            (i32.store16 align=1
              (local.get $l3)
              (i32.load16_u align=1
                (local.get $l4)))
            (local.set $l4
              (i32.add
                (local.get $l4)
                (i32.const 2)))
            (local.set $l3
              (i32.add
                (local.get $l3)
                (i32.const 2)))))
        (br_if $B2
          (i32.eqz
            (i32.and
              (local.get $l6)
              (i32.const 1)))))
      (i32.store8
        (local.get $l3)
        (i32.load8_u
          (local.get $l4))))
    (local.get $p0))
  (func $memset (type $t3) (param $p0 i32) (param $p1 i32) (param $p2 i32) (result i32)
    (local $l3 i32) (local $l4 i32) (local $l5 i64)
    (block $B0
      (br_if $B0
        (i32.eqz
          (local.get $p2)))
      (i32.store8
        (local.get $p0)
        (local.get $p1))
      (i32.store8
        (i32.sub
          (local.tee $l3
            (i32.add
              (local.get $p0)
              (local.get $p2)))
          (i32.const 1))
        (local.get $p1))
      (br_if $B0
        (i32.lt_u
          (local.get $p2)
          (i32.const 3)))
      (i32.store8 offset=2
        (local.get $p0)
        (local.get $p1))
      (i32.store8 offset=1
        (local.get $p0)
        (local.get $p1))
      (i32.store8
        (i32.sub
          (local.get $l3)
          (i32.const 3))
        (local.get $p1))
      (i32.store8
        (i32.sub
          (local.get $l3)
          (i32.const 2))
        (local.get $p1))
      (br_if $B0
        (i32.lt_u
          (local.get $p2)
          (i32.const 7)))
      (i32.store8 offset=3
        (local.get $p0)
        (local.get $p1))
      (i32.store8
        (i32.sub
          (local.get $l3)
          (i32.const 4))
        (local.get $p1))
      (br_if $B0
        (i32.lt_u
          (local.get $p2)
          (i32.const 9)))
      (i32.store
        (local.tee $l3
          (i32.add
            (local.get $p0)
            (local.tee $l4
              (i32.and
                (i32.sub
                  (i32.const 0)
                  (local.get $p0))
                (i32.const 3)))))
        (local.tee $p1
          (i32.mul
            (i32.and
              (local.get $p1)
              (i32.const 255))
            (i32.const 16843009))))
      (i32.store
        (i32.sub
          (local.tee $p2
            (i32.add
              (local.get $l3)
              (local.tee $l4
                (i32.and
                  (i32.sub
                    (local.get $p2)
                    (local.get $l4))
                  (i32.const -4)))))
          (i32.const 4))
        (local.get $p1))
      (br_if $B0
        (i32.lt_u
          (local.get $l4)
          (i32.const 9)))
      (i32.store offset=8
        (local.get $l3)
        (local.get $p1))
      (i32.store offset=4
        (local.get $l3)
        (local.get $p1))
      (i32.store
        (i32.sub
          (local.get $p2)
          (i32.const 8))
        (local.get $p1))
      (i32.store
        (i32.sub
          (local.get $p2)
          (i32.const 12))
        (local.get $p1))
      (br_if $B0
        (i32.lt_u
          (local.get $l4)
          (i32.const 25)))
      (i32.store offset=24
        (local.get $l3)
        (local.get $p1))
      (i32.store offset=20
        (local.get $l3)
        (local.get $p1))
      (i32.store offset=16
        (local.get $l3)
        (local.get $p1))
      (i32.store offset=12
        (local.get $l3)
        (local.get $p1))
      (i32.store
        (i32.sub
          (local.get $p2)
          (i32.const 16))
        (local.get $p1))
      (i32.store
        (i32.sub
          (local.get $p2)
          (i32.const 20))
        (local.get $p1))
      (i32.store
        (i32.sub
          (local.get $p2)
          (i32.const 24))
        (local.get $p1))
      (i32.store
        (i32.sub
          (local.get $p2)
          (i32.const 28))
        (local.get $p1))
      (local.set $l5
        (i64.mul
          (i64.extend_i32_u
            (local.get $p1))
          (i64.const 4294967297)))
      (local.set $p2
        (i32.sub
          (local.get $l4)
          (local.tee $p1
            (i32.or
              (i32.and
                (local.get $l3)
                (i32.const 4))
              (i32.const 24)))))
      (local.set $p1
        (i32.add
          (local.get $p1)
          (local.get $l3)))
      (loop $L1
        (br_if $B0
          (i32.lt_u
            (local.get $p2)
            (i32.const 32)))
        (i64.store offset=24
          (local.get $p1)
          (local.get $l5))
        (i64.store offset=16
          (local.get $p1)
          (local.get $l5))
        (i64.store offset=8
          (local.get $p1)
          (local.get $l5))
        (i64.store
          (local.get $p1)
          (local.get $l5))
        (local.set $p1
          (i32.add
            (local.get $p1)
            (i32.const 32)))
        (local.set $p2
          (i32.sub
            (local.get $p2)
            (i32.const 32)))
        (br $L1))
      (unreachable))
    (local.get $p0))
  (func $_initialize (type $t2)
    (local $l0 i32)
    (local.set $l0
      (memory.size))
    (i32.store
      (i32.const 65588)
      (i32.const 65760))
    (i32.store
      (i32.const 65536)
      (i32.const 1))
    (i32.store
      (i32.const 65584)
      (i32.shl
        (local.get $l0)
        (i32.const 16)))
    (i32.store
      (i32.const 65584)
      (i32.shl
        (memory.size)
        (i32.const 16)))
    (call $__wasm_call_ctors))
  (func $runtime.alloc (type $t1) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32)
    (i64.store
      (i32.const 65600)
      (i64.add
        (i64.load
          (i32.const 65600))
        (i64.const 1)))
    (i32.store
      (i32.const 65588)
      (local.tee $p0
        (i32.add
          (local.tee $l2
            (i32.load
              (i32.const 65588)))
          (local.tee $l1
            (i32.and
              (i32.add
                (local.get $p0)
                (i32.const 15))
              (i32.const -16))))))
    (i64.store
      (i32.const 65592)
      (i64.add
        (i64.load
          (i32.const 65592))
        (i64.extend_i32_u
          (local.get $l1))))
    (local.set $l1
      (i32.load
        (i32.const 65584)))
    (block $B0
      (loop $L1
        (br_if $B0
          (i32.lt_u
            (local.get $p0)
            (local.get $l1)))
        (if $I2
          (i32.ne
            (memory.grow
              (memory.size))
            (i32.const -1))
          (then
            (i32.store
              (i32.const 65584)
              (local.tee $l1
                (i32.shl
                  (memory.size)
                  (i32.const 16))))
            (local.set $p0
              (i32.load
                (i32.const 65588)))
            (br $L1))))
      (unreachable))
    (local.get $l2))
  (func $runtime.fastrand (type $t5) (result i32)
    (local $l0 i32)
    (i32.store
      (i32.const 65536)
      (local.tee $l0
        (i32.xor
          (i32.shl
            (local.tee $l0
              (i32.xor
                (i32.shr_u
                  (local.tee $l0
                    (i32.xor
                      (i32.shl
                        (local.tee $l0
                          (i32.load
                            (i32.const 65536)))
                        (i32.const 7))
                      (local.get $l0)))
                  (i32.const 1))
                (local.get $l0)))
            (i32.const 9))
          (local.get $l0))))
    (local.get $l0))
  (func $runtime.hash32 (type $t0) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32) (result i32)
    (local.set $p2
      (i32.mul
        (local.get $p2)
        (i32.const -2128831035)))
    (loop $L0
      (if $I1
        (local.get $p1)
        (then
          (local.set $p1
            (i32.sub
              (local.get $p1)
              (i32.const 1)))
          (local.set $p2
            (i32.mul
              (i32.xor
                (local.get $p2)
                (i32.load8_u
                  (local.get $p0)))
              (i32.const 16777619)))
          (local.set $p0
            (i32.add
              (local.get $p0)
              (i32.const 1)))
          (br $L0))))
    (local.get $p2))
  (func $runtime.memequal (type $t0) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32) (result i32)
    (local $l4 i32) (local $l5 i32) (local $l6 i32)
    (i32.ge_u
      (local.tee $l4
        (block $B0 (result i32)
          (loop $L1
            (drop
              (br_if $B0
                (local.get $p2)
                (i32.eq
                  (local.get $p2)
                  (local.get $l4))))
            (local.set $l5
              (i32.add
                (local.get $p1)
                (local.get $l4)))
            (local.set $l6
              (i32.add
                (local.get $p0)
                (local.get $l4)))
            (local.set $l4
              (i32.add
                (local.get $l4)
                (i32.const 1)))
            (br_if $L1
              (i32.eq
                (i32.load8_u
                  (local.get $l6))
                (i32.load8_u
                  (local.get $l5)))))
          (i32.sub
            (local.get $l4)
            (i32.const 1))))
      (local.get $p2)))
  (func $runtime.hashmapBucketAddrForHash (type $t4) (param $p0 i32) (param $p1 i32) (result i32)
    (if $I0
      (local.get $p0)
      (then
        (return
          (i32.add
            (i32.load
              (local.get $p0))
            (i32.mul
              (i32.add
                (i32.shl
                  (i32.add
                    (i32.load offset=16
                      (local.get $p0))
                    (i32.load offset=12
                      (local.get $p0)))
                  (i32.const 3))
                (i32.const 12))
              (i32.and
                (select
                  (i32.const -1)
                  (i32.xor
                    (i32.shl
                      (i32.const -1)
                      (local.tee $p0
                        (i32.load8_u offset=20
                          (local.get $p0))))
                    (i32.const -1))
                  (i32.gt_u
                    (local.get $p0)
                    (i32.const 31)))
                (local.get $p1)))))))
    (unreachable))
  (func $runtime.hashmapSet (type $t6) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32)
    (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32) (local $l9 i32) (local $l10 i32) (local $l11 i32) (local $l12 i32) (local $l13 i32) (local $l14 i32) (local $l15 i32) (local $l16 i32) (local $l17 i32) (local $l18 i32) (local $l19 i32) (local $l20 i32) (local $l21 i32) (local $l22 i32) (local $l23 i32)
    (block $B0
      (br_if $B0
        (i32.eqz
          (local.get $p0)))
      (block $B1
        (br_if $B1
          (i32.gt_u
            (local.tee $l4
              (i32.load8_u offset=20
                (local.get $p0)))
            (i32.const 29)))
        (br_if $B1
          (i32.le_u
            (i32.load offset=8
              (local.get $p0))
            (i32.shl
              (i32.const 6)
              (local.get $l4))))
        (i32.store offset=8
          (local.tee $l6
            (call $memcpy
              (call $runtime.alloc
                (i32.const 40))
              (local.get $p0)
              (i32.const 40)))
          (i32.const 0))
        (local.set $p3
          (call $runtime.fastrand))
        (i32.store8 offset=20
          (local.get $l6)
          (local.tee $l4
            (i32.add
              (local.get $l4)
              (i32.const 1))))
        (i32.store offset=4
          (local.get $l6)
          (local.get $p3))
        (i32.store
          (local.get $l6)
          (call $runtime.alloc
            (i32.shl
              (i32.add
                (i32.shl
                  (i32.add
                    (i32.load offset=16
                      (local.get $p0))
                    (i32.load offset=12
                      (local.get $p0)))
                  (i32.const 3))
                (i32.const 12))
              (local.get $l4))))
        (local.set $l23
          (call $runtime.alloc
            (i32.load offset=12
              (local.get $p0))))
        (local.set $l14
          (call $runtime.alloc
            (i32.load offset=16
              (local.get $p0))))
        (loop $L2
          (if $I3
            (i32.eqz
              (local.get $l9))
            (then
              (local.set $p3
                (i32.load8_u offset=20
                  (local.get $p0)))
              (local.set $l9
                (i32.load
                  (local.get $p0)))
              (local.set $l4
                (call $runtime.fastrand))
              (local.set $l7
                (call $runtime.fastrand))
              (local.set $l8
                (i32.add
                  (local.get $l9)
                  (i32.mul
                    (local.tee $l18
                      (i32.and
                        (local.get $l4)
                        (i32.sub
                          (local.tee $l22
                            (select
                              (i32.shl
                                (i32.const 1)
                                (local.get $p3))
                              (i32.const 0)
                              (i32.le_u
                                (local.get $p3)
                                (i32.const 31))))
                          (i32.const 1))))
                    (i32.add
                      (i32.shl
                        (i32.add
                          (i32.load offset=16
                            (local.get $p0))
                          (i32.load offset=12
                            (local.get $p0)))
                        (i32.const 3))
                      (i32.const 12)))))
              (local.set $l15
                (local.get $l18))
              (local.set $l5
                (local.tee $l21
                  (i32.and
                    (local.get $l7)
                    (i32.const 7))))))
          (local.set $l19
            (local.get $l17))
          (block $B4
            (loop $L5
              (local.set $l20
                (i32.and
                  (local.get $l19)
                  (i32.eq
                    (local.get $l15)
                    (local.get $l18))))
              (loop $L6
                (if $I7
                  (i32.eqz
                    (i32.and
                      (local.get $l20)
                      (i32.eq
                        (local.tee $p3
                          (i32.and
                            (local.get $l5)
                            (i32.const 255)))
                        (local.get $l21))))
                  (then
                    (if $I8
                      (i32.ge_u
                        (local.get $p3)
                        (i32.const 8))
                      (then
                        (br_if $B0
                          (i32.eqz
                            (local.get $l8)))
                        (local.set $l8
                          (i32.load offset=8
                            (local.get $l8)))
                        (local.set $l5
                          (i32.const 0))))
                    (if $I9
                      (i32.eqz
                        (local.get $l8))
                      (then
                        (local.set $l8
                          (i32.add
                            (local.get $l9)
                            (i32.mul
                              (local.tee $l15
                                (select
                                  (i32.const 0)
                                  (local.tee $p3
                                    (i32.add
                                      (local.get $l15)
                                      (i32.const 1)))
                                  (local.tee $p3
                                    (i32.ge_u
                                      (local.get $p3)
                                      (local.get $l22)))))
                              (i32.add
                                (i32.shl
                                  (i32.add
                                    (i32.load offset=16
                                      (local.get $p0))
                                    (i32.load offset=12
                                      (local.get $p0)))
                                  (i32.const 3))
                                (i32.const 12)))))
                        (local.set $l19
                          (i32.or
                            (local.get $p3)
                            (local.get $l19)))
                        (local.set $l17
                          (i32.or
                            (local.get $p3)
                            (local.get $l17)))
                        (br $L5)))
                    (if $I10
                      (i32.eqz
                        (i32.load8_u
                          (i32.add
                            (local.get $l8)
                            (local.tee $l4
                              (i32.and
                                (local.get $l5)
                                (i32.const 255))))))
                      (then
                        (local.set $l5
                          (i32.add
                            (local.get $l5)
                            (i32.const 1)))
                        (br $L6)))
                    (local.set $l10
                      (call $memcpy
                        (local.get $l23)
                        (i32.add
                          (i32.add
                            (local.get $l8)
                            (i32.mul
                              (local.tee $p3
                                (i32.load offset=12
                                  (local.get $p0)))
                              (local.get $l4)))
                          (i32.const 12))
                        (local.get $p3)))
                    (if $I11
                      (i32.eq
                        (i32.load
                          (local.get $p0))
                        (local.get $l9))
                      (then
                        (drop
                          (call $memcpy
                            (local.get $l14)
                            (i32.add
                              (i32.add
                                (i32.add
                                  (local.get $l8)
                                  (i32.shl
                                    (local.get $p3)
                                    (i32.const 3)))
                                (i32.mul
                                  (local.tee $p3
                                    (i32.load offset=16
                                      (local.get $p0)))
                                  (local.get $l4)))
                              (i32.const 12))
                            (local.get $p3)))
                        (local.set $l5
                          (i32.add
                            (local.get $l5)
                            (i32.const 1)))
                        (br $B4)))
                    (br_if $B0
                      (i32.eqz
                        (local.tee $l4
                          (i32.load offset=36
                            (local.get $p0)))))
                    (local.set $l5
                      (i32.add
                        (local.get $l5)
                        (i32.const 1)))
                    (local.set $l7
                      (select
                        (i32.const 1)
                        (i32.shr_u
                          (local.tee $p3
                            (call_indirect $T0 (type $t0)
                              (local.get $l10)
                              (local.get $p3)
                              (i32.load offset=4
                                (local.get $p0))
                              (i32.load offset=32
                                (local.get $p0))
                              (local.get $l4)))
                          (i32.const 24))
                        (i32.lt_u
                          (local.get $p3)
                          (i32.const 16777216))))
                    (local.set $l4
                      (call $runtime.hashmapBucketAddrForHash
                        (local.get $p0)
                        (local.get $p3)))
                    (loop $L12
                      (if $I13
                        (local.get $l4)
                        (then
                          (local.set $l11
                            (i32.add
                              (local.get $l4)
                              (i32.const 12)))
                          (local.set $p3
                            (i32.const 0))
                          (loop $L14
                            (if $I15
                              (i32.ne
                                (local.get $p3)
                                (i32.const 8))
                              (then
                                (block $B16
                                  (br_if $B16
                                    (i32.ne
                                      (i32.load8_u
                                        (i32.add
                                          (local.get $p3)
                                          (local.get $l4)))
                                      (local.get $l7)))
                                  (br_if $B0
                                    (i32.eqz
                                      (local.tee $l16
                                        (i32.load offset=28
                                          (local.get $p0)))))
                                  (local.set $l12
                                    (i32.load offset=16
                                      (local.get $p0)))
                                  (br_if $B16
                                    (i32.eqz
                                      (i32.and
                                        (call_indirect $T0 (type $t0)
                                          (local.get $l10)
                                          (i32.add
                                            (local.get $l11)
                                            (i32.mul
                                              (local.tee $l13
                                                (i32.load offset=12
                                                  (local.get $p0)))
                                              (local.get $p3)))
                                          (local.get $l13)
                                          (i32.load offset=24
                                            (local.get $p0))
                                          (local.get $l16))
                                        (i32.const 1))))
                                  (drop
                                    (call $memcpy
                                      (local.get $l14)
                                      (i32.add
                                        (i32.add
                                          (i32.add
                                            (local.get $l4)
                                            (i32.shl
                                              (local.get $l13)
                                              (i32.const 3)))
                                          (i32.mul
                                            (local.get $p3)
                                            (local.get $l12)))
                                        (i32.const 12))
                                      (i32.load offset=16
                                        (local.get $p0))))
                                  (br $B4))
                                (local.set $p3
                                  (i32.add
                                    (local.get $p3)
                                    (i32.const 1)))
                                (br $L14))))
                          (local.set $l4
                            (i32.load offset=8
                              (local.get $l4)))
                          (br $L12))))
                    (drop
                      (call $memset
                        (local.get $l14)
                        (i32.const 0)
                        (i32.load offset=16
                          (local.get $p0))))
                    (br $L6)))))
            (br_if $B0
              (i32.eqz
                (local.tee $l4
                  (i32.load offset=36
                    (local.tee $p3
                      (call $memcpy
                        (local.get $p0)
                        (local.get $l6)
                        (i32.const 40)))))))
            (local.set $p3
              (call_indirect $T0 (type $t0)
                (local.get $p1)
                (i32.load offset=12
                  (local.get $p3))
                (i32.load offset=4
                  (local.get $p3))
                (i32.load offset=32
                  (local.get $p3))
                (local.get $l4)))
            (br $B1))
          (br_if $B0
            (i32.eqz
              (local.tee $p3
                (i32.load offset=36
                  (local.get $l6)))))
          (call $runtime.hashmapSet
            (local.get $l6)
            (local.get $l10)
            (local.get $l14)
            (call_indirect $T0 (type $t0)
              (local.get $l10)
              (i32.load offset=12
                (local.get $l6))
              (i32.load offset=4
                (local.get $l6))
              (i32.load offset=32
                (local.get $l6))
              (local.get $p3)))
          (br $L2))
        (unreachable))
      (local.set $l9
        (select
          (i32.const 1)
          (i32.shr_u
            (local.get $p3)
            (i32.const 24))
          (i32.lt_u
            (local.get $p3)
            (i32.const 16777216))))
      (local.set $l7
        (i32.const 0))
      (local.set $p3
        (call $runtime.hashmapBucketAddrForHash
          (local.get $p0)
          (local.get $p3)))
      (local.set $l4
        (i32.const 0))
      (local.set $l12
        (i32.const 0))
      (local.set $l11
        (i32.const 0))
      (loop $L17
        (if $I18
          (local.tee $l6
            (local.get $p3))
          (then
            (local.set $l16
              (i32.add
                (local.get $p3)
                (i32.const 12)))
            (local.set $p3
              (i32.const 0))
            (loop $L19
              (if $I20
                (i32.ne
                  (local.get $p3)
                  (i32.const 8))
                (then
                  (local.set $l13
                    (i32.add
                      (local.get $l16)
                      (i32.mul
                        (local.tee $l7
                          (i32.load offset=12
                            (local.get $p0)))
                        (local.get $p3))))
                  (local.set $l10
                    (i32.add
                      (i32.add
                        (local.get $l16)
                        (i32.shl
                          (local.get $l7)
                          (i32.const 3)))
                      (i32.mul
                        (i32.load offset=16
                          (local.get $p0))
                        (local.get $p3))))
                  (block $B21
                    (br_if $B21
                      (i32.ne
                        (local.tee $l8
                          (i32.load8_u
                            (local.tee $l5
                              (i32.add
                                (local.get $p3)
                                (local.get $l6)))))
                        (local.get $l9)))
                    (br_if $B0
                      (i32.eqz
                        (local.tee $l20
                          (i32.load offset=28
                            (local.get $p0)))))
                    (br_if $B21
                      (i32.eqz
                        (i32.and
                          (call_indirect $T0 (type $t0)
                            (local.get $p1)
                            (local.get $l13)
                            (local.get $l7)
                            (i32.load offset=24
                              (local.get $p0))
                            (local.get $l20))
                          (i32.const 1))))
                    (drop
                      (call $memcpy
                        (local.get $l10)
                        (local.get $p2)
                        (i32.load offset=16
                          (local.get $p0))))
                    (return))
                  (local.set $l11
                    (select
                      (local.get $l11)
                      (local.get $l5)
                      (local.tee $l7
                        (i32.or
                          (local.get $l4)
                          (local.get $l8)))))
                  (local.set $l4
                    (select
                      (local.get $l4)
                      (local.get $l13)
                      (local.get $l7)))
                  (local.set $l12
                    (select
                      (local.get $l12)
                      (local.get $l10)
                      (local.get $l7)))
                  (local.set $p3
                    (i32.add
                      (local.get $p3)
                      (i32.const 1)))
                  (br $L19))))
            (local.set $p3
              (i32.load offset=8
                (local.get $l6)))
            (local.set $l7
              (local.get $l6))
            (br $L17))))
      (if $I22
        (i32.eqz
          (local.get $l4))
        (then
          (local.set $p3
            (call $runtime.alloc
              (i32.add
                (i32.shl
                  (i32.add
                    (i32.load offset=16
                      (local.get $p0))
                    (i32.load offset=12
                      (local.get $p0)))
                  (i32.const 3))
                (i32.const 12))))
          (i32.store offset=8
            (local.get $p0)
            (i32.add
              (i32.load offset=8
                (local.get $p0))
              (i32.const 1)))
          (drop
            (call $memcpy
              (i32.add
                (call $memcpy
                  (i32.add
                    (local.get $p3)
                    (i32.const 12))
                  (local.get $p1)
                  (local.tee $l4
                    (i32.load offset=12
                      (local.get $p0))))
                (i32.shl
                  (local.get $l4)
                  (i32.const 3)))
              (local.get $p2)
              (i32.load offset=16
                (local.get $p0))))
          (i32.store8
            (local.get $p3)
            (local.get $l9))
          (br_if $B0
            (i32.eqz
              (local.get $l7)))
          (i32.store offset=8
            (local.get $l7)
            (local.get $p3))
          (return)))
      (i32.store offset=8
        (local.get $p0)
        (i32.add
          (i32.load offset=8
            (local.get $p0))
          (i32.const 1)))
      (drop
        (call $memcpy
          (local.get $l4)
          (local.get $p1)
          (i32.load offset=12
            (local.get $p0))))
      (drop
        (call $memcpy
          (local.get $l12)
          (local.get $p2)
          (i32.load offset=16
            (local.get $p0))))
      (br_if $B0
        (i32.eqz
          (local.get $l11)))
      (i32.store8
        (local.get $l11)
        (local.get $l9))
      (return))
    (unreachable))
  (func $alloc (type $t1) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32)
    (global.set $__stack_pointer
      (local.tee $l1
        (i32.sub
          (global.get $__stack_pointer)
          (i32.const 16))))
    (block $B0
      (br_if $B0
        (i32.lt_s
          (local.tee $p0
            (i32.add
              (local.get $p0)
              (i32.const 1)))
          (i32.const 0)))
      (local.set $l2
        (call $runtime.alloc
          (local.get $p0)))
      (br_if $B0
        (i32.eqz
          (local.get $p0)))
      (i32.store offset=8
        (local.get $l1)
        (local.get $p0))
      (i32.store offset=4
        (local.get $l1)
        (local.get $p0))
      (i32.store
        (local.get $l1)
        (local.get $l2))
      (i32.store offset=12
        (local.get $l1)
        (local.get $l2))
      (call $runtime.hashmapSet
        (i32.const 65540)
        (i32.add
          (local.get $l1)
          (i32.const 12))
        (local.get $l1)
        (call $runtime.hash32
          (i32.add
            (local.get $l1)
            (i32.const 12))
          (i32.load
            (i32.const 65552))
          (i32.load
            (i32.const 65544))
          (local.get $l1)))
      (global.set $__stack_pointer
        (i32.add
          (local.get $l1)
          (i32.const 16)))
      (return
        (local.get $l2)))
    (unreachable))
  (func $dealloc (type $t7) (param $p0 i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32)
    (global.set $__stack_pointer
      (local.tee $l2
        (i32.sub
          (global.get $__stack_pointer)
          (i32.const 16))))
    (i32.store offset=12
      (local.get $l2)
      (local.get $p0))
    (local.set $l3
      (select
        (i32.const 1)
        (i32.shr_u
          (local.tee $p0
            (call $runtime.hash32
              (i32.add
                (local.get $l2)
                (i32.const 12))
              (i32.load
                (i32.const 65552))
              (i32.load
                (i32.const 65544))
              (local.get $p0)))
          (i32.const 24))
        (i32.lt_u
          (local.get $p0)
          (i32.const 16777216))))
    (local.set $l1
      (call $runtime.hashmapBucketAddrForHash
        (i32.const 65540)
        (local.get $p0)))
    (block $B0
      (loop $L1
        (br_if $B0
          (i32.eqz
            (local.get $l1)))
        (local.set $l4
          (i32.add
            (local.get $l1)
            (i32.const 12)))
        (local.set $p0
          (i32.const 0))
        (block $B2
          (loop $L3
            (if $I4
              (i32.ne
                (local.get $p0)
                (i32.const 8))
              (then
                (block $B5
                  (br_if $B5
                    (i32.ne
                      (i32.load8_u
                        (local.tee $l5
                          (i32.add
                            (local.get $p0)
                            (local.get $l1))))
                      (local.get $l3)))
                  (br_if $B2
                    (i32.eqz
                      (local.tee $l6
                        (i32.load
                          (i32.const 65568)))))
                  (br_if $B5
                    (i32.eqz
                      (i32.and
                        (call_indirect $T0 (type $t0)
                          (i32.add
                            (local.get $l2)
                            (i32.const 12))
                          (local.tee $l8
                            (i32.add
                              (local.get $l4)
                              (i32.mul
                                (local.tee $l7
                                  (i32.load
                                    (i32.const 65552)))
                                (local.get $p0))))
                          (local.get $l7)
                          (i32.load
                            (i32.const 65564))
                          (local.get $l6))
                        (i32.const 1))))
                  (i32.store8
                    (local.get $l5)
                    (i32.const 0))
                  (drop
                    (call $memset
                      (local.get $l8)
                      (i32.const 0)
                      (i32.load
                        (i32.const 65552))))
                  (drop
                    (call $memset
                      (i32.add
                        (i32.add
                          (i32.add
                            (local.get $l1)
                            (i32.shl
                              (i32.load
                                (i32.const 65552))
                              (i32.const 3)))
                          (i32.mul
                            (local.tee $l1
                              (i32.load
                                (i32.const 65556)))
                            (local.get $p0)))
                        (i32.const 12))
                      (i32.const 0)
                      (local.get $l1)))
                  (i32.store
                    (i32.const 65548)
                    (i32.sub
                      (i32.load
                        (i32.const 65548))
                      (i32.const 1)))
                  (br $B0))
                (local.set $p0
                  (i32.add
                    (local.get $p0)
                    (i32.const 1)))
                (br $L3))))
          (local.set $l1
            (i32.load offset=8
              (local.get $l1)))
          (br $L1)))
      (unreachable))
    (global.set $__stack_pointer
      (i32.add
        (local.get $l2)
        (i32.const 16))))
  (func $shout (type $t1) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32)
    (global.set $__stack_pointer
      (local.tee $l2
        (i32.sub
          (global.get $__stack_pointer)
          (i32.const 16))))
    (call $main.cstr
      (i32.add
        (local.get $l2)
        (i32.const 8))
      (local.get $p0))
    (local.set $p0
      (i32.const 0))
    (local.set $l5
      (i32.load offset=8
        (local.get $l2)))
    (local.set $l3
      (call $alloc
        (local.tee $l1
          (i32.load offset=12
            (local.get $l2)))))
    (block $B0
      (br_if $B0
        (i32.lt_s
          (i32.add
            (local.get $l1)
            (i32.const 1))
          (i32.const 0)))
      (local.set $l6
        (select
          (local.get $l1)
          (i32.const 0)
          (i32.gt_s
            (local.get $l1)
            (i32.const 0))))
      (loop $L1
        (if $I2
          (i32.ne
            (local.get $p0)
            (local.get $l6))
          (then
            (br_if $B0
              (i32.eq
                (local.get $p0)
                (local.get $l1)))
            (i32.store8
              (i32.add
                (local.get $p0)
                (local.get $l3))
              (select
                (i32.sub
                  (local.tee $l4
                    (i32.load8_u
                      (i32.add
                        (local.get $p0)
                        (local.get $l5))))
                  (i32.const 32))
                (local.get $l4)
                (i32.lt_u
                  (i32.and
                    (i32.sub
                      (local.get $l4)
                      (i32.const 97))
                    (i32.const 255))
                  (i32.const 26))))
            (local.set $p0
              (i32.add
                (local.get $p0)
                (i32.const 1)))
            (br $L1))))
      (i32.store8
        (i32.add
          (local.get $l1)
          (local.get $l3))
        (i32.const 0))
      (global.set $__stack_pointer
        (i32.add
          (local.get $l2)
          (i32.const 16)))
      (return
        (local.get $l3)))
    (unreachable))
  (func $main.cstr (type $t8) (param $p0 i32) (param $p1 i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32)
    (loop $L0
      (local.set $l3
        (i32.add
          (local.get $p1)
          (local.get $l2)))
      (local.set $l2
        (local.tee $l4
          (i32.add
            (local.get $l2)
            (i32.const 1))))
      (br_if $L0
        (i32.load8_u
          (local.get $l3))))
    (if $I1
      (i32.ge_s
        (local.tee $l2
          (i32.sub
            (local.get $l4)
            (i32.const 1)))
        (i32.const 0))
      (then
        (i32.store offset=4
          (local.get $p0)
          (local.get $l2))
        (i32.store
          (local.get $p0)
          (local.get $p1))
        (return)))
    (unreachable))
  (func $count_vowels (type $t1) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32)
    (global.set $__stack_pointer
      (local.tee $l2
        (i32.sub
          (global.get $__stack_pointer)
          (i32.const 16))))
    (call $main.cstr
      (i32.add
        (local.get $l2)
        (i32.const 8))
      (local.get $p0))
    (local.set $l6
      (i32.add
        (i32.load offset=8
          (local.get $l2))
        (i32.const 1)))
    (local.set $p0
      (i32.const -1))
    (local.set $l4
      (i32.load offset=12
        (local.get $l2)))
    (block $B0
      (loop $L1
        (if $I2
          (i32.gt_s
            (local.get $l4)
            (local.tee $l5
              (i32.add
                (local.get $p0)
                (i32.const 1))))
          (then
            (br_if $B0
              (i32.le_u
                (local.get $l4)
                (local.get $l5)))
            (local.set $l1
              (i32.add
                (local.get $p0)
                (local.get $l6)))
            (local.set $p0
              (local.get $l5))
            (br_if $L1
              (i32.or
                (i32.gt_u
                  (local.tee $l1
                    (i32.and
                      (i32.or
                        (i32.shl
                          (local.tee $l1
                            (i32.sub
                              (i32.load8_u
                                (local.get $l1))
                              (i32.const 97)))
                          (i32.const 7))
                        (i32.shr_u
                          (i32.and
                            (local.get $l1)
                            (i32.const 254))
                          (i32.const 1)))
                      (i32.const 255)))
                  (i32.const 10))
                (i32.eqz
                  (i32.and
                    (i32.shl
                      (i32.const 1)
                      (local.get $l1))
                    (i32.const 1173)))))
            (local.set $l3
              (i32.add
                (local.get $l3)
                (i32.const 1)))
            (br $L1))))
      (global.set $__stack_pointer
        (i32.add
          (local.get $l2)
          (i32.const 16)))
      (return
        (local.get $l3)))
    (unreachable))
  (func $sum_bytes (type $t4) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32)
    (if $I0
      (i32.eqz
        (i32.or
          (i32.and
            (i32.eqz
              (local.get $p0))
            (i32.ne
              (local.get $p1)
              (i32.const 0)))
          (i32.lt_s
            (local.get $p1)
            (i32.const 0))))
      (then
        (loop $L1
          (if $I2
            (local.get $p1)
            (then
              (local.set $p1
                (i32.sub
                  (local.get $p1)
                  (i32.const 1)))
              (local.set $l2
                (i32.add
                  (local.get $l2)
                  (i32.load8_u
                    (local.get $p0))))
              (local.set $p0
                (i32.add
                  (local.get $p0)
                  (i32.const 1)))
              (br $L1))))
        (return
          (local.get $l2))))
    (unreachable))
  (func $fib (type $t9) (param $p0 i32) (result i64)
    (local $l1 i64) (local $l2 i64) (local $l3 i64)
    (local.set $l1
      (i64.const 1))
    (loop $L0
      (if $I1
        (local.get $p0)
        (then
          (local.set $p0
            (i32.sub
              (local.get $p0)
              (i32.const 1)))
          (local.set $l3
            (i64.add
              (local.get $l1)
              (local.get $l2)))
          (local.set $l2
            (local.get $l1))
          (local.set $l1
            (local.get $l3))
          (br $L0))))
    (local.get $l2))
  (table $T0 3 3 funcref)
  (memory $memory 2)
  (global $__stack_pointer (mut i32) (i32.const 65536))
  (export "memory" (memory $memory))
  (export "_initialize" (func $_initialize))
  (export "alloc" (func $alloc))
  (export "dealloc" (func $dealloc))
  (export "shout" (func $shout))
  (export "count_vowels" (func $count_vowels))
  (export "sum_bytes" (func $sum_bytes))
  (export "fib" (func $fib))
  (elem $e0 (i32.const 1) func $runtime.memequal $runtime.hash32)
  (data $.data (i32.const 65536) "\c1\82\01\00H\00\01\00\c1\82\01\00\00\00\00\00\04\00\00\00\0c")
  (data $.data.1 (i32.const 65568) "\01\00\00\00\00\00\00\00\02"))
