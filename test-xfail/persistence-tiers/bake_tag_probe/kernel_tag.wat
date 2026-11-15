(module
  (import "env" "memory" (memory 1))
  (tag $gap (param i32))
  (export "gap" (tag $gap))
  (func $r (export "r") (param i32) (result i32)
    (if (local.get 0) (then (throw $gap (local.get 0))))
    (i32.const 7)))
