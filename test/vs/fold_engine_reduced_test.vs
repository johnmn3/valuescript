;; fold_engine_reduced_test.vs — C2 (2026-11-09, STATUS-CLOJURE-RUNTIME entry 5 C / entry 10 item 7): the fold engine's
;; ordered combine at a reduced partial (core.vs prog-h-fold-slices). A reducef that answers `reduced` inside slice i
;; ends the combine there, and the stop must carry acc — the seed (combinef) and the partials of slices 0..i-1 —
;; combined with the reduced value, as the serial fold's reduced answer carries everything reduced before it.
;; MEASURED on bfbf1d2b221250a6 (the sources of coord/pair4 @ 782291fb): (fold 5 + rf (vec (range 10))) 11, the serial
;; reduce 21; (fold 2 + rf (vec (range 10))) 6; (fold 5 + rf (range 10)) 11; the one-slice (fold 1000 cf rf (vec (range
;; 1 10))) 121 while its lazy twin — whose slice runs prog--reduce--3, which unwraps, so the combine saw a plain
;; partial — 221. `fold` is spelled clojure.core/fold: the bare name does not resolve in a program on that builder
;; (`Unable to resolve symbol: fold`; fold_par_test.vs is WALLED there at `split` the same way), and this file must
;; compile where the defect is measured.
(ns fold-engine-reduced-test
  (:require [clojure.test :refer [deftest is testing]]))

(def rf (fn [a x] (if (= x 7) (reduced a) (+ a x))))
(def cf (fn ([] 100) ([a b] (+ a b))))

(deftest fold-reduced-in-a-later-slice-keeps-the-earlier-partials
  (testing "the serial reference"
    (is (= 21 (reduce rf 0 (range 10)))))
  (testing "a reduced in slice i>0 combines acc (the seed and every earlier slice) with the reduced value, as the serial fold"
    (is (= 21 (clojure.core/fold 5 + rf (vec (range 10)))) "two slices of 5: slice 0 → 10, slice 1 reduces at 7 holding 11 → 21")
    (is (= 21 (clojure.core/fold 2 + rf (vec (range 10)))) "five slices of 2: 1 + 5 + 9, then slice 3 reduces at 7 holding 6 → 21")
    (is (= 21 (clojure.core/fold 5 + rf (range 10))) "a kind-1 range splits by arithmetic: the same answer"))
  (testing "one slice with a non-identity (combinef): the vector arm and its lazy twin agree — both carry the seed"
    (is (= (clojure.core/fold 1000 cf rf (map identity (range 1 10)))
           (clojure.core/fold 1000 cf rf (vec (range 1 10)))))
    (is (= 221 (clojure.core/fold 1000 cf rf (vec (range 1 10)))) "(cf 100 (reduce rf (cf) [1 2 3 4 5 6])) = (cf 100 121)")))
