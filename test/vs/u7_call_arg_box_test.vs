;; vs-test-timeout: 300
(ns ^{:vs/repl true} u7-call-arg-box-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.4b S7): a number in raw flight passed as a call's argument is
   boxed on its way into the callee's generic entry, and the certificate carries that box at the box's row. A parameter
   is its own box, already made, and a constant in -1024..65535 a permanent one; neither is charged.

   MEASURED before (2026-12-16, the probe pair pmt4, ts/unit-7 cc6e40182ee): down3 below was certified bound 0 — the
   self call solved at zero (R12) — and read 68,899 blocks at n = 100,000 (class 3 34,464, class 5 34,435: a box of each
   m past 65,535), 0 at n = 1,000. With S7 its self call carries the box, the recursion allocates, and it has no bound
   (`cost none :recursion`): a claim of ^:no-alloc on it is refused. A recursion that passes no number (settle) still
   solves at zero, and a caller that boxes into a callee it does not recurse through is bounded and measured within it."
  {:vs.cost/certs true}
  (:require [vs.cost.check :as check]
            [vs.cost.pin :as pin]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(defn down3 [n] (if (< n 1) 0 (let [m (dec n)] (down3 m))))
(defn ^:no-alloc settle [done?] (if done? 0 (settle true)))
(defn id-of [x] x)
(defn hand-on [n] (let [m (inc n)] (id-of m)))

(defn- none-line [cert] (first (filter #(str/starts-with? % "cost none ") (str/split-lines cert))))
(defn- refusal [form] (:vs.cost/refused (ex-data (ex-cause (try (eval form) nil (catch Exception e e))))))

(deftest a-recursion-that-boxes-its-argument-has-no-bound
  (is (= 0 (down3 100000)))
  (is (< 0 (:blocks (pin/measure (fn [] (down3 100000))))) "the box a zero bound would have hidden")
  (let [cert (check/cert-of #'down3)]
    (is (str/starts-with? (str (none-line cert)) "cost none :recursion") (str (none-line cert)))
    (is (:ok (check/check cert)) "a none certificate is a valid certificate"))
  (let [r (refusal '(defn ^:no-alloc down4 [n] (if (< n 1) 0 (let [m (dec n)] (down4 m)))))]
    (is (some? r) "the claim the box breaks must be refused, not compiled")
    (is (= :no-alloc (:claim r)))))

(deftest a-recursion-that-passes-no-number-is-no-alloc
  (let [cert (check/cert-of #'settle)
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (check/lf-zero? (:bound r)))
    (let [p (pin/pin! cert settle [false])]
      (is (:ok p) (pr-str p))
      (is (= 0 (:measured p))))))

(deftest a-call-that-boxes-is-bounded
  (let [cert (check/cert-of #'hand-on)
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (nil? (none-line cert)) (str (none-line cert)))
    (doseq [n [0 1000 100000]]                       ;; 100,000: m past 65,535, boxed into id-of
      (let [p (pin/pin! cert hand-on [n])]
        (is (:ok p) (str "hand-on " n ": " (pr-str p)))))
    (is (= 100001 (hand-on 100000)))))
