;; math.wat — the W7 (:require-wit) fixture, written by hand; its interface is math.wit beside it.
;;
;;   assemble:  wat2wasm math.wat -o math.wasm                  (wabt 1.0.39, default features)
;;   check:     wasmtime run --invoke add math.wasm 3 4         -> 7
;;              wasmtime run --invoke scale math.wasm 2.5 4     -> 10
;;              (README.md beside this file: the option / result answers, read back through memory)
;;
;; Scalars pass unboxed. An option or result answer follows the Component Model's Canonical ABI (CanonicalABI.md,
;; `canon lift`): its flat form is two values, past MAX_FLAT_RESULTS (1), so the export answers ONE i32 — a pointer
;; to its return area (here the static 1024) — holding the variant as the ABI lays it out:
;;     disc   u8  at +0     option: 0 none, 1 some · result: 0 ok, 1 err
;;     value  s32 at +4     the payload (its alignment, 4); nothing is written for none
;; vs.wasm.cabi (vs/src/vs/wasm/cabi.vs) reads it back; until 2026-10-19 this fixture followed the Node-era arms'
;; out-pointer convention instead (an extra param, the payload at +8, result's ok as 1).
(module
  (memory (export "memory") 1)

  ;; add: func(a: s32, b: s32) -> s32
  (func (export "add") (param $a i32) (param $b i32) (result i32)
    (i32.add (local.get $a) (local.get $b)))

  ;; scale: func(x: f64, k: f64) -> f64
  (func (export "scale") (param $x f64) (param $k f64) (result f64)
    (f64.mul (local.get $x) (local.get $k)))

  ;; positive: func(x: s32) -> option<s32> — none when x <= 0, else some(x)
  (func (export "positive") (param $x i32) (result i32)
    (if (i32.gt_s (local.get $x) (i32.const 0))
      (then
        (i32.store8 (i32.const 1024) (i32.const 1))
        (i32.store offset=4 (i32.const 1024) (local.get $x)))
      (else
        (i32.store8 (i32.const 1024) (i32.const 0))))
    (i32.const 1024))

  ;; safe-div: func(a: s32, b: s32) -> result<s32, s32> — err(-1) when b = 0, else ok(a / b)
  (func (export "safe-div") (param $a i32) (param $b i32) (result i32)
    (if (i32.eqz (local.get $b))
      (then
        (i32.store8 (i32.const 1024) (i32.const 1))
        (i32.store offset=4 (i32.const 1024) (i32.const -1)))
      (else
        (i32.store8 (i32.const 1024) (i32.const 0))
        (i32.store offset=4 (i32.const 1024) (i32.div_s (local.get $a) (local.get $b)))))
    (i32.const 1024)))
