(ns k6-map-n-colls-test
  (:require [clojure.test :refer [deftest is testing]]))
;; vs-test-timeout: 1200 — a compile on THE DEFAULT CORE walls at the default 60 s (MEASURED 2026-12-05 9:05 PM ET:
;; WALLED(compile rc 124: timeout 60s)): the front reads every surface source for its own names first

;; K6, on THE DEFAULT CORE (every bare core name here is cohost.core's): map over three or more colls. MEASURED before
;; (2026-12-05, a probe program on wt-premint's CLI): (map vector [1 2] [3 4] [5 6]) and the four-coll call threw
;; "Don't know how to create ISeq from: object" while the 2-coll map and mapv answered — core.vs prog-h-hof-lzsrcs,
;; whose sources were a SEQ view of each coll's items. It tripped the cohost family's records write at its first unit.

(deftest map-over-three-and-more-colls
  (testing "vectors, lists and a lazy coll, up to the shortest"
    (is (= [[1 3 5] [2 4 6]] (map vector [1 2] [3 4] [5 6])))
    (is (= [[1 3 5 :x] [2 4 6 :y]] (map vector [1 2] [3 4] [5 6] [:x :y])))
    (is (= [9 12] (map + (list 1 2) (list 3 4) (list 5 6))))
    (is (= [[0 3 5] [1 4 6]] (map vector (range) [3 4] [5 6])))
    (is (= [[1 3 5]] (map vector [1 2] [3] [5 6]))))
  (testing "it stays a seq the core reads"
    (is (= [1 3 5] (first (map vector [1 2] [3 4] [5 6]))))
    (is (= 2 (count (map vector [1 2] [3 4] [5 6]))))
    (is (= [[1 3 5] [2 4 6]] (vec (map vector [1 2] [3 4] [5 6])))))
  (testing "apply, mapcat and mapv over three colls"
    (is (= [[1 3 5] [2 4 6]] (apply map vector [[1 2] [3 4] [5 6]])))
    (is (= [1 3 5 2 4 6] (mapcat list [1 2] [3 4] [5 6])))
    (is (= [[0 3 5] [1 4 6]] (mapv vector (range 2) [3 4] [5 6])))))
