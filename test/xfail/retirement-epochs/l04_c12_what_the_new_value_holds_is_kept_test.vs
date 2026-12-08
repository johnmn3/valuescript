;; gaps: RE-1 · constraints: L04/C12
;; vs-test-timeout: 300
(ns l04-c12-what-the-new-value-holds-is-kept-test
  "L04 C12 -- FAILS TODAY (R4: the counters row does not exist; R9 passes
   vacuously: [1 2 2] because nothing is freed).

   Gap: RE-1. retire.vs:99-116 WHAT THE NEW VALUE HOLDS (the measured D1 defect:
   {:x 2, :prev #object[]}); js-parity.md:177 K3; architecture.md:74-76. Whether VSv1
   had this case is not known here (the earlier \"eve copied compound values per entry\"
   is withdrawn, master plan section 9: eve stored a nested collection by reference too);
   12d768fe1's no-settle model reintroduces it the moment anything is emitted. The scan
   is bounded (RT_SCAN_BUDGET 32,768 visits, each one charged) and does not skip shared
   subtrees."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))

(deftest a-new-value-that-holds-the-old-root-retires-nothing
  (testing "a node the new value reaches is never retired"
    (let [a (atom {:x 1})]
      (swap! a assoc :y 2)
      (let [c0 (cnt)]
        (swap! a assoc :prev (js/kr.atom_peek a))
        (is (= 0 (- (cg (cnt) 1) (cg c0 1)))
            "the only positionally dead node (the old root) is reached by the new value")
        (dotimes [i 300] (swap! a assoc :z i))
        (js/kr.retire_epoch_inc)
        (js/kr.retire_epoch_inc)
        (js/kr.retire_epoch_inc)
        (js/kr.retire_sweep)
        (is (= [1 2 2] [(get-in @a [:prev :x]) (get-in @a [:prev :y]) (count (:prev @a))])
            "the held old version reads whole after 300 swaps and a sweep")))))

;; Round-2 audit B1 (the kept version when the NEW value is a raw scalar). retire.vs rt_run set the settle's guard from
;; new_root alone, so a write whose new value is a raw sub-64K scalar -- (reset! a 5) -- emitted every node of the old
;; version at once, `keep` (the atom's escape mark, the version the program last held) never consulted: the blocks the
;; old version shares with the held one were freed under the holder. Plan C12's arm-(b) clause: a node "the escape mark
;; reaches is never retired". Measured kernel-direct on the tip kernel before the fix (k2.py guard): 20 blocks retired,
;; 17 of the 17 the held version still reaches freed after three epoch increments; with a map as the new value the
;; same call keeps them (emits the 2-block path copy).
;;
;; The assertion is the Clojure contract: a value read from an atom reads whole after the atom is written to a scalar,
;; the epoch has moved three times, a sweep has run and fresh maps have reused the freed blocks. It is paired with a
;; positive retired count, so a build that retires nothing at all cannot pass it by leaking.
(deftest a-held-version-survives-a-write-of-a-scalar
  (testing "the atom is reset! to a small scalar while a program holds an older collection version"
    (let [a (atom (zipmap (range 100) (map #(* 2 %) (range 100))))
          held @a                               ; the deref marks this version (arm (b)'s escape mark)
          c0 (cnt)]
      (swap! a assoc :k 1)                      ; statement swap: the version written is not marked; old = held, skipped
      (reset! a 5)                              ; old = the :k version (shares ~17 blocks with held), new = raw 5, keep = held
      (is (pos? (- (cg (cnt) 1) (cg c0 1)))
          "the write retired the blocks of the :k version no one holds")
      (js/kr.retire_epoch_inc)
      (js/kr.retire_epoch_inc)
      (js/kr.retire_epoch_inc)
      (js/kr.retire_sweep)
      ;; allocation burst: freed blocks are reused as-is (nothing zeroes them), so a block freed under the holder
      ;; reads whatever the next builder wrote
      (let [burst (doall (map (fn [i] (zipmap (range 100) (map #(+ % i 1000) (range 100)))) (range 30)))]
        (is (= 30 (count burst)))
        (is (= 5 @a))
        (is (= 100 (count held)) "the held version still has all its keys")
        (is (every? (fn [k] (= (* 2 k) (get held k))) (range 100))
            "and every value it held, read after the reset! and the sweep")
        (is (nil? (get held :k)) "the :k write is not in the held version")))))
