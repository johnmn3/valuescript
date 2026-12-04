(module
  (tag $gap (param i32))
  (func (export "f") (param i32) (result i32)
    (block $c (result i32) (try_table (result i32) (catch $gap $c) (local.get 0) (throw $gap))) ))
