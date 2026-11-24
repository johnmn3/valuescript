;; reduced_tag_tally_test.vs — c-speed U2.1 K3 / K3c (U2.1-CHANGES.md §1a K3, §1c K3c; lane CORE-2 for the interop and class rows):
;; `reduced` is a one-slot 'RDCD' FORM frame (typekey 1145259090), no map, and the tally frees it like any value form —
;; the frame, and the value in its slot 0, are reclaimed with the scope that made them.
;;
;; THIS FILE'S MEMORY HALF RUNS GREEN ONLY ON U2.1's PROBE PAIR. It needs the rebuilt kernel (tally.vs tl_value_form lists
;; 1145259090, tl_freeable accepts it: "today's reading of an unlisted 'RDCD': a raw frame, walked when held, never freed (a
;; silent leak)", u2/reduced-census.tsv tally.vs:776). On the INSTALLED kernel the frame is a raw frame: a value inside a
;; reduced is held and never freed, so `reduced-values-are-freed-after-the-form` reads +2,000 / +5,000 blocks there and is
;; RED by design until the pair carries K3. The semantic half (`reduced-is-a-frame-not-a-map`, `class-and-instance`) is
;; the representation's own contract and also needs the new core (the stand-in was a {:vs-type "clojure.lang.Reduced" :val x}
;; map: `map?` true, `(class r)` its map's class, `(= (reduced 1) (reduced 1))` true) — it was measured red against the
;; installed pair in u2/rigs/k3.log and u2.1/core/baseline. Neither half ran in the lane that wrote this file (no suite
;; in a lane); the `class` / `instance?` rows were proven in THE SESSION through vs.interop/class-name-of (u2.1/core2.md).
;;
;; The memory measurements are taken BETWEEN top-level forms, as the retention probes read them (pmap_release_test.vs): a
;; form's own garbage is gone at its end, so what a later form still sees live was kept.
(ns reduced-tag-tally-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))

(defn- big [] (vec (map (fn [i] [i i]) (range 2000))))

;; THE WIDE TABLE (program_runtime bc_wide, CP15): every int in -1024..-1 and 4096..65535 boxes to one permanent block,
;; made once for the run. The churn below sums to 15,000, so its first pass makes ~3,600 of them — live blocks that are
;; no frame's. One warm-up pass makes them before the baseline, so every delta below counts frames and their values
;; only (MEASURED 2026-11-22 on CP15: churn delta 3,654 cold, 32 warmed; the bounds are unchanged)
(def r-warm (reduce (fn [a i] (+ a (count [i i i]))) 0 (range 5000)))
(def b-start (live-blocks))
;; control: the same 2,000 vectors held by nothing but the form's own local
(def r-ctrl (count (big)))
(def b-ctrl (live-blocks))
;; a value held ONLY through a reduced, read back through deref, its 2,000 inner vectors dead once the form ends
(def r-held (count @(reduced (big))))
(def b-held (live-blocks))
;; 5,000 frames, each holding a fresh vector, through a reduce that unwraps them
(def r-churn (reduce (fn [a i] (+ a (count @(reduced [i i i])))) 0 (range 5000)))
(def b-churn (live-blocks))
;; early exit by reduced: the fold's own frame and the value it carries leave with the form
(def r-stop (count (reduce (fn [a x] (if (= x 1000) (reduced (big)) a)) [] (range 3000))))
(def b-stop (live-blocks))

(deftest reduced-values-are-freed-after-the-form
  (testing "control: the same vectors with no reduced leave nothing live (the instrument sees reclamation)"
    (is (= 2000 r-ctrl))
    (is (< (- b-ctrl b-start) 300)))
  (testing "a value inside a reduced frame: freed with the frame (+2,000 and more on a kernel without the RDCD row)"
    (is (= 2000 r-held))
    (is (< (- b-held b-ctrl) 300)))
  (testing "5,000 frames and their values: back to the level of the form before"
    (is (= 15000 r-churn))
    (is (< (- b-churn b-held) 500)))
  (testing "a reduce stopped by reduced: its carried value is freed too"
    (is (= 2000 r-stop))
    (is (< (- b-stop b-churn) 300))))

(deftest a-value-inside-reduced-survives-churn
  (testing "the slot is an edge: allocation churn after the mint cannot reclaim what the frame holds"
    (let [v (vec (map inc (range 300)))
          r (reduced (vec (map inc (range 300))))]
      (dotimes [_ 3000] (vec (range 20)))
      (is (= v @r))
      (is (= v (unreduced r)))))
  (testing "nested: a reduced inside a reduced keeps both"
    (let [r (reduced (reduced [1 2 3]))]
      (dotimes [_ 3000] (vec (range 20)))
      (is (reduced? @r))
      (is (= [1 2 3] @@r))))
  (testing "a reduced held in a collection across churn"
    (let [rs (vec (map (fn [i] (reduced [i (inc i)])) (range 200)))]
      (dotimes [_ 3000] (vec (range 20)))
      (is (= (map (fn [i] [i (inc i)]) (range 200)) (map deref rs))))))

(deftest reduced-is-a-frame-not-a-map
  (testing "no collection predicate answers true for it; it is equal only to itself"
    (let [r (reduced 1)]
      (is (reduced? r))
      (is (not (map? r)))
      (is (not (coll? r)))
      (is (not (seqable? r)))
      (is (= r r))
      (is (not= r (reduced 1)))
      (is (not (identical? r (reduced 1))))))
  (testing "a map that spells the old stand-in is a map and not reduced"
    (let [x {:vs-type "clojure.lang.Reduced" :val 9}]
      (is (not (reduced? x)))
      (is (map? x))))
  (testing "ensure-reduced, unreduced and deref"
    (is (= 5 @(reduced 5)))
    (is (nil? @(reduced nil)))
    (is (= 5 (unreduced (reduced 5))))
    (is (= 5 (unreduced 5)))
    (let [r (reduced 7)] (is (identical? r (ensure-reduced r))))
    (is (= 8 @(ensure-reduced 8)))))

(deftest class-and-instance
  (testing "class, instance? and the printer name clojure.lang.Reduced (K3c: keyed on the RDCD typekey, no :vs-type map)"
    (let [r (reduced 3)]
      (is (= "clojure.lang.Reduced" (.getName (class r))))
      (is (= (class r) (class (reduced 4))))
      (is (instance? clojure.lang.IDeref r))
      (is (not (instance? clojure.lang.IFn r)))
      (is (not (instance? clojure.lang.Reduced 5)))
      (is (re-find #"^#object\[clojure\.lang\.Reduced 0x[0-9a-f]+ \{:status :ready, :val 3\}\]$" (pr-str r))))))
