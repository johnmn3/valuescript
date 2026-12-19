;; vs-test-timeout: 600
(ns u7-long-buffer-claims-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.3) over THE LONG BUFFER (analyzer.vs zl-loop-site): a loop
   whose owned accumulator of longs the analyzer builds in a raw array still proves the claim its definition
   declares. The certificate is read from the loop as written (vs.cost.infer zl-site-else), as ZH's door is read as
   the conj; what runs allocates less, so the pin agrees with that bound.

   The two definitions are the scoreboard's rows as test/perf/scoreboard/prim_rows.clj writes them, each with its
   ^:balanced. MEASURED before (2026-12-19, pair 3f989171cb966781, the first pair with the long buffer): this file
   did not compile — `vs.cost: …/map-assoc does not prove its claim balanced: any` — and neither did the board."
  (:require [vs.cost.check :as check]
            [vs.cost.pin :as pin]
            [clojure.test :refer [deftest is]]))

(defn ^:balanced map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn ^:balanced vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
;; an outer local in the element: the site's test reads it, and its other arm is ZH's loop
(defn ^:balanced vec-scaled [n k] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (* i k))) (count v))))

(deftest the-rows-answer-as-written
  (is (= 1000 (map-assoc 100000)))
  (is (= 7 (map-assoc 7)))
  (is (= 100000 (vec-conj 100000)))
  (is (= 130000 (vec-conj 130000)) "past the buffer's last size")
  (is (= 5000 (vec-scaled 5000 3))))

(deftest each-certificate-checks-and-proves-balanced
  (doseq [[nm v] [["map-assoc" #'map-assoc] ["vec-conj" #'vec-conj] ["vec-scaled" #'vec-scaled]]]
    (let [r (check/check (check/cert-of v))]
      (is (:ok r) (str nm " " (pr-str (:refused r))))
      (is (some #(= :balanced (first %)) (:claims (check/parse (check/cert-of v)))) nm))))

(deftest the-pins-agree-with-the-bounds
  (doseq [n [0 1000 100000]]
    (let [p (pin/pin! (check/cert-of #'map-assoc) map-assoc [n])] (is (:ok p) (pr-str p)))
    (let [p (pin/pin! (check/cert-of #'vec-conj) vec-conj [n])] (is (:ok p) (pr-str p))))
  (let [p (pin/pin-balanced! (check/cert-of #'map-assoc) map-assoc [1000] [10000])] (is (:ok p) (pr-str p)))
  (let [p (pin/pin-balanced! (check/cert-of #'vec-conj) vec-conj [1000] [10000])] (is (:ok p) (pr-str p))))
