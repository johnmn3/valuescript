;; gaps: TS-U2.10
;; U2 step 6 (docs/type-system/U2-unboxing.md §2.2 (e); C 2026-12-12 12:15 AM ET, PLAN §7 Q3): the ^:unboxed claim, the
;; emitter's half. The positive pin only: a defn carrying :unboxed (on its name or in its attr map) whose frames box no
;; scalar compiles and answers as without the meta. A box site under the claim throws an ex-info naming the definition
;; (jit_wasm.vs w5-unboxed-refuse!); the refusal and its certificate are unit 7's, not pinned here.
(ns u2-unboxed-claim-test
  (:require [clojure.test :refer [deftest is]]))

(defn ^:unboxed pick [x] (if x :yes :no))
(defn tag-of {:unboxed true} [k] (if (= k :a) "a" "other"))
(defn plain-pick [x] (if x :yes :no))

(deftest an-unboxed-defn-with-no-box-site-answers
  (is (= [:yes :no] [(pick true) (pick nil)]))
  (is (= ["a" "other"] [(tag-of :a) (tag-of :b)]))
  (is (= [(plain-pick true) (plain-pick nil)] [(pick true) (pick nil)])))

(deftest the-claim-rides-the-var-meta
  (is (= true (:unboxed (meta #'pick))))
  (is (= true (:unboxed (meta #'tag-of))))
  (is (nil? (:unboxed (meta #'plain-pick)))))
