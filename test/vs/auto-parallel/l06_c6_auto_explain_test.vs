;; gaps: APF-2 APF-10 · constraints: C6 C11
;;
;; C6: (auto-explain e) answers e's rewritten form as data without evaluating e — VSv1's contract ("return the
;; rewritten form as data. Walks the body once, then quotes the result", a8f515179^:src/vs/macros.js:2402-2411; the
;; phase-1 Diagnostic band, a8f515179^:test/vs/auto-par-fuse/phase-1-cost-model-test.vs:110-118; the pin
;; vs/test/vs/macros_by_name_test.vs:148-149 `(= 5 (auto-explain 5))`): a list form answers a sequential? form, a scalar
;; answers itself. The diagnostic rides the quoted form's METADATA, not a map that replaces the value: :vs/dispatch in
;; #{:parallel :split-merge :sequential :serial :unknown} and :vs/warning naming every serial fallback the expander
;; can see at compile time (multi-coll pmap; a seed below m-auto-par-min-size; a stateful transducer refused from the
;; parallel path). The host it cannot see is the dispatch counters' job (C4).
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): (auto-explain (pmap inc (range
;; 10))) answers the first round's MAP {:form … :expansion … :dispatch :parallel :warning nil} (R8e) and (meta …) of it
;; is nil (R8f), so every :vs/dispatch read fails; auto-par>> does not expand there (R3). Green on a builder carrying
;; L06's macros.vs (+ L11's analyzer rows); then moves to vs/test/vs/auto-parallel/. Runtime macroexpand-1 needs the
;; REPL engine, hence ^:vs/repl.
(ns ^:vs/repl l06-c6-auto-explain-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest l06-c6-auto-explain-answers-the-form
  (is (= 5 (auto-explain 5)))
  (is (sequential? (auto-explain (->> [1 2 3] (map inc)))))
  ;; the rewritten form IS the one-step expansion: (thread-pmap inc (range 10)) under expand-pmap
  (is (= (macroexpand-1 '(pmap inc (range 10))) (auto-explain (pmap inc (range 10)))))
  (let [a (atom 0)]
    (auto-explain (do (swap! a inc) 1))
    (is (= 0 @a))))

(deftest l06-c6-auto-explain-names-serial-fallbacks
  (is (= :serial (:vs/dispatch (meta (auto-explain (pmap + [1 2 3] [4 5 6]))))))
  (is (re-find #"multiple collections" (:vs/warning (meta (auto-explain (pmap + [1 2 3] [4 5 6]))))))
  (is (= :parallel (:vs/dispatch (meta (auto-explain (pmap inc (range 10)))))))
  (is (nil? (:vs/warning (meta (auto-explain (pmap inc (range 10)))))))
  (is (= :sequential (:vs/dispatch (meta (auto-explain (auto-par>> [1 2 3] (map inc)))))))
  (is (re-find #"auto-par-min-size" (:vs/warning (meta (auto-explain (auto-par>> [1 2 3] (map inc)))))))
  (is (= :unknown (:vs/dispatch (meta (auto-explain (+ 1 2)))))))
