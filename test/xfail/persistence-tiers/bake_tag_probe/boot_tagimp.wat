(module
  (import "kernel" "page_miss" (tag $pm (param i32)))
  (func (export "f") (param i32) (result i32) (throw $pm (local.get 0))))
