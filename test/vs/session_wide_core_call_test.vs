;; session_wide_core_call_test.vs — a call of a CORE name past the call-direct slots (nine arguments or more) in a program
;; compiled through THE SESSION. A file that defines a macro takes THE MACRO ROUTE (vs-wasm-leg session_route), and THE
;; SESSION's emitter writes such a call as `(apply (make-fn-value S) <the args' vector>)` (vs.wasm.backend d-emit-spread);
;; the windowed compile writes the spread site `S &N` instead (boot.vs $lk_dspread, the spread row). THE LINK must leave a
;; core name's fn value BY NAME there (boot.vs $lk_dsite rule (2)), so `apply` reads the name it dispatches on (core.vs
;; prog-h-hof-spreadkind). MEASURED before (pair cc07b5eb5e01b715, CP24): every call below threw "Wrong number of args (n)
;; passed to a fn" — the link had made the value a named ROW, whose cid names nothing, and $calln's tail threw past eight
;; args. A program requiring vs.net.remote-atom (whose libraries define macros) met it in its own load! (a 10-arg swap!).
;; The route reaches what `apply` answers, so a name `apply` has no rule for past its rows answers as `apply` does:
;; `(swap-vals! a f k1 v1 … k4 v4)` here throws the arity error, as `(apply swap-vals! a f [k v])` does in any program
;; (MEASURED on cc07b5eb5e01b715, windowed: 6 args, "Wrong number of args (6)") — core.vs prog-h-hof-spreadkind's gap.
(ns session-wide-core-call-test
  (:require [clojure.test :refer [deftest is testing]]))

;; the macro that sends this file through THE SESSION
(defmacro twice [x] `(do ~x ~x))

(deftest session-route-taken
  (is (= 2 (let [a (atom 0)] (twice (swap! a inc)) @a))))

(deftest wide-swap
  (is (= {:a 1 :b 2 :c 3 :d 4} (swap! (atom {}) assoc :a 1 :b 2 :c 3 :d 4)))
  (is (= {:a 1 :b 2 :c 3} (swap! (atom {}) assoc :a 1 :b 2 :c 3)))
  (is (thrown? Exception (swap! (atom {}) assoc :a 1 :b 2 :c 3 :d))))

(deftest wide-update
  (is (= {:a [1 2 3 4 5 6 7]} (update {:a []} :a conj 1 2 3 4 5 6 7)))
  (is (= {:a {:b [1 2 3 4 5 6 7]}} (update-in {:a {:b []}} [:a :b] conj 1 2 3 4 5 6 7))))

(deftest wide-folds-and-builders
  (is (= 55 (+ 1 2 3 4 5 6 7 8 9 10)))
  (is (= 10 (max 1 2 3 4 5 6 7 8 9 10)))
  (is (= [1 2 3 4 5 6 7 8 9 10] (vector 1 2 3 4 5 6 7 8 9 10)))
  (is (= {1 2 3 4 5 6 7 8 9 10} (hash-map 1 2 3 4 5 6 7 8 9 10))))
