;; wide.wat — the scalar-boundary fixture (W5 G6): i64 and f32 parameters and results, and an exported i64 global.
;; A Long crosses THE LINK's adapter exactly at every tier (docs/vs-wasm-interop/revive-2026-10-04.md Still open 2):
;; 3000000000 is past i32, 9007199254740993 (2^53 + 1) past a double's exact integers. No memory, no imports.
(module
  (func (export "id64") (param i64) (result i64) (local.get 0))
  (func (export "add64") (param i64 i64) (result i64) (i64.add (local.get 0) (local.get 1)))
  (func (export "neg64") (param i64) (result i64) (i64.sub (i64.const 0) (local.get 0)))
  (func (export "big") (result i64) (i64.const 3000000000))
  (func (export "huge") (result i64) (i64.const 9007199254740993))
  (func (export "max64") (result i64) (i64.const 9223372036854775807))
  (func (export "half32") (param f32) (result f32) (f32.mul (local.get 0) (f32.const 0.5)))
  (global (export "g64") i64 (i64.const 4294967296)))
