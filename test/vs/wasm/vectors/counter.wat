;; counter.wat — the W5 (:require-wasm) and W8 (deflayout) fixture, written by hand.
;;
;;   assemble:  wat2wasm counter.wat -o counter.wasm            (wabt 1.0.39, default features)
;;   check:     wasmtime run --invoke inc counter.wasm 5        -> 5
;;              (README.md beside this file: the full check, every export, over one instance)
;;
;; The three exports docs/vs-wasm-interop/phase-w5-require-wasm.md gate G1 binds:
;;   inc(n: i32) -> i32     adds n to the count, answers the new count
;;   reset()                sets the count to 0
;;   count() -> i32         answers the count
;;
;; The same state as a C struct in the exported memory, for W8 (phase-w8-deflayout.md G1), at address 16 —
;; the exported constant global `state`:
;;   struct counter_state {     // sizeof 16, alignof 8
;;     uint32_t magic;          // +0   0x52544e43: the bytes "CNTR"
;;     int32_t  count;          // +4   count(), kept in step by inc and reset
;;     double   last;           // +8   the n of the latest inc, as f64
;;   };
(module
  (memory (export "memory") 1)
  (global $count (mut i32) (i32.const 0))
  (global (export "state") i32 (i32.const 16))
  (data (i32.const 16) "CNTR")

  (func (export "inc") (param $n i32) (result i32)
    (global.set $count (i32.add (global.get $count) (local.get $n)))
    (i32.store (i32.const 20) (global.get $count))
    (f64.store (i32.const 24) (f64.convert_i32_s (local.get $n)))
    (global.get $count))

  (func (export "reset")
    (global.set $count (i32.const 0))
    (i32.store (i32.const 20) (i32.const 0)))

  (func (export "count") (result i32)
    (global.get $count)))
