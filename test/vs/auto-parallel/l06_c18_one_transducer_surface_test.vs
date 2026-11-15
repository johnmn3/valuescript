;; gaps: APF-11 · constraints: C18
;;
;; C18: exactly one transducer surface is live and documented — vs/src/vs/kernel/prelude.vs (the second, weaker set:
;; halt-when without retf, boundary-rate random-sample; nothing loaded it: the kernel's embedded preludes are
;; kernel/wasm/prelude-atom.vs and prelude-str.vs through scripts/gen-prelude-embed.py, and boot.vs's prelude_load was
;; removed with the kernel-eval leg) is deleted, and the live core.vs semantics are pinned here: halt-when's retf is
;; honoured (the weaker set omits it) and random-sample is a real RNG (the weaker set supported only boundary rates).
;; The red of this constraint is the gate line `test ! -e vs/src/vs/kernel/prelude.vs` (section 4), not this file.
;;
;; On the committed builder (chain10, measured 2026-10-13 7:00 PM ET) this file is GREEN — stated plainly: it is the
;; guard that a surface a future loader could swap in must match, not the red; it moves to vs/test/vs/auto-parallel/
;; with the unit (L07, if it restores the kernel-eval leg and needs a prelude, names its loader and matches this).
(ns l06-c18-one-transducer-surface-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest l06-c18-live-surface-is-core-vs
  (is (= [:halted [0 1 2 3 4 5] 6]
         (transduce (halt-when #(> % 5) (fn [acc x] [:halted acc x])) conj [] (range 10))))
  (is (<= 400 (count (random-sample 0.5 (range 1000))) 600))
  (is (= 1000 (count (random-sample 1.0 (range 1000)))))
  (is (= 0 (count (random-sample 0.0 (range 1000))))))
