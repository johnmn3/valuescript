(module
  (type $t0 (func (param i32 i32 i32) (result i32)))
  (type $t1 (func (param i32 i32) (result i32)))
  (type $t2 (func (param i32 i32)))
  (type $t3 (func (param i32)))
  (type $t4 (func (param i32 i32 i32 i32 i32) (result i32)))
  (type $t5 (func (param i32) (result i32)))
  (type $t6 (func))
  (type $t7 (func (param i32) (result i64)))
  (type $t8 (func (param i32 i32 i32 i32)))
  (type $t9 (func (param i32 i32 i32)))
  (type $t10 (func (param i32 i32 i32 i32) (result i32)))
  (func $f0 (type $t3) (param $p0 i32)
    (local $l1 i32)
    (block $B0
      (br_if $B0
        (i32.eqz
          (local.tee $l1
            (i32.load
              (local.get $p0)))))
      (call $f1
        (i32.load offset=4
          (local.get $p0))
        (local.get $l1))))
  (func $f1 (type $t2) (param $p0 i32) (param $p1 i32)
    (local $l2 i32) (local $l3 i32)
    (block $B0
      (block $B1
        (br_if $B1
          (i32.lt_u
            (local.tee $l3
              (i32.and
                (local.tee $l2
                  (i32.load
                    (i32.add
                      (local.get $p0)
                      (i32.const -4))))
                (i32.const -8)))
            (i32.add
              (select
                (i32.const 4)
                (i32.const 8)
                (local.tee $l2
                  (i32.and
                    (local.get $l2)
                    (i32.const 3))))
              (local.get $p1))))
        (block $B2
          (br_if $B2
            (i32.eqz
              (local.get $l2)))
          (br_if $B0
            (i32.gt_u
              (local.get $l3)
              (i32.add
                (local.get $p1)
                (i32.const 39)))))
        (call $f18
          (local.get $p0))
        (return))
      (call $f19
        (i32.const 1049328)
        (i32.const 1049376))
      (unreachable))
    (call $f19
      (i32.const 1049392)
      (i32.const 1049440))
    (unreachable))
  (func $f2 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32) (local $l9 i32)
    (global.set $g0
      (local.tee $l2
        (i32.sub
          (global.get $g0)
          (i32.const 32))))
    (local.set $l3
      (i32.load offset=8
        (local.get $p0)))
    (local.set $l4
      (i32.load offset=4
        (local.get $p0)))
    (local.set $l5
      (i32.const 1))
    (local.set $p0
      (call_indirect $T0 (type $t0)
        (i32.load
          (local.get $p1))
        (i32.const 1049192)
        (i32.const 1)
        (i32.load offset=12
          (i32.load offset=4
            (local.get $p1)))))
    (block $B0
      (br_if $B0
        (i32.eqz
          (local.get $l3)))
      (local.set $l6
        (i32.const 0))
      (loop $L1
        (local.set $l7
          (local.get $l6))
        (local.set $l6
          (i32.const 1))
        (local.set $l8
          (i32.and
            (local.get $p0)
            (i32.const 1)))
        (local.set $p0
          (i32.const 1))
        (block $B2
          (br_if $B2
            (local.get $l8))
          (block $B3
            (block $B4
              (br_if $B4
                (i32.and
                  (i32.load8_u offset=10
                    (local.get $p1))
                  (i32.const 128)))
              (br_if $B3
                (i32.eqz
                  (i32.and
                    (local.get $l7)
                    (i32.const 1))))
              (local.set $p0
                (i32.const 1))
              (br_if $B3
                (i32.eqz
                  (call_indirect $T0 (type $t0)
                    (i32.load
                      (local.get $p1))
                    (i32.const 1048956)
                    (i32.const 2)
                    (i32.load offset=12
                      (i32.load offset=4
                        (local.get $p1))))))
              (br $B2))
            (local.set $l8
              (i32.load offset=4
                (local.get $p1)))
            (local.set $l9
              (i32.load
                (local.get $p1)))
            (block $B5
              (br_if $B5
                (i32.and
                  (local.get $l7)
                  (i32.const 1)))
              (local.set $p0
                (i32.const 1))
              (br_if $B2
                (call_indirect $T0 (type $t0)
                  (local.get $l9)
                  (i32.const 1048963)
                  (i32.const 1)
                  (i32.load offset=12
                    (local.get $l8)))))
            (i32.store8 offset=15
              (local.get $l2)
              (i32.const 1))
            (i32.store offset=4
              (local.get $l2)
              (local.get $l8))
            (i32.store
              (local.get $l2)
              (local.get $l9))
            (i32.store offset=20
              (local.get $l2)
              (i32.const 1048968))
            (i64.store offset=24 align=4
              (local.get $l2)
              (i64.load offset=8 align=4
                (local.get $p1)))
            (i32.store offset=8
              (local.get $l2)
              (i32.add
                (local.get $l2)
                (i32.const 15)))
            (i32.store offset=16
              (local.get $l2)
              (local.get $l2))
            (block $B6
              (br_if $B6
                (i32.eqz
                  (call $f3
                    (local.get $l4)
                    (i32.add
                      (local.get $l2)
                      (i32.const 16)))))
              (local.set $p0
                (i32.const 1))
              (br $B2))
            (local.set $p0
              (call_indirect $T0 (type $t0)
                (i32.load offset=16
                  (local.get $l2))
                (i32.const 1048958)
                (i32.const 2)
                (i32.load offset=12
                  (i32.load offset=20
                    (local.get $l2)))))
            (br $B2))
          (local.set $p0
            (call $f3
              (local.get $l4)
              (local.get $p1))))
        (local.set $l4
          (i32.add
            (local.get $l4)
            (i32.const 1)))
        (br_if $L1
          (local.tee $l3
            (i32.add
              (local.get $l3)
              (i32.const -1))))))
    (block $B7
      (br_if $B7
        (local.get $p0))
      (local.set $l5
        (call_indirect $T0 (type $t0)
          (i32.load
            (local.get $p1))
          (i32.const 1048965)
          (i32.const 1)
          (i32.load offset=12
            (i32.load offset=4
              (local.get $p1))))))
    (global.set $g0
      (i32.add
        (local.get $l2)
        (i32.const 32)))
    (local.get $l5))
  (func $f3 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32)
    (global.set $g0
      (local.tee $l2
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (block $B0
      (block $B1
        (block $B2
          (br_if $B2
            (i32.and
              (local.tee $l3
                (i32.load offset=8
                  (local.get $p1)))
              (i32.const 33554432)))
          (br_if $B1
            (i32.and
              (local.get $l3)
              (i32.const 67108864)))
          (local.set $l3
            (i32.const 3))
          (local.set $l4
            (local.tee $p0
              (i32.load8_u
                (local.get $p0))))
          (block $B3
            (br_if $B3
              (i32.lt_u
                (local.get $p0)
                (i32.const 10)))
            (local.set $l3
              (i32.const 1))
            (i32.store16 offset=12 align=1
              (local.get $l2)
              (i32.load16_u offset=1048992 align=1
                (i32.shl
                  (i32.and
                    (i32.sub
                      (local.get $p0)
                      (i32.mul
                        (local.tee $l4
                          (i32.div_u
                            (local.get $p0)
                            (i32.const 100)))
                        (i32.const 100)))
                    (i32.const 255))
                  (i32.const 1)))))
          (block $B4
            (block $B5
              (br_if $B5
                (i32.eqz
                  (local.get $p0)))
              (br_if $B4
                (i32.eqz
                  (local.get $l4))))
            (i32.store8
              (i32.add
                (i32.add
                  (local.get $l2)
                  (i32.const 11))
                (local.tee $l3
                  (i32.add
                    (local.get $l3)
                    (i32.const -1))))
              (i32.load8_u offset=1048993
                (i32.shl
                  (local.get $l4)
                  (i32.const 1)))))
          (local.set $p0
            (call $f6
              (local.get $p1)
              (i32.const 1)
              (i32.const 0)
              (i32.add
                (i32.add
                  (local.get $l2)
                  (i32.const 11))
                (local.get $l3))
              (i32.sub
                (i32.const 3)
                (local.get $l3))))
          (br $B0))
        (local.set $l3
          (i32.load8_u
            (local.get $p0)))
        (local.set $p0
          (i32.const 3))
        (loop $L6
          (i32.store8
            (i32.add
              (i32.add
                (i32.add
                  (local.get $l2)
                  (i32.const 9))
                (local.get $p0))
              (i32.const -2))
            (i32.load8_u
              (i32.add
                (i32.and
                  (local.get $l3)
                  (i32.const 15))
                (i32.const 1048940))))
          (local.set $p0
            (i32.add
              (local.get $p0)
              (i32.const -1)))
          (br_if $L6
            (local.tee $l3
              (i32.and
                (i32.shr_u
                  (local.get $l3)
                  (i32.const 4))
                (i32.const 15)))))
        (local.set $p0
          (call $f6
            (local.get $p1)
            (i32.const 1049197)
            (i32.const 2)
            (i32.add
              (i32.add
                (i32.add
                  (local.get $l2)
                  (i32.const 9))
                (local.get $p0))
              (i32.const -1))
            (i32.sub
              (i32.const 3)
              (local.get $p0))))
        (br $B0))
      (local.set $l3
        (i32.load8_u
          (local.get $p0)))
      (local.set $p0
        (i32.const 3))
      (loop $L7
        (i32.store8
          (i32.add
            (i32.add
              (i32.add
                (local.get $l2)
                (i32.const 14))
              (local.get $p0))
            (i32.const -2))
          (i32.load8_u
            (i32.add
              (i32.and
                (local.get $l3)
                (i32.const 15))
              (i32.const 1049199))))
        (local.set $p0
          (i32.add
            (local.get $p0)
            (i32.const -1)))
        (br_if $L7
          (local.tee $l3
            (i32.and
              (i32.shr_u
                (local.get $l3)
                (i32.const 4))
              (i32.const 15)))))
      (local.set $p0
        (call $f6
          (local.get $p1)
          (i32.const 1049197)
          (i32.const 2)
          (i32.add
            (i32.add
              (i32.add
                (local.get $l2)
                (i32.const 14))
              (local.get $p0))
            (i32.const -1))
          (i32.sub
            (i32.const 3)
            (local.get $p0)))))
    (global.set $g0
      (i32.add
        (local.get $l2)
        (i32.const 16)))
    (local.get $p0))
  (func $f4 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i64)
    (global.set $g0
      (local.tee $l2
        (i32.sub
          (global.get $g0)
          (i32.const 32))))
    (block $B0
      (block $B1
        (br_if $B1
          (call_indirect $T0 (type $t0)
            (local.tee $l3
              (i32.load
                (local.get $p1)))
            (i32.const 1048643)
            (i32.const 8)
            (local.tee $l5
              (i32.load offset=12
                (local.tee $l4
                  (i32.load offset=4
                    (local.get $p1)))))))
        (block $B2
          (block $B3
            (br_if $B3
              (i32.and
                (i32.load8_u offset=10
                  (local.get $p1))
                (i32.const 128)))
            (local.set $l6
              (i32.const 1))
            (br_if $B0
              (call_indirect $T0 (type $t0)
                (local.get $l3)
                (i32.const 1048960)
                (i32.const 1)
                (local.get $l5)))
            (br_if $B0
              (call $f5
                (i32.load offset=12
                  (local.get $p0))
                (local.get $p1)))
            (local.set $l6
              (i32.load offset=8
                (local.get $p1)))
            (br $B2))
          (br_if $B1
            (call_indirect $T0 (type $t0)
              (local.get $l3)
              (i32.const 1048961)
              (i32.const 2)
              (local.get $l5)))
          (local.set $l6
            (i32.const 1))
          (i32.store8 offset=15
            (local.get $l2)
            (i32.const 1))
          (i32.store offset=4
            (local.get $l2)
            (local.get $l4))
          (i32.store
            (local.get $l2)
            (local.get $l3))
          (i32.store offset=20
            (local.get $l2)
            (i32.const 1048968))
          (i64.store offset=24 align=4
            (local.get $l2)
            (local.tee $l7
              (i64.load offset=8 align=4
                (local.get $p1))))
          (i32.store offset=8
            (local.get $l2)
            (i32.add
              (local.get $l2)
              (i32.const 15)))
          (i32.store offset=16
            (local.get $l2)
            (local.get $l2))
          (br_if $B0
            (call $f5
              (i32.load offset=12
                (local.get $p0))
              (i32.add
                (local.get $l2)
                (i32.const 16))))
          (br_if $B0
            (call_indirect $T0 (type $t0)
              (i32.load offset=16
                (local.get $l2))
              (i32.const 1048958)
              (i32.const 2)
              (i32.load offset=12
                (i32.load offset=20
                  (local.get $l2)))))
          (local.set $l6
            (i32.wrap_i64
              (local.get $l7))))
        (block $B4
          (block $B5
            (br_if $B5
              (i32.and
                (local.get $l6)
                (i32.const 8388608)))
            (br_if $B1
              (call_indirect $T0 (type $t0)
                (i32.load
                  (local.get $p1))
                (i32.const 1048956)
                (i32.const 2)
                (i32.load offset=12
                  (i32.load offset=4
                    (local.get $p1)))))
            (local.set $l6
              (i32.const 1))
            (br_if $B0
              (call $f2
                (local.get $p0)
                (local.get $p1)))
            (local.set $l3
              (i32.load offset=4
                (local.get $p1)))
            (local.set $l5
              (i32.load
                (local.get $p1)))
            (br $B4))
          (local.set $l6
            (i32.const 1))
          (i32.store8 offset=15
            (local.get $l2)
            (i32.const 1))
          (i32.store offset=20
            (local.get $l2)
            (i32.const 1048968))
          (i32.store offset=4
            (local.get $l2)
            (local.tee $l3
              (i32.load offset=4
                (local.get $p1))))
          (i32.store
            (local.get $l2)
            (local.tee $l5
              (i32.load
                (local.get $p1))))
          (i64.store offset=24 align=4
            (local.get $l2)
            (i64.load offset=8 align=4
              (local.get $p1)))
          (i32.store offset=8
            (local.get $l2)
            (i32.add
              (local.get $l2)
              (i32.const 15)))
          (i32.store offset=16
            (local.get $l2)
            (local.get $l2))
          (br_if $B0
            (call $f2
              (local.get $p0)
              (i32.add
                (local.get $l2)
                (i32.const 16))))
          (br_if $B0
            (call_indirect $T0 (type $t0)
              (i32.load offset=16
                (local.get $l2))
              (i32.const 1048958)
              (i32.const 2)
              (i32.load offset=12
                (i32.load offset=20
                  (local.get $l2))))))
        (local.set $l6
          (call_indirect $T0 (type $t0)
            (local.get $l5)
            (i32.const 1048964)
            (i32.const 1)
            (i32.load offset=12
              (local.get $l3))))
        (br $B0))
      (local.set $l6
        (i32.const 1)))
    (global.set $g0
      (i32.add
        (local.get $l2)
        (i32.const 32)))
    (local.get $l6))
  (func $f5 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32)
    (global.set $g0
      (local.tee $l2
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (block $B0
      (block $B1
        (block $B2
          (block $B3
            (block $B4
              (br_if $B4
                (i32.and
                  (local.tee $l3
                    (i32.load offset=8
                      (local.get $p1)))
                  (i32.const 33554432)))
              (br_if $B1
                (i32.and
                  (local.get $l3)
                  (i32.const 67108864)))
              (local.set $l3
                (i32.const 10))
              (local.set $l4
                (local.get $p0))
              (block $B5
                (br_if $B5
                  (i32.lt_u
                    (local.get $p0)
                    (i32.const 1000)))
                (local.set $l3
                  (i32.const 10))
                (local.set $l4
                  (local.get $p0))
                (loop $L6
                  (i32.store16 align=1
                    (i32.add
                      (local.tee $l5
                        (i32.add
                          (i32.add
                            (local.get $l2)
                            (i32.const 6))
                          (local.get $l3)))
                      (i32.const -4))
                    (i32.load16_u offset=1048992 align=1
                      (i32.shl
                        (local.tee $l8
                          (i32.div_u
                            (i32.and
                              (local.tee $l7
                                (i32.sub
                                  (local.tee $l6
                                    (local.get $l4))
                                  (i32.mul
                                    (local.tee $l4
                                      (i32.div_u
                                        (local.get $l6)
                                        (i32.const 10000)))
                                    (i32.const 10000))))
                              (i32.const 65535))
                            (i32.const 100)))
                        (i32.const 1))))
                  (i32.store16 align=1
                    (i32.add
                      (local.get $l5)
                      (i32.const -2))
                    (i32.load16_u offset=1048992 align=1
                      (i32.shl
                        (i32.and
                          (i32.sub
                            (local.get $l7)
                            (i32.mul
                              (local.get $l8)
                              (i32.const 100)))
                          (i32.const 65535))
                        (i32.const 1))))
                  (local.set $l3
                    (i32.add
                      (local.get $l3)
                      (i32.const -4)))
                  (br_if $L6
                    (i32.gt_u
                      (local.get $l6)
                      (i32.const 9999999)))))
              (br_if $B3
                (i32.gt_u
                  (local.get $l4)
                  (i32.const 9)))
              (local.set $l6
                (local.get $l4))
              (br $B2))
            (local.set $l3
              (i32.const 9))
            (loop $L7
              (i32.store8
                (i32.add
                  (i32.add
                    (i32.add
                      (local.get $l2)
                      (i32.const 6))
                    (local.get $l3))
                  (i32.const -2))
                (i32.load8_u offset=1048940
                  (i32.and
                    (local.get $p0)
                    (i32.const 15))))
              (local.set $l3
                (i32.add
                  (local.get $l3)
                  (i32.const -1)))
              (br_if $L7
                (local.tee $p0
                  (i32.shr_u
                    (local.get $p0)
                    (i32.const 4)))))
            (local.set $p0
              (call $f6
                (local.get $p1)
                (i32.const 1049197)
                (i32.const 2)
                (i32.add
                  (i32.add
                    (i32.add
                      (local.get $l2)
                      (i32.const 6))
                    (local.get $l3))
                  (i32.const -1))
                (i32.sub
                  (i32.const 9)
                  (local.get $l3))))
            (br $B0))
          (i32.store16 align=1
            (i32.add
              (i32.add
                (local.get $l2)
                (i32.const 6))
              (local.tee $l3
                (i32.add
                  (local.get $l3)
                  (i32.const -2))))
            (i32.load16_u offset=1048992 align=1
              (i32.shl
                (i32.and
                  (i32.sub
                    (local.get $l4)
                    (i32.mul
                      (local.tee $l6
                        (i32.div_u
                          (i32.and
                            (local.get $l4)
                            (i32.const 65535))
                          (i32.const 100)))
                      (i32.const 100)))
                  (i32.const 65535))
                (i32.const 1)))))
        (block $B8
          (block $B9
            (br_if $B9
              (i32.eqz
                (local.get $p0)))
            (br_if $B8
              (i32.eqz
                (local.get $l6))))
          (i32.store8
            (i32.add
              (i32.add
                (local.get $l2)
                (i32.const 6))
              (local.tee $l3
                (i32.add
                  (local.get $l3)
                  (i32.const -1))))
            (i32.load8_u offset=1048993
              (i32.shl
                (local.get $l6)
                (i32.const 1)))))
        (local.set $p0
          (call $f6
            (local.get $p1)
            (i32.const 1)
            (i32.const 0)
            (i32.add
              (i32.add
                (local.get $l2)
                (i32.const 6))
              (local.get $l3))
            (i32.sub
              (i32.const 10)
              (local.get $l3))))
        (br $B0))
      (local.set $l3
        (i32.const 9))
      (loop $L10
        (i32.store8
          (i32.add
            (i32.add
              (i32.add
                (local.get $l2)
                (i32.const 6))
              (local.get $l3))
            (i32.const -2))
          (i32.load8_u offset=1049199
            (i32.and
              (local.get $p0)
              (i32.const 15))))
        (local.set $l3
          (i32.add
            (local.get $l3)
            (i32.const -1)))
        (br_if $L10
          (local.tee $p0
            (i32.shr_u
              (local.get $p0)
              (i32.const 4)))))
      (local.set $p0
        (call $f6
          (local.get $p1)
          (i32.const 1049197)
          (i32.const 2)
          (i32.add
            (i32.add
              (i32.add
                (local.get $l2)
                (i32.const 6))
              (local.get $l3))
            (i32.const -1))
          (i32.sub
            (i32.const 9)
            (local.get $l3)))))
    (global.set $g0
      (i32.add
        (local.get $l2)
        (i32.const 16)))
    (local.get $p0))
  (func $f6 (type $t4) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32) (param $p4 i32) (result i32)
    (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32) (local $l9 i32) (local $l10 i32) (local $l11 i32) (local $l12 i32) (local $l13 i64)
    (local.set $l7
      (i32.add
        (i32.shr_u
          (local.tee $l6
            (i32.and
              (local.tee $l5
                (i32.load offset=8
                  (local.get $p0)))
              (i32.const 2097152)))
          (i32.const 21))
        (local.get $p4)))
    (block $B0
      (block $B1
        (br_if $B1
          (i32.and
            (local.get $l5)
            (i32.const 8388608)))
        (local.set $p1
          (i32.const 0))
        (br $B0))
      (local.set $l8
        (i32.const 0))
      (block $B2
        (br_if $B2
          (i32.eqz
            (local.get $p2)))
        (local.set $l9
          (local.get $p1))
        (local.set $l10
          (local.get $p2))
        (loop $L3
          (local.set $l8
            (i32.add
              (local.get $l8)
              (i32.gt_s
                (i32.load8_s
                  (local.get $l9))
                (i32.const -65))))
          (local.set $l9
            (i32.add
              (local.get $l9)
              (i32.const 1)))
          (br_if $L3
            (local.tee $l10
              (i32.add
                (local.get $l10)
                (i32.const -1))))))
      (local.set $l7
        (i32.add
          (local.get $l8)
          (local.get $l7))))
    (local.set $l11
      (select
        (i32.const 43)
        (i32.const -1)
        (local.get $l6)))
    (block $B4
      (block $B5
        (br_if $B5
          (i32.ge_u
            (local.get $l7)
            (local.tee $l6
              (i32.load16_u offset=12
                (local.get $p0)))))
        (block $B6
          (block $B7
            (block $B8
              (br_if $B8
                (i32.and
                  (local.get $l5)
                  (i32.const 16777216)))
              (local.set $l12
                (i32.sub
                  (local.get $l6)
                  (local.get $l7)))
              (local.set $l9
                (i32.const 0))
              (local.set $l6
                (i32.const 0))
              (block $B9
                (block $B10
                  (block $B11
                    (br_table $B9 $B11 $B10 $B11 $B9
                      (i32.and
                        (i32.shr_u
                          (local.get $l5)
                          (i32.const 29))
                        (i32.const 3))))
                  (local.set $l6
                    (local.get $l12))
                  (br $B9))
                (local.set $l6
                  (i32.shr_u
                    (i32.and
                      (local.get $l12)
                      (i32.const 65534))
                    (i32.const 1))))
              (local.set $l5
                (i32.and
                  (local.get $l5)
                  (i32.const 2097151)))
              (local.set $l7
                (i32.load offset=4
                  (local.get $p0)))
              (local.set $l10
                (i32.load
                  (local.get $p0)))
              (loop $L12
                (br_if $B7
                  (i32.ge_u
                    (i32.and
                      (local.get $l9)
                      (i32.const 65535))
                    (i32.and
                      (local.get $l6)
                      (i32.const 65535))))
                (local.set $l8
                  (i32.const 1))
                (local.set $l9
                  (i32.add
                    (local.get $l9)
                    (i32.const 1)))
                (br_if $L12
                  (i32.eqz
                    (call_indirect $T0 (type $t1)
                      (local.get $l10)
                      (local.get $l5)
                      (i32.load offset=16
                        (local.get $l7)))))
                (br $B4)))
            (i32.store offset=8
              (local.get $p0)
              (i32.or
                (i32.and
                  (i32.wrap_i64
                    (local.tee $l13
                      (i64.load offset=8 align=4
                        (local.get $p0))))
                  (i32.const -1612709888))
                (i32.const 536870960)))
            (local.set $l8
              (i32.const 1))
            (br_if $B4
              (call $f33
                (local.tee $l10
                  (i32.load
                    (local.get $p0)))
                (local.tee $l5
                  (i32.load offset=4
                    (local.get $p0)))
                (local.get $l11)
                (local.get $p1)
                (local.get $p2)))
            (local.set $l9
              (i32.const 0))
            (local.set $l7
              (i32.and
                (i32.sub
                  (local.get $l6)
                  (local.get $l7))
                (i32.const 65535)))
            (loop $L13
              (br_if $B6
                (i32.ge_u
                  (i32.and
                    (local.get $l9)
                    (i32.const 65535))
                  (local.get $l7)))
              (local.set $l8
                (i32.const 1))
              (local.set $l9
                (i32.add
                  (local.get $l9)
                  (i32.const 1)))
              (br_if $L13
                (i32.eqz
                  (call_indirect $T0 (type $t1)
                    (local.get $l10)
                    (i32.const 48)
                    (i32.load offset=16
                      (local.get $l5)))))
              (br $B4)))
          (local.set $l8
            (i32.const 1))
          (br_if $B4
            (call $f33
              (local.get $l10)
              (local.get $l7)
              (local.get $l11)
              (local.get $p1)
              (local.get $p2)))
          (br_if $B4
            (call_indirect $T0 (type $t0)
              (local.get $l10)
              (local.get $p3)
              (local.get $p4)
              (i32.load offset=12
                (local.get $l7))))
          (local.set $p0
            (i32.and
              (i32.sub
                (local.get $l12)
                (local.get $l6))
              (i32.const 65535)))
          (local.set $l9
            (i32.const 0))
          (loop $L14
            (block $B15
              (br_if $B15
                (i32.lt_u
                  (i32.and
                    (local.get $l9)
                    (i32.const 65535))
                  (local.get $p0)))
              (return
                (i32.const 0)))
            (local.set $l8
              (i32.const 1))
            (local.set $l9
              (i32.add
                (local.get $l9)
                (i32.const 1)))
            (br_if $L14
              (i32.eqz
                (call_indirect $T0 (type $t1)
                  (local.get $l10)
                  (local.get $l5)
                  (i32.load offset=16
                    (local.get $l7)))))
            (br $B4)))
        (local.set $l8
          (i32.const 1))
        (br_if $B4
          (call_indirect $T0 (type $t0)
            (local.get $l10)
            (local.get $p3)
            (local.get $p4)
            (i32.load offset=12
              (local.get $l5))))
        (i64.store offset=8 align=4
          (local.get $p0)
          (local.get $l13))
        (return
          (i32.const 0)))
      (local.set $l8
        (i32.const 1))
      (br_if $B4
        (call $f33
          (local.tee $l9
            (i32.load
              (local.get $p0)))
          (local.tee $l10
            (i32.load offset=4
              (local.get $p0)))
          (local.get $l11)
          (local.get $p1)
          (local.get $p2)))
      (local.set $l8
        (call_indirect $T0 (type $t0)
          (local.get $l9)
          (local.get $p3)
          (local.get $p4)
          (i32.load offset=12
            (local.get $l10)))))
    (local.get $l8))
  (func $alloc (type $t5) (param $p0 i32) (result i32)
    (local $l1 i32)
    (block $B0
      (block $B1
        (br_if $B1
          (i32.le_s
            (local.tee $p0
              (select
                (local.get $p0)
                (i32.const 1)
                (i32.gt_u
                  (local.get $p0)
                  (i32.const 1))))
            (i32.const -1)))
        (br_if $B0
          (i32.eqz
            (local.tee $l1
              (call $f8
                (local.get $p0)))))
        (return
          (local.get $l1)))
      (call $f9)
      (unreachable))
    (call $f10
      (i32.const 1)
      (local.get $p0))
    (unreachable))
  (func $f8 (type $t5) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32) (local $l9 i64)
    (block $B0
      (block $B1
        (block $B2
          (block $B3
            (br_if $B3
              (i32.lt_u
                (local.get $p0)
                (i32.const 245)))
            (block $B4
              (br_if $B4
                (i32.le_u
                  (local.get $p0)
                  (i32.const -65588)))
              (return
                (i32.const 0)))
            (local.set $l2
              (i32.and
                (local.tee $l1
                  (i32.add
                    (local.get $p0)
                    (i32.const 11)))
                (i32.const -8)))
            (br_if $B1
              (i32.eqz
                (local.tee $l3
                  (i32.load offset=1050020
                    (i32.const 0)))))
            (local.set $l4
              (i32.const 31))
            (br_if $B2
              (i32.ge_u
                (local.get $p0)
                (i32.const 16777205)))
            (local.set $l4
              (i32.add
                (i32.sub
                  (i32.and
                    (i32.shr_u
                      (local.get $l2)
                      (i32.sub
                        (i32.const 38)
                        (local.tee $p0
                          (i32.clz
                            (i32.shr_u
                              (local.get $l1)
                              (i32.const 8))))))
                    (i32.const 1))
                  (i32.shl
                    (local.get $p0)
                    (i32.const 1)))
                (i32.const 62)))
            (br $B2))
          (block $B5
            (block $B6
              (block $B7
                (block $B8
                  (block $B9
                    (block $B10
                      (br_if $B10
                        (i32.eqz
                          (i32.and
                            (local.tee $p0
                              (i32.shr_u
                                (local.tee $l5
                                  (i32.load offset=1050016
                                    (i32.const 0)))
                                (local.tee $l1
                                  (i32.shr_u
                                    (local.tee $l2
                                      (select
                                        (i32.const 16)
                                        (i32.and
                                          (i32.add
                                            (local.get $p0)
                                            (i32.const 11))
                                          (i32.const 504))
                                        (i32.lt_u
                                          (local.get $p0)
                                          (i32.const 11))))
                                    (i32.const 3)))))
                            (i32.const 3))))
                      (br_if $B9
                        (i32.eq
                          (local.tee $l1
                            (i32.add
                              (local.tee $p0
                                (i32.shl
                                  (local.tee $l6
                                    (i32.add
                                      (i32.and
                                        (i32.xor
                                          (local.get $p0)
                                          (i32.const -1))
                                        (i32.const 1))
                                      (local.get $l1)))
                                  (i32.const 3)))
                              (i32.const 1049752)))
                          (local.tee $l7
                            (i32.load offset=8
                              (local.tee $l2
                                (i32.load
                                  (i32.add
                                    (local.get $p0)
                                    (i32.const 1049760))))))))
                      (i32.store offset=12
                        (local.get $l7)
                        (local.get $l1))
                      (i32.store offset=8
                        (local.get $l1)
                        (local.get $l7))
                      (br $B8))
                    (br_if $B1
                      (i32.le_u
                        (local.get $l2)
                        (i32.load offset=1050024
                          (i32.const 0))))
                    (br_if $B7
                      (local.get $p0))
                    (br_if $B1
                      (i32.eqz
                        (local.tee $p0
                          (i32.load offset=1050020
                            (i32.const 0)))))
                    (local.set $l1
                      (i32.sub
                        (i32.and
                          (i32.load offset=4
                            (local.tee $l7
                              (i32.load
                                (i32.add
                                  (i32.shl
                                    (i32.ctz
                                      (local.get $p0))
                                    (i32.const 2))
                                  (i32.const 1049608)))))
                          (i32.const -8))
                        (local.get $l2)))
                    (local.set $l5
                      (local.get $l7))
                    (loop $L11
                      (block $B12
                        (br_if $B12
                          (local.tee $p0
                            (i32.load offset=16
                              (local.get $l7))))
                        (br_if $B12
                          (local.tee $p0
                            (i32.load offset=20
                              (local.get $l7))))
                        (local.set $l4
                          (i32.load offset=24
                            (local.get $l5)))
                        (block $B13
                          (block $B14
                            (block $B15
                              (br_if $B15
                                (i32.ne
                                  (local.tee $p0
                                    (i32.load offset=12
                                      (local.get $l5)))
                                  (local.get $l5)))
                              (br_if $B14
                                (local.tee $l7
                                  (i32.load
                                    (i32.add
                                      (local.get $l5)
                                      (select
                                        (i32.const 20)
                                        (i32.const 16)
                                        (local.tee $p0
                                          (i32.load offset=20
                                            (local.get $l5))))))))
                              (local.set $p0
                                (i32.const 0))
                              (br $B13))
                            (i32.store offset=12
                              (local.tee $l7
                                (i32.load offset=8
                                  (local.get $l5)))
                              (local.get $p0))
                            (i32.store offset=8
                              (local.get $p0)
                              (local.get $l7))
                            (br $B13))
                          (local.set $l6
                            (select
                              (i32.add
                                (local.get $l5)
                                (i32.const 20))
                              (i32.add
                                (local.get $l5)
                                (i32.const 16))
                              (local.get $p0)))
                          (loop $L16
                            (local.set $l8
                              (local.get $l6))
                            (local.set $l6
                              (select
                                (i32.add
                                  (local.tee $p0
                                    (local.get $l7))
                                  (i32.const 20))
                                (i32.add
                                  (local.get $p0)
                                  (i32.const 16))
                                (local.tee $l7
                                  (i32.load offset=20
                                    (local.get $p0)))))
                            (br_if $L16
                              (local.tee $l7
                                (i32.load
                                  (i32.add
                                    (local.get $p0)
                                    (select
                                      (i32.const 20)
                                      (i32.const 16)
                                      (local.get $l7)))))))
                          (i32.store
                            (local.get $l8)
                            (i32.const 0)))
                        (br_if $B5
                          (i32.eqz
                            (local.get $l4)))
                        (block $B17
                          (block $B18
                            (br_if $B18
                              (i32.eq
                                (local.get $l5)
                                (i32.load
                                  (local.tee $l7
                                    (i32.add
                                      (i32.shl
                                        (i32.load offset=28
                                          (local.get $l5))
                                        (i32.const 2))
                                      (i32.const 1049608))))))
                            (block $B19
                              (br_if $B19
                                (i32.eq
                                  (i32.load offset=16
                                    (local.get $l4))
                                  (local.get $l5)))
                              (i32.store offset=20
                                (local.get $l4)
                                (local.get $p0))
                              (br_if $B17
                                (local.get $p0))
                              (br $B5))
                            (i32.store offset=16
                              (local.get $l4)
                              (local.get $p0))
                            (br_if $B17
                              (local.get $p0))
                            (br $B5))
                          (i32.store
                            (local.get $l7)
                            (local.get $p0))
                          (br_if $B6
                            (i32.eqz
                              (local.get $p0))))
                        (i32.store offset=24
                          (local.get $p0)
                          (local.get $l4))
                        (block $B20
                          (br_if $B20
                            (i32.eqz
                              (local.tee $l7
                                (i32.load offset=16
                                  (local.get $l5)))))
                          (i32.store offset=16
                            (local.get $p0)
                            (local.get $l7))
                          (i32.store offset=24
                            (local.get $l7)
                            (local.get $p0)))
                        (br_if $B5
                          (i32.eqz
                            (local.tee $l7
                              (i32.load offset=20
                                (local.get $l5)))))
                        (i32.store offset=20
                          (local.get $p0)
                          (local.get $l7))
                        (i32.store offset=24
                          (local.get $l7)
                          (local.get $p0))
                        (br $B5))
                      (local.set $l1
                        (select
                          (local.tee $l7
                            (i32.sub
                              (i32.and
                                (i32.load offset=4
                                  (local.get $p0))
                                (i32.const -8))
                              (local.get $l2)))
                          (local.get $l1)
                          (local.tee $l7
                            (i32.lt_u
                              (local.get $l7)
                              (local.get $l1)))))
                      (local.set $l5
                        (select
                          (local.get $p0)
                          (local.get $l5)
                          (local.get $l7)))
                      (local.set $l7
                        (local.get $p0))
                      (br $L11)))
                  (i32.store offset=1050016
                    (i32.const 0)
                    (i32.and
                      (local.get $l5)
                      (i32.rotl
                        (i32.const -2)
                        (local.get $l6)))))
                (i32.store offset=4
                  (local.get $l2)
                  (i32.or
                    (local.get $p0)
                    (i32.const 3)))
                (i32.store offset=4
                  (local.tee $p0
                    (i32.add
                      (local.get $l2)
                      (local.get $p0)))
                  (i32.or
                    (i32.load offset=4
                      (local.get $p0))
                    (i32.const 1)))
                (return
                  (i32.add
                    (local.get $l2)
                    (i32.const 8))))
              (block $B21
                (block $B22
                  (br_if $B22
                    (i32.eq
                      (local.tee $l7
                        (i32.add
                          (local.tee $l1
                            (i32.shl
                              (local.tee $l8
                                (i32.ctz
                                  (i32.and
                                    (i32.shl
                                      (local.get $p0)
                                      (local.get $l1))
                                    (i32.or
                                      (local.tee $p0
                                        (i32.shl
                                          (i32.const 2)
                                          (local.get $l1)))
                                      (i32.sub
                                        (i32.const 0)
                                        (local.get $p0))))))
                              (i32.const 3)))
                          (i32.const 1049752)))
                      (local.tee $l6
                        (i32.load offset=8
                          (local.tee $p0
                            (i32.load
                              (i32.add
                                (local.get $l1)
                                (i32.const 1049760))))))))
                  (i32.store offset=12
                    (local.get $l6)
                    (local.get $l7))
                  (i32.store offset=8
                    (local.get $l7)
                    (local.get $l6))
                  (br $B21))
                (i32.store offset=1050016
                  (i32.const 0)
                  (i32.and
                    (local.get $l5)
                    (i32.rotl
                      (i32.const -2)
                      (local.get $l8)))))
              (i32.store offset=4
                (local.get $p0)
                (i32.or
                  (local.get $l2)
                  (i32.const 3)))
              (i32.store offset=4
                (local.tee $l5
                  (i32.add
                    (local.get $p0)
                    (local.get $l2)))
                (i32.or
                  (local.tee $l7
                    (i32.sub
                      (local.get $l1)
                      (local.get $l2)))
                  (i32.const 1)))
              (i32.store
                (i32.add
                  (local.get $p0)
                  (local.get $l1))
                (local.get $l7))
              (block $B23
                (br_if $B23
                  (i32.eqz
                    (local.tee $l1
                      (i32.load offset=1050024
                        (i32.const 0)))))
                (local.set $l2
                  (i32.load offset=1050032
                    (i32.const 0)))
                (block $B24
                  (block $B25
                    (br_if $B25
                      (i32.and
                        (local.tee $l6
                          (i32.load offset=1050016
                            (i32.const 0)))
                        (local.tee $l8
                          (i32.shl
                            (i32.const 1)
                            (i32.shr_u
                              (local.get $l1)
                              (i32.const 3))))))
                    (i32.store offset=1050016
                      (i32.const 0)
                      (i32.or
                        (local.get $l6)
                        (local.get $l8)))
                    (local.set $l6
                      (local.tee $l1
                        (i32.add
                          (i32.and
                            (local.get $l1)
                            (i32.const -8))
                          (i32.const 1049752))))
                    (br $B24))
                  (local.set $l6
                    (i32.add
                      (local.tee $l1
                        (i32.and
                          (local.get $l1)
                          (i32.const -8)))
                      (i32.const 1049752)))
                  (local.set $l1
                    (i32.load
                      (i32.add
                        (local.get $l1)
                        (i32.const 1049760)))))
                (i32.store offset=8
                  (local.get $l6)
                  (local.get $l2))
                (i32.store offset=12
                  (local.get $l1)
                  (local.get $l2))
                (i32.store offset=12
                  (local.get $l2)
                  (local.get $l6))
                (i32.store offset=8
                  (local.get $l2)
                  (local.get $l1)))
              (i32.store offset=1050032
                (i32.const 0)
                (local.get $l5))
              (i32.store offset=1050024
                (i32.const 0)
                (local.get $l7))
              (return
                (i32.add
                  (local.get $p0)
                  (i32.const 8))))
            (i32.store offset=1050020
              (i32.const 0)
              (i32.and
                (i32.load offset=1050020
                  (i32.const 0))
                (i32.rotl
                  (i32.const -2)
                  (i32.load offset=28
                    (local.get $l5))))))
          (block $B26
            (block $B27
              (block $B28
                (br_if $B28
                  (i32.lt_u
                    (local.get $l1)
                    (i32.const 16)))
                (i32.store offset=4
                  (local.get $l5)
                  (i32.or
                    (local.get $l2)
                    (i32.const 3)))
                (i32.store offset=4
                  (local.tee $l7
                    (i32.add
                      (local.get $l5)
                      (local.get $l2)))
                  (i32.or
                    (local.get $l1)
                    (i32.const 1)))
                (i32.store
                  (i32.add
                    (local.get $l7)
                    (local.get $l1))
                  (local.get $l1))
                (br_if $B27
                  (i32.eqz
                    (local.tee $l6
                      (i32.load offset=1050024
                        (i32.const 0)))))
                (local.set $p0
                  (i32.load offset=1050032
                    (i32.const 0)))
                (block $B29
                  (block $B30
                    (br_if $B30
                      (i32.and
                        (local.tee $l8
                          (i32.load offset=1050016
                            (i32.const 0)))
                        (local.tee $l4
                          (i32.shl
                            (i32.const 1)
                            (i32.shr_u
                              (local.get $l6)
                              (i32.const 3))))))
                    (i32.store offset=1050016
                      (i32.const 0)
                      (i32.or
                        (local.get $l8)
                        (local.get $l4)))
                    (local.set $l8
                      (local.tee $l6
                        (i32.add
                          (i32.and
                            (local.get $l6)
                            (i32.const -8))
                          (i32.const 1049752))))
                    (br $B29))
                  (local.set $l8
                    (i32.add
                      (local.tee $l6
                        (i32.and
                          (local.get $l6)
                          (i32.const -8)))
                      (i32.const 1049752)))
                  (local.set $l6
                    (i32.load
                      (i32.add
                        (local.get $l6)
                        (i32.const 1049760)))))
                (i32.store offset=8
                  (local.get $l8)
                  (local.get $p0))
                (i32.store offset=12
                  (local.get $l6)
                  (local.get $p0))
                (i32.store offset=12
                  (local.get $p0)
                  (local.get $l8))
                (i32.store offset=8
                  (local.get $p0)
                  (local.get $l6))
                (br $B27))
              (i32.store offset=4
                (local.get $l5)
                (i32.or
                  (local.tee $p0
                    (i32.add
                      (local.get $l1)
                      (local.get $l2)))
                  (i32.const 3)))
              (i32.store offset=4
                (local.tee $p0
                  (i32.add
                    (local.get $l5)
                    (local.get $p0)))
                (i32.or
                  (i32.load offset=4
                    (local.get $p0))
                  (i32.const 1)))
              (br $B26))
            (i32.store offset=1050032
              (i32.const 0)
              (local.get $l7))
            (i32.store offset=1050024
              (i32.const 0)
              (local.get $l1)))
          (br_if $B1
            (i32.eqz
              (local.tee $p0
                (i32.add
                  (local.get $l5)
                  (i32.const 8)))))
          (br $B0))
        (local.set $l1
          (i32.sub
            (i32.const 0)
            (local.get $l2)))
        (block $B31
          (block $B32
            (block $B33
              (block $B34
                (br_if $B34
                  (local.tee $l5
                    (i32.load
                      (i32.add
                        (i32.shl
                          (local.get $l4)
                          (i32.const 2))
                        (i32.const 1049608)))))
                (local.set $l7
                  (i32.const 0))
                (local.set $p0
                  (i32.const 0))
                (br $B33))
              (local.set $l7
                (i32.const 0))
              (local.set $l6
                (i32.shl
                  (local.get $l2)
                  (select
                    (i32.const 0)
                    (i32.sub
                      (i32.const 25)
                      (i32.shr_u
                        (local.get $l4)
                        (i32.const 1)))
                    (i32.eq
                      (local.get $l4)
                      (i32.const 31)))))
              (local.set $p0
                (i32.const 0))
              (loop $L35
                (block $B36
                  (br_if $B36
                    (i32.lt_u
                      (local.tee $l8
                        (i32.and
                          (i32.load offset=4
                            (local.tee $l5
                              (local.get $l5)))
                          (i32.const -8)))
                      (local.get $l2)))
                  (br_if $B36
                    (i32.ge_u
                      (local.tee $l8
                        (i32.sub
                          (local.get $l8)
                          (local.get $l2)))
                      (local.get $l1)))
                  (local.set $l7
                    (local.get $l5))
                  (local.set $l1
                    (local.get $l8))
                  (br_if $B36
                    (local.get $l8))
                  (local.set $l1
                    (i32.const 0))
                  (local.set $p0
                    (local.get $l5))
                  (local.set $l7
                    (local.get $l5))
                  (br $B32))
                (local.set $p0
                  (select
                    (select
                      (local.tee $l8
                        (i32.load offset=20
                          (local.get $l5)))
                      (local.get $p0)
                      (i32.ne
                        (local.get $l8)
                        (local.tee $l5
                          (i32.load offset=16
                            (i32.add
                              (local.get $l5)
                              (i32.and
                                (i32.shr_u
                                  (local.get $l6)
                                  (i32.const 29))
                                (i32.const 4)))))))
                    (local.get $p0)
                    (local.get $l8)))
                (local.set $l6
                  (i32.shl
                    (local.get $l6)
                    (i32.const 1)))
                (br_if $L35
                  (local.get $l5))))
            (block $B37
              (br_if $B37
                (i32.or
                  (local.get $p0)
                  (local.get $l7)))
              (local.set $l7
                (i32.const 0))
              (br_if $B1
                (i32.eqz
                  (local.tee $p0
                    (i32.and
                      (i32.or
                        (local.tee $p0
                          (i32.shl
                            (i32.const 2)
                            (local.get $l4)))
                        (i32.sub
                          (i32.const 0)
                          (local.get $p0)))
                      (local.get $l3)))))
              (local.set $p0
                (i32.load
                  (i32.add
                    (i32.shl
                      (i32.ctz
                        (local.get $p0))
                      (i32.const 2))
                    (i32.const 1049608)))))
            (br_if $B31
              (i32.eqz
                (local.get $p0))))
          (loop $L38
            (local.set $l4
              (select
                (local.tee $l6
                  (i32.sub
                    (local.tee $l5
                      (i32.and
                        (i32.load offset=4
                          (local.get $p0))
                        (i32.const -8)))
                    (local.get $l2)))
                (local.get $l1)
                (local.tee $l8
                  (i32.lt_u
                    (local.get $l6)
                    (local.get $l1)))))
            (local.set $l6
              (i32.lt_u
                (local.get $l5)
                (local.get $l2)))
            (local.set $l8
              (select
                (local.get $p0)
                (local.get $l7)
                (local.get $l8)))
            (block $B39
              (br_if $B39
                (local.tee $l5
                  (i32.load offset=16
                    (local.get $p0))))
              (local.set $l5
                (i32.load offset=20
                  (local.get $p0))))
            (local.set $l1
              (select
                (local.get $l1)
                (local.get $l4)
                (local.get $l6)))
            (local.set $l7
              (select
                (local.get $l7)
                (local.get $l8)
                (local.get $l6)))
            (local.set $p0
              (local.get $l5))
            (br_if $L38
              (local.get $l5))))
        (br_if $B1
          (i32.eqz
            (local.get $l7)))
        (block $B40
          (br_if $B40
            (i32.lt_u
              (local.tee $p0
                (i32.load offset=1050024
                  (i32.const 0)))
              (local.get $l2)))
          (br_if $B1
            (i32.ge_u
              (local.get $l1)
              (i32.sub
                (local.get $p0)
                (local.get $l2)))))
        (local.set $l4
          (i32.load offset=24
            (local.get $l7)))
        (block $B41
          (block $B42
            (block $B43
              (br_if $B43
                (i32.ne
                  (local.tee $p0
                    (i32.load offset=12
                      (local.get $l7)))
                  (local.get $l7)))
              (br_if $B42
                (local.tee $l5
                  (i32.load
                    (i32.add
                      (local.get $l7)
                      (select
                        (i32.const 20)
                        (i32.const 16)
                        (local.tee $p0
                          (i32.load offset=20
                            (local.get $l7))))))))
              (local.set $p0
                (i32.const 0))
              (br $B41))
            (i32.store offset=12
              (local.tee $l5
                (i32.load offset=8
                  (local.get $l7)))
              (local.get $p0))
            (i32.store offset=8
              (local.get $p0)
              (local.get $l5))
            (br $B41))
          (local.set $l6
            (select
              (i32.add
                (local.get $l7)
                (i32.const 20))
              (i32.add
                (local.get $l7)
                (i32.const 16))
              (local.get $p0)))
          (loop $L44
            (local.set $l8
              (local.get $l6))
            (local.set $l6
              (select
                (i32.add
                  (local.tee $p0
                    (local.get $l5))
                  (i32.const 20))
                (i32.add
                  (local.get $p0)
                  (i32.const 16))
                (local.tee $l5
                  (i32.load offset=20
                    (local.get $p0)))))
            (br_if $L44
              (local.tee $l5
                (i32.load
                  (i32.add
                    (local.get $p0)
                    (select
                      (i32.const 20)
                      (i32.const 16)
                      (local.get $l5)))))))
          (i32.store
            (local.get $l8)
            (i32.const 0)))
        (block $B45
          (br_if $B45
            (i32.eqz
              (local.get $l4)))
          (block $B46
            (block $B47
              (block $B48
                (br_if $B48
                  (i32.eq
                    (local.get $l7)
                    (i32.load
                      (local.tee $l5
                        (i32.add
                          (i32.shl
                            (i32.load offset=28
                              (local.get $l7))
                            (i32.const 2))
                          (i32.const 1049608))))))
                (block $B49
                  (br_if $B49
                    (i32.eq
                      (i32.load offset=16
                        (local.get $l4))
                      (local.get $l7)))
                  (i32.store offset=20
                    (local.get $l4)
                    (local.get $p0))
                  (br_if $B47
                    (local.get $p0))
                  (br $B45))
                (i32.store offset=16
                  (local.get $l4)
                  (local.get $p0))
                (br_if $B47
                  (local.get $p0))
                (br $B45))
              (i32.store
                (local.get $l5)
                (local.get $p0))
              (br_if $B46
                (i32.eqz
                  (local.get $p0))))
            (i32.store offset=24
              (local.get $p0)
              (local.get $l4))
            (block $B50
              (br_if $B50
                (i32.eqz
                  (local.tee $l5
                    (i32.load offset=16
                      (local.get $l7)))))
              (i32.store offset=16
                (local.get $p0)
                (local.get $l5))
              (i32.store offset=24
                (local.get $l5)
                (local.get $p0)))
            (br_if $B45
              (i32.eqz
                (local.tee $l5
                  (i32.load offset=20
                    (local.get $l7)))))
            (i32.store offset=20
              (local.get $p0)
              (local.get $l5))
            (i32.store offset=24
              (local.get $l5)
              (local.get $p0))
            (br $B45))
          (i32.store offset=1050020
            (i32.const 0)
            (i32.and
              (i32.load offset=1050020
                (i32.const 0))
              (i32.rotl
                (i32.const -2)
                (i32.load offset=28
                  (local.get $l7))))))
        (block $B51
          (block $B52
            (br_if $B52
              (i32.lt_u
                (local.get $l1)
                (i32.const 16)))
            (i32.store offset=4
              (local.get $l7)
              (i32.or
                (local.get $l2)
                (i32.const 3)))
            (i32.store offset=4
              (local.tee $p0
                (i32.add
                  (local.get $l7)
                  (local.get $l2)))
              (i32.or
                (local.get $l1)
                (i32.const 1)))
            (i32.store
              (i32.add
                (local.get $p0)
                (local.get $l1))
              (local.get $l1))
            (block $B53
              (br_if $B53
                (i32.lt_u
                  (local.get $l1)
                  (i32.const 256)))
              (call $f57
                (local.get $p0)
                (local.get $l1))
              (br $B51))
            (block $B54
              (block $B55
                (br_if $B55
                  (i32.and
                    (local.tee $l5
                      (i32.load offset=1050016
                        (i32.const 0)))
                    (local.tee $l6
                      (i32.shl
                        (i32.const 1)
                        (i32.shr_u
                          (local.get $l1)
                          (i32.const 3))))))
                (i32.store offset=1050016
                  (i32.const 0)
                  (i32.or
                    (local.get $l5)
                    (local.get $l6)))
                (local.set $l5
                  (local.tee $l1
                    (i32.add
                      (i32.and
                        (local.get $l1)
                        (i32.const 248))
                      (i32.const 1049752))))
                (br $B54))
              (local.set $l5
                (i32.add
                  (local.tee $l1
                    (i32.and
                      (local.get $l1)
                      (i32.const 248)))
                  (i32.const 1049752)))
              (local.set $l1
                (i32.load
                  (i32.add
                    (local.get $l1)
                    (i32.const 1049760)))))
            (i32.store offset=8
              (local.get $l5)
              (local.get $p0))
            (i32.store offset=12
              (local.get $l1)
              (local.get $p0))
            (i32.store offset=12
              (local.get $p0)
              (local.get $l5))
            (i32.store offset=8
              (local.get $p0)
              (local.get $l1))
            (br $B51))
          (i32.store offset=4
            (local.get $l7)
            (i32.or
              (local.tee $p0
                (i32.add
                  (local.get $l1)
                  (local.get $l2)))
              (i32.const 3)))
          (i32.store offset=4
            (local.tee $p0
              (i32.add
                (local.get $l7)
                (local.get $p0)))
            (i32.or
              (i32.load offset=4
                (local.get $p0))
              (i32.const 1))))
        (br_if $B0
          (local.tee $p0
            (i32.add
              (local.get $l7)
              (i32.const 8)))))
      (block $B56
        (block $B57
          (block $B58
            (br_if $B58
              (i32.ge_u
                (local.tee $p0
                  (i32.load offset=1050024
                    (i32.const 0)))
                (local.get $l2)))
            (block $B59
              (br_if $B59
                (i32.gt_u
                  (local.tee $p0
                    (i32.load offset=1050028
                      (i32.const 0)))
                  (local.get $l2)))
              (br_if $B57
                (i32.eqz
                  (local.tee $l1
                    (i32.and
                      (local.tee $p0
                        (i32.add
                          (local.get $l2)
                          (i32.const 65583)))
                      (i32.const -65536)))))
              (local.set $l7
                (i32.load8_u offset=1049588
                  (i32.const 0)))
              (i32.store8 offset=1049588
                (i32.const 0)
                (i32.const 1))
              (local.set $l5
                (i32.const 1050064))
              (br_if $B57
                (i32.le_u
                  (i32.const 1114112)
                  (i32.const 1050064)))
              (br_if $B57
                (i32.gt_u
                  (local.get $l1)
                  (i32.sub
                    (i32.const 1114112)
                    (i32.const 1050064))))
              (br_if $B57
                (i32.and
                  (local.get $l7)
                  (i32.const 255)))
              (local.set $l8
                (i32.sub
                  (i32.const 1114112)
                  (i32.const 1050064)))
              (br $B56))
            (i32.store offset=1050028
              (i32.const 0)
              (local.tee $l1
                (i32.sub
                  (local.get $p0)
                  (local.get $l2))))
            (i32.store offset=1050036
              (i32.const 0)
              (local.tee $l7
                (i32.add
                  (local.tee $p0
                    (i32.load offset=1050036
                      (i32.const 0)))
                  (local.get $l2))))
            (i32.store offset=4
              (local.get $l7)
              (i32.or
                (local.get $l1)
                (i32.const 1)))
            (i32.store offset=4
              (local.get $p0)
              (i32.or
                (local.get $l2)
                (i32.const 3)))
            (local.set $p0
              (i32.add
                (local.get $p0)
                (i32.const 8)))
            (br $B0))
          (local.set $l1
            (i32.load offset=1050032
              (i32.const 0)))
          (block $B60
            (block $B61
              (br_if $B61
                (i32.gt_u
                  (local.tee $l7
                    (i32.sub
                      (local.get $p0)
                      (local.get $l2)))
                  (i32.const 15)))
              (i32.store offset=1050032
                (i32.const 0)
                (i32.const 0))
              (i32.store offset=1050024
                (i32.const 0)
                (i32.const 0))
              (i32.store offset=4
                (local.get $l1)
                (i32.or
                  (local.get $p0)
                  (i32.const 3)))
              (i32.store offset=4
                (local.tee $p0
                  (i32.add
                    (local.get $l1)
                    (local.get $p0)))
                (i32.or
                  (i32.load offset=4
                    (local.get $p0))
                  (i32.const 1)))
              (br $B60))
            (i32.store offset=1050024
              (i32.const 0)
              (local.get $l7))
            (i32.store offset=1050032
              (i32.const 0)
              (local.tee $l5
                (i32.add
                  (local.get $l1)
                  (local.get $l2))))
            (i32.store offset=4
              (local.get $l5)
              (i32.or
                (local.get $l7)
                (i32.const 1)))
            (i32.store
              (i32.add
                (local.get $l1)
                (local.get $p0))
              (local.get $l7))
            (i32.store offset=4
              (local.get $l1)
              (i32.or
                (local.get $l2)
                (i32.const 3))))
          (return
            (i32.add
              (local.get $l1)
              (i32.const 8))))
        (block $B62
          (br_if $B62
            (i32.ne
              (local.tee $l7
                (memory.grow
                  (i32.shr_u
                    (local.get $p0)
                    (i32.const 16))))
              (i32.const -1)))
          (return
            (i32.const 0)))
        (local.set $p0
          (i32.const 0))
        (br_if $B0
          (i32.eqz
            (local.tee $l5
              (i32.shl
                (local.get $l7)
                (i32.const 16)))))
        (local.set $l8
          (select
            (i32.add
              (local.get $l1)
              (i32.const -16))
            (local.get $l1)
            (i32.eq
              (local.get $l5)
              (i32.sub
                (i32.const 0)
                (local.get $l1))))))
      (i32.store offset=1050040
        (i32.const 0)
        (local.tee $p0
          (i32.add
            (i32.load offset=1050040
              (i32.const 0))
            (local.get $l8))))
      (i32.store offset=1050044
        (i32.const 0)
        (select
          (local.get $p0)
          (local.tee $l1
            (i32.load offset=1050044
              (i32.const 0)))
          (i32.gt_u
            (local.get $p0)
            (local.get $l1))))
      (block $B63
        (block $B64
          (block $B65
            (block $B66
              (block $B67
                (block $B68
                  (block $B69
                    (block $B70
                      (br_if $B70
                        (i32.eqz
                          (local.tee $l1
                            (i32.load offset=1050036
                              (i32.const 0)))))
                      (local.set $p0
                        (i32.const 1049736))
                      (loop $L71
                        (br_if $B69
                          (i32.eq
                            (local.get $l5)
                            (i32.add
                              (local.tee $l7
                                (i32.load
                                  (local.get $p0)))
                              (local.tee $l6
                                (i32.load offset=4
                                  (local.get $p0))))))
                        (br_if $L71
                          (local.tee $p0
                            (i32.load offset=8
                              (local.get $p0))))
                        (br $B68)))
                    (block $B72
                      (block $B73
                        (br_if $B73
                          (i32.eqz
                            (local.tee $p0
                              (i32.load offset=1050052
                                (i32.const 0)))))
                        (br_if $B72
                          (i32.ge_u
                            (local.get $l5)
                            (local.get $p0))))
                      (i32.store offset=1050052
                        (i32.const 0)
                        (local.get $l5)))
                    (i32.store offset=1050056
                      (i32.const 0)
                      (i32.const 4095))
                    (i32.store offset=1049740
                      (i32.const 0)
                      (local.get $l8))
                    (i32.store offset=1049736
                      (i32.const 0)
                      (local.get $l5))
                    (i32.store offset=1049764
                      (i32.const 0)
                      (i32.const 1049752))
                    (i32.store offset=1049772
                      (i32.const 0)
                      (i32.const 1049760))
                    (i32.store offset=1049760
                      (i32.const 0)
                      (i32.const 1049752))
                    (i32.store offset=1049780
                      (i32.const 0)
                      (i32.const 1049768))
                    (i32.store offset=1049768
                      (i32.const 0)
                      (i32.const 1049760))
                    (i32.store offset=1049788
                      (i32.const 0)
                      (i32.const 1049776))
                    (i32.store offset=1049776
                      (i32.const 0)
                      (i32.const 1049768))
                    (i32.store offset=1049796
                      (i32.const 0)
                      (i32.const 1049784))
                    (i32.store offset=1049784
                      (i32.const 0)
                      (i32.const 1049776))
                    (i32.store offset=1049804
                      (i32.const 0)
                      (i32.const 1049792))
                    (i32.store offset=1049792
                      (i32.const 0)
                      (i32.const 1049784))
                    (i32.store offset=1049812
                      (i32.const 0)
                      (i32.const 1049800))
                    (i32.store offset=1049800
                      (i32.const 0)
                      (i32.const 1049792))
                    (i32.store offset=1049820
                      (i32.const 0)
                      (i32.const 1049808))
                    (i32.store offset=1049808
                      (i32.const 0)
                      (i32.const 1049800))
                    (i32.store offset=1049748
                      (i32.const 0)
                      (i32.const 0))
                    (i32.store offset=1049828
                      (i32.const 0)
                      (i32.const 1049816))
                    (i32.store offset=1049816
                      (i32.const 0)
                      (i32.const 1049808))
                    (i32.store offset=1049824
                      (i32.const 0)
                      (i32.const 1049816))
                    (i32.store offset=1049836
                      (i32.const 0)
                      (i32.const 1049824))
                    (i32.store offset=1049832
                      (i32.const 0)
                      (i32.const 1049824))
                    (i32.store offset=1049844
                      (i32.const 0)
                      (i32.const 1049832))
                    (i32.store offset=1049840
                      (i32.const 0)
                      (i32.const 1049832))
                    (i32.store offset=1049852
                      (i32.const 0)
                      (i32.const 1049840))
                    (i32.store offset=1049848
                      (i32.const 0)
                      (i32.const 1049840))
                    (i32.store offset=1049860
                      (i32.const 0)
                      (i32.const 1049848))
                    (i32.store offset=1049856
                      (i32.const 0)
                      (i32.const 1049848))
                    (i32.store offset=1049868
                      (i32.const 0)
                      (i32.const 1049856))
                    (i32.store offset=1049864
                      (i32.const 0)
                      (i32.const 1049856))
                    (i32.store offset=1049876
                      (i32.const 0)
                      (i32.const 1049864))
                    (i32.store offset=1049872
                      (i32.const 0)
                      (i32.const 1049864))
                    (i32.store offset=1049884
                      (i32.const 0)
                      (i32.const 1049872))
                    (i32.store offset=1049880
                      (i32.const 0)
                      (i32.const 1049872))
                    (i32.store offset=1049892
                      (i32.const 0)
                      (i32.const 1049880))
                    (i32.store offset=1049900
                      (i32.const 0)
                      (i32.const 1049888))
                    (i32.store offset=1049888
                      (i32.const 0)
                      (i32.const 1049880))
                    (i32.store offset=1049908
                      (i32.const 0)
                      (i32.const 1049896))
                    (i32.store offset=1049896
                      (i32.const 0)
                      (i32.const 1049888))
                    (i32.store offset=1049916
                      (i32.const 0)
                      (i32.const 1049904))
                    (i32.store offset=1049904
                      (i32.const 0)
                      (i32.const 1049896))
                    (i32.store offset=1049924
                      (i32.const 0)
                      (i32.const 1049912))
                    (i32.store offset=1049912
                      (i32.const 0)
                      (i32.const 1049904))
                    (i32.store offset=1049932
                      (i32.const 0)
                      (i32.const 1049920))
                    (i32.store offset=1049920
                      (i32.const 0)
                      (i32.const 1049912))
                    (i32.store offset=1049940
                      (i32.const 0)
                      (i32.const 1049928))
                    (i32.store offset=1049928
                      (i32.const 0)
                      (i32.const 1049920))
                    (i32.store offset=1049948
                      (i32.const 0)
                      (i32.const 1049936))
                    (i32.store offset=1049936
                      (i32.const 0)
                      (i32.const 1049928))
                    (i32.store offset=1049956
                      (i32.const 0)
                      (i32.const 1049944))
                    (i32.store offset=1049944
                      (i32.const 0)
                      (i32.const 1049936))
                    (i32.store offset=1049964
                      (i32.const 0)
                      (i32.const 1049952))
                    (i32.store offset=1049952
                      (i32.const 0)
                      (i32.const 1049944))
                    (i32.store offset=1049972
                      (i32.const 0)
                      (i32.const 1049960))
                    (i32.store offset=1049960
                      (i32.const 0)
                      (i32.const 1049952))
                    (i32.store offset=1049980
                      (i32.const 0)
                      (i32.const 1049968))
                    (i32.store offset=1049968
                      (i32.const 0)
                      (i32.const 1049960))
                    (i32.store offset=1049988
                      (i32.const 0)
                      (i32.const 1049976))
                    (i32.store offset=1049976
                      (i32.const 0)
                      (i32.const 1049968))
                    (i32.store offset=1049996
                      (i32.const 0)
                      (i32.const 1049984))
                    (i32.store offset=1049984
                      (i32.const 0)
                      (i32.const 1049976))
                    (i32.store offset=1050004
                      (i32.const 0)
                      (i32.const 1049992))
                    (i32.store offset=1049992
                      (i32.const 0)
                      (i32.const 1049984))
                    (i32.store offset=1050012
                      (i32.const 0)
                      (i32.const 1050000))
                    (i32.store offset=1050000
                      (i32.const 0)
                      (i32.const 1049992))
                    (i32.store offset=1050036
                      (i32.const 0)
                      (local.tee $l1
                        (i32.add
                          (local.tee $p0
                            (i32.and
                              (i32.add
                                (local.get $l5)
                                (i32.const 15))
                              (i32.const -8)))
                          (i32.const -8))))
                    (i32.store offset=1050008
                      (i32.const 0)
                      (i32.const 1050000))
                    (i32.store offset=1050028
                      (i32.const 0)
                      (local.tee $l7
                        (i32.add
                          (i32.add
                            (i32.sub
                              (local.get $l5)
                              (local.get $p0))
                            (local.tee $p0
                              (i32.add
                                (local.get $l8)
                                (i32.const -40))))
                          (i32.const 8))))
                    (i32.store offset=4
                      (local.get $l1)
                      (i32.or
                        (local.get $l7)
                        (i32.const 1)))
                    (i32.store offset=4
                      (i32.add
                        (local.get $l5)
                        (local.get $p0))
                      (i32.const 40))
                    (i32.store offset=1050048
                      (i32.const 0)
                      (i32.const 2097152))
                    (br $B63))
                  (br_if $B68
                    (i32.ge_u
                      (local.get $l1)
                      (local.get $l5)))
                  (br_if $B68
                    (i32.gt_u
                      (local.get $l7)
                      (local.get $l1)))
                  (br_if $B67
                    (i32.eqz
                      (i32.load offset=12
                        (local.get $p0)))))
                (i32.store offset=1050052
                  (i32.const 0)
                  (select
                    (local.tee $p0
                      (i32.load offset=1050052
                        (i32.const 0)))
                    (local.get $l5)
                    (i32.lt_u
                      (local.get $p0)
                      (local.get $l5))))
                (local.set $l7
                  (i32.add
                    (local.get $l5)
                    (local.get $l8)))
                (local.set $p0
                  (i32.const 1049736))
                (block $B74
                  (block $B75
                    (block $B76
                      (loop $L77
                        (br_if $B76
                          (i32.eq
                            (local.tee $l6
                              (i32.load
                                (local.get $p0)))
                            (local.get $l7)))
                        (br_if $L77
                          (local.tee $p0
                            (i32.load offset=8
                              (local.get $p0))))
                        (br $B75)))
                    (br_if $B74
                      (i32.eqz
                        (i32.load offset=12
                          (local.get $p0)))))
                  (local.set $p0
                    (i32.const 1049736))
                  (block $B78
                    (loop $L79
                      (block $B80
                        (br_if $B80
                          (i32.gt_u
                            (local.tee $l7
                              (i32.load
                                (local.get $p0)))
                            (local.get $l1)))
                        (br_if $B78
                          (i32.lt_u
                            (local.get $l1)
                            (local.tee $l7
                              (i32.add
                                (local.get $l7)
                                (i32.load offset=4
                                  (local.get $p0)))))))
                      (local.set $p0
                        (i32.load offset=8
                          (local.get $p0)))
                      (br $L79)))
                  (i32.store offset=1050036
                    (i32.const 0)
                    (local.tee $l6
                      (i32.add
                        (local.tee $p0
                          (i32.and
                            (i32.add
                              (local.get $l5)
                              (i32.const 15))
                            (i32.const -8)))
                        (i32.const -8))))
                  (i32.store offset=1050028
                    (i32.const 0)
                    (local.tee $l4
                      (i32.add
                        (i32.add
                          (i32.sub
                            (local.get $l5)
                            (local.get $p0))
                          (local.tee $p0
                            (i32.add
                              (local.get $l8)
                              (i32.const -40))))
                        (i32.const 8))))
                  (i32.store offset=4
                    (local.get $l6)
                    (i32.or
                      (local.get $l4)
                      (i32.const 1)))
                  (i32.store offset=4
                    (i32.add
                      (local.get $l5)
                      (local.get $p0))
                    (i32.const 40))
                  (i32.store offset=1050048
                    (i32.const 0)
                    (i32.const 2097152))
                  (i32.store offset=4
                    (local.tee $l6
                      (select
                        (local.get $l1)
                        (local.tee $p0
                          (i32.add
                            (i32.and
                              (i32.add
                                (local.get $l7)
                                (i32.const -32))
                              (i32.const -8))
                            (i32.const -8)))
                        (i32.lt_u
                          (local.get $p0)
                          (i32.add
                            (local.get $l1)
                            (i32.const 16)))))
                    (i32.const 27))
                  (local.set $l9
                    (i64.load offset=1049736 align=4
                      (i32.const 0)))
                  (i64.store align=4
                    (i32.add
                      (local.get $l6)
                      (i32.const 16))
                    (i64.load offset=1049744 align=4
                      (i32.const 0)))
                  (i64.store align=4
                    (local.tee $p0
                      (i32.add
                        (local.get $l6)
                        (i32.const 8)))
                    (local.get $l9))
                  (i32.store offset=1049740
                    (i32.const 0)
                    (local.get $l8))
                  (i32.store offset=1049736
                    (i32.const 0)
                    (local.get $l5))
                  (i32.store offset=1049744
                    (i32.const 0)
                    (local.get $p0))
                  (i32.store offset=1049748
                    (i32.const 0)
                    (i32.const 0))
                  (local.set $p0
                    (i32.add
                      (local.get $l6)
                      (i32.const 28)))
                  (loop $L81
                    (i32.store
                      (local.get $p0)
                      (i32.const 7))
                    (br_if $L81
                      (i32.lt_u
                        (local.tee $p0
                          (i32.add
                            (local.get $p0)
                            (i32.const 4)))
                        (local.get $l7))))
                  (br_if $B63
                    (i32.eq
                      (local.get $l6)
                      (local.get $l1)))
                  (i32.store offset=4
                    (local.get $l6)
                    (i32.and
                      (i32.load offset=4
                        (local.get $l6))
                      (i32.const -2)))
                  (i32.store offset=4
                    (local.get $l1)
                    (i32.or
                      (local.tee $p0
                        (i32.sub
                          (local.get $l6)
                          (local.get $l1)))
                      (i32.const 1)))
                  (i32.store
                    (local.get $l6)
                    (local.get $p0))
                  (block $B82
                    (br_if $B82
                      (i32.lt_u
                        (local.get $p0)
                        (i32.const 256)))
                    (call $f57
                      (local.get $l1)
                      (local.get $p0))
                    (br $B63))
                  (block $B83
                    (block $B84
                      (br_if $B84
                        (i32.and
                          (local.tee $l7
                            (i32.load offset=1050016
                              (i32.const 0)))
                          (local.tee $l5
                            (i32.shl
                              (i32.const 1)
                              (i32.shr_u
                                (local.get $p0)
                                (i32.const 3))))))
                      (i32.store offset=1050016
                        (i32.const 0)
                        (i32.or
                          (local.get $l7)
                          (local.get $l5)))
                      (local.set $l7
                        (local.tee $p0
                          (i32.add
                            (i32.and
                              (local.get $p0)
                              (i32.const 248))
                            (i32.const 1049752))))
                      (br $B83))
                    (local.set $l7
                      (i32.add
                        (local.tee $p0
                          (i32.and
                            (local.get $p0)
                            (i32.const 248)))
                        (i32.const 1049752)))
                    (local.set $p0
                      (i32.load
                        (i32.add
                          (local.get $p0)
                          (i32.const 1049760)))))
                  (i32.store offset=8
                    (local.get $l7)
                    (local.get $l1))
                  (i32.store offset=12
                    (local.get $p0)
                    (local.get $l1))
                  (i32.store offset=12
                    (local.get $l1)
                    (local.get $l7))
                  (i32.store offset=8
                    (local.get $l1)
                    (local.get $p0))
                  (br $B63))
                (i32.store
                  (local.get $p0)
                  (local.get $l5))
                (i32.store offset=4
                  (local.get $p0)
                  (i32.add
                    (i32.load offset=4
                      (local.get $p0))
                    (local.get $l8)))
                (i32.store offset=4
                  (local.tee $l7
                    (i32.add
                      (i32.and
                        (i32.add
                          (local.get $l5)
                          (i32.const 15))
                        (i32.const -8))
                      (i32.const -8)))
                  (i32.or
                    (local.get $l2)
                    (i32.const 3)))
                (local.set $l2
                  (i32.sub
                    (local.tee $l1
                      (i32.add
                        (i32.and
                          (i32.add
                            (local.get $l6)
                            (i32.const 15))
                          (i32.const -8))
                        (i32.const -8)))
                    (local.tee $p0
                      (i32.add
                        (local.get $l7)
                        (local.get $l2)))))
                (br_if $B66
                  (i32.eq
                    (local.get $l1)
                    (i32.load offset=1050036
                      (i32.const 0))))
                (br_if $B65
                  (i32.eq
                    (local.get $l1)
                    (i32.load offset=1050032
                      (i32.const 0))))
                (block $B85
                  (br_if $B85
                    (i32.ne
                      (i32.and
                        (local.tee $l5
                          (i32.load offset=4
                            (local.get $l1)))
                        (i32.const 3))
                      (i32.const 1)))
                  (call $f21
                    (local.get $l1)
                    (local.tee $l5
                      (i32.and
                        (local.get $l5)
                        (i32.const -8))))
                  (local.set $l2
                    (i32.add
                      (local.get $l5)
                      (local.get $l2)))
                  (local.set $l5
                    (i32.load offset=4
                      (local.tee $l1
                        (i32.add
                          (local.get $l1)
                          (local.get $l5))))))
                (i32.store offset=4
                  (local.get $l1)
                  (i32.and
                    (local.get $l5)
                    (i32.const -2)))
                (i32.store offset=4
                  (local.get $p0)
                  (i32.or
                    (local.get $l2)
                    (i32.const 1)))
                (i32.store
                  (i32.add
                    (local.get $p0)
                    (local.get $l2))
                  (local.get $l2))
                (block $B86
                  (br_if $B86
                    (i32.lt_u
                      (local.get $l2)
                      (i32.const 256)))
                  (call $f57
                    (local.get $p0)
                    (local.get $l2))
                  (br $B64))
                (block $B87
                  (block $B88
                    (br_if $B88
                      (i32.and
                        (local.tee $l1
                          (i32.load offset=1050016
                            (i32.const 0)))
                        (local.tee $l5
                          (i32.shl
                            (i32.const 1)
                            (i32.shr_u
                              (local.get $l2)
                              (i32.const 3))))))
                    (i32.store offset=1050016
                      (i32.const 0)
                      (i32.or
                        (local.get $l1)
                        (local.get $l5)))
                    (local.set $l1
                      (local.tee $l2
                        (i32.add
                          (i32.and
                            (local.get $l2)
                            (i32.const 248))
                          (i32.const 1049752))))
                    (br $B87))
                  (local.set $l1
                    (i32.add
                      (local.tee $l2
                        (i32.and
                          (local.get $l2)
                          (i32.const 248)))
                      (i32.const 1049752)))
                  (local.set $l2
                    (i32.load
                      (i32.add
                        (local.get $l2)
                        (i32.const 1049760)))))
                (i32.store offset=8
                  (local.get $l1)
                  (local.get $p0))
                (i32.store offset=12
                  (local.get $l2)
                  (local.get $p0))
                (i32.store offset=12
                  (local.get $p0)
                  (local.get $l1))
                (i32.store offset=8
                  (local.get $p0)
                  (local.get $l2))
                (br $B64))
              (i32.store offset=4
                (local.get $p0)
                (i32.add
                  (local.get $l6)
                  (local.get $l8)))
              (i32.store offset=1050036
                (i32.const 0)
                (local.tee $l7
                  (i32.add
                    (local.tee $l1
                      (i32.and
                        (i32.add
                          (local.tee $p0
                            (i32.load offset=1050036
                              (i32.const 0)))
                          (i32.const 15))
                        (i32.const -8)))
                    (i32.const -8))))
              (i32.store offset=1050028
                (i32.const 0)
                (local.tee $l5
                  (i32.add
                    (i32.add
                      (i32.sub
                        (local.get $p0)
                        (local.get $l1))
                      (local.tee $l1
                        (i32.add
                          (i32.load offset=1050028
                            (i32.const 0))
                          (local.get $l8))))
                    (i32.const 8))))
              (i32.store offset=4
                (local.get $l7)
                (i32.or
                  (local.get $l5)
                  (i32.const 1)))
              (i32.store offset=4
                (i32.add
                  (local.get $p0)
                  (local.get $l1))
                (i32.const 40))
              (i32.store offset=1050048
                (i32.const 0)
                (i32.const 2097152))
              (br $B63))
            (i32.store offset=1050036
              (i32.const 0)
              (local.get $p0))
            (i32.store offset=1050028
              (i32.const 0)
              (local.tee $l2
                (i32.add
                  (i32.load offset=1050028
                    (i32.const 0))
                  (local.get $l2))))
            (i32.store offset=4
              (local.get $p0)
              (i32.or
                (local.get $l2)
                (i32.const 1)))
            (br $B64))
          (i32.store offset=1050032
            (i32.const 0)
            (local.get $p0))
          (i32.store offset=1050024
            (i32.const 0)
            (local.tee $l2
              (i32.add
                (i32.load offset=1050024
                  (i32.const 0))
                (local.get $l2))))
          (i32.store offset=4
            (local.get $p0)
            (i32.or
              (local.get $l2)
              (i32.const 1)))
          (i32.store
            (i32.add
              (local.get $p0)
              (local.get $l2))
            (local.get $l2)))
        (return
          (i32.add
            (local.get $l7)
            (i32.const 8))))
      (local.set $p0
        (i32.const 0))
      (br_if $B0
        (i32.le_u
          (local.tee $l1
            (i32.load offset=1050028
              (i32.const 0)))
          (local.get $l2)))
      (i32.store offset=1050028
        (i32.const 0)
        (local.tee $l1
          (i32.sub
            (local.get $l1)
            (local.get $l2))))
      (i32.store offset=1050036
        (i32.const 0)
        (local.tee $l7
          (i32.add
            (local.tee $p0
              (i32.load offset=1050036
                (i32.const 0)))
            (local.get $l2))))
      (i32.store offset=4
        (local.get $l7)
        (i32.or
          (local.get $l1)
          (i32.const 1)))
      (i32.store offset=4
        (local.get $p0)
        (i32.or
          (local.get $l2)
          (i32.const 3)))
      (return
        (i32.add
          (local.get $p0)
          (i32.const 8))))
    (local.get $p0))
  (func $f9 (type $t6)
    (call $f25
      (i32.const 1048904)
      (i32.const 35)
      (i32.const 1048924))
    (unreachable))
  (func $f10 (type $t2) (param $p0 i32) (param $p1 i32)
    (block $B0
      (br_if $B0
        (i32.eqz
          (local.get $p0)))
      (call $f23
        (local.get $p0)
        (local.get $p1))
      (unreachable))
    (call $f9)
    (unreachable))
  (func $count_vowels (type $t5) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32)
    (block $B0
      (br_if $B0
        (local.tee $l1
          (call $f59
            (local.get $p0))))
      (return
        (i32.const 0)))
    (local.set $l2
      (i32.const 0))
    (local.set $l3
      (i32.const 0))
    (loop $L1
      (local.set $l4
        (i32.const -4))
      (local.set $l5
        (i32.and
          (i32.load8_u
            (i32.add
              (local.get $p0)
              (local.get $l3)))
          (i32.const 255)))
      (block $B2
        (loop $L3
          (br_if $B2
            (local.tee $l7
              (i32.eq
                (i32.load8_u
                  (i32.add
                    (local.tee $l6
                      (local.get $l4))
                    (i32.const 1048580)))
                (local.get $l5))))
          (local.set $l4
            (i32.add
              (local.get $l6)
              (i32.const 1)))
          (br_if $L3
            (local.get $l6))))
      (local.set $l2
        (i32.add
          (local.get $l2)
          (local.get $l7)))
      (br_if $L1
        (i32.ne
          (local.tee $l3
            (i32.add
              (local.get $l3)
              (i32.const 1)))
          (local.get $l1))))
    (local.get $l2))
  (func $dealloc (type $t2) (param $p0 i32) (param $p1 i32)
    (call $f1
      (local.get $p0)
      (select
        (local.get $p1)
        (i32.const 1)
        (i32.gt_u
          (local.get $p1)
          (i32.const 1)))))
  (func $fib (type $t7) (param $p0 i32) (result i64)
    (local $l1 i64) (local $l2 i64) (local $l3 i64)
    (block $B0
      (br_if $B0
        (local.get $p0))
      (return
        (i64.const 0)))
    (local.set $l1
      (i64.const 1))
    (local.set $l2
      (i64.const 0))
    (loop $L1
      (local.set $l1
        (i64.add
          (local.get $l2)
          (local.tee $l3
            (local.get $l1))))
      (local.set $l2
        (local.get $l3))
      (br_if $L1
        (local.tee $p0
          (i32.add
            (local.get $p0)
            (i32.const -1)))))
    (local.get $l3))
  (func $shout (type $t5) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32)
    (global.set $g0
      (local.tee $l1
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (local.set $l2
      (i32.const 1))
    (block $B0
      (block $B1
        (block $B2
          (block $B3
            (br_if $B3
              (i32.eqz
                (local.tee $l3
                  (call $f59
                    (local.get $p0)))))
            (block $B4
              (block $B5
                (block $B6
                  (block $B7
                    (br_if $B7
                      (i32.eqz
                        (local.tee $l2
                          (call $f8
                            (local.get $l3)))))
                    (block $B8
                      (br_if $B8
                        (i32.eqz
                          (local.get $l3)))
                      (memory.copy
                        (local.get $l2)
                        (local.get $p0)
                        (local.get $l3)))
                    (local.set $p0
                      (i32.const 0))
                    (loop $L9
                      (i32.store8
                        (local.tee $l4
                          (i32.add
                            (local.get $l2)
                            (local.get $p0)))
                        (i32.xor
                          (select
                            (i32.const 32)
                            (i32.const 0)
                            (i32.lt_u
                              (i32.and
                                (i32.add
                                  (local.tee $l4
                                    (i32.load8_u
                                      (local.get $l4)))
                                  (i32.const -97))
                                (i32.const 255))
                              (i32.const 26)))
                          (local.get $l4)))
                      (br_if $L9
                        (i32.ne
                          (local.get $l3)
                          (local.tee $p0
                            (i32.add
                              (local.get $p0)
                              (i32.const 1))))))
                    (block $B10
                      (br_if $B10
                        (i32.gt_u
                          (local.get $l3)
                          (i32.const 7)))
                      (local.set $p0
                        (i32.const 0))
                      (loop $L11
                        (br_if $B1
                          (i32.eqz
                            (i32.load8_u
                              (i32.add
                                (local.get $l2)
                                (local.get $p0)))))
                        (br_if $L11
                          (i32.ne
                            (local.get $l3)
                            (local.tee $p0
                              (i32.add
                                (local.get $p0)
                                (i32.const 1)))))
                        (br $B3)))
                    (br_if $B6
                      (i32.eq
                        (local.tee $p0
                          (i32.and
                            (i32.add
                              (local.get $l2)
                              (i32.const 3))
                            (i32.const -4)))
                        (local.get $l2)))
                    (local.set $l4
                      (i32.sub
                        (local.get $p0)
                        (local.get $l2)))
                    (local.set $p0
                      (i32.const 0))
                    (loop $L12
                      (br_if $B1
                        (i32.eqz
                          (i32.load8_u
                            (i32.add
                              (local.get $l2)
                              (local.get $p0)))))
                      (br_if $L12
                        (i32.ne
                          (local.get $l4)
                          (local.tee $p0
                            (i32.add
                              (local.get $p0)
                              (i32.const 1))))))
                    (br_if $B4
                      (i32.gt_u
                        (local.get $l4)
                        (local.tee $l5
                          (i32.add
                            (local.get $l3)
                            (i32.const -8)))))
                    (br $B5))
                  (call $f10
                    (i32.const 1)
                    (local.get $l3))
                  (unreachable))
                (local.set $l5
                  (i32.add
                    (local.get $l3)
                    (i32.const -8)))
                (local.set $l4
                  (i32.const 0)))
              (loop $L13
                (br_if $B4
                  (i32.ne
                    (i32.and
                      (i32.and
                        (i32.or
                          (i32.sub
                            (i32.const 16843008)
                            (local.tee $l6
                              (i32.load
                                (local.tee $p0
                                  (i32.add
                                    (local.get $l2)
                                    (local.get $l4))))))
                          (local.get $l6))
                        (i32.or
                          (i32.sub
                            (i32.const 16843008)
                            (local.tee $p0
                              (i32.load
                                (i32.add
                                  (local.get $p0)
                                  (i32.const 4)))))
                          (local.get $p0)))
                      (i32.const -2139062144))
                    (i32.const -2139062144)))
                (br_if $L13
                  (i32.le_u
                    (local.tee $l4
                      (i32.add
                        (local.get $l4)
                        (i32.const 8)))
                    (local.get $l5)))))
            (br_if $B3
              (i32.eq
                (local.get $l3)
                (local.get $l4)))
            (local.set $l5
              (i32.sub
                (local.get $l3)
                (local.get $l4)))
            (local.set $l6
              (i32.add
                (local.get $l2)
                (local.get $l4)))
            (local.set $p0
              (i32.const 0))
            (loop $L14
              (br_if $B2
                (i32.eqz
                  (i32.load8_u
                    (i32.add
                      (local.get $l6)
                      (local.get $p0)))))
              (br_if $L14
                (i32.ne
                  (local.get $l5)
                  (local.tee $p0
                    (i32.add
                      (local.get $p0)
                      (i32.const 1)))))))
          (call $f15
            (local.get $l1)
            (local.get $l3)
            (local.get $l2)
            (i32.add
              (local.get $l3)
              (i32.const 1)))
          (br_if $B0
            (i32.eq
              (i32.load
                (local.get $l1))
              (i32.const 1)))
          (i32.store8
            (i32.add
              (local.tee $p0
                (i32.load offset=4
                  (local.get $l1)))
              (local.get $l3))
            (i32.const 0))
          (global.set $g0
            (i32.add
              (local.get $l1)
              (i32.const 16)))
          (return
            (local.get $p0)))
        (local.set $p0
          (i32.add
            (local.get $p0)
            (local.get $l4))))
      (i32.store offset=12
        (local.get $l1)
        (local.get $p0))
      (i32.store offset=8
        (local.get $l1)
        (local.get $l3))
      (i32.store offset=4
        (local.get $l1)
        (local.get $l2))
      (i32.store
        (local.get $l1)
        (local.get $l3))
      (call $f16
        (local.get $l1))
      (unreachable))
    (call $f10
      (i32.load offset=4
        (local.get $l1))
      (i32.load offset=8
        (local.get $l1)))
    (unreachable))
  (func $f15 (type $t8) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32)
    (local $l4 i32)
    (local.set $l4
      (i32.const 0))
    (block $B0
      (block $B1
        (br_if $B1
          (i32.ge_s
            (local.get $p3)
            (i32.const 0)))
        (local.set $p1
          (i32.const 1))
        (local.set $p2
          (i32.const 4))
        (br $B0))
      (block $B2
        (block $B3
          (br_if $B3
            (i32.eqz
              (local.get $p1)))
          (local.set $l4
            (call $f20
              (local.get $p2)
              (local.get $p1)
              (local.get $p3)))
          (br $B2))
        (local.set $l4
          (call $f8
            (local.get $p3))))
      (block $B4
        (block $B5
          (br_if $B5
            (local.get $l4))
          (local.set $p1
            (i32.const 1))
          (i32.store offset=4
            (local.get $p0)
            (i32.const 1))
          (br $B4))
        (i32.store offset=4
          (local.get $p0)
          (local.get $l4))
        (local.set $p1
          (i32.const 0)))
      (local.set $p2
        (i32.const 8))
      (local.set $l4
        (local.get $p3)))
    (i32.store
      (i32.add
        (local.get $p0)
        (local.get $p2))
      (local.get $l4))
    (i32.store
      (local.get $p0)
      (local.get $p1)))
  (func $f16 (type $t3) (param $p0 i32)
    (local $l1 i32)
    (global.set $g0
      (local.tee $l1
        (i32.sub
          (global.get $g0)
          (i32.const 32))))
    (i32.store offset=4
      (local.get $l1)
      (i32.const 43))
    (i32.store
      (local.get $l1)
      (i32.const 1048600))
    (i32.store offset=12
      (local.get $l1)
      (i32.const 1048584))
    (i32.store offset=8
      (local.get $l1)
      (local.get $p0))
    (i64.store offset=24
      (local.get $l1)
      (i64.or
        (i64.shl
          (i64.extend_i32_u
            (i32.const 1))
          (i64.const 32))
        (i64.extend_i32_u
          (i32.add
            (local.get $l1)
            (i32.const 8)))))
    (i64.store offset=16
      (local.get $l1)
      (i64.or
        (i64.shl
          (i64.extend_i32_u
            (i32.const 2))
          (i64.const 32))
        (i64.extend_i32_u
          (local.get $l1))))
    (call $f25
      (i32.const 1048651)
      (i32.add
        (local.get $l1)
        (i32.const 16))
      (i32.const 1048888))
    (unreachable))
  (func $sum_bytes (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32)
    (local.set $l2
      (i32.const 0))
    (block $B0
      (br_if $B0
        (i32.eqz
          (local.get $p1)))
      (loop $L1
        (local.set $l2
          (i32.add
            (local.get $l2)
            (i32.load8_u
              (local.get $p0))))
        (local.set $p0
          (i32.add
            (local.get $p0)
            (i32.const 1)))
        (br_if $L1
          (local.tee $p1
            (i32.add
              (local.get $p1)
              (i32.const -1))))))
    (local.get $l2))
  (func $f18 (type $t3) (param $p0 i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32)
    (local.set $l3
      (i32.add
        (local.tee $l1
          (i32.add
            (local.get $p0)
            (i32.const -8)))
        (local.tee $p0
          (i32.and
            (local.tee $l2
              (i32.load
                (i32.add
                  (local.get $p0)
                  (i32.const -4))))
            (i32.const -8)))))
    (block $B0
      (block $B1
        (br_if $B1
          (i32.and
            (local.get $l2)
            (i32.const 1)))
        (br_if $B0
          (i32.eqz
            (i32.and
              (local.get $l2)
              (i32.const 2))))
        (local.set $p0
          (i32.add
            (local.tee $l2
              (i32.load
                (local.get $l1)))
            (local.get $p0)))
        (block $B2
          (br_if $B2
            (i32.ne
              (local.tee $l1
                (i32.sub
                  (local.get $l1)
                  (local.get $l2)))
              (i32.load offset=1050032
                (i32.const 0))))
          (br_if $B1
            (i32.ne
              (i32.and
                (i32.load offset=4
                  (local.get $l3))
                (i32.const 3))
              (i32.const 3)))
          (i32.store offset=1050024
            (i32.const 0)
            (local.get $p0))
          (i32.store offset=4
            (local.get $l3)
            (i32.and
              (i32.load offset=4
                (local.get $l3))
              (i32.const -2)))
          (i32.store offset=4
            (local.get $l1)
            (i32.or
              (local.get $p0)
              (i32.const 1)))
          (i32.store
            (local.get $l3)
            (local.get $p0))
          (return))
        (call $f21
          (local.get $l1)
          (local.get $l2)))
      (block $B3
        (block $B4
          (block $B5
            (block $B6
              (block $B7
                (block $B8
                  (block $B9
                    (block $B10
                      (br_if $B10
                        (i32.and
                          (local.tee $l2
                            (i32.load offset=4
                              (local.get $l3)))
                          (i32.const 2)))
                      (br_if $B8
                        (i32.eq
                          (local.get $l3)
                          (i32.load offset=1050036
                            (i32.const 0))))
                      (br_if $B7
                        (i32.eq
                          (local.get $l3)
                          (i32.load offset=1050032
                            (i32.const 0))))
                      (call $f21
                        (local.get $l3)
                        (local.tee $l2
                          (i32.and
                            (local.get $l2)
                            (i32.const -8))))
                      (i32.store offset=4
                        (local.get $l1)
                        (i32.or
                          (local.tee $p0
                            (i32.add
                              (local.get $l2)
                              (local.get $p0)))
                          (i32.const 1)))
                      (i32.store
                        (i32.add
                          (local.get $l1)
                          (local.get $p0))
                        (local.get $p0))
                      (br_if $B9
                        (i32.ne
                          (local.get $l1)
                          (i32.load offset=1050032
                            (i32.const 0))))
                      (i32.store offset=1050024
                        (i32.const 0)
                        (local.get $p0))
                      (return))
                    (i32.store offset=4
                      (local.get $l3)
                      (i32.and
                        (local.get $l2)
                        (i32.const -2)))
                    (i32.store offset=4
                      (local.get $l1)
                      (i32.or
                        (local.get $p0)
                        (i32.const 1)))
                    (i32.store
                      (i32.add
                        (local.get $l1)
                        (local.get $p0))
                      (local.get $p0)))
                  (br_if $B4
                    (i32.lt_u
                      (local.get $p0)
                      (i32.const 256)))
                  (call $f57
                    (local.get $l1)
                    (local.get $p0))
                  (i32.store offset=1050056
                    (i32.const 0)
                    (local.tee $l1
                      (i32.add
                        (i32.load offset=1050056
                          (i32.const 0))
                        (i32.const -1))))
                  (br_if $B0
                    (local.get $l1))
                  (br_if $B6
                    (local.tee $p0
                      (i32.load offset=1049744
                        (i32.const 0))))
                  (local.set $l1
                    (i32.const 4095))
                  (br $B5))
                (i32.store offset=1050036
                  (i32.const 0)
                  (local.get $l1))
                (i32.store offset=1050028
                  (i32.const 0)
                  (local.tee $p0
                    (i32.add
                      (i32.load offset=1050028
                        (i32.const 0))
                      (local.get $p0))))
                (i32.store offset=4
                  (local.get $l1)
                  (i32.or
                    (local.get $p0)
                    (i32.const 1)))
                (block $B11
                  (br_if $B11
                    (i32.ne
                      (local.get $l1)
                      (i32.load offset=1050032
                        (i32.const 0))))
                  (i32.store offset=1050024
                    (i32.const 0)
                    (i32.const 0))
                  (i32.store offset=1050032
                    (i32.const 0)
                    (i32.const 0)))
                (br_if $B0
                  (i32.le_u
                    (local.get $p0)
                    (local.tee $l2
                      (i32.load offset=1050048
                        (i32.const 0)))))
                (br_if $B0
                  (i32.eqz
                    (local.tee $p0
                      (i32.load offset=1050036
                        (i32.const 0)))))
                (br_if $B3
                  (i32.lt_u
                    (local.tee $l4
                      (i32.load offset=1050028
                        (i32.const 0)))
                    (i32.const 41)))
                (local.set $l1
                  (i32.const 1049736))
                (loop $L12
                  (block $B13
                    (br_if $B13
                      (i32.gt_u
                        (local.tee $l3
                          (i32.load
                            (local.get $l1)))
                        (local.get $p0)))
                    (br_if $B3
                      (i32.lt_u
                        (local.get $p0)
                        (i32.add
                          (local.get $l3)
                          (i32.load offset=4
                            (local.get $l1))))))
                  (local.set $l1
                    (i32.load offset=8
                      (local.get $l1)))
                  (br $L12)))
              (i32.store offset=1050032
                (i32.const 0)
                (local.get $l1))
              (i32.store offset=1050024
                (i32.const 0)
                (local.tee $p0
                  (i32.add
                    (i32.load offset=1050024
                      (i32.const 0))
                    (local.get $p0))))
              (i32.store offset=4
                (local.get $l1)
                (i32.or
                  (local.get $p0)
                  (i32.const 1)))
              (i32.store
                (i32.add
                  (local.get $l1)
                  (local.get $p0))
                (local.get $p0))
              (return))
            (local.set $l1
              (i32.const 0))
            (loop $L14
              (local.set $l1
                (i32.add
                  (local.get $l1)
                  (i32.const 1)))
              (br_if $L14
                (local.tee $p0
                  (i32.load offset=8
                    (local.get $p0)))))
            (local.set $l1
              (select
                (local.get $l1)
                (i32.const 4095)
                (i32.gt_u
                  (local.get $l1)
                  (i32.const 4095)))))
          (i32.store offset=1050056
            (i32.const 0)
            (local.get $l1))
          (return))
        (block $B15
          (block $B16
            (br_if $B16
              (i32.and
                (local.tee $l3
                  (i32.load offset=1050016
                    (i32.const 0)))
                (local.tee $l2
                  (i32.shl
                    (i32.const 1)
                    (i32.shr_u
                      (local.get $p0)
                      (i32.const 3))))))
            (i32.store offset=1050016
              (i32.const 0)
              (i32.or
                (local.get $l3)
                (local.get $l2)))
            (local.set $l3
              (local.tee $p0
                (i32.add
                  (i32.and
                    (local.get $p0)
                    (i32.const 248))
                  (i32.const 1049752))))
            (br $B15))
          (local.set $l3
            (i32.add
              (local.tee $p0
                (i32.and
                  (local.get $p0)
                  (i32.const 248)))
              (i32.const 1049752)))
          (local.set $p0
            (i32.load
              (i32.add
                (local.get $p0)
                (i32.const 1049760)))))
        (i32.store offset=8
          (local.get $l3)
          (local.get $l1))
        (i32.store offset=12
          (local.get $p0)
          (local.get $l1))
        (i32.store offset=12
          (local.get $l1)
          (local.get $l3))
        (i32.store offset=8
          (local.get $l1)
          (local.get $p0))
        (return))
      (block $B17
        (block $B18
          (br_if $B18
            (local.tee $p0
              (i32.load offset=1049744
                (i32.const 0))))
          (local.set $l1
            (i32.const 4095))
          (br $B17))
        (local.set $l1
          (i32.const 0))
        (loop $L19
          (local.set $l1
            (i32.add
              (local.get $l1)
              (i32.const 1)))
          (br_if $L19
            (local.tee $p0
              (i32.load offset=8
                (local.get $p0)))))
        (local.set $l1
          (select
            (local.get $l1)
            (i32.const 4095)
            (i32.gt_u
              (local.get $l1)
              (i32.const 4095)))))
      (i32.store offset=1050056
        (i32.const 0)
        (local.get $l1))
      (br_if $B0
        (i32.le_u
          (local.get $l4)
          (local.get $l2)))
      (i32.store offset=1050048
        (i32.const 0)
        (i32.const -1))))
  (func $f19 (type $t2) (param $p0 i32) (param $p1 i32)
    (call $f25
      (local.get $p0)
      (i32.const 93)
      (local.get $p1))
    (unreachable))
  (func $f20 (type $t0) (param $p0 i32) (param $p1 i32) (param $p2 i32) (result i32)
    (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32)
    (block $B0
      (block $B1
        (block $B2
          (block $B3
            (block $B4
              (block $B5
                (br_if $B5
                  (i32.lt_u
                    (local.tee $l5
                      (i32.and
                        (local.tee $l4
                          (i32.load
                            (local.tee $l3
                              (i32.add
                                (local.get $p0)
                                (i32.const -4)))))
                        (i32.const -8)))
                    (i32.add
                      (select
                        (i32.const 4)
                        (i32.const 8)
                        (local.tee $l6
                          (i32.and
                            (local.get $l4)
                            (i32.const 3))))
                      (local.get $p1))))
                (block $B6
                  (br_if $B6
                    (i32.eqz
                      (local.get $l6)))
                  (br_if $B4
                    (i32.gt_u
                      (local.get $l5)
                      (i32.add
                        (local.get $p1)
                        (i32.const 39)))))
                (local.set $p1
                  (select
                    (i32.const 16)
                    (i32.and
                      (i32.add
                        (local.get $p2)
                        (i32.const 11))
                      (i32.const -8))
                    (i32.lt_u
                      (local.get $p2)
                      (i32.const 11))))
                (local.set $l7
                  (i32.add
                    (local.get $p0)
                    (i32.const -8)))
                (block $B7
                  (br_if $B7
                    (local.get $l6))
                  (br_if $B0
                    (i32.lt_u
                      (local.get $p1)
                      (i32.const 256)))
                  (br_if $B0
                    (i32.eqz
                      (local.get $l7)))
                  (br_if $B0
                    (i32.le_u
                      (local.get $l5)
                      (local.get $p1)))
                  (br_if $B1
                    (i32.le_u
                      (i32.sub
                        (local.get $l5)
                        (local.get $p1))
                      (i32.const 131072)))
                  (br $B0))
                (local.set $l6
                  (i32.add
                    (local.get $l7)
                    (local.get $l5)))
                (block $B8
                  (block $B9
                    (br_if $B9
                      (i32.ge_u
                        (local.get $l5)
                        (local.get $p1)))
                    (br_if $B8
                      (i32.eq
                        (local.get $l6)
                        (i32.load offset=1050036
                          (i32.const 0))))
                    (block $B10
                      (br_if $B10
                        (i32.eq
                          (local.get $l6)
                          (i32.load offset=1050032
                            (i32.const 0))))
                      (br_if $B0
                        (i32.and
                          (local.tee $l4
                            (i32.load offset=4
                              (local.get $l6)))
                          (i32.const 2)))
                      (br_if $B0
                        (i32.lt_u
                          (local.tee $l5
                            (i32.add
                              (local.tee $l4
                                (i32.and
                                  (local.get $l4)
                                  (i32.const -8)))
                              (local.get $l5)))
                          (local.get $p1)))
                      (call $f21
                        (local.get $l6)
                        (local.get $l4))
                      (block $B11
                        (br_if $B11
                          (i32.lt_u
                            (local.tee $l6
                              (i32.sub
                                (local.get $l5)
                                (local.get $p1)))
                            (i32.const 16)))
                        (i32.store
                          (local.get $l3)
                          (i32.or
                            (i32.or
                              (local.get $p1)
                              (i32.and
                                (i32.load
                                  (local.get $l3))
                                (i32.const 1)))
                            (i32.const 2)))
                        (i32.store offset=4
                          (local.tee $p1
                            (i32.add
                              (local.get $l7)
                              (local.get $p1)))
                          (i32.or
                            (local.get $l6)
                            (i32.const 3)))
                        (i32.store offset=4
                          (local.tee $l5
                            (i32.add
                              (local.get $l7)
                              (local.get $l5)))
                          (i32.or
                            (i32.load offset=4
                              (local.get $l5))
                            (i32.const 1)))
                        (call $f22
                          (local.get $p1)
                          (local.get $l6))
                        (br $B2))
                      (i32.store
                        (local.get $l3)
                        (i32.or
                          (i32.or
                            (local.get $l5)
                            (i32.and
                              (i32.load
                                (local.get $l3))
                              (i32.const 1)))
                          (i32.const 2)))
                      (i32.store offset=4
                        (local.tee $l5
                          (i32.add
                            (local.get $l7)
                            (local.get $l5)))
                        (i32.or
                          (i32.load offset=4
                            (local.get $l5))
                          (i32.const 1)))
                      (br $B2))
                    (br_if $B0
                      (i32.lt_u
                        (local.tee $l5
                          (i32.add
                            (i32.load offset=1050024
                              (i32.const 0))
                            (local.get $l5)))
                        (local.get $p1)))
                    (block $B12
                      (block $B13
                        (br_if $B13
                          (i32.gt_u
                            (local.tee $l6
                              (i32.sub
                                (local.get $l5)
                                (local.get $p1)))
                            (i32.const 15)))
                        (i32.store
                          (local.get $l3)
                          (i32.or
                            (i32.or
                              (i32.and
                                (local.get $l4)
                                (i32.const 1))
                              (local.get $l5))
                            (i32.const 2)))
                        (i32.store offset=4
                          (local.tee $l5
                            (i32.add
                              (local.get $l7)
                              (local.get $l5)))
                          (i32.or
                            (i32.load offset=4
                              (local.get $l5))
                            (i32.const 1)))
                        (local.set $l6
                          (i32.const 0))
                        (local.set $p1
                          (i32.const 0))
                        (br $B12))
                      (i32.store
                        (local.get $l3)
                        (i32.or
                          (i32.or
                            (local.get $p1)
                            (i32.and
                              (local.get $l4)
                              (i32.const 1)))
                          (i32.const 2)))
                      (i32.store offset=4
                        (local.tee $p1
                          (i32.add
                            (local.get $l7)
                            (local.get $p1)))
                        (i32.or
                          (local.get $l6)
                          (i32.const 1)))
                      (i32.store
                        (local.tee $l5
                          (i32.add
                            (local.get $l7)
                            (local.get $l5)))
                        (local.get $l6))
                      (i32.store offset=4
                        (local.get $l5)
                        (i32.and
                          (i32.load offset=4
                            (local.get $l5))
                          (i32.const -2))))
                    (i32.store offset=1050032
                      (i32.const 0)
                      (local.get $p1))
                    (i32.store offset=1050024
                      (i32.const 0)
                      (local.get $l6))
                    (br $B2))
                  (br_if $B2
                    (i32.le_u
                      (local.tee $l5
                        (i32.sub
                          (local.get $l5)
                          (local.get $p1)))
                      (i32.const 15)))
                  (i32.store
                    (local.get $l3)
                    (i32.or
                      (i32.or
                        (local.get $p1)
                        (i32.and
                          (local.get $l4)
                          (i32.const 1)))
                      (i32.const 2)))
                  (i32.store offset=4
                    (local.tee $p1
                      (i32.add
                        (local.get $l7)
                        (local.get $p1)))
                    (i32.or
                      (local.get $l5)
                      (i32.const 3)))
                  (i32.store offset=4
                    (local.get $l6)
                    (i32.or
                      (i32.load offset=4
                        (local.get $l6))
                      (i32.const 1)))
                  (call $f22
                    (local.get $p1)
                    (local.get $l5))
                  (br $B2))
                (br_if $B3
                  (i32.gt_u
                    (local.tee $l5
                      (i32.add
                        (i32.load offset=1050028
                          (i32.const 0))
                        (local.get $l5)))
                    (local.get $p1)))
                (br $B0))
              (call $f19
                (i32.const 1049328)
                (i32.const 1049376))
              (unreachable))
            (call $f19
              (i32.const 1049392)
              (i32.const 1049440))
            (unreachable))
          (i32.store
            (local.get $l3)
            (i32.or
              (i32.or
                (local.get $p1)
                (i32.and
                  (local.get $l4)
                  (i32.const 1)))
              (i32.const 2)))
          (i32.store offset=4
            (local.tee $l6
              (i32.add
                (local.get $l7)
                (local.get $p1)))
            (i32.or
              (local.tee $l5
                (i32.sub
                  (local.get $l5)
                  (local.get $p1)))
              (i32.const 1)))
          (i32.store offset=1050028
            (i32.const 0)
            (local.get $l5))
          (i32.store offset=1050036
            (i32.const 0)
            (local.get $l6)))
        (br_if $B0
          (i32.eqz
            (local.get $l7))))
      (return
        (local.get $p0)))
    (block $B14
      (br_if $B14
        (local.tee $l5
          (call $f8
            (local.get $p2))))
      (return
        (i32.const 0)))
    (block $B15
      (br_if $B15
        (i32.eqz
          (local.tee $p2
            (select
              (local.get $p2)
              (local.tee $p1
                (i32.add
                  (select
                    (i32.const -4)
                    (i32.const -8)
                    (i32.and
                      (local.tee $p1
                        (i32.load
                          (local.get $l3)))
                      (i32.const 3)))
                  (i32.and
                    (local.get $p1)
                    (i32.const -8))))
              (i32.lt_u
                (local.get $p2)
                (local.get $p1))))))
      (memory.copy
        (local.get $l5)
        (local.get $p0)
        (local.get $p2)))
    (call $f18
      (local.get $p0))
    (local.get $l5))
  (func $f21 (type $t2) (param $p0 i32) (param $p1 i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32)
    (local.set $l2
      (i32.load offset=12
        (local.get $p0)))
    (block $B0
      (block $B1
        (block $B2
          (block $B3
            (br_if $B3
              (i32.lt_u
                (local.get $p1)
                (i32.const 256)))
            (local.set $l3
              (i32.load offset=24
                (local.get $p0)))
            (block $B4
              (block $B5
                (block $B6
                  (br_if $B6
                    (i32.ne
                      (local.get $l2)
                      (local.get $p0)))
                  (br_if $B5
                    (local.tee $p1
                      (i32.load
                        (i32.add
                          (local.get $p0)
                          (select
                            (i32.const 20)
                            (i32.const 16)
                            (local.tee $l2
                              (i32.load offset=20
                                (local.get $p0))))))))
                  (local.set $l2
                    (i32.const 0))
                  (br $B4))
                (i32.store offset=12
                  (local.tee $p1
                    (i32.load offset=8
                      (local.get $p0)))
                  (local.get $l2))
                (i32.store offset=8
                  (local.get $l2)
                  (local.get $p1))
                (br $B4))
              (local.set $l4
                (select
                  (i32.add
                    (local.get $p0)
                    (i32.const 20))
                  (i32.add
                    (local.get $p0)
                    (i32.const 16))
                  (local.get $l2)))
              (loop $L7
                (local.set $l5
                  (local.get $l4))
                (local.set $l4
                  (select
                    (i32.add
                      (local.tee $l2
                        (local.get $p1))
                      (i32.const 20))
                    (i32.add
                      (local.get $l2)
                      (i32.const 16))
                    (local.tee $p1
                      (i32.load offset=20
                        (local.get $l2)))))
                (br_if $L7
                  (local.tee $p1
                    (i32.load
                      (i32.add
                        (local.get $l2)
                        (select
                          (i32.const 20)
                          (i32.const 16)
                          (local.get $p1)))))))
              (i32.store
                (local.get $l5)
                (i32.const 0)))
            (br_if $B1
              (i32.eqz
                (local.get $l3)))
            (block $B8
              (block $B9
                (br_if $B9
                  (i32.eq
                    (local.get $p0)
                    (i32.load
                      (local.tee $p1
                        (i32.add
                          (i32.shl
                            (i32.load offset=28
                              (local.get $p0))
                            (i32.const 2))
                          (i32.const 1049608))))))
                (br_if $B8
                  (i32.eq
                    (i32.load offset=16
                      (local.get $l3))
                    (local.get $p0)))
                (i32.store offset=20
                  (local.get $l3)
                  (local.get $l2))
                (br_if $B2
                  (local.get $l2))
                (br $B1))
              (i32.store
                (local.get $p1)
                (local.get $l2))
              (br_if $B0
                (i32.eqz
                  (local.get $l2)))
              (br $B2))
            (i32.store offset=16
              (local.get $l3)
              (local.get $l2))
            (br_if $B2
              (local.get $l2))
            (br $B1))
          (block $B10
            (br_if $B10
              (i32.eq
                (local.get $l2)
                (local.tee $l4
                  (i32.load offset=8
                    (local.get $p0)))))
            (i32.store offset=12
              (local.get $l4)
              (local.get $l2))
            (i32.store offset=8
              (local.get $l2)
              (local.get $l4))
            (return))
          (i32.store offset=1050016
            (i32.const 0)
            (i32.and
              (i32.load offset=1050016
                (i32.const 0))
              (i32.rotl
                (i32.const -2)
                (i32.shr_u
                  (local.get $p1)
                  (i32.const 3)))))
          (return))
        (i32.store offset=24
          (local.get $l2)
          (local.get $l3))
        (block $B11
          (br_if $B11
            (i32.eqz
              (local.tee $p1
                (i32.load offset=16
                  (local.get $p0)))))
          (i32.store offset=16
            (local.get $l2)
            (local.get $p1))
          (i32.store offset=24
            (local.get $p1)
            (local.get $l2)))
        (br_if $B1
          (i32.eqz
            (local.tee $p1
              (i32.load offset=20
                (local.get $p0)))))
        (i32.store offset=20
          (local.get $l2)
          (local.get $p1))
        (i32.store offset=24
          (local.get $p1)
          (local.get $l2))
        (return))
      (return))
    (i32.store offset=1050020
      (i32.const 0)
      (i32.and
        (i32.load offset=1050020
          (i32.const 0))
        (i32.rotl
          (i32.const -2)
          (i32.load offset=28
            (local.get $p0))))))
  (func $f22 (type $t2) (param $p0 i32) (param $p1 i32)
    (local $l2 i32) (local $l3 i32)
    (local.set $l2
      (i32.add
        (local.get $p0)
        (local.get $p1)))
    (block $B0
      (block $B1
        (block $B2
          (br_if $B2
            (i32.and
              (local.tee $l3
                (i32.load offset=4
                  (local.get $p0)))
              (i32.const 1)))
          (br_if $B1
            (i32.eqz
              (i32.and
                (local.get $l3)
                (i32.const 2))))
          (local.set $p1
            (i32.add
              (local.tee $l3
                (i32.load
                  (local.get $p0)))
              (local.get $p1)))
          (block $B3
            (br_if $B3
              (i32.ne
                (local.tee $p0
                  (i32.sub
                    (local.get $p0)
                    (local.get $l3)))
                (i32.load offset=1050032
                  (i32.const 0))))
            (br_if $B2
              (i32.ne
                (i32.and
                  (i32.load offset=4
                    (local.get $l2))
                  (i32.const 3))
                (i32.const 3)))
            (i32.store offset=1050024
              (i32.const 0)
              (local.get $p1))
            (i32.store offset=4
              (local.get $l2)
              (i32.and
                (i32.load offset=4
                  (local.get $l2))
                (i32.const -2)))
            (i32.store offset=4
              (local.get $p0)
              (i32.or
                (local.get $p1)
                (i32.const 1)))
            (i32.store
              (local.get $l2)
              (local.get $p1))
            (return))
          (call $f21
            (local.get $p0)
            (local.get $l3)))
        (block $B4
          (block $B5
            (block $B6
              (br_if $B6
                (i32.and
                  (local.tee $l3
                    (i32.load offset=4
                      (local.get $l2)))
                  (i32.const 2)))
              (br_if $B4
                (i32.eq
                  (local.get $l2)
                  (i32.load offset=1050036
                    (i32.const 0))))
              (br_if $B0
                (i32.eq
                  (local.get $l2)
                  (i32.load offset=1050032
                    (i32.const 0))))
              (call $f21
                (local.get $l2)
                (local.tee $l3
                  (i32.and
                    (local.get $l3)
                    (i32.const -8))))
              (i32.store offset=4
                (local.get $p0)
                (i32.or
                  (local.tee $p1
                    (i32.add
                      (local.get $l3)
                      (local.get $p1)))
                  (i32.const 1)))
              (i32.store
                (i32.add
                  (local.get $p0)
                  (local.get $p1))
                (local.get $p1))
              (br_if $B5
                (i32.ne
                  (local.get $p0)
                  (i32.load offset=1050032
                    (i32.const 0))))
              (i32.store offset=1050024
                (i32.const 0)
                (local.get $p1))
              (return))
            (i32.store offset=4
              (local.get $l2)
              (i32.and
                (local.get $l3)
                (i32.const -2)))
            (i32.store offset=4
              (local.get $p0)
              (i32.or
                (local.get $p1)
                (i32.const 1)))
            (i32.store
              (i32.add
                (local.get $p0)
                (local.get $p1))
              (local.get $p1)))
          (block $B7
            (br_if $B7
              (i32.lt_u
                (local.get $p1)
                (i32.const 256)))
            (call $f57
              (local.get $p0)
              (local.get $p1))
            (return))
          (block $B8
            (block $B9
              (br_if $B9
                (i32.and
                  (local.tee $l2
                    (i32.load offset=1050016
                      (i32.const 0)))
                  (local.tee $l3
                    (i32.shl
                      (i32.const 1)
                      (i32.shr_u
                        (local.get $p1)
                        (i32.const 3))))))
              (i32.store offset=1050016
                (i32.const 0)
                (i32.or
                  (local.get $l2)
                  (local.get $l3)))
              (local.set $l2
                (local.tee $p1
                  (i32.add
                    (i32.and
                      (local.get $p1)
                      (i32.const 248))
                    (i32.const 1049752))))
              (br $B8))
            (local.set $l2
              (i32.add
                (local.tee $p1
                  (i32.and
                    (local.get $p1)
                    (i32.const 248)))
                (i32.const 1049752)))
            (local.set $p1
              (i32.load
                (i32.add
                  (local.get $p1)
                  (i32.const 1049760)))))
          (i32.store offset=8
            (local.get $l2)
            (local.get $p0))
          (i32.store offset=12
            (local.get $p1)
            (local.get $p0))
          (i32.store offset=12
            (local.get $p0)
            (local.get $l2))
          (i32.store offset=8
            (local.get $p0)
            (local.get $p1))
          (return))
        (i32.store offset=1050036
          (i32.const 0)
          (local.get $p0))
        (i32.store offset=1050028
          (i32.const 0)
          (local.tee $p1
            (i32.add
              (i32.load offset=1050028
                (i32.const 0))
              (local.get $p1))))
        (i32.store offset=4
          (local.get $p0)
          (i32.or
            (local.get $p1)
            (i32.const 1)))
        (br_if $B1
          (i32.ne
            (local.get $p0)
            (i32.load offset=1050032
              (i32.const 0))))
        (i32.store offset=1050024
          (i32.const 0)
          (i32.const 0))
        (i32.store offset=1050032
          (i32.const 0)
          (i32.const 0)))
      (return))
    (i32.store offset=1050032
      (i32.const 0)
      (local.get $p0))
    (i32.store offset=1050024
      (i32.const 0)
      (local.tee $p1
        (i32.add
          (i32.load offset=1050024
            (i32.const 0))
          (local.get $p1))))
    (i32.store offset=4
      (local.get $p0)
      (i32.or
        (local.get $p1)
        (i32.const 1)))
    (i32.store
      (i32.add
        (local.get $p0)
        (local.get $p1))
      (local.get $p1)))
  (func $f23 (type $t2) (param $p0 i32) (param $p1 i32)
    (call $f24
      (local.get $p1)
      (local.get $p0))
    (unreachable))
  (func $f24 (type $t2) (param $p0 i32) (param $p1 i32)
    (call $f58
      (local.get $p1)
      (local.get $p0))
    (unreachable))
  (func $f25 (type $t9) (param $p0 i32) (param $p1 i32) (param $p2 i32)
    (local $l3 i32)
    (global.set $g0
      (local.tee $l3
        (i32.sub
          (global.get $g0)
          (i32.const 32))))
    (i32.store offset=16
      (local.get $l3)
      (local.get $p1))
    (i32.store offset=12
      (local.get $l3)
      (local.get $p0))
    (i32.store16 offset=28
      (local.get $l3)
      (i32.const 1))
    (i32.store offset=24
      (local.get $l3)
      (local.get $p2))
    (i32.store offset=20
      (local.get $l3)
      (i32.add
        (local.get $l3)
        (i32.const 12)))
    (call $f28
      (i32.add
        (local.get $l3)
        (i32.const 20)))
    (unreachable))
  (func $f26 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32) (local $l9 i32) (local $l10 i32) (local $l11 i32) (local $l12 i32) (local $l13 i32)
    (local.set $l2
      (i32.load offset=4
        (local.get $p0)))
    (local.set $l3
      (i32.load
        (local.get $p0)))
    (block $B0
      (block $B1
        (br_if $B1
          (i32.eqz
            (i32.and
              (local.tee $l4
                (i32.load offset=8
                  (local.get $p1)))
              (i32.const 402653184))))
        (block $B2
          (block $B3
            (br_if $B3
              (i32.and
                (local.get $l4)
                (i32.const 268435456)))
            (block $B4
              (br_if $B4
                (i32.lt_u
                  (local.get $l2)
                  (i32.const 16)))
              (local.set $l8
                (i32.and
                  (local.tee $l7
                    (i32.add
                      (local.get $l2)
                      (local.tee $l6
                        (i32.sub
                          (local.get $l3)
                          (local.tee $l5
                            (i32.and
                              (i32.add
                                (local.get $l3)
                                (i32.const 3))
                              (i32.const -4)))))))
                  (i32.const 3)))
              (local.set $l9
                (i32.const 0))
              (local.set $l10
                (i32.const 0))
              (block $B5
                (br_if $B5
                  (i32.eq
                    (local.get $l3)
                    (local.get $l5)))
                (local.set $l10
                  (i32.const 0))
                (local.set $p0
                  (local.get $l3))
                (loop $L6
                  (local.set $l10
                    (i32.add
                      (local.get $l10)
                      (i32.gt_s
                        (i32.load8_s
                          (local.get $p0))
                        (i32.const -65))))
                  (local.set $p0
                    (i32.add
                      (local.get $p0)
                      (i32.const 1)))
                  (br_if $L6
                    (local.tee $l6
                      (i32.add
                        (local.get $l6)
                        (i32.const 1))))))
              (block $B7
                (br_if $B7
                  (i32.eqz
                    (local.get $l8)))
                (local.set $p0
                  (i32.add
                    (local.get $l5)
                    (i32.and
                      (local.get $l7)
                      (i32.const 2147483644))))
                (local.set $l9
                  (i32.const 0))
                (loop $L8
                  (local.set $l9
                    (i32.add
                      (local.get $l9)
                      (i32.gt_s
                        (i32.load8_s
                          (local.get $p0))
                        (i32.const -65))))
                  (local.set $p0
                    (i32.add
                      (local.get $p0)
                      (i32.const 1)))
                  (br_if $L8
                    (local.tee $l8
                      (i32.add
                        (local.get $l8)
                        (i32.const -1))))))
              (local.set $l6
                (i32.shr_u
                  (local.get $l7)
                  (i32.const 2)))
              (local.set $l10
                (i32.add
                  (local.get $l9)
                  (local.get $l10)))
              (loop $L9
                (local.set $l7
                  (local.get $l5))
                (br_if $B2
                  (i32.eqz
                    (local.get $l6)))
                (local.set $l12
                  (i32.and
                    (local.tee $l11
                      (select
                        (local.get $l6)
                        (i32.const 192)
                        (i32.lt_u
                          (local.get $l6)
                          (i32.const 192))))
                    (i32.const 3)))
                (block $B10
                  (block $B11
                    (br_if $B11
                      (local.tee $p0
                        (i32.and
                          (local.tee $l13
                            (i32.shl
                              (local.get $l11)
                              (i32.const 2)))
                          (i32.const 1008))))
                    (local.set $l9
                      (i32.const 0))
                    (br $B10))
                  (local.set $l5
                    (i32.add
                      (local.get $l7)
                      (local.get $p0)))
                  (local.set $l9
                    (i32.const 0))
                  (local.set $p0
                    (local.get $l7))
                  (loop $L12
                    (local.set $l9
                      (i32.add
                        (i32.and
                          (i32.or
                            (i32.shr_u
                              (i32.xor
                                (local.tee $l8
                                  (i32.load
                                    (i32.add
                                      (local.get $p0)
                                      (i32.const 12))))
                                (i32.const -1))
                              (i32.const 7))
                            (i32.shr_u
                              (local.get $l8)
                              (i32.const 6)))
                          (i32.const 16843009))
                        (i32.add
                          (i32.and
                            (i32.or
                              (i32.shr_u
                                (i32.xor
                                  (local.tee $l8
                                    (i32.load
                                      (i32.add
                                        (local.get $p0)
                                        (i32.const 8))))
                                  (i32.const -1))
                                (i32.const 7))
                              (i32.shr_u
                                (local.get $l8)
                                (i32.const 6)))
                            (i32.const 16843009))
                          (i32.add
                            (i32.and
                              (i32.or
                                (i32.shr_u
                                  (i32.xor
                                    (local.tee $l8
                                      (i32.load
                                        (i32.add
                                          (local.get $p0)
                                          (i32.const 4))))
                                    (i32.const -1))
                                  (i32.const 7))
                                (i32.shr_u
                                  (local.get $l8)
                                  (i32.const 6)))
                              (i32.const 16843009))
                            (i32.add
                              (i32.and
                                (i32.or
                                  (i32.shr_u
                                    (i32.xor
                                      (local.tee $l8
                                        (i32.load
                                          (local.get $p0)))
                                      (i32.const -1))
                                    (i32.const 7))
                                  (i32.shr_u
                                    (local.get $l8)
                                    (i32.const 6)))
                                (i32.const 16843009))
                              (local.get $l9))))))
                    (br_if $L12
                      (i32.ne
                        (local.tee $p0
                          (i32.add
                            (local.get $p0)
                            (i32.const 16)))
                        (local.get $l5)))))
                (local.set $l6
                  (i32.sub
                    (local.get $l6)
                    (local.get $l11)))
                (local.set $l5
                  (i32.add
                    (local.get $l7)
                    (local.get $l13)))
                (local.set $l10
                  (i32.add
                    (i32.shr_u
                      (i32.mul
                        (i32.add
                          (i32.and
                            (i32.shr_u
                              (local.get $l9)
                              (i32.const 8))
                            (i32.const 16711935))
                          (i32.and
                            (local.get $l9)
                            (i32.const 16711935)))
                        (i32.const 65537))
                      (i32.const 16))
                    (local.get $l10)))
                (br_if $L9
                  (i32.eqz
                    (local.get $l12))))
              (local.set $l8
                (i32.shl
                  (local.get $l12)
                  (i32.const 2)))
              (local.set $p0
                (i32.add
                  (local.get $l7)
                  (i32.shl
                    (i32.and
                      (local.get $l11)
                      (i32.const 252))
                    (i32.const 2))))
              (local.set $l9
                (i32.const 0))
              (loop $L13
                (local.set $l9
                  (i32.add
                    (i32.and
                      (i32.or
                        (i32.shr_u
                          (i32.xor
                            (local.tee $l5
                              (i32.load
                                (local.get $p0)))
                            (i32.const -1))
                          (i32.const 7))
                        (i32.shr_u
                          (local.get $l5)
                          (i32.const 6)))
                      (i32.const 16843009))
                    (local.get $l9)))
                (local.set $p0
                  (i32.add
                    (local.get $p0)
                    (i32.const 4)))
                (br_if $L13
                  (local.tee $l8
                    (i32.add
                      (local.get $l8)
                      (i32.const -4)))))
              (local.set $l10
                (i32.add
                  (i32.shr_u
                    (i32.mul
                      (i32.add
                        (i32.and
                          (i32.shr_u
                            (local.get $l9)
                            (i32.const 8))
                          (i32.const 16711935))
                        (i32.and
                          (local.get $l9)
                          (i32.const 16711935)))
                      (i32.const 65537))
                    (i32.const 16))
                  (local.get $l10)))
              (br $B2))
            (local.set $l10
              (i32.const 0))
            (br_if $B2
              (i32.eqz
                (local.get $l2)))
            (local.set $p0
              (local.get $l3))
            (local.set $l9
              (local.get $l2))
            (loop $L14
              (local.set $l10
                (i32.add
                  (local.get $l10)
                  (i32.gt_s
                    (i32.load8_s
                      (local.get $p0))
                    (i32.const -65))))
              (local.set $p0
                (i32.add
                  (local.get $p0)
                  (i32.const 1)))
              (br_if $L14
                (local.tee $l9
                  (i32.add
                    (local.get $l9)
                    (i32.const -1))))
              (br $B2)))
          (block $B15
            (block $B16
              (block $B17
                (br_if $B17
                  (local.tee $l10
                    (i32.load16_u offset=14
                      (local.get $p1))))
                (local.set $l2
                  (i32.const 0))
                (br $B16))
              (local.set $l5
                (i32.add
                  (local.get $l3)
                  (local.get $l2)))
              (local.set $l2
                (i32.const 0))
              (local.set $l9
                (local.get $l3))
              (local.set $l8
                (local.get $l10))
              (loop $L18
                (br_if $B15
                  (i32.eq
                    (local.tee $p0
                      (local.get $l9))
                    (local.get $l5)))
                (block $B19
                  (block $B20
                    (br_if $B20
                      (i32.le_s
                        (local.tee $l9
                          (i32.load8_s
                            (local.get $p0)))
                        (i32.const -1)))
                    (local.set $l9
                      (i32.add
                        (local.get $p0)
                        (i32.const 1)))
                    (br $B19))
                  (block $B21
                    (br_if $B21
                      (i32.ge_u
                        (local.get $l9)
                        (i32.const -32)))
                    (local.set $l9
                      (i32.add
                        (local.get $p0)
                        (i32.const 2)))
                    (br $B19))
                  (local.set $l9
                    (i32.add
                      (local.get $p0)
                      (select
                        (i32.const 4)
                        (i32.const 3)
                        (i32.gt_u
                          (local.get $l9)
                          (i32.const -17))))))
                (local.set $l2
                  (i32.add
                    (i32.sub
                      (local.get $l9)
                      (local.get $p0))
                    (local.get $l2)))
                (br_if $L18
                  (local.tee $l8
                    (i32.add
                      (local.get $l8)
                      (i32.const -1))))))
            (local.set $l8
              (i32.const 0)))
          (local.set $l10
            (i32.sub
              (local.get $l10)
              (local.get $l8))))
        (br_if $B0
          (i32.lt_u
            (local.get $l10)
            (local.tee $p0
              (i32.load16_u offset=12
                (local.get $p1))))))
      (return
        (call_indirect $T0 (type $t0)
          (i32.load
            (local.get $p1))
          (local.get $l3)
          (local.get $l2)
          (i32.load offset=12
            (i32.load offset=4
              (local.get $p1))))))
    (local.set $l7
      (i32.sub
        (local.get $p0)
        (local.get $l10)))
    (local.set $p0
      (i32.const 0))
    (local.set $l6
      (i32.const 0))
    (block $B22
      (block $B23
        (block $B24
          (br_table $B22 $B24 $B23 $B22 $B22
            (i32.and
              (i32.shr_u
                (local.get $l4)
                (i32.const 29))
              (i32.const 3))))
        (local.set $l6
          (local.get $l7))
        (br $B22))
      (local.set $l6
        (i32.shr_u
          (i32.and
            (local.get $l7)
            (i32.const 65534))
          (i32.const 1))))
    (local.set $l10
      (i32.and
        (local.get $l4)
        (i32.const 2097151)))
    (local.set $l9
      (i32.load offset=4
        (local.get $p1)))
    (local.set $l8
      (i32.load
        (local.get $p1)))
    (block $B25
      (block $B26
        (loop $L27
          (br_if $B26
            (i32.ge_u
              (i32.and
                (local.get $p0)
                (i32.const 65535))
              (i32.and
                (local.get $l6)
                (i32.const 65535))))
          (local.set $l5
            (i32.const 1))
          (local.set $p0
            (i32.add
              (local.get $p0)
              (i32.const 1)))
          (br_if $L27
            (i32.eqz
              (call_indirect $T0 (type $t1)
                (local.get $l8)
                (local.get $l10)
                (i32.load offset=16
                  (local.get $l9)))))
          (br $B25)))
      (local.set $l5
        (i32.const 1))
      (br_if $B25
        (call_indirect $T0 (type $t0)
          (local.get $l8)
          (local.get $l3)
          (local.get $l2)
          (i32.load offset=12
            (local.get $l9))))
      (local.set $l6
        (i32.and
          (i32.sub
            (local.get $l7)
            (local.get $l6))
          (i32.const 65535)))
      (local.set $p0
        (i32.const 0))
      (loop $L28
        (block $B29
          (br_if $B29
            (i32.lt_u
              (i32.and
                (local.get $p0)
                (i32.const 65535))
              (local.get $l6)))
          (return
            (i32.const 0)))
        (local.set $l5
          (i32.const 1))
        (local.set $p0
          (i32.add
            (local.get $p0)
            (i32.const 1)))
        (br_if $L28
          (i32.eqz
            (call_indirect $T0 (type $t1)
              (local.get $l8)
              (local.get $l10)
              (i32.load offset=16
                (local.get $l9)))))))
    (local.get $l5))
  (func $f27 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (call_indirect $T0 (type $t1)
      (i32.load
        (local.get $p0))
      (local.get $p1)
      (i32.load offset=12
        (i32.load offset=4
          (local.get $p0)))))
  (func $f28 (type $t3) (param $p0 i32)
    (local $l1 i32) (local $l2 i64)
    (global.set $g0
      (local.tee $l1
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (local.set $l2
      (i64.load align=4
        (local.get $p0)))
    (i32.store offset=12
      (local.get $l1)
      (local.get $p0))
    (i64.store offset=4 align=4
      (local.get $l1)
      (local.get $l2))
    (call $f40
      (i32.add
        (local.get $l1)
        (i32.const 4)))
    (unreachable))
  (func $f29 (type $t10) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32) (result i32)
    (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32) (local $l9 i32) (local $l10 i32) (local $l11 i32)
    (global.set $g0
      (local.tee $l4
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (block $B0
      (block $B1
        (block $B2
          (br_if $B2
            (i32.and
              (local.get $p3)
              (i32.const 1)))
          (br_if $B1
            (local.tee $l5
              (i32.load8_u
                (local.get $p2))))
          (local.set $l5
            (i32.const 0))
          (br $B0))
        (local.set $l5
          (call_indirect $T0 (type $t0)
            (local.get $p0)
            (local.get $p2)
            (i32.shr_u
              (local.get $p3)
              (i32.const 1))
            (i32.load offset=12
              (local.get $p1))))
        (br $B0))
      (local.set $l6
        (i32.load offset=12
          (local.get $p1)))
      (local.set $l7
        (i32.const 0))
      (loop $L3
        (local.set $l8
          (i32.add
            (local.get $p2)
            (i32.const 1)))
        (block $B4
          (block $B5
            (block $B6
              (block $B7
                (block $B8
                  (br_if $B8
                    (i32.gt_s
                      (i32.extend8_s
                        (local.get $l5))
                      (i32.const -1)))
                  (br_if $B7
                    (i32.eq
                      (local.tee $l9
                        (i32.and
                          (local.get $l5)
                          (i32.const 255)))
                      (i32.const 128)))
                  (br_if $B5
                    (i32.ne
                      (local.get $l9)
                      (i32.const 192)))
                  (i32.store offset=4
                    (local.get $l4)
                    (local.get $p1))
                  (i32.store
                    (local.get $l4)
                    (local.get $p0))
                  (i64.store offset=8 align=4
                    (local.get $l4)
                    (i64.const 1610612768))
                  (br_if $B6
                    (i32.eqz
                      (call_indirect $T0 (type $t1)
                        (i32.load
                          (local.tee $l5
                            (i32.add
                              (local.get $p3)
                              (i32.shl
                                (local.get $l7)
                                (i32.const 3)))))
                        (local.get $l4)
                        (i32.load offset=4
                          (local.get $l5)))))
                  (local.set $l5
                    (i32.const 1))
                  (br $B0))
                (block $B9
                  (br_if $B9
                    (call_indirect $T0 (type $t0)
                      (local.get $p0)
                      (local.get $l8)
                      (local.tee $l5
                        (i32.and
                          (local.get $l5)
                          (i32.const 255)))
                      (local.get $l6)))
                  (local.set $p2
                    (i32.add
                      (local.get $l8)
                      (local.get $l5)))
                  (br $B4))
                (local.set $l5
                  (i32.const 1))
                (br $B0))
              (block $B10
                (br_if $B10
                  (call_indirect $T0 (type $t0)
                    (local.get $p0)
                    (local.tee $l5
                      (i32.add
                        (local.get $p2)
                        (i32.const 3)))
                    (local.tee $p2
                      (i32.load16_u offset=1 align=1
                        (local.get $p2)))
                    (local.get $l6)))
                (local.set $p2
                  (i32.add
                    (local.get $l5)
                    (local.get $p2)))
                (br $B4))
              (local.set $l5
                (i32.const 1))
              (br $B0))
            (local.set $l7
              (i32.add
                (local.get $l7)
                (i32.const 1)))
            (local.set $p2
              (local.get $l8))
            (br $B4))
          (local.set $l10
            (i32.const 1610612768))
          (block $B11
            (br_if $B11
              (i32.eqz
                (i32.and
                  (local.get $l5)
                  (i32.const 1))))
            (local.set $l8
              (i32.add
                (local.get $p2)
                (i32.const 5)))
            (local.set $l10
              (i32.load offset=1 align=1
                (local.get $p2))))
          (local.set $l9
            (i32.const 0))
          (block $B12
            (block $B13
              (br_if $B13
                (i32.and
                  (local.get $l5)
                  (i32.const 2)))
              (local.set $l11
                (i32.const 0))
              (local.set $p2
                (local.get $l8))
              (br $B12))
            (local.set $p2
              (i32.add
                (local.get $l8)
                (i32.const 2)))
            (local.set $l11
              (i32.load16_u align=1
                (local.get $l8))))
          (block $B14
            (block $B15
              (br_if $B15
                (i32.and
                  (local.get $l5)
                  (i32.const 4)))
              (local.set $l8
                (local.get $p2))
              (br $B14))
            (local.set $l8
              (i32.add
                (local.get $p2)
                (i32.const 2)))
            (local.set $l9
              (i32.load16_u align=1
                (local.get $p2))))
          (block $B16
            (block $B17
              (br_if $B17
                (i32.and
                  (local.get $l5)
                  (i32.const 8)))
              (local.set $p2
                (local.get $l8))
              (br $B16))
            (local.set $p2
              (i32.add
                (local.get $l8)
                (i32.const 2)))
            (local.set $l7
              (i32.load16_u align=1
                (local.get $l8))))
          (block $B18
            (br_if $B18
              (i32.eqz
                (i32.and
                  (local.get $l5)
                  (i32.const 16))))
            (local.set $l11
              (i32.load16_u offset=4
                (i32.add
                  (local.get $p3)
                  (i32.shl
                    (i32.and
                      (local.get $l11)
                      (i32.const 65535))
                    (i32.const 3))))))
          (block $B19
            (br_if $B19
              (i32.eqz
                (i32.and
                  (local.get $l5)
                  (i32.const 32))))
            (local.set $l9
              (i32.load16_u offset=4
                (i32.add
                  (local.get $p3)
                  (i32.shl
                    (i32.and
                      (local.get $l9)
                      (i32.const 65535))
                    (i32.const 3))))))
          (i32.store16 offset=14
            (local.get $l4)
            (local.get $l9))
          (i32.store16 offset=12
            (local.get $l4)
            (local.get $l11))
          (i32.store offset=8
            (local.get $l4)
            (local.get $l10))
          (i32.store offset=4
            (local.get $l4)
            (local.get $p1))
          (i32.store
            (local.get $l4)
            (local.get $p0))
          (block $B20
            (br_if $B20
              (i32.eqz
                (call_indirect $T0 (type $t1)
                  (i32.load
                    (local.tee $l5
                      (i32.add
                        (local.get $p3)
                        (i32.shl
                          (local.get $l7)
                          (i32.const 3)))))
                  (local.get $l4)
                  (i32.load offset=4
                    (local.get $l5)))))
            (local.set $l5
              (i32.const 1))
            (br $B0))
          (local.set $l7
            (i32.add
              (local.get $l7)
              (i32.const 1))))
        (br_if $L3
          (local.tee $l5
            (i32.load8_u
              (local.get $p2)))))
      (local.set $l5
        (i32.const 0)))
    (global.set $g0
      (i32.add
        (local.get $l4)
        (i32.const 16)))
    (local.get $l5))
  (func $f30 (type $t0) (param $p0 i32) (param $p1 i32) (param $p2 i32) (result i32)
    (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32) (local $l9 i32) (local $l10 i32) (local $l11 i32) (local $l12 i32) (local $l13 i32)
    (local.set $l3
      (i32.load offset=4
        (local.get $p0)))
    (local.set $l4
      (i32.load
        (local.get $p0)))
    (local.set $l5
      (i32.load offset=8
        (local.get $p0)))
    (local.set $l6
      (i32.const 0))
    (local.set $l7
      (i32.const 0))
    (local.set $l8
      (i32.const 0))
    (local.set $l9
      (i32.const 0))
    (block $B0
      (loop $L1
        (br_if $B0
          (i32.and
            (local.get $l9)
            (i32.const 1)))
        (block $B2
          (block $B3
            (br_if $B3
              (i32.lt_u
                (local.get $p2)
                (local.get $l8)))
            (loop $L4
              (local.set $l9
                (i32.add
                  (local.get $p1)
                  (local.get $l8)))
              (block $B5
                (block $B6
                  (block $B7
                    (block $B8
                      (block $B9
                        (block $B10
                          (br_if $B10
                            (i32.gt_u
                              (local.tee $l10
                                (i32.sub
                                  (local.get $p2)
                                  (local.get $l8)))
                              (i32.const 7)))
                          (br_if $B9
                            (i32.ne
                              (local.get $p2)
                              (local.get $l8)))
                          (local.set $l8
                            (local.get $p2))
                          (br $B3))
                        (br_if $B8
                          (i32.eq
                            (local.tee $p0
                              (i32.and
                                (i32.add
                                  (local.get $l9)
                                  (i32.const 3))
                                (i32.const -4)))
                            (local.get $l9)))
                        (local.set $l11
                          (i32.sub
                            (local.get $p0)
                            (local.get $l9)))
                        (local.set $p0
                          (i32.const 0))
                        (loop $L11
                          (br_if $B5
                            (i32.eq
                              (i32.load8_u
                                (i32.add
                                  (local.get $l9)
                                  (local.get $p0)))
                              (i32.const 10)))
                          (br_if $L11
                            (i32.ne
                              (local.get $l11)
                              (local.tee $p0
                                (i32.add
                                  (local.get $p0)
                                  (i32.const 1))))))
                        (br_if $B6
                          (i32.gt_u
                            (local.get $l11)
                            (local.tee $l12
                              (i32.add
                                (local.get $l10)
                                (i32.const -8)))))
                        (br $B7))
                      (local.set $p0
                        (i32.const 0))
                      (loop $L12
                        (br_if $B5
                          (i32.eq
                            (i32.load8_u
                              (i32.add
                                (local.get $l9)
                                (local.get $p0)))
                            (i32.const 10)))
                        (br_if $L12
                          (i32.ne
                            (local.get $l10)
                            (local.tee $p0
                              (i32.add
                                (local.get $p0)
                                (i32.const 1))))))
                      (local.set $l8
                        (local.get $p2))
                      (br $B3))
                    (local.set $l12
                      (i32.add
                        (local.get $l10)
                        (i32.const -8)))
                    (local.set $l11
                      (i32.const 0)))
                  (loop $L13
                    (br_if $B6
                      (i32.ne
                        (i32.and
                          (i32.and
                            (i32.or
                              (i32.sub
                                (i32.const 16843008)
                                (i32.xor
                                  (local.tee $l13
                                    (i32.load
                                      (local.tee $p0
                                        (i32.add
                                          (local.get $l9)
                                          (local.get $l11)))))
                                  (i32.const 168430090)))
                              (local.get $l13))
                            (i32.or
                              (i32.sub
                                (i32.const 16843008)
                                (i32.xor
                                  (local.tee $p0
                                    (i32.load
                                      (i32.add
                                        (local.get $p0)
                                        (i32.const 4))))
                                  (i32.const 168430090)))
                              (local.get $p0)))
                          (i32.const -2139062144))
                        (i32.const -2139062144)))
                    (br_if $L13
                      (i32.le_u
                        (local.tee $l11
                          (i32.add
                            (local.get $l11)
                            (i32.const 8)))
                        (local.get $l12)))))
                (block $B14
                  (br_if $B14
                    (i32.ne
                      (local.get $l10)
                      (local.get $l11)))
                  (local.set $l8
                    (local.get $p2))
                  (br $B3))
                (local.set $l13
                  (i32.add
                    (local.get $l9)
                    (local.get $l11)))
                (local.set $l10
                  (i32.sub
                    (i32.sub
                      (local.get $p2)
                      (local.get $l11))
                    (local.get $l8)))
                (local.set $p0
                  (i32.const 0))
                (block $B15
                  (loop $L16
                    (br_if $B15
                      (i32.eq
                        (i32.load8_u
                          (i32.add
                            (local.get $l13)
                            (local.get $p0)))
                        (i32.const 10)))
                    (br_if $L16
                      (i32.ne
                        (local.get $l10)
                        (local.tee $p0
                          (i32.add
                            (local.get $p0)
                            (i32.const 1))))))
                  (local.set $l8
                    (local.get $p2))
                  (br $B3))
                (local.set $p0
                  (i32.add
                    (local.get $p0)
                    (local.get $l11))))
              (local.set $l8
                (i32.add
                  (local.tee $l11
                    (i32.add
                      (local.get $l8)
                      (local.get $p0)))
                  (i32.const 1)))
              (block $B17
                (br_if $B17
                  (i32.ge_u
                    (local.get $l11)
                    (local.get $p2)))
                (br_if $B17
                  (i32.ne
                    (i32.load8_u
                      (i32.add
                        (local.get $l9)
                        (local.get $p0)))
                    (i32.const 10)))
                (local.set $l9
                  (i32.const 0))
                (local.set $l13
                  (local.get $l8))
                (local.set $p0
                  (local.get $l8))
                (br $B2))
              (br_if $L4
                (i32.ge_u
                  (local.get $p2)
                  (local.get $l8)))))
          (br_if $B0
            (i32.eq
              (local.get $p2)
              (local.get $l7)))
          (local.set $l9
            (i32.const 1))
          (local.set $l13
            (local.get $l7))
          (local.set $p0
            (local.get $p2)))
        (block $B18
          (block $B19
            (br_if $B19
              (i32.eqz
                (i32.load8_u
                  (local.get $l5))))
            (br_if $B18
              (call_indirect $T0 (type $t0)
                (local.get $l4)
                (i32.const 1049193)
                (i32.const 4)
                (i32.load offset=12
                  (local.get $l3)))))
          (local.set $l10
            (i32.sub
              (local.get $p0)
              (local.get $l7)))
          (local.set $l11
            (i32.const 0))
          (block $B20
            (br_if $B20
              (i32.eq
                (local.get $p0)
                (local.get $l7)))
            (local.set $l11
              (i32.eq
                (i32.load8_u
                  (i32.add
                    (i32.add
                      (local.get $p1)
                      (local.get $p0))
                    (i32.const -1)))
                (i32.const 10))))
          (local.set $p0
            (i32.add
              (local.get $p1)
              (local.get $l7)))
          (i32.store8
            (local.get $l5)
            (local.get $l11))
          (local.set $l7
            (local.get $l13))
          (br_if $L1
            (i32.eqz
              (call_indirect $T0 (type $t0)
                (local.get $l4)
                (local.get $p0)
                (local.get $l10)
                (i32.load offset=12
                  (local.get $l3)))))))
      (local.set $l6
        (i32.const 1)))
    (local.get $l6))
  (func $f31 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32)
    (local.set $l2
      (i32.load offset=4
        (local.get $p0)))
    (local.set $l3
      (i32.load
        (local.get $p0)))
    (block $B0
      (br_if $B0
        (i32.eqz
          (i32.load8_u
            (local.tee $p0
              (i32.load offset=8
                (local.get $p0))))))
      (br_if $B0
        (i32.eqz
          (call_indirect $T0 (type $t0)
            (local.get $l3)
            (i32.const 1049193)
            (i32.const 4)
            (i32.load offset=12
              (local.get $l2)))))
      (return
        (i32.const 1)))
    (i32.store8
      (local.get $p0)
      (i32.eq
        (local.get $p1)
        (i32.const 10)))
    (call_indirect $T0 (type $t1)
      (local.get $l3)
      (local.get $p1)
      (i32.load offset=16
        (local.get $l2))))
  (func $f32 (type $t0) (param $p0 i32) (param $p1 i32) (param $p2 i32) (result i32)
    (call $f29
      (local.get $p0)
      (i32.const 1048968)
      (local.get $p1)
      (local.get $p2)))
  (func $f33 (type $t4) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32) (param $p4 i32) (result i32)
    (block $B0
      (br_if $B0
        (i32.eq
          (local.get $p2)
          (i32.const -1)))
      (br_if $B0
        (i32.eqz
          (call_indirect $T0 (type $t1)
            (local.get $p0)
            (local.get $p2)
            (i32.load offset=16
              (local.get $p1)))))
      (return
        (i32.const 1)))
    (block $B1
      (br_if $B1
        (local.get $p3))
      (return
        (i32.const 0)))
    (call_indirect $T0 (type $t0)
      (local.get $p0)
      (local.get $p3)
      (local.get $p4)
      (i32.load offset=12
        (local.get $p1))))
  (func $f34 (type $t6)
    (local $l0 i32)
    (global.set $g0
      (local.tee $l0
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (i32.store offset=4
      (local.get $l0)
      (i32.const 28))
    (i32.store
      (local.get $l0)
      (i32.const 1049456))
    (i64.store offset=8
      (local.get $l0)
      (i64.or
        (i64.shl
          (i64.extend_i32_u
            (i32.const 2))
          (i64.const 32))
        (i64.extend_i32_u
          (local.get $l0))))
    (call $f25
      (i32.const 1048655)
      (i32.add
        (local.get $l0)
        (i32.const 8))
      (i32.const 1049484))
    (unreachable))
  (func $f35 (type $t8) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32)
    (local $l4 i32) (local $l5 i32)
    (global.set $g0
      (local.tee $l4
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (i32.store offset=1049604
      (i32.const 0)
      (i32.add
        (local.tee $l5
          (i32.load offset=1049604
            (i32.const 0)))
        (i32.const 1)))
    (block $B0
      (block $B1
        (block $B2
          (br_if $B2
            (i32.lt_s
              (local.get $l5)
              (i32.const 0)))
          (block $B3
            (block $B4
              (br_if $B4
                (i32.load8_u offset=1049596
                  (i32.const 0)))
              (i32.store8 offset=1049596
                (i32.const 0)
                (i32.const 1))
              (i32.store offset=1049592
                (i32.const 0)
                (i32.add
                  (i32.load offset=1049592
                    (i32.const 0))
                  (i32.const 1)))
              (br_if $B2
                (i32.le_s
                  (local.tee $l5
                    (i32.load offset=1049600
                      (i32.const 0)))
                  (i32.const -1)))
              (br_if $B3
                (i32.ge_s
                  (local.tee $p1
                    (i32.add
                      (local.get $l5)
                      (i32.const 1)))
                  (local.get $l5)))
              (call $f34)
              (unreachable))
            (call_indirect $T0 (type $t2)
              (i32.add
                (local.get $l4)
                (i32.const 8))
              (local.get $p0)
              (i32.load offset=24
                (local.get $p1)))
            (unreachable))
          (i32.store offset=1049600
            (i32.const 0)
            (i32.add
              (local.get $p1)
              (i32.const -1)))
          (br_if $B1
            (i32.le_s
              (local.get $p1)
              (i32.const 0)))
          (i32.store8 offset=1049596
            (i32.const 0)
            (i32.const 0))
          (br_if $B0
            (local.get $p2)))
        (unreachable))
      (call $f25
        (i32.const 1049532)
        (i32.const 77)
        (i32.const 1049572))
      (unreachable))
    (call $f36)
    (unreachable))
  (func $f36 (type $t6)
    (unreachable))
  (func $f37 (type $t2) (param $p0 i32) (param $p1 i32)
    (i32.store
      (local.get $p0)
      (i32.const 0)))
  (func $f38 (type $t2) (param $p0 i32) (param $p1 i32)
    (i64.store offset=8 align=4
      (local.get $p0)
      (i64.load offset=1049304 align=4
        (i32.const 0)))
    (i64.store align=4
      (local.get $p0)
      (i64.load offset=1049296 align=4
        (i32.const 0))))
  (func $f39 (type $t2) (param $p0 i32) (param $p1 i32)
    (i32.store8 offset=1050060
      (i32.const 0)
      (i32.const 1))
    (unreachable))
  (func $f40 (type $t3) (param $p0 i32)
    (call $f41
      (local.get $p0))
    (unreachable))
  (func $f41 (type $t3) (param $p0 i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32)
    (global.set $g0
      (local.tee $l1
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (block $B0
      (br_if $B0
        (i32.eqz
          (i32.and
            (local.tee $l3
              (i32.load offset=4
                (local.tee $l2
                  (i32.load
                    (local.get $p0)))))
            (i32.const 1))))
      (local.set $l2
        (i32.load
          (local.get $l2)))
      (i32.store offset=4
        (local.get $l1)
        (i32.shr_u
          (local.get $l3)
          (i32.const 1)))
      (i32.store
        (local.get $l1)
        (local.get $l2))
      (call $f35
        (local.get $l1)
        (i32.const 1049240)
        (i32.load8_u offset=8
          (local.tee $p0
            (i32.load offset=8
              (local.get $p0))))
        (i32.load8_u offset=9
          (local.get $p0)))
      (unreachable))
    (i32.store
      (local.get $l1)
      (i32.const -1))
    (i32.store offset=12
      (local.get $l1)
      (local.get $p0))
    (call $f35
      (local.get $l1)
      (i32.const 1049268)
      (i32.load8_u offset=8
        (local.tee $p0
          (i32.load offset=8
            (local.get $p0))))
      (i32.load8_u offset=9
        (local.get $p0)))
    (unreachable))
  (func $f42 (type $t3) (param $p0 i32)
    (local $l1 i32)
    (block $B0
      (br_if $B0
        (i32.lt_s
          (local.tee $l1
            (i32.load
              (local.get $p0)))
          (i32.const 1)))
      (call $f1
        (i32.load offset=4
          (local.get $p0))
        (local.get $l1))))
  (func $f43 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (block $B0
      (br_if $B0
        (i32.eq
          (i32.load
            (local.get $p0))
          (i32.const -1)))
      (return
        (call_indirect $T0 (type $t0)
          (i32.load
            (local.get $p1))
          (i32.load offset=4
            (local.get $p0))
          (i32.load offset=8
            (local.get $p0))
          (i32.load offset=12
            (i32.load offset=4
              (local.get $p1))))))
    (call $f29
      (i32.load
        (local.get $p1))
      (i32.load offset=4
        (local.get $p1))
      (i32.load
        (local.tee $p0
          (i32.load
            (i32.load offset=12
              (local.get $p0)))))
      (i32.load offset=4
        (local.get $p0))))
  (func $f44 (type $t2) (param $p0 i32) (param $p1 i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i64)
    (global.set $g0
      (local.tee $l2
        (i32.sub
          (global.get $g0)
          (i32.const 32))))
    (block $B0
      (br_if $B0
        (i32.ne
          (i32.load
            (local.get $p1))
          (i32.const -1)))
      (local.set $l3
        (i32.load offset=12
          (local.get $p1)))
      (i32.store offset=24
        (local.get $l2)
        (i32.const 0))
      (i64.store offset=16 align=4
        (local.get $l2)
        (i64.const 4294967296))
      (drop
        (call $f29
          (i32.add
            (local.get $l2)
            (i32.const 16))
          (i32.const 1049216)
          (i32.load
            (local.tee $l3
              (i32.load
                (local.get $l3))))
          (i32.load offset=4
            (local.get $l3))))
      (i32.store offset=8
        (local.get $l2)
        (local.tee $l3
          (i32.load offset=24
            (local.get $l2))))
      (i64.store
        (local.get $l2)
        (local.tee $l4
          (i64.load offset=16 align=4
            (local.get $l2))))
      (i32.store offset=8
        (local.get $p1)
        (local.get $l3))
      (i64.store align=4
        (local.get $p1)
        (local.get $l4)))
    (local.set $l3
      (i32.load offset=8
        (local.get $p1)))
    (i32.store offset=8
      (local.get $p1)
      (i32.const 0))
    (local.set $l4
      (i64.load align=4
        (local.get $p1)))
    (i64.store align=4
      (local.get $p1)
      (i64.const 4294967296))
    (i32.store offset=24
      (local.get $l2)
      (local.get $l3))
    (i64.store offset=16
      (local.get $l2)
      (local.get $l4))
    (block $B1
      (br_if $B1
        (local.tee $p1
          (call $f8
            (i32.const 12))))
      (call $f23
        (i32.const 4)
        (i32.const 12))
      (unreachable))
    (i32.store offset=8
      (local.get $p1)
      (i32.load offset=24
        (local.get $l2)))
    (i64.store align=4
      (local.get $p1)
      (i64.load offset=16
        (local.get $l2)))
    (i32.store offset=4
      (local.get $p0)
      (i32.const 1049516))
    (i32.store
      (local.get $p0)
      (local.get $p1))
    (global.set $g0
      (i32.add
        (local.get $l2)
        (i32.const 32))))
  (func $f45 (type $t2) (param $p0 i32) (param $p1 i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i64)
    (global.set $g0
      (local.tee $l2
        (i32.sub
          (global.get $g0)
          (i32.const 32))))
    (block $B0
      (br_if $B0
        (i32.ne
          (i32.load
            (local.get $p1))
          (i32.const -1)))
      (local.set $l3
        (i32.load offset=12
          (local.get $p1)))
      (i32.store offset=28
        (local.get $l2)
        (i32.const 0))
      (i64.store offset=20 align=4
        (local.get $l2)
        (i64.const 4294967296))
      (drop
        (call $f29
          (i32.add
            (local.get $l2)
            (i32.const 20))
          (i32.const 1049216)
          (i32.load
            (local.tee $l3
              (i32.load
                (local.get $l3))))
          (i32.load offset=4
            (local.get $l3))))
      (i32.store offset=16
        (local.get $l2)
        (local.tee $l3
          (i32.load offset=28
            (local.get $l2))))
      (i64.store offset=8
        (local.get $l2)
        (local.tee $l4
          (i64.load offset=20 align=4
            (local.get $l2))))
      (i32.store offset=8
        (local.get $p1)
        (local.get $l3))
      (i64.store align=4
        (local.get $p1)
        (local.get $l4)))
    (i32.store offset=4
      (local.get $p0)
      (i32.const 1049516))
    (i32.store
      (local.get $p0)
      (local.get $p1))
    (global.set $g0
      (i32.add
        (local.get $l2)
        (i32.const 32))))
  (func $f46 (type $t9) (param $p0 i32) (param $p1 i32) (param $p2 i32)
    (local $l3 i32)
    (global.set $g0
      (local.tee $l3
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (block $B0
      (br_if $B0
        (i32.ge_u
          (local.tee $p1
            (i32.add
              (local.get $p2)
              (local.get $p1)))
          (local.get $p2)))
      (call $f10
        (i32.const 0)
        (i32.const 0))
      (unreachable))
    (call $f47
      (i32.add
        (local.get $l3)
        (i32.const 4))
      (local.tee $p2
        (i32.load
          (local.get $p0)))
      (i32.load offset=4
        (local.get $p0))
      (local.tee $p2
        (select
          (local.tee $p2
            (select
              (local.get $p1)
              (local.tee $p2
                (i32.shl
                  (local.get $p2)
                  (i32.const 1)))
              (i32.gt_u
                (local.get $p1)
                (local.get $p2))))
          (i32.const 8)
          (i32.gt_u
            (local.get $p2)
            (i32.const 8)))))
    (block $B1
      (br_if $B1
        (i32.ne
          (i32.load offset=4
            (local.get $l3))
          (i32.const 1)))
      (call $f10
        (i32.load offset=8
          (local.get $l3))
        (i32.load offset=12
          (local.get $l3)))
      (unreachable))
    (local.set $p1
      (i32.load offset=8
        (local.get $l3)))
    (i32.store
      (local.get $p0)
      (local.get $p2))
    (i32.store offset=4
      (local.get $p0)
      (local.get $p1))
    (global.set $g0
      (i32.add
        (local.get $l3)
        (i32.const 16))))
  (func $f47 (type $t8) (param $p0 i32) (param $p1 i32) (param $p2 i32) (param $p3 i32)
    (local $l4 i32)
    (local.set $l4
      (i32.const 0))
    (block $B0
      (block $B1
        (br_if $B1
          (i32.ge_s
            (local.get $p3)
            (i32.const 0)))
        (local.set $p1
          (i32.const 1))
        (local.set $p2
          (i32.const 4))
        (br $B0))
      (block $B2
        (block $B3
          (br_if $B3
            (i32.eqz
              (local.get $p1)))
          (local.set $l4
            (call $f20
              (local.get $p2)
              (local.get $p1)
              (local.get $p3)))
          (br $B2))
        (local.set $l4
          (call $f8
            (local.get $p3))))
      (block $B4
        (block $B5
          (br_if $B5
            (local.get $l4))
          (local.set $p1
            (i32.const 1))
          (i32.store offset=4
            (local.get $p0)
            (i32.const 1))
          (br $B4))
        (i32.store offset=4
          (local.get $p0)
          (local.get $l4))
        (local.set $p1
          (i32.const 0)))
      (local.set $p2
        (i32.const 8))
      (local.set $l4
        (local.get $p3)))
    (i32.store
      (i32.add
        (local.get $p0)
        (local.get $p2))
      (local.get $l4))
    (i32.store
      (local.get $p0)
      (local.get $p1)))
  (func $f48 (type $t3) (param $p0 i32)
    (local $l1 i32)
    (block $B0
      (br_if $B0
        (i32.eqz
          (local.tee $l1
            (i32.load
              (local.get $p0)))))
      (call $f1
        (i32.load offset=4
          (local.get $p0))
        (local.get $l1))))
  (func $f49 (type $t2) (param $p0 i32) (param $p1 i32)
    (i64.store offset=8 align=4
      (local.get $p0)
      (i64.load offset=1049320 align=4
        (i32.const 0)))
    (i64.store align=4
      (local.get $p0)
      (i64.load offset=1049312 align=4
        (i32.const 0))))
  (func $f50 (type $t0) (param $p0 i32) (param $p1 i32) (param $p2 i32) (result i32)
    (local $l3 i32)
    (block $B0
      (block $B1
        (block $B2
          (br_if $B2
            (i32.le_u
              (local.get $p2)
              (i32.sub
                (i32.load
                  (local.get $p0))
                (local.tee $l3
                  (i32.load offset=8
                    (local.get $p0))))))
          (call $f46
            (local.get $p0)
            (local.get $l3)
            (local.get $p2))
          (local.set $l3
            (i32.load offset=8
              (local.get $p0)))
          (br $B1))
        (br_if $B0
          (i32.eqz
            (local.get $p2))))
      (br_if $B0
        (i32.eqz
          (local.get $p2)))
      (memory.copy
        (i32.add
          (i32.load offset=4
            (local.get $p0))
          (local.get $l3))
        (local.get $p1)
        (local.get $p2)))
    (i32.store offset=8
      (local.get $p0)
      (i32.add
        (local.get $l3)
        (local.get $p2)))
    (i32.const 0))
  (func $f51 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32)
    (local.set $l2
      (i32.load offset=8
        (local.get $p0)))
    (block $B0
      (block $B1
        (br_if $B1
          (i32.ge_u
            (local.get $p1)
            (i32.const 128)))
        (local.set $l3
          (i32.const 1))
        (br $B0))
      (block $B2
        (br_if $B2
          (i32.ge_u
            (local.get $p1)
            (i32.const 2048)))
        (local.set $l3
          (i32.const 2))
        (br $B0))
      (local.set $l3
        (select
          (i32.const 3)
          (i32.const 4)
          (i32.lt_u
            (local.get $p1)
            (i32.const 65536)))))
    (block $B3
      (br_if $B3
        (i32.le_u
          (local.get $l3)
          (i32.sub
            (i32.load
              (local.get $p0))
            (local.get $l2))))
      (call $f46
        (local.get $p0)
        (local.get $l2)
        (local.get $l3)))
    (local.set $l4
      (i32.add
        (i32.load offset=4
          (local.get $p0))
        (local.get $l2)))
    (block $B4
      (block $B5
        (br_if $B5
          (i32.lt_u
            (local.get $p1)
            (i32.const 128)))
        (local.set $l5
          (i32.or
            (i32.and
              (local.get $p1)
              (i32.const 63))
            (i32.const -128)))
        (local.set $l6
          (i32.shr_u
            (local.get $p1)
            (i32.const 6)))
        (block $B6
          (br_if $B6
            (i32.ge_u
              (local.get $p1)
              (i32.const 2048)))
          (i32.store8 offset=1
            (local.get $l4)
            (local.get $l5))
          (i32.store8
            (local.get $l4)
            (i32.or
              (local.get $l6)
              (i32.const 192)))
          (br $B4))
        (local.set $l7
          (i32.shr_u
            (local.get $p1)
            (i32.const 12)))
        (local.set $l6
          (i32.or
            (i32.and
              (local.get $l6)
              (i32.const 63))
            (i32.const -128)))
        (block $B7
          (br_if $B7
            (i32.gt_u
              (local.get $p1)
              (i32.const 65535)))
          (i32.store8 offset=2
            (local.get $l4)
            (local.get $l5))
          (i32.store8 offset=1
            (local.get $l4)
            (local.get $l6))
          (i32.store8
            (local.get $l4)
            (i32.or
              (local.get $l7)
              (i32.const 224)))
          (br $B4))
        (i32.store8 offset=3
          (local.get $l4)
          (local.get $l5))
        (i32.store8 offset=2
          (local.get $l4)
          (local.get $l6))
        (i32.store8 offset=1
          (local.get $l4)
          (i32.or
            (i32.and
              (local.get $l7)
              (i32.const 63))
            (i32.const -128)))
        (i32.store8
          (local.get $l4)
          (i32.or
            (i32.shr_u
              (local.get $p1)
              (i32.const 18))
            (i32.const -16)))
        (br $B4))
      (i32.store8
        (local.get $l4)
        (local.get $p1)))
    (i32.store offset=8
      (local.get $p0)
      (i32.add
        (local.get $l3)
        (local.get $l2)))
    (i32.const 0))
  (func $f52 (type $t0) (param $p0 i32) (param $p1 i32) (param $p2 i32) (result i32)
    (call $f29
      (local.get $p0)
      (i32.const 1049216)
      (local.get $p1)
      (local.get $p2)))
  (func $f53 (type $t1) (param $p0 i32) (param $p1 i32) (result i32)
    (call_indirect $T0 (type $t0)
      (i32.load
        (local.get $p1))
      (i32.load
        (local.get $p0))
      (i32.load offset=4
        (local.get $p0))
      (i32.load offset=12
        (i32.load offset=4
          (local.get $p1)))))
  (func $f54 (type $t2) (param $p0 i32) (param $p1 i32)
    (local $l2 i32) (local $l3 i32)
    (local.set $l2
      (i32.load offset=4
        (local.get $p1)))
    (local.set $l3
      (i32.load
        (local.get $p1)))
    (block $B0
      (br_if $B0
        (local.tee $p1
          (call $f8
            (i32.const 8))))
      (call $f23
        (i32.const 4)
        (i32.const 8))
      (unreachable))
    (i32.store offset=4
      (local.get $p1)
      (local.get $l2))
    (i32.store
      (local.get $p1)
      (local.get $l3))
    (i32.store offset=4
      (local.get $p0)
      (i32.const 1049500))
    (i32.store
      (local.get $p0)
      (local.get $p1)))
  (func $f55 (type $t2) (param $p0 i32) (param $p1 i32)
    (i32.store offset=4
      (local.get $p0)
      (i32.const 1049500))
    (i32.store
      (local.get $p0)
      (local.get $p1)))
  (func $f56 (type $t2) (param $p0 i32) (param $p1 i32)
    (i64.store
      (local.get $p0)
      (i64.load align=4
        (local.get $p1))))
  (func $f57 (type $t2) (param $p0 i32) (param $p1 i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32)
    (local.set $l2
      (i32.const 31))
    (block $B0
      (br_if $B0
        (i32.ge_u
          (local.get $p1)
          (i32.const 16777216)))
      (local.set $l2
        (i32.xor
          (i32.or
            (i32.and
              (i32.shr_u
                (local.get $p1)
                (i32.sub
                  (i32.const 38)
                  (local.tee $l2
                    (i32.clz
                      (i32.shr_u
                        (local.get $p1)
                        (i32.const 8))))))
              (i32.const 1))
            (i32.shl
              (local.get $l2)
              (i32.const 1)))
          (i32.const 62))))
    (i64.store offset=16 align=4
      (local.get $p0)
      (i64.const 0))
    (i32.store offset=28
      (local.get $p0)
      (local.get $l2))
    (local.set $l3
      (i32.add
        (i32.shl
          (local.get $l2)
          (i32.const 2))
        (i32.const 1049608)))
    (block $B1
      (br_if $B1
        (i32.and
          (i32.load offset=1050020
            (i32.const 0))
          (local.tee $l4
            (i32.shl
              (i32.const 1)
              (local.get $l2)))))
      (i32.store
        (local.get $l3)
        (local.get $p0))
      (i32.store offset=24
        (local.get $p0)
        (local.get $l3))
      (i32.store offset=12
        (local.get $p0)
        (local.get $p0))
      (i32.store offset=8
        (local.get $p0)
        (local.get $p0))
      (i32.store offset=1050020
        (i32.const 0)
        (i32.or
          (i32.load offset=1050020
            (i32.const 0))
          (local.get $l4)))
      (return))
    (block $B2
      (block $B3
        (block $B4
          (br_if $B4
            (i32.ne
              (i32.and
                (i32.load offset=4
                  (local.tee $l4
                    (i32.load
                      (local.get $l3))))
                (i32.const -8))
              (local.get $p1)))
          (local.set $l2
            (local.get $l4))
          (br $B3))
        (local.set $l3
          (i32.shl
            (local.get $p1)
            (select
              (i32.const 0)
              (i32.sub
                (i32.const 25)
                (i32.shr_u
                  (local.get $l2)
                  (i32.const 1)))
              (i32.eq
                (local.get $l2)
                (i32.const 31)))))
        (loop $L5
          (br_if $B2
            (i32.eqz
              (local.tee $l2
                (i32.load offset=16
                  (local.tee $l5
                    (i32.add
                      (local.get $l4)
                      (i32.and
                        (i32.shr_u
                          (local.get $l3)
                          (i32.const 29))
                        (i32.const 4))))))))
          (local.set $l3
            (i32.shl
              (local.get $l3)
              (i32.const 1)))
          (local.set $l4
            (local.get $l2))
          (br_if $L5
            (i32.ne
              (i32.and
                (i32.load offset=4
                  (local.get $l2))
                (i32.const -8))
              (local.get $p1)))))
      (i32.store offset=12
        (local.tee $l3
          (i32.load offset=8
            (local.get $l2)))
        (local.get $p0))
      (i32.store offset=8
        (local.get $l2)
        (local.get $p0))
      (i32.store offset=24
        (local.get $p0)
        (i32.const 0))
      (i32.store offset=12
        (local.get $p0)
        (local.get $l2))
      (i32.store offset=8
        (local.get $p0)
        (local.get $l3))
      (return))
    (i32.store
      (i32.add
        (local.get $l5)
        (i32.const 16))
      (local.get $p0))
    (i32.store offset=24
      (local.get $p0)
      (local.get $l4))
    (i32.store offset=12
      (local.get $p0)
      (local.get $p0))
    (i32.store offset=8
      (local.get $p0)
      (local.get $p0)))
  (func $f58 (type $t2) (param $p0 i32) (param $p1 i32)
    (call $f39
      (local.get $p0)
      (local.get $p1))
    (unreachable))
  (func $f59 (type $t5) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32)
    (block $B0
      (block $B1
        (br_if $B1
          (i32.load8_u
            (local.get $p0)))
        (local.set $p0
          (i32.const 0))
        (br $B0))
      (local.set $l1
        (i32.add
          (local.get $p0)
          (i32.const 1)))
      (local.set $p0
        (i32.const 0))
      (loop $L2
        (local.set $p0
          (i32.add
            (local.tee $l2
              (local.get $p0))
            (i32.const 1)))
        (br_if $L2
          (i32.load8_u
            (i32.add
              (local.get $l1)
              (local.get $l2))))))
    (local.get $p0))
  (table $T0 23 23 funcref)
  (memory $memory 17)
  (global $g0 (mut i32) (i32.const 1048576))
  (export "memory" (memory $memory))
  (export "alloc" (func $alloc))
  (export "count_vowels" (func $count_vowels))
  (export "dealloc" (func $dealloc))
  (export "fib" (func $fib))
  (export "shout" (func $shout))
  (export "sum_bytes" (func $sum_bytes))
  (elem $e0 (i32.const 1) func $f27 $f26 $f0 $f4 $f30 $f31 $f32 $f48 $f50 $f51 $f52 $f53 $f54 $f55 $f56 $f42 $f43 $f44 $f45 $f37 $f38 $f49)
  (data $d0 (i32.const 1048576) "aeiou\00\00\00\03\00\00\00\10\00\00\00\04\00\00\00\04\00\00\00called `Result::unwrap()` on an `Err` valueNulError\c0\02: \c0\00/rustc/2d8144b7880597b6e6d3dfd63a9a9efae3f533d3/library/std/src/sys/sync/rwlock/no_threads.rs\00/rustc/2d8144b7880597b6e6d3dfd63a9a9efae3f533d3/library/alloc/src/raw_vec/mod.rs\00/rust/deps/dlmalloc-0.2.13/src/dlmalloc.rs\00src/lib.rs\00\00\00+\01\10\00\0a\00\00\00\15\00\00\00\16\00\00\00capacity overflow\00\00\00\af\00\10\00P\00\00\00\1c\00\00\00\05\00\00\000123456789abcdef, ,\0a((\0a\0a)]\00\00\00\00\00\00\0c\00\00\00\04\00\00\00\05\00\00\00\06\00\00\00\07\00\00\0000010203040506070809101112131415161718192021222324252627282930313233343536373839404142434445464748495051525354555657585960616263646566676869707172737475767778798081828384858687888990919293949596979899[    0x0123456789ABCDEF\00\08\00\00\00\0c\00\00\00\04\00\00\00\09\00\00\00\0a\00\00\00\0b\00\00\00\00\00\00\00\08\00\00\00\04\00\00\00\0c\00\00\00\0d\00\00\00\0e\00\00\00\0f\00\00\00\10\00\00\00\10\00\00\00\04\00\00\00\11\00\00\00\12\00\00\00\13\00\00\00\14\00\00\00\5c\f6\e9_\dc\02\f6\b9\f1\c1pl\f2a\c1$J\fe\0c4qO\f7_\df8\e4y%\fe\1ctassertion failed: psize >= size + min_overhead\00\00\00\01\10\00*\00\00\00\b1\04\00\00\09\00\00\00assertion failed: psize <= size + max_overhead\00\00\00\01\10\00*\00\00\00\b7\04\00\00\0d\00\00\00rwlock overflowed read locksQ\00\10\00]\00\00\00\15\00\00\00,\00\00\00\00\00\00\00\08\00\00\00\04\00\00\00\15\00\00\00\08\00\00\00\0c\00\00\00\04\00\00\00\16\00\00\00rwlock has not been locked for reading\00\00Q\00\10\00]\00\00\00>\00\00\00\09\00\00\00"))
