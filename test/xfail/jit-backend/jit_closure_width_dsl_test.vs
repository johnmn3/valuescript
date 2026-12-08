;; gaps: NF2 · constraints: L12/C7 L12/C10
(ns vs.jit-backend-closure-width-dsl-test
  "NF2 probe (plan: L12 C7/C10) — the DSL backend frames a 5-capture value-position closure without a gap.

   Moved from vs/test/vs/jit_closure_width_test.vs (L12 C10: no JIT test file is red by design in vs/test/vs);
   the guards of the same file that pass today stayed. FAILS on the landed builder: the DSL backend's d-emit-mkclo
   ports the capc>4 gap (vs/src/vs/wasm/backend.vs). It passes when the capture-width fix of C7 lands in the DSL
   backend as well as the emitter."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as asc]
            [vs.ir :as ir]
            [vs.jit-wasm :as jw]
            [vs.wasm.backend :as be]
            [vs.toolchain.bytes :as b]))

;; -- gaps? fixture (plan's jit-gap-fixtures.vs) --------------------------------
;; NOTE on the plan's other fixtures: (wasm-leg form) / (js-leg form) assumed
;; the old jitEval two-arm harness, which no longer exists -- vs test IS the
;; wasm leg (see jit_closure_capture_test.vs leg-pinning note), so there is no
;; js-leg to compare against. (bench prog-vs) is in-program 3x timing in
;; jit_perf_bench_test.vs (the mmap_bench.vs precedent).

(defn gaps?
  "Frame (fn [] <form-str>) for itself through the DSL backend under gap-mode 1.
   Returns the gap's why string when the backend cannot frame it, nil when it frames."
  [form-str]
  (b/init-bytes!)
  (let [sc (asc/sc-new)
        opts (first (rd/read-string-all "{\"allowUnresolved\" true}" nil))
        nsc (asc/nsc-new nil)
        fm (first (rd/read-string-all (str "(fn [] " form-str ")") nil))
        nsc2 (or (asc/parse-ns-form fm) nsc)
        node (ir/vs-emit-ir-inner (an/vs-analyze fm sc nsc2 opts))]
    (reset! be/gap-mode 1)
    (let [r (try (be/uni-module node)
                 (catch :default e
                   (reset! be/gap-mode 0)
                   (if (be/gap? e) e (throw e))))]
      (reset! be/gap-mode 0)
      (when (be/gap? r) (be/gap-why r)))))

;; -- NF2 probe ----------------------------------------------------------------

(deftest closure-five-captures-stays-wasm
  (testing "NF2 probe (plan): a 5-capture closure frames without a gap"
    ;; FAILS today: the DSL backend's d-emit-mkclo ports the capc>4 gap.
    ;; NOTE: this probes the DSL port's coverage of the mkclo arm. On the
    ;; CURRENT frame the value-position 5-capture closure works (see below) --
    ;; the two disagree here, and the DSL claim '(the current frame gaps)' is
    ;; stale for this path. Kept as the plan specified; the guards below pin
    ;; the current frame's actual behavior.
    (is (nil? (gaps? "(let [a 1 b 2 c 3 d 4 e 5] (fn [] (+ a b c d e)))"))
        (str "5-capture closure gapped: " (gaps? "(let [a 1 b 2 c 3 d 4 e 5] (fn [] (+ a b c d e)))")))))
