;; gaps: RE-2 · constraints: L04/C5
;; vs-test-timeout: 180
(ns l04-c05-retired-list-cells-do-not-alias-test
  "L04 C5 -- FAILS TODAY (R10: RT_RETIRED_BASE/N_OFF collide with SS_REG_SLOT 492
   and KI_SLOT 496; R4: the counters row does not exist).

   Gap: RE-2. Master plan rule 4: every slab-header cell is a registry row. The
   audit's new defect 4: 492 = SS_REG_SLOT, 496 = KI_SLOT. The runtime consequence
   is latent on the committed builder (nothing enqueues), so the behavioural halves
   pass vacuously today and go red the moment C1 lands without this constraint."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))

(deftest a-collection-key-does-not-fill-the-retired-list
  (testing "a map used as a key (kmap intern root) does not disturb the retired list"
    (let [km {{:a 1} :v}
          _ (get km {:a 1})
          m1 (zipmap (range 100) (range 100))
          m2 (assoc m1 7 :changed)
          c0 (cnt)
          e (js/kr.retire_begin_read)]
      (js/kr.retire_epoch_inc)
      (let [n (cg (js/kr.retire_diff_stats m1 m2) 0)]
        (is (pos? n) "the pair resolves dead nodes")
        (js/kr.retire_end_read e)
        (let [c1 (cnt)]
          (is (= [n 0]
                 [(- (cg c1 0) (cg c0 0))
                  (- (cg c1 5) (cg c0 5))])
              "list-n +n, overflow 0 -- the intern root did not alias the list cells")
          (is (= :v (get km {:a 1})) "the kmap still answers through its root"))))))

(deftest a-sweep-does-not-clobber-the-intern-root
  (testing "the sweep's N store leaves the kmap intern root intact"
    (let [km0 {{:a 1} :v}
          _ (get km0 {:a 1})
          m1 (zipmap (range 100) (range 100))
          m2 (assoc m1 7 :changed)
          e (js/kr.retire_begin_read)]
      (js/kr.retire_epoch_inc)
      (js/kr.retire_diff_stats m1 m2)
      (is (pos? (cg (cnt) 0)) "the list is non-empty before the sweep")
      (js/kr.retire_end_read e)
      (js/kr.retire_epoch_inc)
      (js/kr.retire_epoch_inc)
      (js/kr.retire_sweep)
      (let [km {{:b 2} :w}]
        (is (= :w (get km {:b 2})) "a kmap built after the sweep answers")
        (is (= :v (get km0 {:a 1})) "a kmap built before the sweep still answers"))
      (let [c0 (cnt)
            e2 (js/kr.retire_begin_read)]
        (js/kr.retire_epoch_inc)
        (let [n2 (cg (js/kr.retire_diff_stats m1 m2) 0)]
          (js/kr.retire_end_read e2)
          (is (= n2 (- (cg (cnt) 0) (cg c0 0)))
              "a later retire still enqueues exactly its resolved count"))))))
