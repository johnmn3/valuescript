;; link-lib — the provider of the two-module case (STATUS.md, "Interpreter tier (M6)", M2/M3/M4; link-app.wat is the
;; importer): a memory, a tag, a table holding two of its functions, a mutable global the functions count calls in.
;; Linked under the name "lib" (wasmtime --preload lib=link-lib.wasm; vs-interp --link lib=link-lib.<vsi|so>).
(module
  (memory (export "memory") 1)
  (tag $err (export "err") (param i32))
  (table $tbl (export "tbl") 4 funcref)
  (global $cnt (export "cnt") (mut i32) (i32.const 0))
  (elem (table $tbl) (i32.const 0) func $twice $fail)
  (func $twice (export "twice") (param $x i32) (result i32)
    (global.set $cnt (i32.add (global.get $cnt) (i32.const 1)))
    (i32.and (i32.add (i32.mul (local.get $x) (i32.const 3)) (i32.const 1)) (i32.const 0xffffff)))
  (func $fail (export "fail") (param $x i32) (result i32)
    (if (i32.gt_u (local.get $x) (i32.const 10)) (then (throw $err (local.get $x))))
    (i32.sub (i32.const 0) (local.get $x))))
