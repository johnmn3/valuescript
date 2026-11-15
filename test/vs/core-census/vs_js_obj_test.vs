;; gaps: CC-COR-VSJSOBJ · constraints: C18
;;
;; C18: vs.core/vs-js-obj (the member serving bare js-obj, CC-REN-04) does not recurse unboundedly. VSv1's js_obj
;; (1b37d45e:src/vs/core.js:1014-1027) builds one object from alternating keys and values, verbatim, and throws
;; 'js-obj: odd number of args' on an odd count; a nested map is a value, kept as it is.
;;
;; RED on the committed builder, MEASURED 2026-10-14 ET (round 5): `WALLED(run: form 8 vs.core/is-empty)` -- the committed vs-js-obj
;; RUN-TRIPs on `vs.core/is-empty` (its `empty?`), not on a call stack (an earlier text of this header said "call stack exhausted":
;; that was by reading, not the measured red). GREEN on a member link of chain18's gen2 carrying this tree: PASS 5/0.
;; The test takes ALTERNATING keys and values (VSv1's js_obj above); the plan's first C18 text passed one map, an odd count that VSv1
;; throws on -- reconciled in the the C18 (audit N4).
(ns vs-js-obj-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest vs-js-obj-builds-one-level
  (is (= {:a 1} (vs.core/vs-js-obj :a 1)))
  (is (map? (vs.core/vs-js-obj "a" {:b 1})))
  (is (= {:b 1} (get (vs.core/vs-js-obj "a" {:b 1}) "a")) "a nested map is a value"))

(deftest vs-js-obj-deep-value
  (let [deep (reduce (fn [m _] {:k m}) {} (range 100))]
    (is (map? (vs.core/vs-js-obj "d" deep)) "a depth-100 value does not overflow")))

(deftest vs-js-obj-odd-args-throw
  (is (thrown? Exception (vs.core/vs-js-obj :a))))
