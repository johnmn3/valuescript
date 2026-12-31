;; vs-test-timeout: 600
;; work: L15 host-interop · constraint: C22
;; The REPL's vocabulary (vs/src/vs/repl/vocab.vs) is what vs/repl/gen-vocab.py writes from the tree; every name of
;; the analyzer's roster the artifact carries resolves in the REPL. Before (8f9b319): 59 roster names were missing
;; (`update-vals` -> `Unable to resolve symbol`). The gate line is `python3 src/repl/gen-vocab.py --arglists && git diff --exit-code src/vs/repl/vocab.vs
;; src/repl/arglists.tsv`.
(ns ^{:vs/repl true} hi-repl-vocab-current-test
  "L15 C22: roster names resolve in the REPL."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- ev [s] (try (eval (read-string s)) (catch :default e [:threw (ex-message e)])))

(deftest hi-c22-roster-names-resolve-in-the-repl
  (testing "three of the 59 names the committed vocab.vs lacked (they answer on the compiled path)"
    (is (= {:a 2} (ev "(update-vals {:a 1} inc)")))
    (is (= {:b 1} (ev "(update-keys {:a 1} (fn [k] :b))")))
    (is (= [[1 2] [3]] (ev "(partitionv-all 2 [1 2 3])")))))

;; `vswap!` is a macro in Clojure and a function here, and the generator had it down as a value with no arglists.
;; MEASURED before (2026-12-30, the REPL): `(vswap! v assoc :x 1)` threw "Wrong number of args (4) passed to a fn"
(deftest vswap-takes-arguments-in-the-repl
  (is (= [1 {:x 1} {:x 1 :k 1 :l 2}]
         (ev "(let [n (volatile! 0) v (volatile! {})]
                [(vswap! n inc) (vswap! v assoc :x 1) (vswap! v assoc :k 1 :l 2)])"))))
