;; vs-test-timeout: 600
(ns u7-long-buffer-claims-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.3) over THE LONG BUFFER (analyzer.vs zl-loop-site): a loop
   whose owned accumulator of longs the analyzer builds in a raw array still proves the claim its definition
   declares. The certificate is read from the loop as written (vs.cost.infer zl-site-else), as ZH's door is read as
   the conj; what runs allocates less, so the pin agrees with that bound.

   The two definitions are the scoreboard's rows as test/perf/scoreboard/prim_rows.clj writes them, each with its
   ^:balanced. MEASURED before (2026-12-19, pair 3f989171cb966781, the first pair with the long buffer): this file
   did not compile — `vs.cost: …/map-assoc does not prove its claim balanced: any` — and neither did the board."
  {:vs.cost/certs true}
  (:require [vs.cost.check :as check]
            [vs.cost.pin :as pin]
            [clojure.test :refer [deftest is]]))

(defn ^:balanced map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn ^:balanced vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
;; an outer local in the element: the site's test reads it, and its other arm is ZH's loop
(defn ^:balanced vec-scaled [n k] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (* i k))) (count v))))

;; the loops that answer what they built: the buffer, then the collection made from it at the exit. No claim (a
;; definition that hands its collection out keeps it); the namespace asks for their certificates
(defn vec-ret [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))
(defn map-ret [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i i)) m)))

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

;; a loop of no trips makes no more blocks than the loop as written is bound to: the buffer alone, and the empty
;; collection itself at the exit. MEASURED before (pair 91a4d72e8b862b93): vec-ret made 9 blocks at n = 0 through
;; rt-arr-vec against the bound's 13/2 (`:failed [:bound]`), map-ret 12 through a transient of {}
(deftest a-returned-collection-stays-within-the-as-written-bound
  (is (= [] (vec-ret 0)))
  (is (= {} (map-ret 0)))
  (is (= [0 1 2] (vec-ret 3)))
  (is (= {0 0, 1 1, 2 2} (map-ret 3)))
  (doseq [n [0 1 10 1000]]
    (let [p (pin/pin! (check/cert-of #'vec-ret) vec-ret [n])] (is (:ok p) (pr-str p)))
    (let [p (pin/pin! (check/cert-of #'map-ret) map-ret [n])] (is (:ok p) (pr-str p)))))
