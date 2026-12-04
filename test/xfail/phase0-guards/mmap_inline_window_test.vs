;; gaps: P0-D9-mmap-inline-arms · constraints: a records landing of jit_wasm.vs + wasm/backend.vs (corpus): the inline memory arms' address test routed through the arms' window check — no Act 0 lane mints records (dispatch §A.2)
(ns mmap-inline-window-test
  "D9's third producer (model-migration scope §7 D9 names program_runtime.vs's arms and eve_core.vs's leg; the census
   counted kernel atomic sites, not compiled ones). The compiler inlines the memory arms (jit_wasm.vs THE MEMORY ARMS
   INLINE, :4664ff, and the boxed-frame load arm, :4965ff; vs.wasm.backend d-rung-mmap is the DSL twin): a rung
   frame's long address is used as it is, and any other address passes w5-emit-mmap-addr-test when it is a raw scalar
   below 65536 — the header band, nothing else — or an INT32 box, then the atomic is the wasm instruction at the call
   site. The program-runtime arm, and its $mm_aa window check, never runs.

   RED on the shipped pair 84f500c18547ac32 (MEASURED 2026-10-30 3:49 PM ET, the lane's STATUS receipt 1): a rung
   frame's load-i32 and add-i32! of 516 answered 0, a boxed frame's load-i32 of 0 answered 45 (header cell 0). RED still
   on a pair whose cut carries $mm_aa (the arm is not called). GREEN once the emitter sends an address outside every window
   to the arm (or checks it inline) — a corpus change, its records minted at a records landing; that landing moves this
   file into vs/test/ (check-suite-hygiene C1)."
  (:require [clojure.test :refer [deftest is]]))

(defn rung-read [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (mmap/load-i32 a)) s)))
(defn rung-add [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (mmap/add-i32! a 0)) s)))
(defn rung-store [a n] (loop [i 0] (if (< i n) (do (mmap/store-i32! a 0) (recur (inc i))) n)))

(deftest the-inline-arms-refuse-the-header-band
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (rung-read 516 1)))
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (rung-add 516 1)))
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (rung-store 516 1)))
  (is (thrown-with-msg? IllegalArgumentException #"outside a window" (mmap/load-i32 0))))
