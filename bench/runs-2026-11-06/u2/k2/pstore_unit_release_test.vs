;; pstore_unit_release_test.vs — c-speed U2.0 product 5, K2's failing command (brief §3 K2, lines 744-746): 100,000
;; asets of STRINGS and of VECTORS (blocks the tally frees, never boxed numbers — K7's box table keeps those, brief
;; :737-738) into an array made INSIDE a future's unit, the array returned across the unit's end, and live blocks read
;; after it. Design: u2/k2/design.md.
;;
;; TODAY (pair 3261508d85821993): every overwritten slot value is released into the RUN's scope — program_runtime.vs
;; pstore (25273-25277) calls tally_release old 1 → tally.vs tl_keep_rel (2829-2830) → tl_keep_run (2655-2665), held
;; once and never let go — so each store loop below leaves every superseded value live after the unit (MEASURED:
;; +99,989 / +399,998 blocks over the controls, u2/k2/runs/probe_today.out; the bounds below fail). UNDER K2 (design.md §2): the array's data block carries the open outermost unit's tag (rt-acc-sized, design.md §2.2),
;; so its overwrites release into that unit's ROOT scope (tl_keep_rel bottom 2) and the unit's toss frees them: what is
;; live after the unit is the array and its last 100 values, back to the control's level.
;;
;; The measurements are taken BETWEEN top-level forms, as pmap_release_test.vs reads them: a form's own garbage is gone
;; at its end, so what a later form still sees live is what was kept. The bounds compare each store loop with its
;; control (the same values made in the same kind of future and held only in a loop local), so a retention the store
;; rule does not cause (K1, K7) cannot move this test either way.
(ns pstore-unit-release-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))

(def n 100000)
(def w 100)

(defn- s-of [i] (str "pstore-unit-release-string-" i))
(defn- v-of [i] (vector (str "pstore-unit-release-a-" i) (str "pstore-unit-release-b-" i)))

;; the controls: the values made and dropped, held only by a loop local — nothing is stored
(defn- local-strings [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (s-of i)) x)))
(defn- local-vectors [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (v-of i)) x)))

;; the store loops: ONE array, made by the loop's own fn (so inside the future's unit), k stores over its w slots
(defn- fill-strings [k slots]
  (let [a (object-array slots)]
    (loop [i 0] (if (< i k) (do (aset a (rem i slots) (s-of i)) (recur (inc i))) a))))
(defn- fill-vectors [k slots]
  (let [a (object-array slots)]
    (loop [i 0] (if (< i k) (do (aset a (rem i slots) (v-of i)) (recur (inc i))) a))))

;; slot j holds the value of the LAST store into it: i = n - w + j (n is a multiple of w)
(defn- slots-hold? [a f] (every? true? (map (fn [j] (= (aget a j) (f (+ (- n w) j)))) (range w))))

(def b0 (live-blocks))
(def r-cs @(future (local-strings n)))
(def b1 (live-blocks))
(def r-s @(future (fill-strings n w)))
(def b2 (live-blocks))
(def r-cv @(future (local-vectors n)))
(def b3 (live-blocks))
(def r-v @(future (fill-vectors n w)))
(def b4 (live-blocks))

(deftest strings-stored-inside-a-future-let-go-at-its-end
  (testing "control: 100,000 strings made inside a future and held only by a loop local leave nothing behind"
    (is (= (s-of (dec n)) r-cs))
    (is (< (- b1 b0) 1000)))
  (testing "100,000 strings stored over 100 slots of an array made inside the future: within 2,000 blocks of the control"
    (is (< (- (- b2 b1) (- b1 b0)) 2000)))
  (testing "after the unit every slot reads its last string"
    (is (= w (alength r-s)))
    (is (slots-hold? r-s s-of))))

(deftest vectors-stored-inside-a-future-let-go-at-its-end
  (testing "control: 100,000 two-string vectors made inside a future and held only by a loop local leave nothing behind"
    (is (= (v-of (dec n)) r-cv))
    (is (< (- b3 b2) 1000)))
  (testing "100,000 vectors stored over 100 slots of an array made inside the future: within 2,000 blocks of the control"
    (is (< (- (- b4 b3) (- b3 b2)) 2000)))
  (testing "after the unit every slot reads its last vector, both strings intact"
    (is (= w (alength r-v)))
    (is (slots-hold? r-v v-of))))
