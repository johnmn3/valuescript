;; vs-test-timeout: 300
;; gaps: TS-U6.1
(ns vsm-model-test
  "U6 steps 3-4 (docs/type-system/U6-vsm-model.md §2.3, §2.6): VsM's universe, heap, cost vector and evaluator, declared
   in .vs (vs.vsm.model), checked by the .vs kernel (vs.vsm.kernel), and run by vs.vsm.run — a call-by-value evaluator
   of the kernel's own VsM.eval definition, not a second model. ONE number mode, Clojure's (PLAN §9 point 8): a small
   long allocates nothing, a long past the permanent box range is charged one box (an upper bound: program_runtime.vs
   cbox_i32 / mk_lng), a long overflow throws, a long division that does not divide is a Ratio. THE TALLY
   (docs/memory-model.md §THE TALLY, L24): a let-bound literal is freed at its fn body's toss and a returned one survives
   it. A type error is `stuck`, never `done`. NEGATIVE: what the model does not cover answers no claim (`noclaim` /
   `timeout`), never a value. The last deftest pins the runner to the kernel: one closed evaluation, stated as an Eq of
   kernel terms and proved by rfl. Red today: src/vs/vsm/ does not exist."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.vsm.kernel :as k]
            [vs.vsm.model :as m]
            [vs.vsm.run :as vr]
            [vs.vsm.tactic :as tac]))

;; ── helpers: the short form (§2.6: one vector per constructor, its head the constructor's name; m/term makes the
;;    kernel term)
(defn- lng [i] [:lit [:vlong i]])
(defn- prim [op & args] [:prim op (vec args)])
(defn- run
  "one closed program: `entry` evaluated with the given code table, host oracle and fuel"
  ([entry] (run entry {}))
  ([entry {:keys [code host fuel] :or {code {} host {} fuel 10000}}]
   (vr/run {:prog {:code code :vars {} :entry entry}
            :grant {:caps ["wasi:cli/environment"] :constraints []}
            :host host
            :fuel fuel})))
(defn- allocs [r] (reduce + (get-in r [:cost :allocs])))
(defn- app* [f & as] (reduce (fn [acc a] [:app acc a]) f as))

;; ── the universe
(deftest the-universe-is-checked
  (let [env (m/env)]
    (doseq [c ["VsM.V" "VsM.B" "VsM.Heap" "VsM.Cost" "VsM.Ev" "VsM.Ans" "VsM.E" "VsM.Es" "VsM.Prog" "VsM.Grant"
               "VsM.eval" "VsM.observe" "VsM.evalClosed" "VsM.answerOf"]]
      (is (some? (k/infer env [:const c []])) c))
    (testing "8 slot kinds and 16 block kinds, in the spec's append-only order"
      (is (= 8 (count (k/ctors env "VsM.V"))))
      (is (= 16 (count (k/ctors env "VsM.B")))))
    (testing "E and Es are one mutual block: the kernel refuses nested inductives"
      (is (= #{"VsM.E" "VsM.Es"} (set (k/mutual-group env "VsM.E")))))
    (is (= 16 (count (get-in (run (lng 0)) [:cost :allocs]))) "one count per vs.memstat class")))

(deftest there-is-no-mode
  ;; one number mode (PLAN §9 point 8): a program carries no mode, and VsM declares no VsM.Mode
  (let [env (m/env)]
    (is (= ["code" "vars"] (k/fields env "VsM.Prog")))
    (is (thrown? Exception (k/infer env [:const "VsM.Mode" []])))))

;; ── numbers, Clojure's
(deftest a-small-long-add-allocates-nothing
  (let [r (run (prim :add (lng 1) (lng 2)))]
    (is (= :done (:ans r)))
    (is (= 3 (:value r)))
    (is (= 0 (allocs r)))))

(deftest a-long-past-the-box-range-is-charged-one-box
  ;; 65536 is past cbox_i32's permanent wide table [-1024, 65535]: the model charges the box the memo may make
  (let [r (run (prim :add (lng 65535) (lng 1)))]
    (is (= 65536 (:value r)))
    (is (= 1 (allocs r))))
  (is (= 0 (allocs (run (prim :add (lng -1025) (lng 1))))) "-1024 is in the table"))

(deftest overflow-throws
  ;; the class is the one the differential check pins against the compiled program (§2.6)
  (let [r (run (prim :add (lng 9223372036854775807) (lng 1)))]
    (is (= :done (:ans r)))
    (is (str/includes? (str (:thrown r)) "ArithmeticException"))
    (is (nil? (:value r)))))

(deftest long-division-is-a-ratio
  (let [r (run (prim :div (lng 1) (lng 2)))]
    (is (= (/ 1 2) (:value r)) "a Ratio (this test namespace is in Clojure's mode too), never 0.5: the JavaScript answer is a compatibility function's, not a mode")
    (is (pos? (allocs r)) "a Ratio is a block (bexact)"))
  (is (= 2 (:value (run (prim :div (lng 4) (lng 2))))) "an exact division is a long"))

;; ── the tally: scopes, holds, drops, the toss
(def let-count-code
  ;; code 0: (fn [] (let [v [1 2]] (count v)))
  {0 [:let1 (prim :vector (lng 1) (lng 2)) (prim :count [:loc 0])]})
(def return-vec-code
  ;; code 0: (fn [] [100000 200000])
  {0 (prim :vector (lng 100000) (lng 200000))})

(deftest a-dropped-literal-is-freed-at-its-scopes-toss
  (let [r (run [:app [:lam 0 0 []] []] {:code let-count-code})
        c (:cost r)]
    (is (= 2 (:value r)))
    (is (pos? (allocs r)))
    (is (= (allocs r) (:frees c)) "everything the body allocated and did not return is freed at the toss")
    (is (= 0 (:live c)))
    (is (= (:holds c) (:drops c)) "the holds the body placed are all dropped")
    (is (<= 1 (:scopes c)) "the fn body's scope materialized: it logged a block")))

(deftest a-returned-literal-survives-the-toss
  (let [r (run [:app [:lam 0 0 []] []] {:code return-vec-code})
        c (:cost r)]
    (is (= [100000 200000] (:value r)))
    (is (= 0 (:frees c)) "the vector and its element boxes are the result's")
    (is (= (allocs r) (:live c)))
    (is (<= (:live c) (:peak c)))))

;; ── stuck, and the answers that are no claim
(deftest a-type-error-is-stuck-not-done
  (let [r (run (prim :add [:lit [:vkw "a"]] (lng 1)))]
    (is (= :stuck (:ans r)))
    (is (not (str/blank? (:class r))) "the class VS throws, which the differential check compares")))

(deftest unmodelled-is-noclaim-never-done
  (let [r (run (prim :spawn (lng 0)))]
    (is (= :noclaim (:ans r)))
    (is (not (str/blank? (:why r))))
    (is (nil? (:value r)))))

(deftest out-of-fuel-is-timeout
  (let [r (run [:loop1 [] [:recur1 []]] {:fuel 50})]
    (is (= :timeout (:ans r)))
    (is (nil? (:value r)))))

;; ── host calls are trace events (theorem 5's)
(deftest a-host-call-is-a-trace-event
  (let [call [:host "wasi:cli/environment" "get-environment" []]
        r (run call {:host {"wasi:cli/environment/get-environment" []}})]
    (is (= :done (:ans r)))
    (is (= [] (:value r)))
    (is (some #(and (= :host (:ev %)) (= "wasi:cli/environment" (:cap %)) (= "get-environment" (:op %)))
              (:trace r))))
  (testing "an oracle with no answer is no claim, and the event is still in the trace"
    (let [r (run [:host "wasi:cli/environment" "get-environment" []] {:host {}})]
      (is (= :noclaim (:ans r)))
      (is (some #(= :host (:ev %)) (:trace r))))))

;; ── the runner and the kernel compute the same answer
(deftest the-kernel-agrees-with-the-runner
  (let [e (prim :add (lng 1) (lng 2))
        env (m/env)
        one [:succ [:zero]]
        lhs (app* [:const "VsM.answerOf" []] (app* [:const "VsM.evalClosed" []] [:nat 100] (m/term e)))
        rhs (app* [:const "Option.some" [one]] [:const "VsM.D" []] (m/datum 3))
        stmt (app* [:const "Eq" [one]] (app* [:const "Option" [one]] [:const "VsM.D" []]) lhs rhs)
        r (tac/prove env "u6.kernel_add_one_two" stmt '[(rfl)])]
    (is (= 3 (:value (run e))))
    (is (nil? (:error r)) (pr-str (:error r)))
    (is (empty? (k/axioms-of (:env r) "u6.kernel_add_one_two")) "proved by conversion, no axiom")))
