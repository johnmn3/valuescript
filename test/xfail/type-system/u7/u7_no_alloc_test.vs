;; vs-test-timeout: 300
;; gaps: TS-U7.1 TS-U7.2 TS-U7.4
(ns u7-no-alloc-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md): a ^:no-alloc definition is CHECKED — its certificate's bound is
   the zero form and the checker accepts it — and MEASURED at zero blocks by the pin harness (vs.memstat laps, class 15
   included), at a size past 65,535 where a boxed number would be a block. A ^:no-alloc claim on a definition that
   allocates is refused at compile time by name. Red today: vs.cost.check, vs.cost.pin and the analyzer's claim hook do
   not exist (spec §3 steps 2, 4, 5)."
  {:vs.cost/certs true}
  (:require [vs.cost.check :as check]
            [vs.cost.pin :as pin]
            [clojure.test :refer [deftest is]]))

(defn ^:no-alloc mix [a b] (bit-xor a (bit-and b 255)))
(defn ^:no-alloc long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))

;; the instrument's precondition: a window with nothing in it reads nothing (spec §3 step 2)
(deftest an-empty-lap-reads-zero
  (let [m (pin/measure (fn [] nil))]
    (is (= 0 (:blocks m)))
    (is (= 0 (:c15-grown m)))))

(deftest a-no-alloc-defn-is-certified
  (let [cert (check/cert-of #'mix)
        r (check/check cert)]
    (is (string? cert))
    (is (:ok r) (pr-str (:refused r)))
    (is (check/lf-zero? (:bound r)))
    (is (some #{[:no-alloc]} (:claims r)))))

(deftest a-no-alloc-loop-is-measured-at-zero
  (let [cert (check/cert-of #'long-add)]
    (is (:ok (check/check cert)))
    (doseq [n [0 1000 100000]]                       ;; 100,000: past 65,535, where a boxed long is a block
      (let [p (pin/pin! cert long-add [n])]
        (is (:ok p) (str "long-add " n ": " (pr-str p)))
        (is (= 0 (:measured p)))))
    (is (= 4999950000 (long-add 100000)))))

(deftest a-no-alloc-claim-on-an-allocating-defn-is-refused
  (let [e (try (eval '(defn ^:no-alloc grows [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v)))))
               nil
               (catch Exception e e))
        r (:vs.cost/refused (ex-data e))]
    (is (some? e) "the claim the body breaks must be refused, not compiled")
    (is (= :no-alloc (:claim r)))
    (is (= :exceeds (:why r)))
    (is (re-find #"grows" (str (:def r))))))
