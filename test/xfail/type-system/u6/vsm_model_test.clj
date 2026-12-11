;; gaps: TS-U6.1
;; Runs on the JVM, not under `vs test` (docs/type-system/U6-vsm-model.md §4, §7 Q5): cd src/vsm && clojure -M:test
(ns vsm-model-test
    "U6 steps 2-3 (docs/type-system/U6-vsm-model.md §2.2, §2.4): VsM's universe, heap, cost vector and evaluator, installed
   in ansatz's kernel and run through ansatz's compiled runtime (vsm.eval/run over the EDN term encoding of §2.4).
   Pins the evaluation rules the theorems speak of: a small long allocates nothing, a long past the permanent box range
   is charged one box (an upper bound: program_runtime.vs cbox_i32 / mk_lng), user and lang modes divide differently
   (docs/semantics.md:6-20), a let-bound literal is freed at its fn body's toss and a returned one survives it (THE
   TALLY, docs/memory-model.md §THE TALLY, L24), a type error is `stuck`, never `done`. NEGATIVE: what the model does
   not cover answers no claim (`noclaim` / `timeout`), never a value. Red today: vsm.model, vsm.eval and vsm.terms do
   not exist (src/vsm/ is step 2's)."
    (:require [clojure.test :refer [deftest is testing use-fixtures]]
              [clojure.string :as str]
              [ansatz.core :as a]
              [ansatz.kernel.env :as env]
              [ansatz.kernel.name :as name]
              [vsm.model :as m]
              [vsm.eval :as ev]
              [vsm.terms :as terms]))

(use-fixtures :once
              (fn [f] (binding [a/*verbose* false] (a/load-init!) (m/install!) (f))))

;; ── helpers: the §2.4 encoding
(defn- lng [i] [:lit [:vlong i]])
(defn- prim [op & args] [:prim op (vec args)])
(defn- run
       "one closed program: `entry` evaluated in `mode` with the given code table, host oracle and fuel"
       [mode entry & {:keys [code host fuel] :or {code {} host {} fuel 10000}}]
       (ev/run {:prog {:mode mode :code code :vars {} :entry entry}
                :grant {:caps ["wasi:cli/environment"] :constraints []}
                :host host
                :fuel fuel}))
(defn- allocs [r] (reduce + (get-in r [:cost :allocs])))

;; ── the universe
(deftest the-universe-is-installed
         (doseq [c ["VsM.Mode" "VsM.V" "VsM.B" "VsM.Heap" "VsM.Cost" "VsM.Ev" "VsM.Ans" "VsM.E" "VsM.Prog" "VsM.Grant"
                    "VsM.eval" "VsM.observe" "VsM.evalClosed" "VsM.answerOf"]]
                (is (some? (env/lookup (a/env) (name/from-string c))) c))
         (testing "8 slot kinds and 16 block kinds, in the spec's append-only order"
                  (is (= 8 (count (.ctors (env/lookup (a/env) (name/from-string "VsM.V"))))))
                  (is (= 16 (count (.ctors (env/lookup (a/env) (name/from-string "VsM.B"))))))
                  (is (= 16 (count (get-in (run :user (lng 0)) [:cost :allocs]))) "one count per vs.memstat class")))

;; ── numbers
(deftest a-small-long-add-allocates-nothing
         (let [r (run :user (prim :add (lng 1) (lng 2)))]
              (is (= :done (:ans r)))
              (is (= 3 (:value r)))
              (is (= 0 (allocs r)))))

(deftest a-long-past-the-box-range-is-charged-one-box
  ;; 65536 is past cbox_i32's permanent wide table [-1024, 65535]: the model charges the box the memo may make
         (let [r (run :user (prim :add (lng 65535) (lng 1)))]
              (is (= 65536 (:value r)))
              (is (= 1 (allocs r))))
         (is (= 0 (allocs (run :user (prim :add (lng -1025) (lng 1))))) "-1024 is in the table"))

(deftest overflow-throws-in-user-mode
  ;; the class is the one the differential check pins against `vs run` (§2.6)
         (let [r (run :user (prim :add (lng 9223372036854775807) (lng 1)))]
              (is (= :done (:ans r)))
              (is (str/includes? (str (:thrown r)) "ArithmeticException"))
              (is (nil? (:value r)))))

(deftest division-follows-the-mode
         (is (= 1/2 (:value (run :user (prim :div (lng 1) (lng 2))))) "a user namespace: a Ratio")
         (is (pos? (allocs (run :user (prim :div (lng 1) (lng 2))))) "a Ratio is a block (bexact)")
         (is (= 0.5 (:value (run :lang (prim :div (lng 1) (lng 2))))) "a {:vs/lang true} namespace: a double"))

;; ── the tally: scopes, holds, drops, the toss
(def let-count-code
  ;; code 0: (fn [] (let [v [1 2]] (count v)))
     {0 [:let1 (prim :vector (lng 1) (lng 2)) (prim :count [:loc 0])]})
(def return-vec-code
  ;; code 0: (fn [] [100000 200000])
     {0 (prim :vector (lng 100000) (lng 200000))})

(deftest a-dropped-literal-is-freed-at-its-scopes-toss
         (let [r (run :user [:app [:lam 0 0 []] []] :code let-count-code)
               c (:cost r)]
              (is (= 2 (:value r)))
              (is (pos? (allocs r)))
              (is (= (allocs r) (:frees c)) "everything the body allocated and did not return is freed at the toss")
              (is (= 0 (:live c)))
              (is (= (:holds c) (:drops c)) "the holds the body placed are all dropped")
              (is (<= 1 (:scopes c)) "the fn body's scope materialized: it logged a block")))

(deftest a-returned-literal-survives-the-toss
         (let [r (run :user [:app [:lam 0 0 []] []] :code return-vec-code)
               c (:cost r)]
              (is (= [100000 200000] (:value r)))
              (is (= 0 (:frees c)) "the vector and its element boxes are the result's")
              (is (= (allocs r) (:live c)))
              (is (<= (:live c) (:peak c)))))

;; ── stuck, and the answers that are no claim
(deftest a-type-error-is-stuck-not-done
         (let [r (run :user (prim :add [:lit [:vkw "a"]] (lng 1)))]
              (is (= :stuck (:ans r)))
              (is (not (str/blank? (:class r))) "the class VS throws, which the differential check compares")))

(deftest unmodelled-is-noclaim-never-done
         (let [r (run :user (prim :spawn (lng 0)))]
              (is (= :noclaim (:ans r)))
              (is (not (str/blank? (:why r))))
              (is (nil? (:value r)))))

(deftest out-of-fuel-is-timeout
         (let [r (run :user [:loop1 [] [:recur1 []]] :fuel 50)]
              (is (= :timeout (:ans r)))
              (is (nil? (:value r)))))

;; ── host calls are trace events (theorem 5's)
(deftest a-host-call-is-a-trace-event
         (let [call [:host "wasi:cli/environment" "get-environment" []]
               r (run :user call :host {"wasi:cli/environment/get-environment" []})]
              (is (= :done (:ans r)))
              (is (= [] (:value r)))
              (is (some #(and (= :host (:ev %)) (= "wasi:cli/environment" (:cap %)) (= "get-environment" (:op %)))
                        (:trace r))))
         (testing "an oracle with no answer is no claim, and the event is still in the trace"
                  (let [r (run :user [:host "wasi:cli/environment" "get-environment" []] :host {})]
                       (is (= :noclaim (:ans r)))
                       (is (some #(= :host (:ev %)) (:trace r))))))

;; ── the compiled runtime and the kernel compute the same answer
(deftest the-kernel-agrees-with-the-compiled-evaluator
         (let [e (prim :add (lng 1) (lng 2))]
              (is (= 3 (:value (run :user e))))
              (binding [a/*verbose* false]
                       (a/prove-theorem 'u6.kernel_add_one_two '[]
                                        (list '= (list 'VsM.answerOf (list 'VsM.evalClosed 'VsM.Mode.user 100 (terms/edn->form e)))
                                              '(Option.some (CljM.V.vlong 3)))
                                        '[(rfl)]))
              (is (some? (env/lookup (a/env) (name/from-string "u6.kernel_add_one_two"))))))
