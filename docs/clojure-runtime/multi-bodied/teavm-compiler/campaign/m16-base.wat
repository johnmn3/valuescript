(module
  (type $fn (func (param i32) (result i32)))
  (func $f1 (type $fn) (param i32) (result i32)
    local.get 0
    i32.const 1
    i32.add)
  (func $f2 (type $fn) (param i32) (result i32)
    local.get 0
    i32.const 3
    i32.add)
  (global $slot (export "slot") (mut (ref $fn)) (ref.func $f1))
  (table $t 2 funcref)
  (elem (i32.const 0) $f1 $f2)
  (func (export "loop") (param $n i32) (result i32)
    (local $i i32) (local $acc i32)
    (block $done
      (loop $l
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $acc
          (call_ref $fn (local.get $acc) (global.get $slot)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l)))
    local.get $acc)
  (func (export "loop_indirect") (param $n i32) (result i32)
    (local $i i32) (local $acc i32)
    (block $done
      (loop $l
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $acc
          (call_indirect $t (type $fn) (local.get $acc) (i32.const 0)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l)))
    local.get $acc)
  (func (export "swap_indirect")
    (table.set $t (i32.const 0) (ref.func $f2)))
  (elem declare func $f1 $f2)
)
