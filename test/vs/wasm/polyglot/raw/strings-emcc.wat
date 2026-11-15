(module
  (type $t0 (func (param i32) (result i32)))
  (type $t1 (func (result i32)))
  (type $t2 (func (param i32)))
  (type $t3 (func))
  (type $t4 (func (param i32 i32) (result i32)))
  (type $t5 (func (param i32) (result i64)))
  (type $t6 (func (param i32 i32)))
  (func $_initialize (type $t3))
  (func $shout (type $t0) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32)
    (block $B0
      (if $I1
        (i32.and
          (local.tee $l1
            (local.get $p0))
          (i32.const 3))
        (then
          (loop $L2
            (br_if $B0
              (i32.eqz
                (i32.load8_u
                  (local.get $l1))))
            (br_if $L2
              (i32.and
                (local.tee $l1
                  (i32.add
                    (local.get $l1)
                    (i32.const 1)))
                (i32.const 3))))))
      (loop $L3
        (local.set $l1
          (i32.add
            (local.tee $l2
              (local.get $l1))
            (i32.const 4)))
        (br_if $L3
          (i32.eq
            (i32.and
              (i32.or
                (i32.sub
                  (i32.const 16843008)
                  (local.tee $l4
                    (i32.load
                      (local.get $l2))))
                (local.get $l4))
              (i32.const -2139062144))
            (i32.const -2139062144))))
      (loop $L4
        (local.set $l2
          (i32.add
            (local.tee $l1
              (local.get $l2))
            (i32.const 1)))
        (br_if $L4
          (i32.load8_u
            (local.get $l1)))))
    (local.set $l4
      (call $malloc
        (i32.add
          (local.tee $l2
            (i32.sub
              (local.get $l1)
              (local.get $p0)))
          (i32.const 1))))
    (block $B5
      (br_if $B5
        (i32.eqz
          (local.get $l2)))
      (if $I6
        (i32.ne
          (local.get $l2)
          (i32.const 1))
        (then
          (local.set $l5
            (i32.and
              (local.get $l2)
              (i32.const 1)))
          (local.set $l6
            (i32.and
              (local.get $l2)
              (i32.const -2)))
          (loop $L7
            (i32.store8
              (i32.add
                (local.get $l3)
                (local.get $l4))
              (select
                (i32.sub
                  (local.tee $l1
                    (i32.load8_u
                      (i32.add
                        (local.get $p0)
                        (local.get $l3))))
                  (i32.const 32))
                (local.get $l1)
                (i32.lt_u
                  (i32.and
                    (i32.sub
                      (local.get $l1)
                      (i32.const 97))
                    (i32.const 255))
                  (i32.const 26))))
            (i32.store8
              (i32.add
                (local.get $l4)
                (local.tee $l1
                  (i32.or
                    (local.get $l3)
                    (i32.const 1))))
              (select
                (i32.sub
                  (local.tee $l1
                    (i32.load8_u
                      (i32.add
                        (local.get $p0)
                        (local.get $l1))))
                  (i32.const 32))
                (local.get $l1)
                (i32.lt_u
                  (i32.and
                    (i32.sub
                      (local.get $l1)
                      (i32.const 97))
                    (i32.const 255))
                  (i32.const 26))))
            (local.set $l3
              (i32.add
                (local.get $l3)
                (i32.const 2)))
            (br_if $L7
              (i32.ne
                (local.tee $l7
                  (i32.add
                    (local.get $l7)
                    (i32.const 2)))
                (local.get $l6))))
          (br_if $B5
            (i32.eqz
              (local.get $l5)))))
      (i32.store8
        (i32.add
          (local.get $l3)
          (local.get $l4))
        (select
          (i32.sub
            (local.tee $l3
              (i32.load8_u
                (i32.add
                  (local.get $p0)
                  (local.get $l3))))
            (i32.const 32))
          (local.get $l3)
          (i32.lt_u
            (i32.and
              (i32.sub
                (local.get $l3)
                (i32.const 97))
              (i32.const 255))
            (i32.const 26)))))
    (i32.store8
      (i32.add
        (local.get $l2)
        (local.get $l4))
      (i32.const 0))
    (local.get $l4))
  (func $count_vowels (type $t0) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32)
    (loop $L0
      (block $B1
        (block $B2
          (br_if $B2
            (i32.gt_u
              (local.tee $l3
                (i32.sub
                  (local.tee $l2
                    (i32.load8_u
                      (local.get $p0)))
                  (i32.const 97)))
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
      (br $L0))
    (unreachable))
  (func $sum_bytes (type $t4) (param $p0 i32) (param $p1 i32) (result i32)
    (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32)
    (if $I0
      (i32.le_s
        (local.get $p1)
        (i32.const 0))
      (then
        (return
          (i32.const 0))))
    (local.set $l4
      (i32.and
        (local.get $p1)
        (i32.const 3)))
    (block $B1
      (if $I2
        (i32.ge_u
          (local.get $p1)
          (i32.const 4))
        (then
          (local.set $l7
            (i32.and
              (local.get $p1)
              (i32.const 2147483644)))
          (loop $L3
            (local.set $l3
              (i32.add
                (i32.add
                  (i32.add
                    (i32.add
                      (local.get $l3)
                      (i32.load8_u
                        (local.tee $p1
                          (i32.add
                            (local.get $p0)
                            (local.get $l2)))))
                    (i32.load8_u offset=1
                      (local.get $p1)))
                  (i32.load8_u offset=2
                    (local.get $p1)))
                (i32.load8_u offset=3
                  (local.get $p1))))
            (local.set $l2
              (i32.add
                (local.get $l2)
                (i32.const 4)))
            (br_if $L3
              (i32.ne
                (local.tee $l6
                  (i32.add
                    (local.get $l6)
                    (i32.const 4)))
                (local.get $l7))))
          (br_if $B1
            (i32.eqz
              (local.get $l4)))))
      (loop $L4
        (local.set $l3
          (i32.add
            (local.get $l3)
            (i32.load8_u
              (i32.add
                (local.get $p0)
                (local.get $l2)))))
        (local.set $l2
          (i32.add
            (local.get $l2)
            (i32.const 1)))
        (br_if $L4
          (i32.ne
            (local.tee $l5
              (i32.add
                (local.get $l5)
                (i32.const 1)))
            (local.get $l4)))))
    (local.get $l3))
  (func $greeting (type $t1) (result i32)
    (i32.const 1024))
  (func $fib (type $t5) (param $p0 i32) (result i64)
    (local $l1 i64) (local $l2 i64) (local $l3 i64) (local $l4 i32) (local $l5 i32)
    (if $I0
      (i32.eqz
        (local.get $p0))
      (then
        (return
          (i64.const 0))))
    (local.set $l4
      (i32.and
        (local.get $p0)
        (i32.const 7)))
    (block $B1
      (block $B2
        (if $I3
          (i32.lt_u
            (local.get $p0)
            (i32.const 8))
          (then
            (local.set $l2
              (i64.const 1))
            (br $B2)))
        (local.set $l5
          (i32.and
            (local.get $p0)
            (i32.const -8)))
        (local.set $p0
          (i32.const 0))
        (local.set $l2
          (i64.const 1))
        (loop $L4
          (local.set $l2
            (i64.add
              (local.tee $l1
                (i64.add
                  (local.tee $l1
                    (i64.add
                      (local.tee $l2
                        (i64.add
                          (local.get $l2)
                          (local.tee $l1
                            (i64.add
                              (local.get $l1)
                              (local.get $l2)))))
                      (local.tee $l2
                        (i64.add
                          (local.get $l1)
                          (local.get $l2)))))
                  (local.tee $l2
                    (i64.add
                      (local.get $l1)
                      (local.get $l2)))))
              (local.tee $l1
                (i64.add
                  (local.get $l1)
                  (local.get $l2)))))
          (br_if $L4
            (i32.ne
              (local.tee $p0
                (i32.add
                  (local.get $p0)
                  (i32.const 8)))
              (local.get $l5))))
        (br_if $B1
          (i32.eqz
            (local.get $l4))))
      (local.set $p0
        (i32.const 0))
      (local.set $l3
        (local.get $l1))
      (loop $L5
        (local.set $l2
          (i64.add
            (local.get $l3)
            (local.tee $l1
              (local.get $l2))))
        (local.set $l3
          (local.get $l1))
        (br_if $L5
          (i32.ne
            (local.tee $p0
              (i32.add
                (local.get $p0)
                (i32.const 1)))
            (local.get $l4)))))
    (local.get $l1))
  (func $malloc (type $t0) (param $p0 i32) (result i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32) (local $l9 i32) (local $l10 i32) (local $l11 i32)
    (global.set $g0
      (local.tee $l10
        (i32.sub
          (global.get $g0)
          (i32.const 16))))
    (block $B0
      (block $B1
        (block $B2
          (block $B3
            (block $B4
              (block $B5
                (block $B6
                  (block $B7
                    (block $B8
                      (block $B9
                        (block $B10
                          (block $B11
                            (if $I12
                              (i32.le_u
                                (local.get $p0)
                                (i32.const 244))
                              (then
                                (if $I13
                                  (i32.and
                                    (local.tee $p0
                                      (i32.shr_u
                                        (local.tee $l6
                                          (i32.load
                                            (i32.const 1048)))
                                        (local.tee $l1
                                          (i32.shr_u
                                            (local.tee $l4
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
                                    (i32.const 3))
                                  (then
                                    (block $B14
                                      (if $I15
                                        (i32.eq
                                          (local.tee $p0
                                            (i32.add
                                              (local.tee $l1
                                                (i32.shl
                                                  (local.tee $l2
                                                    (i32.add
                                                      (i32.and
                                                        (i32.xor
                                                          (local.get $p0)
                                                          (i32.const -1))
                                                        (i32.const 1))
                                                      (local.get $l1)))
                                                  (i32.const 3)))
                                              (i32.const 1088)))
                                          (local.tee $l3
                                            (i32.load offset=8
                                              (local.tee $l4
                                                (i32.load offset=1096
                                                  (local.get $l1))))))
                                        (then
                                          (i32.store
                                            (i32.const 1048)
                                            (i32.and
                                              (local.get $l6)
                                              (i32.rotl
                                                (i32.const -2)
                                                (local.get $l2))))
                                          (br $B14)))
                                      (i32.store offset=12
                                        (local.get $l3)
                                        (local.get $p0))
                                      (i32.store offset=8
                                        (local.get $p0)
                                        (local.get $l3)))
                                    (local.set $p0
                                      (i32.add
                                        (local.get $l4)
                                        (i32.const 8)))
                                    (i32.store offset=4
                                      (local.get $l4)
                                      (i32.or
                                        (local.get $l1)
                                        (i32.const 3)))
                                    (i32.store offset=4
                                      (local.tee $l1
                                        (i32.add
                                          (local.get $l1)
                                          (local.get $l4)))
                                      (i32.or
                                        (i32.load offset=4
                                          (local.get $l1))
                                        (i32.const 1)))
                                    (br $B0)))
                                (br_if $B11
                                  (i32.le_u
                                    (local.get $l4)
                                    (local.tee $l8
                                      (i32.load
                                        (i32.const 1056)))))
                                (if $I16
                                  (local.get $p0)
                                  (then
                                    (block $B17
                                      (if $I18
                                        (i32.eq
                                          (local.tee $l3
                                            (i32.add
                                              (local.tee $l1
                                                (i32.shl
                                                  (local.tee $l5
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
                                              (i32.const 1088)))
                                          (local.tee $l2
                                            (i32.load offset=8
                                              (local.tee $p0
                                                (i32.load offset=1096
                                                  (local.get $l1))))))
                                        (then
                                          (i32.store
                                            (i32.const 1048)
                                            (local.tee $l6
                                              (i32.and
                                                (local.get $l6)
                                                (i32.rotl
                                                  (i32.const -2)
                                                  (local.get $l5)))))
                                          (br $B17)))
                                      (i32.store offset=12
                                        (local.get $l2)
                                        (local.get $l3))
                                      (i32.store offset=8
                                        (local.get $l3)
                                        (local.get $l2)))
                                    (i32.store offset=4
                                      (local.get $p0)
                                      (i32.or
                                        (local.get $l4)
                                        (i32.const 3)))
                                    (i32.store offset=4
                                      (local.tee $l2
                                        (i32.add
                                          (local.get $p0)
                                          (local.get $l4)))
                                      (i32.or
                                        (local.tee $l4
                                          (i32.sub
                                            (local.get $l1)
                                            (local.get $l4)))
                                        (i32.const 1)))
                                    (i32.store
                                      (i32.add
                                        (local.get $p0)
                                        (local.get $l1))
                                      (local.get $l4))
                                    (if $I19
                                      (local.get $l8)
                                      (then
                                        (local.set $l3
                                          (i32.add
                                            (i32.and
                                              (local.get $l8)
                                              (i32.const -8))
                                            (i32.const 1088)))
                                        (local.set $l1
                                          (i32.load
                                            (i32.const 1068)))
                                        (local.set $l5
                                          (block $B20 (result i32)
                                            (if $I21
                                              (i32.eqz
                                                (i32.and
                                                  (local.get $l6)
                                                  (local.tee $l5
                                                    (i32.shl
                                                      (i32.const 1)
                                                      (i32.shr_u
                                                        (local.get $l8)
                                                        (i32.const 3))))))
                                              (then
                                                (i32.store
                                                  (i32.const 1048)
                                                  (i32.or
                                                    (local.get $l5)
                                                    (local.get $l6)))
                                                (br $B20
                                                  (local.get $l3))))
                                            (i32.load offset=8
                                              (local.get $l3))))
                                        (i32.store offset=8
                                          (local.get $l3)
                                          (local.get $l1))
                                        (i32.store offset=12
                                          (local.get $l5)
                                          (local.get $l1))
                                        (i32.store offset=12
                                          (local.get $l1)
                                          (local.get $l3))
                                        (i32.store offset=8
                                          (local.get $l1)
                                          (local.get $l5))))
                                    (local.set $p0
                                      (i32.add
                                        (local.get $p0)
                                        (i32.const 8)))
                                    (i32.store
                                      (i32.const 1068)
                                      (local.get $l2))
                                    (i32.store
                                      (i32.const 1056)
                                      (local.get $l4))
                                    (br $B0)))
                                (br_if $B11
                                  (i32.eqz
                                    (local.tee $l11
                                      (i32.load
                                        (i32.const 1052)))))
                                (local.set $l1
                                  (i32.sub
                                    (i32.and
                                      (i32.load offset=4
                                        (local.tee $l3
                                          (i32.load offset=1352
                                            (i32.shl
                                              (i32.ctz
                                                (local.get $l11))
                                              (i32.const 2)))))
                                      (i32.const -8))
                                    (local.get $l4)))
                                (local.set $l2
                                  (local.get $l3))
                                (loop $L22
                                  (block $B23
                                    (if $I24
                                      (i32.eqz
                                        (local.tee $p0
                                          (i32.load offset=16
                                            (local.get $l3))))
                                      (then
                                        (br_if $B23
                                          (i32.eqz
                                            (local.tee $p0
                                              (i32.load offset=20
                                                (local.get $l3)))))))
                                    (local.set $l1
                                      (select
                                        (local.tee $l3
                                          (i32.sub
                                            (i32.and
                                              (i32.load offset=4
                                                (local.get $p0))
                                              (i32.const -8))
                                            (local.get $l4)))
                                        (local.get $l1)
                                        (local.tee $l3
                                          (i32.gt_u
                                            (local.get $l1)
                                            (local.get $l3)))))
                                    (local.set $l2
                                      (select
                                        (local.get $p0)
                                        (local.get $l2)
                                        (local.get $l3)))
                                    (local.set $l3
                                      (local.get $p0))
                                    (br $L22)))
                                (local.set $l9
                                  (i32.load offset=24
                                    (local.get $l2)))
                                (if $I25
                                  (i32.ne
                                    (local.get $l2)
                                    (local.tee $p0
                                      (i32.load offset=12
                                        (local.get $l2))))
                                  (then
                                    (i32.store offset=12
                                      (local.tee $l3
                                        (i32.load offset=8
                                          (local.get $l2)))
                                      (local.get $p0))
                                    (i32.store offset=8
                                      (local.get $p0)
                                      (local.get $l3))
                                    (br $B1)))
                                (local.set $l5
                                  (if $I26 (result i32)
                                    (local.tee $l3
                                      (i32.load offset=20
                                        (local.get $l2)))
                                    (then
                                      (i32.add
                                        (local.get $l2)
                                        (i32.const 20)))
                                    (else
                                      (br_if $B10
                                        (i32.eqz
                                          (local.tee $l3
                                            (i32.load offset=16
                                              (local.get $l2)))))
                                      (i32.add
                                        (local.get $l2)
                                        (i32.const 16)))))
                                (loop $L27
                                  (local.set $l7
                                    (local.get $l5))
                                  (local.set $l5
                                    (i32.add
                                      (local.tee $p0
                                        (local.get $l3))
                                      (i32.const 20)))
                                  (br_if $L27
                                    (local.tee $l3
                                      (i32.load offset=20
                                        (local.get $p0))))
                                  (local.set $l5
                                    (i32.add
                                      (local.get $p0)
                                      (i32.const 16)))
                                  (br_if $L27
                                    (local.tee $l3
                                      (i32.load offset=16
                                        (local.get $p0)))))
                                (i32.store
                                  (local.get $l7)
                                  (i32.const 0))
                                (br $B1)))
                            (local.set $l4
                              (i32.const -1))
                            (br_if $B11
                              (i32.gt_u
                                (local.get $p0)
                                (i32.const -65)))
                            (local.set $l4
                              (i32.and
                                (local.tee $l1
                                  (i32.add
                                    (local.get $p0)
                                    (i32.const 11)))
                                (i32.const -8)))
                            (br_if $B11
                              (i32.eqz
                                (local.tee $l9
                                  (i32.load
                                    (i32.const 1052)))))
                            (local.set $l8
                              (i32.const 31))
                            (if $I28
                              (i32.le_u
                                (local.get $p0)
                                (i32.const 16777204))
                              (then
                                (local.set $l8
                                  (i32.add
                                    (i32.sub
                                      (i32.and
                                        (i32.shr_u
                                          (local.get $l4)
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
                                    (i32.const 62)))))
                            (local.set $l1
                              (i32.sub
                                (i32.const 0)
                                (local.get $l4)))
                            (block $B29
                              (block $B30
                                (block $B31
                                  (if $I32
                                    (i32.eqz
                                      (local.tee $l3
                                        (i32.load offset=1352
                                          (i32.shl
                                            (local.get $l8)
                                            (i32.const 2)))))
                                    (then
                                      (local.set $p0
                                        (i32.const 0))
                                      (br $B31)))
                                  (local.set $p0
                                    (i32.const 0))
                                  (local.set $l2
                                    (i32.shl
                                      (local.get $l4)
                                      (select
                                        (i32.sub
                                          (i32.const 25)
                                          (i32.shr_u
                                            (local.get $l8)
                                            (i32.const 1)))
                                        (i32.const 0)
                                        (i32.ne
                                          (local.get $l8)
                                          (i32.const 31)))))
                                  (loop $L33
                                    (block $B34
                                      (br_if $B34
                                        (i32.ge_u
                                          (local.tee $l6
                                            (i32.sub
                                              (i32.and
                                                (i32.load offset=4
                                                  (local.get $l3))
                                                (i32.const -8))
                                              (local.get $l4)))
                                          (local.get $l1)))
                                      (local.set $l5
                                        (local.get $l3))
                                      (br_if $B34
                                        (local.tee $l1
                                          (local.get $l6)))
                                      (local.set $l1
                                        (i32.const 0))
                                      (local.set $p0
                                        (local.get $l5))
                                      (br $B30))
                                    (local.set $p0
                                      (select
                                        (select
                                          (local.get $p0)
                                          (local.tee $l6
                                            (i32.load offset=20
                                              (local.get $l3)))
                                          (i32.eq
                                            (local.get $l6)
                                            (local.tee $l7
                                              (i32.load offset=16
                                                (i32.add
                                                  (local.get $l3)
                                                  (i32.and
                                                    (i32.shr_u
                                                      (local.get $l2)
                                                      (i32.const 29))
                                                    (i32.const 4)))))))
                                        (local.get $p0)
                                        (local.get $l6)))
                                    (local.set $l2
                                      (i32.shl
                                        (local.get $l2)
                                        (i32.const 1)))
                                    (br_if $L33
                                      (local.tee $l3
                                        (local.get $l7)))))
                                (if $I35
                                  (i32.eqz
                                    (i32.or
                                      (local.get $p0)
                                      (local.get $l5)))
                                  (then
                                    (local.set $l5
                                      (i32.const 0))
                                    (br_if $B11
                                      (i32.eqz
                                        (local.tee $p0
                                          (i32.and
                                            (i32.or
                                              (local.tee $p0
                                                (i32.shl
                                                  (i32.const 2)
                                                  (local.get $l8)))
                                              (i32.sub
                                                (i32.const 0)
                                                (local.get $p0)))
                                            (local.get $l9)))))
                                    (local.set $p0
                                      (i32.load offset=1352
                                        (i32.shl
                                          (i32.ctz
                                            (local.get $p0))
                                          (i32.const 2))))))
                                (br_if $B29
                                  (i32.eqz
                                    (local.get $p0))))
                              (loop $L36
                                (local.set $l2
                                  (i32.lt_u
                                    (local.tee $l6
                                      (i32.sub
                                        (i32.and
                                          (i32.load offset=4
                                            (local.get $p0))
                                          (i32.const -8))
                                        (local.get $l4)))
                                    (local.get $l1)))
                                (local.set $l1
                                  (select
                                    (local.get $l6)
                                    (local.get $l1)
                                    (local.get $l2)))
                                (local.set $l5
                                  (select
                                    (local.get $p0)
                                    (local.get $l5)
                                    (local.get $l2)))
                                (br_if $L36
                                  (local.tee $p0
                                    (if $I37 (result i32)
                                      (local.tee $l3
                                        (i32.load offset=16
                                          (local.get $p0)))
                                      (then
                                        (local.get $l3))
                                      (else
                                        (i32.load offset=20
                                          (local.get $p0))))))))
                            (br_if $B11
                              (i32.eqz
                                (local.get $l5)))
                            (br_if $B11
                              (i32.ge_u
                                (local.get $l1)
                                (i32.sub
                                  (i32.load
                                    (i32.const 1056))
                                  (local.get $l4))))
                            (local.set $l7
                              (i32.load offset=24
                                (local.get $l5)))
                            (if $I38
                              (i32.ne
                                (local.get $l5)
                                (local.tee $p0
                                  (i32.load offset=12
                                    (local.get $l5))))
                              (then
                                (i32.store offset=12
                                  (local.tee $l3
                                    (i32.load offset=8
                                      (local.get $l5)))
                                  (local.get $p0))
                                (i32.store offset=8
                                  (local.get $p0)
                                  (local.get $l3))
                                (br $B2)))
                            (local.set $l2
                              (if $I39 (result i32)
                                (local.tee $l3
                                  (i32.load offset=20
                                    (local.get $l5)))
                                (then
                                  (i32.add
                                    (local.get $l5)
                                    (i32.const 20)))
                                (else
                                  (br_if $B9
                                    (i32.eqz
                                      (local.tee $l3
                                        (i32.load offset=16
                                          (local.get $l5)))))
                                  (i32.add
                                    (local.get $l5)
                                    (i32.const 16)))))
                            (loop $L40
                              (local.set $l6
                                (local.get $l2))
                              (local.set $l2
                                (i32.add
                                  (local.tee $p0
                                    (local.get $l3))
                                  (i32.const 20)))
                              (br_if $L40
                                (local.tee $l3
                                  (i32.load offset=20
                                    (local.get $p0))))
                              (local.set $l2
                                (i32.add
                                  (local.get $p0)
                                  (i32.const 16)))
                              (br_if $L40
                                (local.tee $l3
                                  (i32.load offset=16
                                    (local.get $p0)))))
                            (i32.store
                              (local.get $l6)
                              (i32.const 0))
                            (br $B2))
                          (if $I41
                            (i32.le_u
                              (local.get $l4)
                              (local.tee $p0
                                (i32.load
                                  (i32.const 1056))))
                            (then
                              (local.set $l1
                                (i32.load
                                  (i32.const 1068)))
                              (block $B42
                                (if $I43
                                  (i32.ge_u
                                    (local.tee $l3
                                      (i32.sub
                                        (local.get $p0)
                                        (local.get $l4)))
                                    (i32.const 16))
                                  (then
                                    (i32.store offset=4
                                      (local.tee $l2
                                        (i32.add
                                          (local.get $l1)
                                          (local.get $l4)))
                                      (i32.or
                                        (local.get $l3)
                                        (i32.const 1)))
                                    (i32.store
                                      (i32.add
                                        (local.get $p0)
                                        (local.get $l1))
                                      (local.get $l3))
                                    (i32.store offset=4
                                      (local.get $l1)
                                      (i32.or
                                        (local.get $l4)
                                        (i32.const 3)))
                                    (br $B42)))
                                (i32.store offset=4
                                  (local.get $l1)
                                  (i32.or
                                    (local.get $p0)
                                    (i32.const 3)))
                                (i32.store offset=4
                                  (local.tee $p0
                                    (i32.add
                                      (local.get $p0)
                                      (local.get $l1)))
                                  (i32.or
                                    (i32.load offset=4
                                      (local.get $p0))
                                    (i32.const 1)))
                                (local.set $l3
                                  (i32.const 0))
                                (local.set $l2
                                  (i32.const 0)))
                              (i32.store
                                (i32.const 1056)
                                (local.get $l3))
                              (i32.store
                                (i32.const 1068)
                                (local.get $l2))
                              (local.set $p0
                                (i32.add
                                  (local.get $l1)
                                  (i32.const 8)))
                              (br $B0)))
                          (if $I44
                            (i32.lt_u
                              (local.get $l4)
                              (local.tee $l2
                                (i32.load
                                  (i32.const 1060))))
                            (then
                              (i32.store
                                (i32.const 1060)
                                (local.tee $l1
                                  (i32.sub
                                    (local.get $l2)
                                    (local.get $l4))))
                              (i32.store
                                (i32.const 1072)
                                (local.tee $l3
                                  (i32.add
                                    (local.tee $p0
                                      (i32.load
                                        (i32.const 1072)))
                                    (local.get $l4))))
                              (i32.store offset=4
                                (local.get $l3)
                                (i32.or
                                  (local.get $l1)
                                  (i32.const 1)))
                              (i32.store offset=4
                                (local.get $p0)
                                (i32.or
                                  (local.get $l4)
                                  (i32.const 3)))
                              (local.set $p0
                                (i32.add
                                  (local.get $p0)
                                  (i32.const 8)))
                              (br $B0)))
                          (local.set $p0
                            (i32.const 0))
                          (br_if $B0
                            (i32.le_u
                              (local.tee $l5
                                (i32.and
                                  (local.tee $l6
                                    (i32.add
                                      (local.tee $l8
                                        (i32.add
                                          (local.get $l4)
                                          (i32.const 47)))
                                      (local.tee $l1
                                        (block $B45 (result i32)
                                          (if $I46
                                            (i32.load
                                              (i32.const 1520))
                                            (then
                                              (br $B45
                                                (i32.load
                                                  (i32.const 1528)))))
                                          (i64.store align=4
                                            (i32.const 1532)
                                            (i64.const -1))
                                          (i64.store align=4
                                            (i32.const 1524)
                                            (i64.const 17592186048512))
                                          (i32.store
                                            (i32.const 1520)
                                            (i32.xor
                                              (i32.and
                                                (i32.add
                                                  (local.get $l10)
                                                  (i32.const 12))
                                                (i32.const -16))
                                              (i32.const 1431655768)))
                                          (i32.store
                                            (i32.const 1540)
                                            (i32.const 0))
                                          (i32.store
                                            (i32.const 1492)
                                            (i32.const 0))
                                          (i32.const 4096)))))
                                  (local.tee $l7
                                    (i32.sub
                                      (i32.const 0)
                                      (local.get $l1)))))
                              (local.get $l4)))
                          (if $I47
                            (local.tee $l1
                              (i32.load
                                (i32.const 1488)))
                            (then
                              (br_if $B0
                                (i32.le_u
                                  (local.tee $l9
                                    (i32.add
                                      (local.tee $l3
                                        (i32.load
                                          (i32.const 1480)))
                                      (local.get $l5)))
                                  (local.get $l3)))
                              (br_if $B0
                                (i32.lt_u
                                  (local.get $l1)
                                  (local.get $l9)))))
                          (br_if $B6
                            (i32.and
                              (i32.load8_u
                                (i32.const 1492))
                              (i32.const 4)))
                          (block $B48
                            (block $B49
                              (if $I50
                                (local.tee $l1
                                  (i32.load
                                    (i32.const 1072)))
                                (then
                                  (local.set $p0
                                    (i32.const 1496))
                                  (loop $L51
                                    (if $I52
                                      (i32.le_u
                                        (local.tee $l3
                                          (i32.load
                                            (local.get $p0)))
                                        (local.get $l1))
                                      (then
                                        (br_if $B49
                                          (i32.lt_u
                                            (local.get $l1)
                                            (i32.add
                                              (local.get $l3)
                                              (i32.load offset=4
                                                (local.get $p0)))))))
                                    (br_if $L51
                                      (local.tee $p0
                                        (i32.load offset=8
                                          (local.get $p0)))))))
                              (br_if $B7
                                (i32.eq
                                  (local.tee $l2
                                    (call $f8
                                      (i32.const 0)))
                                  (i32.const -1)))
                              (local.set $l6
                                (local.get $l5))
                              (if $I53
                                (i32.and
                                  (local.tee $l1
                                    (i32.sub
                                      (local.tee $p0
                                        (i32.load
                                          (i32.const 1524)))
                                      (i32.const 1)))
                                  (local.get $l2))
                                (then
                                  (local.set $l6
                                    (i32.add
                                      (i32.sub
                                        (local.get $l5)
                                        (local.get $l2))
                                      (i32.and
                                        (i32.add
                                          (local.get $l1)
                                          (local.get $l2))
                                        (i32.sub
                                          (i32.const 0)
                                          (local.get $p0)))))))
                              (br_if $B7
                                (i32.ge_u
                                  (local.get $l4)
                                  (local.get $l6)))
                              (if $I54
                                (local.tee $p0
                                  (i32.load
                                    (i32.const 1488)))
                                (then
                                  (br_if $B7
                                    (i32.le_u
                                      (local.tee $l3
                                        (i32.add
                                          (local.tee $l1
                                            (i32.load
                                              (i32.const 1480)))
                                          (local.get $l6)))
                                      (local.get $l1)))
                                  (br_if $B7
                                    (i32.lt_u
                                      (local.get $p0)
                                      (local.get $l3)))))
                              (br_if $B48
                                (i32.ne
                                  (local.tee $p0
                                    (call $f8
                                      (local.get $l6)))
                                  (local.get $l2)))
                              (br $B5))
                            (br_if $B8
                              (i32.eq
                                (local.tee $l2
                                  (call $f8
                                    (local.tee $l6
                                      (i32.and
                                        (i32.sub
                                          (local.get $l6)
                                          (local.get $l2))
                                        (local.get $l7)))))
                                (i32.add
                                  (i32.load
                                    (local.get $p0))
                                  (i32.load offset=4
                                    (local.get $p0)))))
                            (local.set $p0
                              (local.get $l2)))
                          (block $B55
                            (br_if $B55
                              (i32.eq
                                (local.get $p0)
                                (i32.const -1)))
                            (br_if $B55
                              (i32.ge_u
                                (local.get $l6)
                                (i32.add
                                  (local.get $l4)
                                  (i32.const 48))))
                            (br_if $B7
                              (i32.eq
                                (call $f8
                                  (local.tee $l1
                                    (i32.and
                                      (i32.add
                                        (local.tee $l1
                                          (i32.load
                                            (i32.const 1528)))
                                        (i32.sub
                                          (local.get $l8)
                                          (local.get $l6)))
                                      (i32.sub
                                        (i32.const 0)
                                        (local.get $l1)))))
                                (i32.const -1)))
                            (local.set $l6
                              (i32.add
                                (local.get $l1)
                                (local.get $l6)))
                            (local.set $l2
                              (local.get $p0))
                            (br $B5))
                          (local.set $l2
                            (local.get $p0))
                          (br_if $B5
                            (i32.ne
                              (local.get $p0)
                              (i32.const -1)))
                          (br $B7))
                        (local.set $p0
                          (i32.const 0))
                        (br $B1))
                      (local.set $p0
                        (i32.const 0))
                      (br $B2))
                    (br_if $B5
                      (i32.ne
                        (local.get $l2)
                        (i32.const -1))))
                  (i32.store
                    (i32.const 1492)
                    (i32.or
                      (i32.load
                        (i32.const 1492))
                      (i32.const 4))))
                (local.set $l2
                  (call $f8
                    (local.get $l5)))
                (local.set $p0
                  (call $f8
                    (i32.const 0)))
                (br_if $B4
                  (i32.eq
                    (local.get $l2)
                    (i32.const -1)))
                (br_if $B4
                  (i32.eq
                    (local.get $p0)
                    (i32.const -1)))
                (br_if $B4
                  (i32.le_u
                    (local.get $p0)
                    (local.get $l2)))
                (br_if $B4
                  (i32.le_u
                    (local.tee $l6
                      (i32.sub
                        (local.get $p0)
                        (local.get $l2)))
                    (i32.add
                      (local.get $l4)
                      (i32.const 40)))))
              (i32.store
                (i32.const 1480)
                (local.tee $p0
                  (i32.add
                    (i32.load
                      (i32.const 1480))
                    (local.get $l6))))
              (if $I56
                (i32.lt_u
                  (i32.load
                    (i32.const 1484))
                  (local.get $p0))
                (then
                  (i32.store
                    (i32.const 1484)
                    (local.get $p0))))
              (block $B57
                (block $B58
                  (block $B59
                    (if $I60
                      (local.tee $l1
                        (i32.load
                          (i32.const 1072)))
                      (then
                        (local.set $p0
                          (i32.const 1496))
                        (loop $L61
                          (br_if $B59
                            (i32.eq
                              (local.get $l2)
                              (i32.add
                                (local.tee $l3
                                  (i32.load
                                    (local.get $p0)))
                                (local.tee $l5
                                  (i32.load offset=4
                                    (local.get $p0))))))
                          (br_if $L61
                            (local.tee $p0
                              (i32.load offset=8
                                (local.get $p0)))))
                        (br $B58)))
                    (if $I62
                      (i32.eqz
                        (select
                          (local.tee $p0
                            (i32.load
                              (i32.const 1064)))
                          (i32.const 0)
                          (i32.le_u
                            (local.get $p0)
                            (local.get $l2))))
                      (then
                        (i32.store
                          (i32.const 1064)
                          (local.get $l2))))
                    (local.set $p0
                      (i32.const 0))
                    (i32.store
                      (i32.const 1500)
                      (local.get $l6))
                    (i32.store
                      (i32.const 1496)
                      (local.get $l2))
                    (i32.store
                      (i32.const 1080)
                      (i32.const -1))
                    (i32.store
                      (i32.const 1084)
                      (i32.load
                        (i32.const 1520)))
                    (i32.store
                      (i32.const 1508)
                      (i32.const 0))
                    (loop $L63
                      (i32.store offset=1096
                        (local.tee $l1
                          (i32.shl
                            (local.get $p0)
                            (i32.const 3)))
                        (local.tee $l3
                          (i32.add
                            (local.get $l1)
                            (i32.const 1088))))
                      (i32.store offset=1100
                        (local.get $l1)
                        (local.get $l3))
                      (br_if $L63
                        (i32.ne
                          (local.tee $p0
                            (i32.add
                              (local.get $p0)
                              (i32.const 1)))
                          (i32.const 32))))
                    (i32.store
                      (i32.const 1060)
                      (local.tee $l3
                        (i32.sub
                          (local.tee $p0
                            (i32.sub
                              (local.get $l6)
                              (i32.const 40)))
                          (local.tee $l1
                            (i32.and
                              (i32.sub
                                (i32.const 0)
                                (local.get $l2))
                              (i32.const 7))))))
                    (i32.store
                      (i32.const 1072)
                      (local.tee $l1
                        (i32.add
                          (local.get $l1)
                          (local.get $l2))))
                    (i32.store offset=4
                      (local.get $l1)
                      (i32.or
                        (local.get $l3)
                        (i32.const 1)))
                    (i32.store offset=4
                      (i32.add
                        (local.get $p0)
                        (local.get $l2))
                      (i32.const 40))
                    (i32.store
                      (i32.const 1076)
                      (i32.load
                        (i32.const 1536)))
                    (br $B57))
                  (br_if $B58
                    (i32.ge_u
                      (local.get $l1)
                      (local.get $l2)))
                  (br_if $B58
                    (i32.lt_u
                      (local.get $l1)
                      (local.get $l3)))
                  (br_if $B58
                    (i32.and
                      (i32.load offset=12
                        (local.get $p0))
                      (i32.const 8)))
                  (i32.store offset=4
                    (local.get $p0)
                    (i32.add
                      (local.get $l5)
                      (local.get $l6)))
                  (i32.store
                    (i32.const 1072)
                    (local.tee $l3
                      (i32.add
                        (local.get $l1)
                        (local.tee $p0
                          (i32.and
                            (i32.sub
                              (i32.const 0)
                              (local.get $l1))
                            (i32.const 7))))))
                  (i32.store
                    (i32.const 1060)
                    (local.tee $p0
                      (i32.sub
                        (local.tee $l2
                          (i32.add
                            (i32.load
                              (i32.const 1060))
                            (local.get $l6)))
                        (local.get $p0))))
                  (i32.store offset=4
                    (local.get $l3)
                    (i32.or
                      (local.get $p0)
                      (i32.const 1)))
                  (i32.store offset=4
                    (i32.add
                      (local.get $l1)
                      (local.get $l2))
                    (i32.const 40))
                  (i32.store
                    (i32.const 1076)
                    (i32.load
                      (i32.const 1536)))
                  (br $B57))
                (if $I64
                  (i32.gt_u
                    (i32.load
                      (i32.const 1064))
                    (local.get $l2))
                  (then
                    (i32.store
                      (i32.const 1064)
                      (local.get $l2))))
                (local.set $l3
                  (i32.add
                    (local.get $l2)
                    (local.get $l6)))
                (local.set $p0
                  (i32.const 1496))
                (block $B65
                  (loop $L66
                    (if $I67
                      (i32.ne
                        (local.get $l3)
                        (local.tee $l5
                          (i32.load
                            (local.get $p0))))
                      (then
                        (br_if $L66
                          (local.tee $p0
                            (i32.load offset=8
                              (local.get $p0))))
                        (br $B65))))
                  (br_if $B3
                    (i32.eqz
                      (i32.and
                        (i32.load8_u offset=12
                          (local.get $p0))
                        (i32.const 8)))))
                (local.set $p0
                  (i32.const 1496))
                (loop $L68
                  (block $B69
                    (if $I70
                      (i32.le_u
                        (local.tee $l3
                          (i32.load
                            (local.get $p0)))
                        (local.get $l1))
                      (then
                        (br_if $B69
                          (i32.lt_u
                            (local.get $l1)
                            (local.tee $l3
                              (i32.add
                                (local.get $l3)
                                (i32.load offset=4
                                  (local.get $p0))))))))
                    (local.set $p0
                      (i32.load offset=8
                        (local.get $p0)))
                    (br $L68)))
                (i32.store
                  (i32.const 1060)
                  (local.tee $l7
                    (i32.sub
                      (local.tee $p0
                        (i32.sub
                          (local.get $l6)
                          (i32.const 40)))
                      (local.tee $l5
                        (i32.and
                          (i32.sub
                            (i32.const 0)
                            (local.get $l2))
                          (i32.const 7))))))
                (i32.store
                  (i32.const 1072)
                  (local.tee $l5
                    (i32.add
                      (local.get $l2)
                      (local.get $l5))))
                (i32.store offset=4
                  (local.get $l5)
                  (i32.or
                    (local.get $l7)
                    (i32.const 1)))
                (i32.store offset=4
                  (i32.add
                    (local.get $p0)
                    (local.get $l2))
                  (i32.const 40))
                (i32.store
                  (i32.const 1076)
                  (i32.load
                    (i32.const 1536)))
                (i32.store offset=4
                  (local.tee $l5
                    (select
                      (local.get $l1)
                      (local.tee $p0
                        (i32.sub
                          (i32.add
                            (local.get $l3)
                            (i32.and
                              (i32.sub
                                (i32.const 39)
                                (local.get $l3))
                              (i32.const 7)))
                          (i32.const 47)))
                      (i32.lt_u
                        (local.get $p0)
                        (i32.add
                          (local.get $l1)
                          (i32.const 16)))))
                  (i32.const 27))
                (i64.store offset=16 align=4
                  (local.get $l5)
                  (i64.load align=4
                    (i32.const 1504)))
                (i64.store offset=8 align=4
                  (local.get $l5)
                  (i64.load align=4
                    (i32.const 1496)))
                (i32.store
                  (i32.const 1500)
                  (local.get $l6))
                (i32.store
                  (i32.const 1504)
                  (i32.add
                    (local.get $l5)
                    (i32.const 8)))
                (i32.store
                  (i32.const 1496)
                  (local.get $l2))
                (i32.store
                  (i32.const 1508)
                  (i32.const 0))
                (local.set $p0
                  (i32.add
                    (local.get $l5)
                    (i32.const 24)))
                (loop $L71
                  (i32.store offset=4
                    (local.get $p0)
                    (i32.const 7))
                  (local.set $l2
                    (i32.add
                      (local.get $p0)
                      (i32.const 8)))
                  (local.set $p0
                    (i32.add
                      (local.get $p0)
                      (i32.const 4)))
                  (br_if $L71
                    (i32.lt_u
                      (local.get $l2)
                      (local.get $l3))))
                (br_if $B57
                  (i32.eq
                    (local.get $l1)
                    (local.get $l5)))
                (i32.store offset=4
                  (local.get $l5)
                  (i32.and
                    (i32.load offset=4
                      (local.get $l5))
                    (i32.const -2)))
                (i32.store offset=4
                  (local.get $l1)
                  (i32.or
                    (local.tee $l2
                      (i32.sub
                        (local.get $l5)
                        (local.get $l1)))
                    (i32.const 1)))
                (i32.store
                  (local.get $l5)
                  (local.get $l2))
                (i32.store
                  (i32.add
                    (block $B72 (result i32)
                      (if $I73
                        (i32.le_u
                          (local.get $l2)
                          (i32.const 255))
                        (then
                          (local.set $p0
                            (i32.add
                              (i32.and
                                (local.get $l2)
                                (i32.const 248))
                              (i32.const 1088)))
                          (local.set $l3
                            (block $B74 (result i32)
                              (if $I75
                                (i32.eqz
                                  (i32.and
                                    (local.tee $l3
                                      (i32.load
                                        (i32.const 1048)))
                                    (local.tee $l2
                                      (i32.shl
                                        (i32.const 1)
                                        (i32.shr_u
                                          (local.get $l2)
                                          (i32.const 3))))))
                                (then
                                  (i32.store
                                    (i32.const 1048)
                                    (i32.or
                                      (local.get $l2)
                                      (local.get $l3)))
                                  (br $B74
                                    (local.get $p0))))
                              (i32.load offset=8
                                (local.get $p0))))
                          (i32.store offset=8
                            (local.get $p0)
                            (local.get $l1))
                          (i32.store offset=12
                            (local.get $l3)
                            (local.get $l1))
                          (local.set $l2
                            (i32.const 12))
                          (br $B72
                            (i32.const 8))))
                      (local.set $p0
                        (i32.const 31))
                      (if $I76
                        (i32.le_u
                          (local.get $l2)
                          (i32.const 16777215))
                        (then
                          (local.set $p0
                            (i32.xor
                              (i32.or
                                (i32.and
                                  (i32.shr_u
                                    (local.get $l2)
                                    (i32.sub
                                      (i32.const 38)
                                      (local.tee $p0
                                        (i32.clz
                                          (i32.shr_u
                                            (local.get $l2)
                                            (i32.const 8))))))
                                  (i32.const 1))
                                (i32.shl
                                  (local.get $p0)
                                  (i32.const 1)))
                              (i32.const 62)))))
                      (i32.store offset=28
                        (local.get $l1)
                        (local.get $p0))
                      (i64.store offset=16 align=4
                        (local.get $l1)
                        (i64.const 0))
                      (local.set $l3
                        (i32.add
                          (i32.shl
                            (local.get $p0)
                            (i32.const 2))
                          (i32.const 1352)))
                      (block $B77
                        (block $B78
                          (if $I79
                            (i32.eqz
                              (i32.and
                                (local.tee $l5
                                  (i32.load
                                    (i32.const 1052)))
                                (local.tee $l6
                                  (i32.shl
                                    (i32.const 1)
                                    (local.get $p0)))))
                            (then
                              (i32.store
                                (i32.const 1052)
                                (i32.or
                                  (local.get $l5)
                                  (local.get $l6)))
                              (i32.store
                                (local.get $l3)
                                (local.get $l1))
                              (i32.store offset=24
                                (local.get $l1)
                                (local.get $l3))
                              (br $B78)))
                          (local.set $p0
                            (i32.shl
                              (local.get $l2)
                              (select
                                (i32.sub
                                  (i32.const 25)
                                  (i32.shr_u
                                    (local.get $p0)
                                    (i32.const 1)))
                                (i32.const 0)
                                (i32.ne
                                  (local.get $p0)
                                  (i32.const 31)))))
                          (local.set $l5
                            (i32.load
                              (local.get $l3)))
                          (loop $L80
                            (br_if $B77
                              (i32.eq
                                (i32.and
                                  (i32.load offset=4
                                    (local.tee $l3
                                      (local.get $l5)))
                                  (i32.const -8))
                                (local.get $l2)))
                            (local.set $l5
                              (i32.shr_u
                                (local.get $p0)
                                (i32.const 29)))
                            (local.set $p0
                              (i32.shl
                                (local.get $p0)
                                (i32.const 1)))
                            (br_if $L80
                              (local.tee $l5
                                (i32.load offset=16
                                  (local.tee $l6
                                    (i32.add
                                      (local.get $l3)
                                      (i32.and
                                        (local.get $l5)
                                        (i32.const 4))))))))
                          (i32.store offset=16
                            (local.get $l6)
                            (local.get $l1))
                          (i32.store offset=24
                            (local.get $l1)
                            (local.get $l3)))
                        (local.set $l2
                          (i32.const 8))
                        (local.set $l3
                          (local.get $l1))
                        (local.set $p0
                          (local.get $l1))
                        (br $B72
                          (i32.const 12)))
                      (i32.store offset=12
                        (local.tee $p0
                          (i32.load offset=8
                            (local.get $l3)))
                        (local.get $l1))
                      (i32.store offset=8
                        (local.get $l3)
                        (local.get $l1))
                      (i32.store offset=8
                        (local.get $l1)
                        (local.get $p0))
                      (local.set $p0
                        (i32.const 0))
                      (local.set $l2
                        (i32.const 24))
                      (i32.const 12))
                    (local.get $l1))
                  (local.get $l3))
                (i32.store
                  (i32.add
                    (local.get $l1)
                    (local.get $l2))
                  (local.get $p0)))
              (br_if $B4
                (i32.le_u
                  (local.tee $p0
                    (i32.load
                      (i32.const 1060)))
                  (local.get $l4)))
              (i32.store
                (i32.const 1060)
                (local.tee $l1
                  (i32.sub
                    (local.get $p0)
                    (local.get $l4))))
              (i32.store
                (i32.const 1072)
                (local.tee $l3
                  (i32.add
                    (local.tee $p0
                      (i32.load
                        (i32.const 1072)))
                    (local.get $l4))))
              (i32.store offset=4
                (local.get $l3)
                (i32.or
                  (local.get $l1)
                  (i32.const 1)))
              (i32.store offset=4
                (local.get $p0)
                (i32.or
                  (local.get $l4)
                  (i32.const 3)))
              (local.set $p0
                (i32.add
                  (local.get $p0)
                  (i32.const 8)))
              (br $B0))
            (i32.store
              (i32.const 1044)
              (i32.const 48))
            (local.set $p0
              (i32.const 0))
            (br $B0))
          (i32.store
            (local.get $p0)
            (local.get $l2))
          (i32.store offset=4
            (local.get $p0)
            (i32.add
              (i32.load offset=4
                (local.get $p0))
              (local.get $l6)))
          (i32.store offset=4
            (local.tee $l9
              (i32.add
                (local.get $l2)
                (i32.and
                  (i32.sub
                    (i32.const 0)
                    (local.get $l2))
                  (i32.const 7))))
            (i32.or
              (local.get $l4)
              (i32.const 3)))
          (local.set $l2
            (i32.sub
              (local.tee $l6
                (i32.add
                  (local.get $l5)
                  (i32.and
                    (i32.sub
                      (i32.const 0)
                      (local.get $l5))
                    (i32.const 7))))
              (local.tee $l1
                (i32.add
                  (local.get $l4)
                  (local.get $l9)))))
          (block $B81
            (if $I82
              (i32.eq
                (i32.load
                  (i32.const 1072))
                (local.get $l6))
              (then
                (i32.store
                  (i32.const 1072)
                  (local.get $l1))
                (i32.store
                  (i32.const 1060)
                  (local.tee $l4
                    (i32.add
                      (i32.load
                        (i32.const 1060))
                      (local.get $l2))))
                (i32.store offset=4
                  (local.get $l1)
                  (i32.or
                    (local.get $l4)
                    (i32.const 1)))
                (br $B81)))
            (if $I83
              (i32.eq
                (i32.load
                  (i32.const 1068))
                (local.get $l6))
              (then
                (i32.store
                  (i32.const 1068)
                  (local.get $l1))
                (i32.store
                  (i32.const 1056)
                  (local.tee $l4
                    (i32.add
                      (i32.load
                        (i32.const 1056))
                      (local.get $l2))))
                (i32.store offset=4
                  (local.get $l1)
                  (i32.or
                    (local.get $l4)
                    (i32.const 1)))
                (i32.store
                  (i32.add
                    (local.get $l1)
                    (local.get $l4))
                  (local.get $l4))
                (br $B81)))
            (if $I84
              (i32.eq
                (i32.and
                  (local.tee $l5
                    (i32.load offset=4
                      (local.get $l6)))
                  (i32.const 3))
                (i32.const 1))
              (then
                (local.set $l8
                  (i32.and
                    (local.get $l5)
                    (i32.const -8)))
                (local.set $l4
                  (i32.load offset=12
                    (local.get $l6)))
                (block $B85
                  (if $I86
                    (i32.le_u
                      (local.get $l5)
                      (i32.const 255))
                    (then
                      (if $I87
                        (i32.eq
                          (local.tee $p0
                            (i32.load offset=8
                              (local.get $l6)))
                          (local.get $l4))
                        (then
                          (i32.store
                            (i32.const 1048)
                            (i32.and
                              (i32.load
                                (i32.const 1048))
                              (i32.rotl
                                (i32.const -2)
                                (i32.shr_u
                                  (local.get $l5)
                                  (i32.const 3)))))
                          (br $B85)))
                      (i32.store offset=12
                        (local.get $p0)
                        (local.get $l4))
                      (i32.store offset=8
                        (local.get $l4)
                        (local.get $p0))
                      (br $B85)))
                  (local.set $l7
                    (i32.load offset=24
                      (local.get $l6)))
                  (block $B88
                    (if $I89
                      (i32.ne
                        (local.get $l4)
                        (local.get $l6))
                      (then
                        (i32.store offset=12
                          (local.tee $l5
                            (i32.load offset=8
                              (local.get $l6)))
                          (local.get $l4))
                        (i32.store offset=8
                          (local.get $l4)
                          (local.get $l5))
                        (br $B88)))
                    (block $B90
                      (local.set $p0
                        (if $I91 (result i32)
                          (local.tee $l5
                            (i32.load offset=20
                              (local.get $l6)))
                          (then
                            (i32.add
                              (local.get $l6)
                              (i32.const 20)))
                          (else
                            (br_if $B90
                              (i32.eqz
                                (local.tee $l5
                                  (i32.load offset=16
                                    (local.get $l6)))))
                            (i32.add
                              (local.get $l6)
                              (i32.const 16)))))
                      (loop $L92
                        (local.set $l3
                          (local.get $p0))
                        (local.set $p0
                          (i32.add
                            (local.tee $l4
                              (local.get $l5))
                            (i32.const 20)))
                        (br_if $L92
                          (local.tee $l5
                            (i32.load offset=20
                              (local.get $l4))))
                        (local.set $p0
                          (i32.add
                            (local.get $l4)
                            (i32.const 16)))
                        (br_if $L92
                          (local.tee $l5
                            (i32.load offset=16
                              (local.get $l4)))))
                      (i32.store
                        (local.get $l3)
                        (i32.const 0))
                      (br $B88))
                    (local.set $l4
                      (i32.const 0)))
                  (br_if $B85
                    (i32.eqz
                      (local.get $l7)))
                  (block $B93
                    (if $I94
                      (i32.eq
                        (i32.load offset=1352
                          (local.tee $l5
                            (i32.shl
                              (local.tee $p0
                                (i32.load offset=28
                                  (local.get $l6)))
                              (i32.const 2))))
                        (local.get $l6))
                      (then
                        (i32.store
                          (i32.add
                            (local.get $l5)
                            (i32.const 1352))
                          (local.get $l4))
                        (br_if $B93
                          (local.get $l4))
                        (i32.store
                          (i32.const 1052)
                          (i32.and
                            (i32.load
                              (i32.const 1052))
                            (i32.rotl
                              (i32.const -2)
                              (local.get $p0))))
                        (br $B85)))
                    (block $B95
                      (if $I96
                        (i32.eq
                          (local.get $l6)
                          (i32.load offset=16
                            (local.get $l7)))
                        (then
                          (i32.store offset=16
                            (local.get $l7)
                            (local.get $l4))
                          (br $B95)))
                      (i32.store offset=20
                        (local.get $l7)
                        (local.get $l4)))
                    (br_if $B85
                      (i32.eqz
                        (local.get $l4))))
                  (i32.store offset=24
                    (local.get $l4)
                    (local.get $l7))
                  (if $I97
                    (local.tee $l5
                      (i32.load offset=16
                        (local.get $l6)))
                    (then
                      (i32.store offset=16
                        (local.get $l4)
                        (local.get $l5))
                      (i32.store offset=24
                        (local.get $l5)
                        (local.get $l4))))
                  (br_if $B85
                    (i32.eqz
                      (local.tee $l5
                        (i32.load offset=20
                          (local.get $l6)))))
                  (i32.store offset=20
                    (local.get $l4)
                    (local.get $l5))
                  (i32.store offset=24
                    (local.get $l5)
                    (local.get $l4)))
                (local.set $l5
                  (i32.load offset=4
                    (local.tee $l6
                      (i32.add
                        (local.get $l6)
                        (local.get $l8)))))
                (local.set $l2
                  (i32.add
                    (local.get $l2)
                    (local.get $l8)))))
            (i32.store offset=4
              (local.get $l6)
              (i32.and
                (local.get $l5)
                (i32.const -2)))
            (i32.store offset=4
              (local.get $l1)
              (i32.or
                (local.get $l2)
                (i32.const 1)))
            (i32.store
              (i32.add
                (local.get $l1)
                (local.get $l2))
              (local.get $l2))
            (if $I98
              (i32.le_u
                (local.get $l2)
                (i32.const 255))
              (then
                (local.set $l4
                  (i32.add
                    (i32.and
                      (local.get $l2)
                      (i32.const 248))
                    (i32.const 1088)))
                (local.set $l2
                  (block $B99 (result i32)
                    (if $I100
                      (i32.eqz
                        (i32.and
                          (local.tee $l5
                            (i32.load
                              (i32.const 1048)))
                          (local.tee $l2
                            (i32.shl
                              (i32.const 1)
                              (i32.shr_u
                                (local.get $l2)
                                (i32.const 3))))))
                      (then
                        (i32.store
                          (i32.const 1048)
                          (i32.or
                            (local.get $l2)
                            (local.get $l5)))
                        (br $B99
                          (local.get $l4))))
                    (i32.load offset=8
                      (local.get $l4))))
                (i32.store offset=8
                  (local.get $l4)
                  (local.get $l1))
                (i32.store offset=12
                  (local.get $l2)
                  (local.get $l1))
                (i32.store offset=12
                  (local.get $l1)
                  (local.get $l4))
                (i32.store offset=8
                  (local.get $l1)
                  (local.get $l2))
                (br $B81)))
            (local.set $l4
              (i32.const 31))
            (if $I101
              (i32.le_u
                (local.get $l2)
                (i32.const 16777215))
              (then
                (local.set $l4
                  (i32.xor
                    (i32.or
                      (i32.and
                        (i32.shr_u
                          (local.get $l2)
                          (i32.sub
                            (i32.const 38)
                            (local.tee $l4
                              (i32.clz
                                (i32.shr_u
                                  (local.get $l2)
                                  (i32.const 8))))))
                        (i32.const 1))
                      (i32.shl
                        (local.get $l4)
                        (i32.const 1)))
                    (i32.const 62)))))
            (i32.store offset=28
              (local.get $l1)
              (local.get $l4))
            (i64.store offset=16 align=4
              (local.get $l1)
              (i64.const 0))
            (local.set $l5
              (i32.add
                (i32.shl
                  (local.get $l4)
                  (i32.const 2))
                (i32.const 1352)))
            (block $B102
              (block $B103
                (if $I104
                  (i32.eqz
                    (i32.and
                      (local.tee $p0
                        (i32.load
                          (i32.const 1052)))
                      (local.tee $l6
                        (i32.shl
                          (i32.const 1)
                          (local.get $l4)))))
                  (then
                    (i32.store
                      (i32.const 1052)
                      (i32.or
                        (local.get $p0)
                        (local.get $l6)))
                    (i32.store
                      (local.get $l5)
                      (local.get $l1))
                    (i32.store offset=24
                      (local.get $l1)
                      (local.get $l5))
                    (br $B103)))
                (local.set $l4
                  (i32.shl
                    (local.get $l2)
                    (select
                      (i32.sub
                        (i32.const 25)
                        (i32.shr_u
                          (local.get $l4)
                          (i32.const 1)))
                      (i32.const 0)
                      (i32.ne
                        (local.get $l4)
                        (i32.const 31)))))
                (local.set $p0
                  (i32.load
                    (local.get $l5)))
                (loop $L105
                  (br_if $B102
                    (i32.eq
                      (i32.and
                        (i32.load offset=4
                          (local.tee $l5
                            (local.get $p0)))
                        (i32.const -8))
                      (local.get $l2)))
                  (local.set $p0
                    (i32.shr_u
                      (local.get $l4)
                      (i32.const 29)))
                  (local.set $l4
                    (i32.shl
                      (local.get $l4)
                      (i32.const 1)))
                  (br_if $L105
                    (local.tee $p0
                      (i32.load offset=16
                        (local.tee $l6
                          (i32.add
                            (local.get $l5)
                            (i32.and
                              (local.get $p0)
                              (i32.const 4))))))))
                (i32.store offset=16
                  (local.get $l6)
                  (local.get $l1))
                (i32.store offset=24
                  (local.get $l1)
                  (local.get $l5)))
              (i32.store offset=12
                (local.get $l1)
                (local.get $l1))
              (i32.store offset=8
                (local.get $l1)
                (local.get $l1))
              (br $B81))
            (i32.store offset=12
              (local.tee $l4
                (i32.load offset=8
                  (local.get $l5)))
              (local.get $l1))
            (i32.store offset=8
              (local.get $l5)
              (local.get $l1))
            (i32.store offset=24
              (local.get $l1)
              (i32.const 0))
            (i32.store offset=12
              (local.get $l1)
              (local.get $l5))
            (i32.store offset=8
              (local.get $l1)
              (local.get $l4)))
          (local.set $p0
            (i32.add
              (local.get $l9)
              (i32.const 8)))
          (br $B0))
        (block $B106
          (br_if $B106
            (i32.eqz
              (local.get $l7)))
          (block $B107
            (if $I108
              (i32.eq
                (i32.load offset=1352
                  (local.tee $l3
                    (i32.shl
                      (local.tee $l2
                        (i32.load offset=28
                          (local.get $l5)))
                      (i32.const 2))))
                (local.get $l5))
              (then
                (i32.store
                  (i32.add
                    (local.get $l3)
                    (i32.const 1352))
                  (local.get $p0))
                (br_if $B107
                  (local.get $p0))
                (i32.store
                  (i32.const 1052)
                  (local.tee $l9
                    (i32.and
                      (local.get $l9)
                      (i32.rotl
                        (i32.const -2)
                        (local.get $l2)))))
                (br $B106)))
            (block $B109
              (if $I110
                (i32.eq
                  (local.get $l5)
                  (i32.load offset=16
                    (local.get $l7)))
                (then
                  (i32.store offset=16
                    (local.get $l7)
                    (local.get $p0))
                  (br $B109)))
              (i32.store offset=20
                (local.get $l7)
                (local.get $p0)))
            (br_if $B106
              (i32.eqz
                (local.get $p0))))
          (i32.store offset=24
            (local.get $p0)
            (local.get $l7))
          (if $I111
            (local.tee $l3
              (i32.load offset=16
                (local.get $l5)))
            (then
              (i32.store offset=16
                (local.get $p0)
                (local.get $l3))
              (i32.store offset=24
                (local.get $l3)
                (local.get $p0))))
          (br_if $B106
            (i32.eqz
              (local.tee $l3
                (i32.load offset=20
                  (local.get $l5)))))
          (i32.store offset=20
            (local.get $p0)
            (local.get $l3))
          (i32.store offset=24
            (local.get $l3)
            (local.get $p0)))
        (block $B112
          (if $I113
            (i32.le_u
              (local.get $l1)
              (i32.const 15))
            (then
              (i32.store offset=4
                (local.get $l5)
                (i32.or
                  (local.tee $p0
                    (i32.add
                      (local.get $l1)
                      (local.get $l4)))
                  (i32.const 3)))
              (i32.store offset=4
                (local.tee $p0
                  (i32.add
                    (local.get $p0)
                    (local.get $l5)))
                (i32.or
                  (i32.load offset=4
                    (local.get $p0))
                  (i32.const 1)))
              (br $B112)))
          (i32.store offset=4
            (local.get $l5)
            (i32.or
              (local.get $l4)
              (i32.const 3)))
          (i32.store offset=4
            (local.tee $l2
              (i32.add
                (local.get $l4)
                (local.get $l5)))
            (i32.or
              (local.get $l1)
              (i32.const 1)))
          (i32.store
            (i32.add
              (local.get $l1)
              (local.get $l2))
            (local.get $l1))
          (if $I114
            (i32.le_u
              (local.get $l1)
              (i32.const 255))
            (then
              (local.set $p0
                (i32.add
                  (i32.and
                    (local.get $l1)
                    (i32.const 248))
                  (i32.const 1088)))
              (local.set $l1
                (block $B115 (result i32)
                  (if $I116
                    (i32.eqz
                      (i32.and
                        (local.tee $l4
                          (i32.load
                            (i32.const 1048)))
                        (local.tee $l1
                          (i32.shl
                            (i32.const 1)
                            (i32.shr_u
                              (local.get $l1)
                              (i32.const 3))))))
                    (then
                      (i32.store
                        (i32.const 1048)
                        (i32.or
                          (local.get $l1)
                          (local.get $l4)))
                      (br $B115
                        (local.get $p0))))
                  (i32.load offset=8
                    (local.get $p0))))
              (i32.store offset=8
                (local.get $p0)
                (local.get $l2))
              (i32.store offset=12
                (local.get $l1)
                (local.get $l2))
              (i32.store offset=12
                (local.get $l2)
                (local.get $p0))
              (i32.store offset=8
                (local.get $l2)
                (local.get $l1))
              (br $B112)))
          (local.set $p0
            (i32.const 31))
          (if $I117
            (i32.le_u
              (local.get $l1)
              (i32.const 16777215))
            (then
              (local.set $p0
                (i32.xor
                  (i32.or
                    (i32.and
                      (i32.shr_u
                        (local.get $l1)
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
                  (i32.const 62)))))
          (i32.store offset=28
            (local.get $l2)
            (local.get $p0))
          (i64.store offset=16 align=4
            (local.get $l2)
            (i64.const 0))
          (local.set $l4
            (i32.add
              (i32.shl
                (local.get $p0)
                (i32.const 2))
              (i32.const 1352)))
          (block $B118
            (block $B119
              (if $I120
                (i32.eqz
                  (i32.and
                    (local.get $l9)
                    (local.tee $l3
                      (i32.shl
                        (i32.const 1)
                        (local.get $p0)))))
                (then
                  (i32.store
                    (i32.const 1052)
                    (i32.or
                      (local.get $l3)
                      (local.get $l9)))
                  (i32.store
                    (local.get $l4)
                    (local.get $l2))
                  (i32.store offset=24
                    (local.get $l2)
                    (local.get $l4))
                  (br $B119)))
              (local.set $p0
                (i32.shl
                  (local.get $l1)
                  (select
                    (i32.sub
                      (i32.const 25)
                      (i32.shr_u
                        (local.get $p0)
                        (i32.const 1)))
                    (i32.const 0)
                    (i32.ne
                      (local.get $p0)
                      (i32.const 31)))))
              (local.set $l3
                (i32.load
                  (local.get $l4)))
              (loop $L121
                (br_if $B118
                  (i32.eq
                    (i32.and
                      (i32.load offset=4
                        (local.tee $l4
                          (local.get $l3)))
                      (i32.const -8))
                    (local.get $l1)))
                (local.set $l3
                  (i32.shr_u
                    (local.get $p0)
                    (i32.const 29)))
                (local.set $p0
                  (i32.shl
                    (local.get $p0)
                    (i32.const 1)))
                (br_if $L121
                  (local.tee $l3
                    (i32.load offset=16
                      (local.tee $l6
                        (i32.add
                          (local.get $l4)
                          (i32.and
                            (local.get $l3)
                            (i32.const 4))))))))
              (i32.store offset=16
                (local.get $l6)
                (local.get $l2))
              (i32.store offset=24
                (local.get $l2)
                (local.get $l4)))
            (i32.store offset=12
              (local.get $l2)
              (local.get $l2))
            (i32.store offset=8
              (local.get $l2)
              (local.get $l2))
            (br $B112))
          (i32.store offset=12
            (local.tee $p0
              (i32.load offset=8
                (local.get $l4)))
            (local.get $l2))
          (i32.store offset=8
            (local.get $l4)
            (local.get $l2))
          (i32.store offset=24
            (local.get $l2)
            (i32.const 0))
          (i32.store offset=12
            (local.get $l2)
            (local.get $l4))
          (i32.store offset=8
            (local.get $l2)
            (local.get $p0)))
        (local.set $p0
          (i32.add
            (local.get $l5)
            (i32.const 8)))
        (br $B0))
      (block $B122
        (br_if $B122
          (i32.eqz
            (local.get $l9)))
        (block $B123
          (if $I124
            (i32.eq
              (i32.load offset=1352
                (local.tee $l3
                  (i32.shl
                    (local.tee $l5
                      (i32.load offset=28
                        (local.get $l2)))
                    (i32.const 2))))
              (local.get $l2))
            (then
              (i32.store
                (i32.add
                  (local.get $l3)
                  (i32.const 1352))
                (local.get $p0))
              (br_if $B123
                (local.get $p0))
              (i32.store
                (i32.const 1052)
                (i32.and
                  (local.get $l11)
                  (i32.rotl
                    (i32.const -2)
                    (local.get $l5))))
              (br $B122)))
          (block $B125
            (if $I126
              (i32.eq
                (local.get $l2)
                (i32.load offset=16
                  (local.get $l9)))
              (then
                (i32.store offset=16
                  (local.get $l9)
                  (local.get $p0))
                (br $B125)))
            (i32.store offset=20
              (local.get $l9)
              (local.get $p0)))
          (br_if $B122
            (i32.eqz
              (local.get $p0))))
        (i32.store offset=24
          (local.get $p0)
          (local.get $l9))
        (if $I127
          (local.tee $l3
            (i32.load offset=16
              (local.get $l2)))
          (then
            (i32.store offset=16
              (local.get $p0)
              (local.get $l3))
            (i32.store offset=24
              (local.get $l3)
              (local.get $p0))))
        (br_if $B122
          (i32.eqz
            (local.tee $l3
              (i32.load offset=20
                (local.get $l2)))))
        (i32.store offset=20
          (local.get $p0)
          (local.get $l3))
        (i32.store offset=24
          (local.get $l3)
          (local.get $p0)))
      (block $B128
        (if $I129
          (i32.le_u
            (local.get $l1)
            (i32.const 15))
          (then
            (i32.store offset=4
              (local.get $l2)
              (i32.or
                (local.tee $p0
                  (i32.add
                    (local.get $l1)
                    (local.get $l4)))
                (i32.const 3)))
            (i32.store offset=4
              (local.tee $p0
                (i32.add
                  (local.get $p0)
                  (local.get $l2)))
              (i32.or
                (i32.load offset=4
                  (local.get $p0))
                (i32.const 1)))
            (br $B128)))
        (i32.store offset=4
          (local.get $l2)
          (i32.or
            (local.get $l4)
            (i32.const 3)))
        (i32.store offset=4
          (local.tee $l4
            (i32.add
              (local.get $l2)
              (local.get $l4)))
          (i32.or
            (local.get $l1)
            (i32.const 1)))
        (i32.store
          (i32.add
            (local.get $l1)
            (local.get $l4))
          (local.get $l1))
        (if $I130
          (local.get $l8)
          (then
            (local.set $l3
              (i32.add
                (i32.and
                  (local.get $l8)
                  (i32.const -8))
                (i32.const 1088)))
            (local.set $p0
              (i32.load
                (i32.const 1068)))
            (local.set $l5
              (block $B131 (result i32)
                (if $I132
                  (i32.eqz
                    (i32.and
                      (local.tee $l5
                        (i32.shl
                          (i32.const 1)
                          (i32.shr_u
                            (local.get $l8)
                            (i32.const 3))))
                      (local.get $l6)))
                  (then
                    (i32.store
                      (i32.const 1048)
                      (i32.or
                        (local.get $l5)
                        (local.get $l6)))
                    (br $B131
                      (local.get $l3))))
                (i32.load offset=8
                  (local.get $l3))))
            (i32.store offset=8
              (local.get $l3)
              (local.get $p0))
            (i32.store offset=12
              (local.get $l5)
              (local.get $p0))
            (i32.store offset=12
              (local.get $p0)
              (local.get $l3))
            (i32.store offset=8
              (local.get $p0)
              (local.get $l5))))
        (i32.store
          (i32.const 1068)
          (local.get $l4))
        (i32.store
          (i32.const 1056)
          (local.get $l1)))
      (local.set $p0
        (i32.add
          (local.get $l2)
          (i32.const 8))))
    (global.set $g0
      (i32.add
        (local.get $l10)
        (i32.const 16)))
    (local.get $p0))
  (func $free (type $t2) (param $p0 i32)
    (local $l1 i32) (local $l2 i32) (local $l3 i32) (local $l4 i32) (local $l5 i32) (local $l6 i32) (local $l7 i32) (local $l8 i32)
    (block $B0
      (br_if $B0
        (i32.eqz
          (local.get $p0)))
      (local.set $l4
        (i32.add
          (local.tee $l3
            (i32.sub
              (local.get $p0)
              (i32.const 8)))
          (local.tee $p0
            (i32.and
              (local.tee $l1
                (i32.load
                  (i32.sub
                    (local.get $p0)
                    (i32.const 4))))
              (i32.const -8)))))
      (block $B1
        (br_if $B1
          (i32.and
            (local.get $l1)
            (i32.const 1)))
        (br_if $B0
          (i32.eqz
            (i32.and
              (local.get $l1)
              (i32.const 2))))
        (br_if $B0
          (i32.lt_u
            (local.tee $l3
              (i32.sub
                (local.get $l3)
                (local.tee $l2
                  (i32.load
                    (local.get $l3)))))
            (i32.load
              (i32.const 1064))))
        (local.set $p0
          (i32.add
            (local.get $p0)
            (local.get $l2)))
        (block $B2
          (block $B3
            (block $B4
              (if $I5
                (i32.ne
                  (i32.load
                    (i32.const 1068))
                  (local.get $l3))
                (then
                  (local.set $l1
                    (i32.load offset=12
                      (local.get $l3)))
                  (if $I6
                    (i32.le_u
                      (local.get $l2)
                      (i32.const 255))
                    (then
                      (br_if $B4
                        (i32.ne
                          (local.get $l1)
                          (local.tee $l5
                            (i32.load offset=8
                              (local.get $l3)))))
                      (i32.store
                        (i32.const 1048)
                        (i32.and
                          (i32.load
                            (i32.const 1048))
                          (i32.rotl
                            (i32.const -2)
                            (i32.shr_u
                              (local.get $l2)
                              (i32.const 3)))))
                      (br $B1)))
                  (local.set $l6
                    (i32.load offset=24
                      (local.get $l3)))
                  (if $I7
                    (i32.ne
                      (local.get $l1)
                      (local.get $l3))
                    (then
                      (i32.store offset=12
                        (local.tee $l2
                          (i32.load offset=8
                            (local.get $l3)))
                        (local.get $l1))
                      (i32.store offset=8
                        (local.get $l1)
                        (local.get $l2))
                      (br $B2)))
                  (local.set $l5
                    (if $I8 (result i32)
                      (local.tee $l2
                        (i32.load offset=20
                          (local.get $l3)))
                      (then
                        (i32.add
                          (local.get $l3)
                          (i32.const 20)))
                      (else
                        (br_if $B3
                          (i32.eqz
                            (local.tee $l2
                              (i32.load offset=16
                                (local.get $l3)))))
                        (i32.add
                          (local.get $l3)
                          (i32.const 16)))))
                  (loop $L9
                    (local.set $l8
                      (local.get $l5))
                    (local.set $l5
                      (i32.add
                        (local.tee $l1
                          (local.get $l2))
                        (i32.const 20)))
                    (br_if $L9
                      (local.tee $l2
                        (i32.load offset=20
                          (local.get $l1))))
                    (local.set $l5
                      (i32.add
                        (local.get $l1)
                        (i32.const 16)))
                    (br_if $L9
                      (local.tee $l2
                        (i32.load offset=16
                          (local.get $l1)))))
                  (i32.store
                    (local.get $l8)
                    (i32.const 0))
                  (br $B2)))
              (br_if $B1
                (i32.ne
                  (i32.and
                    (local.tee $l1
                      (i32.load offset=4
                        (local.get $l4)))
                    (i32.const 3))
                  (i32.const 3)))
              (i32.store
                (i32.const 1056)
                (local.get $p0))
              (i32.store offset=4
                (local.get $l4)
                (i32.and
                  (local.get $l1)
                  (i32.const -2)))
              (i32.store offset=4
                (local.get $l3)
                (i32.or
                  (local.get $p0)
                  (i32.const 1)))
              (i32.store
                (local.get $l4)
                (local.get $p0))
              (return))
            (i32.store offset=12
              (local.get $l5)
              (local.get $l1))
            (i32.store offset=8
              (local.get $l1)
              (local.get $l5))
            (br $B1))
          (local.set $l1
            (i32.const 0)))
        (br_if $B1
          (i32.eqz
            (local.get $l6)))
        (block $B10
          (if $I11
            (i32.eq
              (i32.load offset=1352
                (local.tee $l2
                  (i32.shl
                    (local.tee $l5
                      (i32.load offset=28
                        (local.get $l3)))
                    (i32.const 2))))
              (local.get $l3))
            (then
              (i32.store
                (i32.add
                  (local.get $l2)
                  (i32.const 1352))
                (local.get $l1))
              (br_if $B10
                (local.get $l1))
              (i32.store
                (i32.const 1052)
                (i32.and
                  (i32.load
                    (i32.const 1052))
                  (i32.rotl
                    (i32.const -2)
                    (local.get $l5))))
              (br $B1)))
          (block $B12
            (if $I13
              (i32.eq
                (local.get $l3)
                (i32.load offset=16
                  (local.get $l6)))
              (then
                (i32.store offset=16
                  (local.get $l6)
                  (local.get $l1))
                (br $B12)))
            (i32.store offset=20
              (local.get $l6)
              (local.get $l1)))
          (br_if $B1
            (i32.eqz
              (local.get $l1))))
        (i32.store offset=24
          (local.get $l1)
          (local.get $l6))
        (if $I14
          (local.tee $l2
            (i32.load offset=16
              (local.get $l3)))
          (then
            (i32.store offset=16
              (local.get $l1)
              (local.get $l2))
            (i32.store offset=24
              (local.get $l2)
              (local.get $l1))))
        (br_if $B1
          (i32.eqz
            (local.tee $l2
              (i32.load offset=20
                (local.get $l3)))))
        (i32.store offset=20
          (local.get $l1)
          (local.get $l2))
        (i32.store offset=24
          (local.get $l2)
          (local.get $l1)))
      (br_if $B0
        (i32.ge_u
          (local.get $l3)
          (local.get $l4)))
      (br_if $B0
        (i32.eqz
          (i32.and
            (local.tee $l2
              (i32.load offset=4
                (local.get $l4)))
            (i32.const 1))))
      (block $B15
        (block $B16
          (block $B17
            (block $B18
              (if $I19
                (i32.eqz
                  (i32.and
                    (local.get $l2)
                    (i32.const 2)))
                (then
                  (if $I20
                    (i32.eq
                      (i32.load
                        (i32.const 1072))
                      (local.get $l4))
                    (then
                      (i32.store
                        (i32.const 1072)
                        (local.get $l3))
                      (i32.store
                        (i32.const 1060)
                        (local.tee $p0
                          (i32.add
                            (i32.load
                              (i32.const 1060))
                            (local.get $p0))))
                      (i32.store offset=4
                        (local.get $l3)
                        (i32.or
                          (local.get $p0)
                          (i32.const 1)))
                      (br_if $B0
                        (i32.ne
                          (local.get $l3)
                          (i32.load
                            (i32.const 1068))))
                      (i32.store
                        (i32.const 1056)
                        (i32.const 0))
                      (i32.store
                        (i32.const 1068)
                        (i32.const 0))
                      (return)))
                  (if $I21
                    (i32.eq
                      (local.tee $l6
                        (i32.load
                          (i32.const 1068)))
                      (local.get $l4))
                    (then
                      (i32.store
                        (i32.const 1068)
                        (local.get $l3))
                      (i32.store
                        (i32.const 1056)
                        (local.tee $p0
                          (i32.add
                            (i32.load
                              (i32.const 1056))
                            (local.get $p0))))
                      (i32.store offset=4
                        (local.get $l3)
                        (i32.or
                          (local.get $p0)
                          (i32.const 1)))
                      (i32.store
                        (i32.add
                          (local.get $p0)
                          (local.get $l3))
                        (local.get $p0))
                      (return)))
                  (local.set $p0
                    (i32.add
                      (i32.and
                        (local.get $l2)
                        (i32.const -8))
                      (local.get $p0)))
                  (local.set $l1
                    (i32.load offset=12
                      (local.get $l4)))
                  (if $I22
                    (i32.le_u
                      (local.get $l2)
                      (i32.const 255))
                    (then
                      (if $I23
                        (i32.eq
                          (local.tee $l5
                            (i32.load offset=8
                              (local.get $l4)))
                          (local.get $l1))
                        (then
                          (i32.store
                            (i32.const 1048)
                            (i32.and
                              (i32.load
                                (i32.const 1048))
                              (i32.rotl
                                (i32.const -2)
                                (i32.shr_u
                                  (local.get $l2)
                                  (i32.const 3)))))
                          (br $B16)))
                      (i32.store offset=12
                        (local.get $l5)
                        (local.get $l1))
                      (i32.store offset=8
                        (local.get $l1)
                        (local.get $l5))
                      (br $B16)))
                  (local.set $l7
                    (i32.load offset=24
                      (local.get $l4)))
                  (if $I24
                    (i32.ne
                      (local.get $l1)
                      (local.get $l4))
                    (then
                      (i32.store offset=12
                        (local.tee $l2
                          (i32.load offset=8
                            (local.get $l4)))
                        (local.get $l1))
                      (i32.store offset=8
                        (local.get $l1)
                        (local.get $l2))
                      (br $B17)))
                  (local.set $l5
                    (if $I25 (result i32)
                      (local.tee $l2
                        (i32.load offset=20
                          (local.get $l4)))
                      (then
                        (i32.add
                          (local.get $l4)
                          (i32.const 20)))
                      (else
                        (br_if $B18
                          (i32.eqz
                            (local.tee $l2
                              (i32.load offset=16
                                (local.get $l4)))))
                        (i32.add
                          (local.get $l4)
                          (i32.const 16)))))
                  (loop $L26
                    (local.set $l8
                      (local.get $l5))
                    (local.set $l5
                      (i32.add
                        (local.tee $l1
                          (local.get $l2))
                        (i32.const 20)))
                    (br_if $L26
                      (local.tee $l2
                        (i32.load offset=20
                          (local.get $l1))))
                    (local.set $l5
                      (i32.add
                        (local.get $l1)
                        (i32.const 16)))
                    (br_if $L26
                      (local.tee $l2
                        (i32.load offset=16
                          (local.get $l1)))))
                  (i32.store
                    (local.get $l8)
                    (i32.const 0))
                  (br $B17)))
              (i32.store offset=4
                (local.get $l4)
                (i32.and
                  (local.get $l2)
                  (i32.const -2)))
              (i32.store offset=4
                (local.get $l3)
                (i32.or
                  (local.get $p0)
                  (i32.const 1)))
              (i32.store
                (i32.add
                  (local.get $p0)
                  (local.get $l3))
                (local.get $p0))
              (br $B15))
            (local.set $l1
              (i32.const 0)))
          (br_if $B16
            (i32.eqz
              (local.get $l7)))
          (block $B27
            (if $I28
              (i32.eq
                (i32.load offset=1352
                  (local.tee $l2
                    (i32.shl
                      (local.tee $l5
                        (i32.load offset=28
                          (local.get $l4)))
                      (i32.const 2))))
                (local.get $l4))
              (then
                (i32.store
                  (i32.add
                    (local.get $l2)
                    (i32.const 1352))
                  (local.get $l1))
                (br_if $B27
                  (local.get $l1))
                (i32.store
                  (i32.const 1052)
                  (i32.and
                    (i32.load
                      (i32.const 1052))
                    (i32.rotl
                      (i32.const -2)
                      (local.get $l5))))
                (br $B16)))
            (block $B29
              (if $I30
                (i32.eq
                  (local.get $l4)
                  (i32.load offset=16
                    (local.get $l7)))
                (then
                  (i32.store offset=16
                    (local.get $l7)
                    (local.get $l1))
                  (br $B29)))
              (i32.store offset=20
                (local.get $l7)
                (local.get $l1)))
            (br_if $B16
              (i32.eqz
                (local.get $l1))))
          (i32.store offset=24
            (local.get $l1)
            (local.get $l7))
          (if $I31
            (local.tee $l2
              (i32.load offset=16
                (local.get $l4)))
            (then
              (i32.store offset=16
                (local.get $l1)
                (local.get $l2))
              (i32.store offset=24
                (local.get $l2)
                (local.get $l1))))
          (br_if $B16
            (i32.eqz
              (local.tee $l2
                (i32.load offset=20
                  (local.get $l4)))))
          (i32.store offset=20
            (local.get $l1)
            (local.get $l2))
          (i32.store offset=24
            (local.get $l2)
            (local.get $l1)))
        (i32.store offset=4
          (local.get $l3)
          (i32.or
            (local.get $p0)
            (i32.const 1)))
        (i32.store
          (i32.add
            (local.get $p0)
            (local.get $l3))
          (local.get $p0))
        (br_if $B15
          (i32.ne
            (local.get $l3)
            (local.get $l6)))
        (i32.store
          (i32.const 1056)
          (local.get $p0))
        (return))
      (if $I32
        (i32.le_u
          (local.get $p0)
          (i32.const 255))
        (then
          (local.set $l1
            (i32.add
              (i32.and
                (local.get $p0)
                (i32.const 248))
              (i32.const 1088)))
          (local.set $p0
            (block $B33 (result i32)
              (if $I34
                (i32.eqz
                  (i32.and
                    (local.tee $l2
                      (i32.load
                        (i32.const 1048)))
                    (local.tee $p0
                      (i32.shl
                        (i32.const 1)
                        (i32.shr_u
                          (local.get $p0)
                          (i32.const 3))))))
                (then
                  (i32.store
                    (i32.const 1048)
                    (i32.or
                      (local.get $p0)
                      (local.get $l2)))
                  (br $B33
                    (local.get $l1))))
              (i32.load offset=8
                (local.get $l1))))
          (i32.store offset=8
            (local.get $l1)
            (local.get $l3))
          (i32.store offset=12
            (local.get $p0)
            (local.get $l3))
          (i32.store offset=12
            (local.get $l3)
            (local.get $l1))
          (i32.store offset=8
            (local.get $l3)
            (local.get $p0))
          (return)))
      (local.set $l1
        (i32.const 31))
      (if $I35
        (i32.le_u
          (local.get $p0)
          (i32.const 16777215))
        (then
          (local.set $l1
            (i32.xor
              (i32.or
                (i32.and
                  (i32.shr_u
                    (local.get $p0)
                    (i32.sub
                      (i32.const 38)
                      (local.tee $l1
                        (i32.clz
                          (i32.shr_u
                            (local.get $p0)
                            (i32.const 8))))))
                  (i32.const 1))
                (i32.shl
                  (local.get $l1)
                  (i32.const 1)))
              (i32.const 62)))))
      (i32.store offset=28
        (local.get $l3)
        (local.get $l1))
      (i64.store offset=16 align=4
        (local.get $l3)
        (i64.const 0))
      (local.set $l5
        (i32.add
          (i32.shl
            (local.get $l1)
            (i32.const 2))
          (i32.const 1352)))
      (local.set $l4
        (block $B36 (result i32)
          (block $B37
            (local.set $p0
              (block $B38 (result i32)
                (if $I39
                  (i32.eqz
                    (i32.and
                      (local.tee $l2
                        (i32.load
                          (i32.const 1052)))
                      (local.tee $l4
                        (i32.shl
                          (i32.const 1)
                          (local.get $l1)))))
                  (then
                    (i32.store
                      (i32.const 1052)
                      (i32.or
                        (local.get $l2)
                        (local.get $l4)))
                    (i32.store
                      (local.get $l5)
                      (local.get $l3))
                    (local.set $l1
                      (i32.const 24))
                    (br $B38
                      (i32.const 8))))
                (local.set $l1
                  (i32.shl
                    (local.get $p0)
                    (select
                      (i32.sub
                        (i32.const 25)
                        (i32.shr_u
                          (local.get $l1)
                          (i32.const 1)))
                      (i32.const 0)
                      (i32.ne
                        (local.get $l1)
                        (i32.const 31)))))
                (local.set $l5
                  (i32.load
                    (local.get $l5)))
                (loop $L40
                  (br_if $B37
                    (i32.eq
                      (i32.and
                        (i32.load offset=4
                          (local.tee $l2
                            (local.get $l5)))
                        (i32.const -8))
                      (local.get $p0)))
                  (local.set $l5
                    (i32.shr_u
                      (local.get $l1)
                      (i32.const 29)))
                  (local.set $l1
                    (i32.shl
                      (local.get $l1)
                      (i32.const 1)))
                  (br_if $L40
                    (local.tee $l5
                      (i32.load offset=16
                        (local.tee $l4
                          (i32.add
                            (local.get $l2)
                            (i32.and
                              (local.get $l5)
                              (i32.const 4))))))))
                (i32.store offset=16
                  (local.get $l4)
                  (local.get $l3))
                (local.set $l1
                  (i32.const 24))
                (local.set $l5
                  (local.get $l2))
                (i32.const 8)))
            (local.set $l2
              (local.get $l3))
            (br $B36
              (local.get $l3)))
          (i32.store offset=12
            (local.tee $l5
              (i32.load offset=8
                (local.get $l2)))
            (local.get $l3))
          (i32.store offset=8
            (local.get $l2)
            (local.get $l3))
          (local.set $p0
            (i32.const 24))
          (local.set $l1
            (i32.const 8))
          (i32.const 0)))
      (i32.store
        (i32.add
          (local.get $l1)
          (local.get $l3))
        (local.get $l5))
      (i32.store offset=12
        (local.get $l3)
        (local.get $l2))
      (i32.store
        (i32.add
          (local.get $p0)
          (local.get $l3))
        (local.get $l4))
      (i32.store
        (i32.const 1080)
        (select
          (local.tee $l3
            (i32.sub
              (i32.load
                (i32.const 1080))
              (i32.const 1)))
          (i32.const -1)
          (local.get $l3)))))
  (func $f8 (type $t0) (param $p0 i32) (result i32)
    (local $l1 i64) (local $l2 i32)
    (block $B0
      (if $I1
        (i64.le_u
          (local.tee $l1
            (i64.add
              (i64.and
                (i64.add
                  (i64.extend_i32_u
                    (local.get $p0))
                  (i64.const 7))
                (i64.const 8589934584))
              (i64.extend_i32_u
                (local.tee $p0
                  (i32.load
                    (i32.const 1040))))))
          (i64.const 4294967295))
        (then
          (br_if $B0
            (i32.le_u
              (local.tee $l2
                (i32.wrap_i64
                  (local.get $l1)))
              (i32.shl
                (memory.size)
                (i32.const 16))))))
      (i32.store
        (i32.const 1044)
        (i32.const 48))
      (return
        (i32.const -1)))
    (i32.store
      (i32.const 1040)
      (local.get $l2))
    (local.get $p0))
  (func $_emscripten_stack_restore (type $t2) (param $p0 i32)
    (global.set $g0
      (local.get $p0)))
  (func $emscripten_stack_get_current (type $t1) (result i32)
    (global.get $g0))
  (func $setThrew (type $t6) (param $p0 i32) (param $p1 i32)
    (if $I0
      (i32.eqz
        (i32.load
          (i32.const 1544)))
      (then
        (i32.store
          (i32.const 1548)
          (local.get $p1))
        (i32.store
          (i32.const 1544)
          (local.get $p0)))))
  (table $__indirect_function_table 2 2 funcref)
  (memory $memory 258 258)
  (global $g0 (mut i32) (i32.const 67088))
  (export "memory" (memory $memory))
  (export "shout" (func $shout))
  (export "malloc" (func $malloc))
  (export "count_vowels" (func $count_vowels))
  (export "sum_bytes" (func $sum_bytes))
  (export "greeting" (func $greeting))
  (export "fib" (func $fib))
  (export "_initialize" (func $_initialize))
  (export "__indirect_function_table" (table $__indirect_function_table))
  (export "free" (func $free))
  (export "setThrew" (func $setThrew))
  (export "_emscripten_stack_restore" (func $_emscripten_stack_restore))
  (export "emscripten_stack_get_current" (func $emscripten_stack_get_current))
  (elem $e0 (i32.const 1) func $_initialize)
  (data $d0 (i32.const 1024) "hello from C")
  (data $d1 (i32.const 1040) "\10\06\01"))
