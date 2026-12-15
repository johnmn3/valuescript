;; vs-test-timeout: 300
;; gaps: TS-U7.4
(ns u7-pin-exceeded-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.5, §2.7): every claim has a MEASURED pin, and a measurement over
   the bound fails. A certificate that claims zero blocks for a function that builds a vector — checked or not — fails
   its pin, and assert-pin! throws :vs.cost/pin-exceeded with both numbers; a function that keeps what it builds fails
   the balanced pin (its kept blocks grow with n); every axiom row names the pin that measures it and the code it was
   read from. Red today: vs.cost.pin and vs.cost.axioms do not exist (steps 1, 2)."
  (:require [vs.cost.axioms :as axioms]
            [vs.cost.pin :as pin]
            [clojure.test :refer [deftest is]]))

(defn builds [n] (count (vec (range n))))
(def kept (atom []))
(defn keeps [n] (dotimes [i n] (swap! kept conj [i i])) (count @kept))

;; a certificate as the checker would read it, claiming nothing is allocated (§2.6's lines; the CIR is not consulted
;; by the pin, which measures the call)
(def zero-cert
  (str "cost v1 resources=blocks axioms=" (axioms/axioms-id) "\n"
       "cost cir [0 :defn \"u7-pin-exceeded-test/builds\" [\"n\"] [1 :any \"hand-written\"]]\n"
       "cost bound blocks 0\n"
       "cost kept blocks 0\n"
       "cost claim no-alloc\n"))

(deftest a-measurement-over-the-bound-fails-the-pin
  (let [p (pin/pin! zero-cert builds [5000])]
    (is (not (:ok p)))
    (is (pos? (:measured p)))
    (is (= [0 1] (:bound p))))
  (let [e (try (pin/assert-pin! zero-cert builds [5000]) nil (catch Exception e e))
        d (:vs.cost/pin-exceeded (ex-data e))]
    (is (some? e) "a pin over its bound throws")
    (is (pos? (:measured d)))
    (is (= :no-alloc (:claim d)))))

(deftest a-growing-kept-set-fails-balanced
  (reset! kept [])
  (let [cert (str "cost v1 resources=blocks axioms=" (axioms/axioms-id) "\n"
                  "cost cir [0 :defn \"u7-pin-exceeded-test/keeps\" [\"n\"] [1 :any \"hand-written\"]]\n"
                  "cost kept blocks 1\n"
                  "cost claim balanced\n")
        p (pin/pin-balanced! cert keeps [1000] [10000])]
    (is (not (:ok p)) (pr-str p))))

(deftest every-axiom-row-names-its-pin
  (is (seq axioms/rows))
  (doseq [[k row] axioms/rows]
    (is (string? (:pin row)) (pr-str k))
    (is (string? (:why row)) (pr-str k))
    (is (contains? row :blocks) (pr-str k)))
  (is (re-matches #"sha256:[0-9a-f]{64}" (axioms/axioms-id))))
