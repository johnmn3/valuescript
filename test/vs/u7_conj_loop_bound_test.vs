;; vs-test-timeout: 300
(ns u7-conj-loop-bound-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.4): a counted loop that conj's once an iteration gets a LINEAR
   bound inferred — its only size term is n, with a positive coefficient carried by the loop's potential p.N (rule R7)
   — the checker accepts its certificate, a declared bound above it holds and one below it does not, and the pin
   harness measures at most the bound at three sizes. No constant is written here: the bound is the inference's
   (rule 19).

   Green 2026-12-16 on the probe pair pmt5 (ts/unit-7 8b9dca7a614), 17 passed. On pmt4 (cc6e40182ee) the loop read
   no bound, (:none lp) :any: the analyzer's ZH had made it a transient loop, which cir-of now reads back as written
   (U7 §2.3, amended 2026-12-16)."
  {:vs.cost/certs true}
  (:require [vs.cost.check :as check]
            [vs.cost.infer :as infer]
            [vs.cost.pin :as pin]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(defn conj-loop [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))

(defn- lp-lines [cert] (filter #(str/starts-with? % "cost lp p.") (str/split-lines cert)))
(defn- cir-of [cert]
  (read-string (subs (first (filter #(str/starts-with? % "cost cir ") (str/split-lines cert))) 9)))
(defn- pos-rat? [[num den]] (and (pos? num) (pos? den)))
(defn- bump [lf d]   ;; every term of lf moved by d (a [num den] rational, added term by term)
  (let [add (fn [[a b]] [(+ (* a (second d)) (* (first d) b)) (* b (second d))])]
    {:const (add (:const lf)) :coef (into {} (map (fn [[k v]] [k (add v)]) (:coef lf)))}))

(deftest a-conj-loop-gets-a-linear-bound
  (let [cert (check/cert-of #'conj-loop)
        r (check/check cert)
        b (:bound r)]
    (is (:ok r) (pr-str (:refused r)))
    (is (= #{"n"} (set (keys (:coef b)))) "the bound is a form in n alone")
    (is (pos-rat? (get (:coef b) "n")) "each iteration conj's: the coefficient on n is positive")
    (is (= 1 (count (lp-lines cert))) "one counted loop, one potential p.N (R7)")
    ;; the certificate's solution is the solver's least solution of the generated program
    (let [lp (infer/constraints (cir-of cert) nil {} nil)
          sol (infer/solve lp)]
      (is (nil? (:none lp)))
      (is (= sol (:lp (infer/parse-certificate cert)))))))

(deftest a-declared-bound-is-checked-against-the-inferred-one
  (let [b (:bound (check/check (check/cert-of #'conj-loop)))
        above (bump b [1 1])
        n-coef (get (:coef b) "n")
        below (assoc-in b [:coef "n"] [(dec (first n-coef)) (second n-coef)])]
    (is (infer/holds? [:alloc above] b))
    (is (not (infer/holds? [:alloc below] b)))
    (is (not (infer/holds? [:no-alloc] b)))
    (is (not (infer/holds? [:alloc above] nil)) "no bound proves no declared bound")))

(deftest the-pin-agrees-with-the-bound
  (let [cert (check/cert-of #'conj-loop)
        ps (mapv (fn [n] (pin/pin! cert conj-loop [n])) [0 1000 100000])]
    (doseq [p ps] (is (:ok p) (pr-str p)))
    (is (< (:measured (nth ps 1)) (:measured (nth ps 2))) "it allocates, and more for a larger n")
    (is (= 100000 (conj-loop 100000)))))

;; the bound is read from the loop as written; what runs is ZH's (the transient write door: transient, the door, its
;; rt-same? test, persistent!), so its σ is measured against the as-written σ bound too
(deftest the-sigma-pin-agrees-with-the-bound
  (let [cert (check/cert-of #'conj-loop)]
    (doseq [n [1000 100000]]
      (let [p (pin/pin-sigma! cert conj-loop [n])]
        (is (:ok p) (pr-str p))))))
