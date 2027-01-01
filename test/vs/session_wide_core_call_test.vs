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

;; core.vs prog-h-hof-applyrest names the core fns whose any-count row is their only arm past three args. MEASURED before
;; (main 5febf4addbf, 2026-12-25, a program with a macro): each of the four threw "Wrong number of args (9 or 10) passed to
;; a fn", `apply` with eight args answering
(def one 1)   ;; read at run time, so no call below is folded

(deftest wide-apply
  (is (= [1 2 3 4 5 6 7 8] (apply list one 2 3 4 5 6 [7 8])))
  (is (= [1 2 3 4 5 6 7 8 9] (apply list one 2 3 4 5 6 7 [8 9])))
  (is (= 78 (apply + one 2 3 4 5 6 7 8 9 10 [11 12])))
  (is (= [1 2 3 4 5 6 7 8] (apply list one 2 3 4 5 6 7 8 nil))))

(deftest wide-every-pred-and-some-fn
  (let [p (every-pred int? int? int? int? int? int? int? int? odd?)]
    (is (= [true false] [(p one) (p (inc one))])))
  (let [p (some-fn string? string? string? string? string? string? string? string? odd?)]
    (is (= [true false] [(p one) (boolean (p (inc one)))]))))

(deftest wide-vary-meta
  (is (= {:a 1 :b 2 :c 3 :d 4} (meta (vary-meta [] assoc :a one :b 2 :c 3 :d 4)))))

(deftest as-values-past-three-args
  (let [ap (if (= one 1) apply map)
        ev (if (= one 1) every-pred some-fn)
        so (if (= one 1) some-fn every-pred)
        vm (if (= one 1) vary-meta with-meta)]
    (is (= 15 (ap + one 2 3 [4 5])))
    (is (= [true false] [((ev int? int? int? odd?) one) ((ev int? int? int? odd?) 2)]))
    (is (= [true false] [((so string? string? string? odd?) one) (boolean ((so string? string? string? odd?) 2))]))
    (is (= {:a 1 :b 2} (meta (vm [] assoc :a one :b 2))))))

;; the same call while a macro runs, as eve.deftype's macro ends: the form it builds has nine parts
(defn nine-parts [a b] (apply list 'do a b 3 4 5 6 (concat [7] [8])))
(defmacro built-of-nine [] (nine-parts 1 2))

(deftest a-macro-builds-its-form-by-a-wide-apply
  (is (= 8 (built-of-nine))))
