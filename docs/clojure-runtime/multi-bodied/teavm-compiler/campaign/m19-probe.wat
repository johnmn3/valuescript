;; M19 probe module: hot loop, biased branch (taken ~1/1024), heavy-ish body on
;; the rare path so code layout can matter. Hint arm is added by encode.py.
(module
  (func $rare (param i64) (result i64)
    (i64.xor (i64.mul (local.get 0) (i64.const 2654435761)) (i64.const 97)))
  (func (export "run") (param $n i64) (result i64)
    (local $i i64) (local $acc i64)
    (block $done
      (loop $l
        (br_if $done (i64.ge_s (local.get $i) (local.get $n)))
        (local.set $acc (i64.add (local.get $acc) (local.get $i)))
        ;; biased branch: true when (i & 1023) == 0  (~0.1% of iterations)
        (if (i32.eqz (i32.wrap_i64 (i64.and (local.get $i) (i64.const 1023))))
          (then (local.set $acc (call $rare (local.get $acc)))))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $l)))
    (local.get $acc))
)
