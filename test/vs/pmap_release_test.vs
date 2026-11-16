;; pmap_release_test.vs — F-C1b (c-speed Unit 1, 2026-11-06; vs/bench/runs-2026-11-06/u1/impl-report.json "retention"
;; C1(b), vs/bench/runs-2026-11-06/u1/CHANGES.md §1): after a pmap over partitions completes and its result is dropped,
;; the partitions it was handed are let go.
;;
;; THE REFERENCE (core.vs prog-h-lzpmap-fill's note): the first item pushed into a fresh builder takes a hold no drop
;; gives back (tally.vs tally_store, the U4 arm — RULEHELD, released only by an overwrite), and pmap read coll through
;; three builders: the count of (take 1025 c), partition-all's chunks, and (mapv f b) per chunk. A partition kept that
;; way keeps every cell it realizes later. pmap now counts by a seq walk, builds its chunks and their results with
;; rt-vconj-lin, and keeps nothing.
;;
;; MEASURED on the shipped pair before the change (vs/bench/runs-2026-11-06/retention/c1b/p13t.out, this file's shapes:
;; 20,000 lines, partitions of 2,000): live blocks after the form, against before it — map over the partitions +28;
;; pmap over (partition-all 2000 lines) +20,037; over (vec (partition-all 2000 lines)) +20,030 (the retention probe
;; p11 pmap-vecofparts shape). A user-level copy of the fixed rows on the same pair (p12_pmap.vs e-fixed2) returned to
;; the map control's level.
;; The (vec …) shape keeps ONE partition whatever pmap does: `vec` of a delayed seq reads it through a builder (core.vs
;; prog--vec--1's rt-items), whose first push is the same hold — MEASURED e-fixed2-vec, +1 partition with the fixed
;; pmap copy, and n-vec-count1 / n-vec-count4 (a vec's first partition walked is kept, its last is not). Its bound
;; admits that one partition (2,000 cells and their carriers, about 2,300 blocks) and refuses pmap's 10.
;;
;; The measurements are taken BETWEEN top-level forms, as the retention probes read them: a form's own garbage is gone
;; at its end, so what a later form still sees live is what was kept.
(ns pmap-release-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))

(def lines (vec (map (fn [k] (str "station-" (rem k 400) ";" (rem k 99) ".5")) (range 20000))))

(def b-start (live-blocks))
(def r-map (reduce + 0 (map count (partition-all 2000 lines))))
(def b-map (live-blocks))
(def r-pmap (reduce + 0 (pmap count (partition-all 2000 lines))))
(def b-pmap (live-blocks))
(def r-vec (reduce + 0 (pmap count (vec (partition-all 2000 lines)))))
(def b-vec (live-blocks))
(def r-seq (reduce + 0 (pmap count (map identity (partition-all 2000 lines)))))
(def b-seq (live-blocks))

(deftest pmap-lets-go-of-its-partitions
  (testing "control: map over the same partitions keeps nothing (the instrument sees reclamation)"
    (is (= 20000 r-map))
    (is (< (- b-map b-start) 1000)))
  (testing "pmap over (partition-all 2000 lines): back to the control's level once the result is dropped (+20,037 before)"
    (is (= 20000 r-pmap))
    (is (< (- b-pmap b-map) 1000)))
  (testing "pmap over (vec (partition-all 2000 lines)) — p11 pmap-vecofparts: at the map control's bound (+20,030 before)"
    ;; c-speed U2.1 K1 (acc_append takes the store rule before the slot write): vec's builder no longer keeps its first
    ;; partition, so the bound that admitted one partition (< 5,000) is tightened to the control's (U2.1-CHANGES.md K1)
    (is (= 20000 r-vec))
    (is (< (- b-vec b-pmap) 1000)))
  (testing "pmap over a lazy seq of partitions that is not partition-all's own"
    (is (= 20000 r-seq))
    (is (< (- b-seq b-vec) 1000))))

(deftest pmap-semantics-hold
  (testing "order, over a vector and a lazy coll past one 1,024 chunk"
    (is (= (map inc (range 3000)) (pmap inc (range 3000))))
    (is (= (map inc (range 3000)) (pmap inc (vec (range 3000)))))
    (is (= [2 3 4] (vec (pmap inc '(1 2 3)))))
    (is (= (map count (partition-all 7 (vec (range 100)))) (pmap count (partition-all 7 (vec (range 100))))))
    (is (= (map count (partition-all 7 (range 100))) (pmap count (partition-all 7 (range 100))))))
  (testing "an empty coll"
    (is (seq? (pmap inc [])))
    (is (= () (pmap inc []))))
  (testing "an infinite coll: the window bounds the work (+ 2 W) chunks of 1,024"
    (let [c (atom 0)
          w (vs.core/prog--available-processors--0)]
      (is (= [1 2 3 4 5] (vec (take 5 (pmap (fn [x] (swap! c inc) (inc x)) (range))))))
      (is (pos? @c))
      (is (<= @c (* 1024 (+ 2 w))))))
  (testing "coll is realized only as far as the count and the window read"
    (let [c (atom 0)
          s (map (fn [x] (swap! c inc) x) (range))
          w (vs.core/prog--available-processors--0)]
      (is (= 0 (first (pmap identity s))))
      (is (<= @c (+ 32 (* 1024 (+ 3 w))))))))

;; The caller holds the partitions, pmap's futures make the first walk of each (F-C1a hands them unrealized: the chunk
;; vector holds the carriers, prog-h-pmap-run's f walks them inside the future), and the caller reads them again. The
;; cells and states a future's walk made are published into carriers the caller holds (core.vs lazy-force's note,
;; :1515-1522). The deftests run after the top-level measurements above, so they do not move those bounds.
(deftest held-partitions-read-again-after-pmap-walks-them
  (testing "pmap count over held partitions, then the caller re-reads every partition"
    (let [ps (partition-all 2000 lines)
          r (doall (pmap count ps))]
      (is (= (repeat 10 2000) r))
      (is (= (seq lines) (apply concat ps)))
      (is (= r (map count ps)))
      (is (= (nth lines 13999) (nth (nth ps 6) 1999)))))
  (testing "pmap-sync (=>>'s dispatch, macros.vs:2584-2593) over held 1,024 partitions, then the caller re-reads them"
    (let [v (vec (range 5000))
          ps (partition-all 1024 v)
          r (pmap-sync (fn [c] (vec (sequence (map inc) c))) ps)]
      (is (= (map inc v) (apply concat r)))
      (is (= (seq v) (apply concat ps)))
      (is (= [1024 1024 1024 1024 904] (map count ps)))))
  (testing "the auto-parallel shape over a vector equals its serial value"
    (is (= (vec (->> (vec (range 5000)) (map inc) (filter even?)))
           (vec (=>> (vec (range 5000)) (map inc) (filter even?)))))))
