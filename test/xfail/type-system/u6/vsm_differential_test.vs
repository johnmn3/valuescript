;; vs-test-timeout: 600
;; gaps: TS-U6.9 TS-U6.10
(ns vsm-differential-test
  "U6 step 6 (docs/type-system/U6-vsm-model.md §2.6): the differential check, ansatz's method (clj_check.clj
   model-verdict) applied to VsM, all in VS and in one process. The VS side observes a compiled call: its value or the
   class it throws, its allocations per size class (vs.memstat/lap!, class-count 16) and THE TALLY's holds and drops
   (vs.memstat/tally). The model side runs the translated term with vs.vsm.run. Each call is :agree :throws :no-claim
   :model-bug :resource, then the cost verdict (:cost-bug when a measured class count exceeds the model's: the model's
   cost is an upper bound, one-directional as its values are). A row carries the compiled fn and its form, so no eval
   is needed. NEGATIVE: a deliberately wrong model (:mutant) must read model-bug > 0 — a check that cannot fail is no
   check — and a long overflow wraps on both sides (PLAN §3a: + is i64.add), :agree, never :throws. The wrap rows and
   the seed rows' wrap edges agree only after unit N: today's compiler throws on long overflow. Red today:
   src/vs/vsm/ does not exist."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.vsm.check :as chk]
            [vs.vsm.observe :as obs]
            ;; the :def row's compiled side: a program holds only the namespaces it links (no eval here), so the
            ;; definition the row names is observed only when its namespace is required
            [eve.bin]))

;; seed rows: the compiled fn and its form side by side (§2.6); a :def row names a recorded definition in a namespace
;; without the marker (eve.bin/varint-len, vendor/eve/src/eve/bin.cljc:172)
(def rows
  [{:fn (fn [x y] (+ x y)) :form '(fn [x y] (+ x y)) :params '[[x :long] [y :long]] :runs 40 :max-no-claim 0.0}
   {:fn (fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
    :form '(fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
    :params '[[n :small-nat]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [x] (let [v [x x]] (count v))) :form '(fn [x] (let [v [x x]] (count v)))
    :params '[[x :long]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [m k] (get (assoc m k 1) k)) :form '(fn [m k] (get (assoc m k 1) k))
    :params '[[m :small-map] [k :keyword]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [n] (let [a (atom 0)] (dotimes [i n] (swap! a + i)) @a))
    :form '(fn [n] (let [a (atom 0)] (dotimes [i n] (swap! a + i)) @a))
    :params '[[n :small-nat]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [x y] (/ x y)) :form '(fn [x y] (/ x y)) :params '[[x :long] [y :nonzero-long]] :runs 20
    :max-no-claim 0.0}
   {:def "eve.bin/varint-len" :params '[[n :nat]] :runs 20 :max-no-claim 0.0}])

;; ── the observer (TS-U6.10)
(deftest the-observer-reports-value-and-allocations
  (let [r (obs/observe (fn [x] [x x]) [100000])]
    (is (= {:ok [100000 100000]} (:result r)))
    (is (= 16 (count (:allocs r))) "one count per vs.memstat class")
    (is (pos? (reduce + (:allocs r))) "the vector is built")
    (is (= 2 (count (:c15 r))) "class 15's grown and shrunk bytes")
    (is (every? #(contains? (:tally r) %) [:holds :drops :freed]))))

(deftest the-observer-reports-a-throw-by-class
  ;; quot is i64.div_s; its divide-by-zero trap surfaces as ArithmeticException (PLAN §3a)
  (let [r (obs/observe (fn [x] (quot x 0)) [7])]
    (is (string? (get-in r [:result :thrown])))
    (is (nil? (get-in r [:result :ok])))))

(deftest the-scope-allowance-is-measured
  ;; what one materialized scope allocates, measured, never assumed (U6 §5): a 16-vector of counts
  (println "VSM-ANSWER-ALLOWANCE:" (str/join " " (chk/answer-allowance)))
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
    (is (empty? (:over-no-claim c)) (str "every row within its :max-no-claim; the no-claims by reason: "
                                         (pr-str (:no-claims c))))))

(deftest a-mutant-model-is-caught
  (let [c (chk/check-rows (mapv #(assoc % :mutant :add-off-by-one) (take 1 rows)))]
    (is (pos? (:model-bug c)))))

(deftest overflow-wraps-on-both-sides
  ;; green after unit N. quot of -2^63 by -1 answers -2^63 on both sides: the JVM's answer and the wrapping (- a)'s,
  ;; decided (UN-one-number-system.md §2.1, the "quot at the edge" row; U6 §7 Q11)
  (let [row {:fn (fn [x] (+ x 1)) :form '(fn [x] (+ x 1)) :params '[[x :long]] :runs 1
             :inputs [[9223372036854775807]] :max-no-claim 0.0}
        c (chk/check-rows [row])]
    (is (= 1 (:agree c)) "both sides answer -9223372036854775808")
    (is (= 0 (:throws c)) "nothing throws: checked arithmetic is asked for by name")
    (is (= 0 (:model-bug c))))
  (let [row {:fn (fn [x y] (quot x y)) :form '(fn [x y] (quot x y)) :params '[[x :long] [y :long]] :runs 1
             :inputs [[-9223372036854775808 -1]] :max-no-claim 0.0}
        c (chk/check-rows [row])]
    (is (= 1 (:agree c)) "both sides answer -9223372036854775808")
    (is (= 0 (:model-bug c)))))

(deftest the-verdict-line-is-printed
  (let [l (chk/verdict-line {:rows 3 :agree 50 :throws 2 :no-claim 0 :model-bug 0 :cost-bug 0 :resource 0})]
    (is (str/starts-with? l "VSM-DIFF: rows 3 agree 50 throws 2 no-claim 0 model-bug 0 cost-bug 0 resource 0"))))
