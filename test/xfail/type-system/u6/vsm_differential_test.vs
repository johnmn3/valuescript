;; vs-test-timeout: 600
;; gaps: TS-U6.9 TS-U6.10
(ns vsm-differential-test
  "U6 step 5 (docs/type-system/U6-vsm-model.md §2.6): the differential check, ansatz's method (clj_check.clj
   model-verdict) applied to VsM — VsM's evaluation against what the compiled program does under `bin/vs run`, on
   generated inputs. The VS side observes a call: its value or the class it throws, its allocations per size class
   (vs.memstat/lap!, class-count 16) and THE TALLY's holds and drops (vs.memstat/tally). The JVM side evaluates the
   translated term and classifies each call :agree :throws :no-claim :model-bug :resource, then the cost verdict
   (:cost-bug when a measured class count exceeds the model's: the model's cost is an upper bound, one-directional as
   its values are). NEGATIVE: a deliberately wrong model (:mutant) must read model-bug > 0 — a check that cannot fail
   is no check. Red today: vs.toolchain.vsm-observe, vs.toolchain.vsm-check and src/vsm/ do not exist."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.vsm-observe :as obs]
            [vs.toolchain.vsm-check :as chk]))

;; seed rows: forms, so the check needs no fixture namespace (a :def row names a corpus definition instead)
(def rows
  [{:form '(fn [x y] (+ x y)) :params '[[x :long] [y :long]] :runs 40 :max-no-claim 0.0}
   {:form '(fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc))) :params '[[n :small-nat]]
    :runs 20 :max-no-claim 0.0}
   {:form '(fn [x] (let [v [x x]] (count v))) :params '[[x :long]] :runs 20 :max-no-claim 0.0}
   {:form '(fn [m k] (get (assoc m k 1) k)) :params '[[m :small-map] [k :keyword]] :runs 20 :max-no-claim 0.0}
   {:form '(fn [n] (let [a (atom 0)] (dotimes [i n] (swap! a + i)) @a)) :params '[[n :small-nat]] :runs 20
    :max-no-claim 0.0}
   {:def "vs.core/smoke-c" :params [] :runs 1 :max-no-claim 0.0}])

;; ── the observer (TS-U6.10)
(deftest the-observer-reports-value-and-allocations
  (let [r (obs/observe (fn [x] [x x]) [100000])]
    (is (= {:ok [100000 100000]} (:result r)))
    (is (= 16 (count (:allocs r))) "one count per vs.memstat class")
    (is (pos? (reduce + (:allocs r))) "the vector is built")
    (is (= 2 (count (:c15 r))) "class 15's grown and shrunk bytes")
    (is (every? #(contains? (:tally r) %) [:holds :drops :freed]))))

(deftest the-observer-reports-a-throw-by-class
  ;; this is a user namespace: a long overflow throws (docs/semantics.md:6-20)
  (let [r (obs/observe (fn [x] (+ x 1)) [9223372036854775807])]
    (is (string? (get-in r [:result :thrown])))
    (is (nil? (get-in r [:result :ok])))))

(deftest the-scope-allowance-is-measured
  ;; what one materialized scope allocates, measured, never assumed (U6 §5): a 16-vector of counts
  (let [a (chk/scope-allowance)]
    (println "VSM-SCOPE-ALLOWANCE:" (str/join " " a))
    (is (= 16 (count a)))
    (is (every? #(and (integer? %) (<= 0 %)) a))))

;; ── the check (TS-U6.9)
(deftest the-check-agrees-on-the-seed-rows
  (let [c (chk/check-rows rows)]
    (println (chk/verdict-line c))
    (is (= (count rows) (:rows c)))
    (is (pos? (:agree c)))
    (is (= 0 (:model-bug c)) (pr-str (:model-bugs c)))
    (is (= 0 (:cost-bug c)) (pr-str (:cost-bugs c)))
    (is (empty? (:over-no-claim c)) "every row within its :max-no-claim")))

(deftest a-mutant-model-is-caught
  (let [c (chk/check-rows (mapv #(assoc % :mutant :add-off-by-one) (take 1 rows)))]
    (is (pos? (:model-bug c)))))

(deftest the-verdict-line-is-printed
  (let [l (chk/verdict-line {:rows 3 :agree 50 :throws 2 :no-claim 0 :model-bug 0 :cost-bug 0 :resource 0})]
    (is (str/starts-with? l "VSM-DIFF: rows 3 agree 50 throws 2 no-claim 0 model-bug 0 cost-bug 0 resource 0"))))
