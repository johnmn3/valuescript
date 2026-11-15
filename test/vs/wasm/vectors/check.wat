;; check.wat — the fixtures' own check, independent of ValueScript: a driver module that imports counter.wasm and
;; math.wasm by name, the way plain wasmtime links modules (`--preload <name>=<module>`), and answers one observed
;; value per export. `check` (beside this file) assembles everything and compares each answer with its expected value.
;;
;;   wat2wasm --enable-multi-memory check.wat -o check.wasm
;;   wasmtime run -W multi-memory=y --preload counter=counter.wasm --preload math=math.wasm --invoke <export> check.wasm
;;
;; Every --invoke is a fresh store, so each export runs its own call sequence from a fresh counter.
(module
  (import "counter" "memory" (memory $cm 1))
  (import "counter" "inc" (func $inc (param i32) (result i32)))
  (import "counter" "reset" (func $reset))
  (import "counter" "count" (func $count (result i32)))
  (import "counter" "state" (global $state i32))
  (import "math" "memory" (memory $mm 1))
  (import "math" "add" (func $add (param i32 i32) (result i32)))
  (import "math" "scale" (func $scale (param f64 f64) (result f64)))
  (import "math" "positive" (func $positive (param i32) (result i32)))
  (import "math" "safe-div" (func $safe_div (param i32 i32) (result i32)))

  ;; counter: inc 5, inc 2 -> 7 · inc 5, reset, count -> 0 · inc 3, count -> 3
  (func (export "inc-inc") (result i32)
    (drop (call $inc (i32.const 5)))
    (call $inc (i32.const 2)))
  (func (export "inc-reset-count") (result i32)
    (drop (call $inc (i32.const 5)))
    (call $reset)
    (call $count))
  (func (export "inc-count") (result i32)
    (drop (call $inc (i32.const 3)))
    (call $count))

  ;; the struct at `state`: magic "CNTR" · count after inc 5, inc 2 -> 7 · last after inc 5, inc 2 -> 2.0
  (func (export "state-addr") (result i32)
    (global.get $state))
  (func (export "state-magic") (result i32)
    (i32.load $cm (global.get $state)))
  (func (export "state-count") (result i32)
    (drop (call $inc (i32.const 5)))
    (drop (call $inc (i32.const 2)))
    (i32.load $cm offset=4 (global.get $state)))
  (func (export "state-last") (result f64)
    (drop (call $inc (i32.const 5)))
    (drop (call $inc (i32.const 2)))
    (f64.load $cm offset=8 (global.get $state)))

  ;; math: the scalars
  (func (export "add-3-4") (result i32)
    (call $add (i32.const 3) (i32.const 4)))
  (func (export "scale-2.5-4") (result f64)
    (call $scale (f64.const 2.5) (f64.const 4.0)))

  ;; math: option<s32> through the return area the export answers (the Canonical ABI: disc u8 at +0, the s32 at +4)
  ;; — positive 9 -> some (1), 9 · positive -3 -> none (0)
  (func (export "positive-9-disc") (result i32)
    (i32.load8_u $mm (call $positive (i32.const 9))))
  (func (export "positive-9-value") (result i32)
    (i32.load $mm offset=4 (call $positive (i32.const 9))))
  (func (export "positive-neg3-disc") (result i32)
    (i32.load8_u $mm (call $positive (i32.const -3))))

  ;; math: result<s32, s32> the same way — safe-div 7 2 -> ok (0), 3 · safe-div 7 0 -> err (1), -1
  (func (export "safe-div-7-2-disc") (result i32)
    (i32.load8_u $mm (call $safe_div (i32.const 7) (i32.const 2))))
  (func (export "safe-div-7-2-value") (result i32)
    (i32.load $mm offset=4 (call $safe_div (i32.const 7) (i32.const 2))))
  (func (export "safe-div-7-0-disc") (result i32)
    (i32.load8_u $mm (call $safe_div (i32.const 7) (i32.const 0))))
  (func (export "safe-div-7-0-value") (result i32)
    (i32.load $mm offset=4 (call $safe_div (i32.const 7) (i32.const 0)))))
