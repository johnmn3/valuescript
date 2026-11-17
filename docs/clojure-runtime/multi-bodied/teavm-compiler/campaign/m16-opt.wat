(module
  (type $fn (func (param i32) (result i32)))
  (import "base" "slot" (global $slot (mut (ref $fn))))
  (func $f2 (type $fn) (param i32) (result i32)
    local.get 0
    i32.const 3
    i32.add)
  (func (export "install")
    (global.set $slot (ref.func $f2)))
  (elem declare func $f2)
)
