(module
  (func $step (param $acc i64) (param $i i64) (result i64)
    (i64.add (i64.mul (local.get $acc) (i64.const 31)) (local.get $i)))
  ;; unchunked: one call, internal loop
  (func (export "unchunked") (param $n i64) (result i64)
    (local $i i64) (local $acc i64)
    (block $done
      (loop $l
        (br_if $done (i64.ge_s (local.get $i) (local.get $n)))
        (local.set $acc (call $step (local.get $acc) (local.get $i)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $l)))
    (local.get $acc))
  ;; one chunk: runs up to $chunk iterations starting at $i0, returns new acc; i in global
  (global $gi (mut i64) (i64.const 0))
  (func $chunk (param $acc i64) (param $chunk i64) (param $n i64) (result i64)
    (local $c i64)
    (block $done
      (loop $l
        (br_if $done (i64.ge_s (local.get $c) (local.get $chunk)))
        (br_if $done (i64.ge_s (global.get $gi) (local.get $n)))
        (local.set $acc (call $step (local.get $acc) (global.get $gi)))
        (global.set $gi (i64.add (global.get $gi) (i64.const 1)))
        (local.set $c (i64.add (local.get $c) (i64.const 1)))
        (br $l)))
    (local.get $acc))
  ;; chunked: driver calls $chunk repeatedly (each call is a fresh activation V8 can tier)
  (func (export "chunked") (param $n i64) (param $chunk i64) (result i64)
    (local $acc i64)
    (global.set $gi (i64.const 0))
    (block $done
      (loop $l
        (br_if $done (i64.ge_s (global.get $gi) (local.get $n)))
        (local.set $acc (call $chunk (local.get $acc) (local.get $chunk) (local.get $n)))
        (br $l)))
    (local.get $acc))
)
