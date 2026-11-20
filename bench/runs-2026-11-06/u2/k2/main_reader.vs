;; main_reader.vs — K2 fixture (e)2: a reader on main holds the array across a future's unit and reads every slot
;; after it. Prints four lines, each must read true.
;; (1) main's array (made before the unit, tag 0): the future's unit overwrites every slot. Main read slot 0 BEFORE
;;     the unit and holds that string uncounted across it — the first argument of `str`, which a scoped frame does not
;;     hold (jit_wasm.vs:16612-16614) — then churns same-sized strings so a freed block would be reused before the read.
;;     Under K2 the overwrite of a tag-0 container releases into the run's scope (bottom 1, today's): intact.
;; (2) after the unit, main reads every slot of its array: the unit's values, held by the array's slots.
;; (3) an array made INSIDE the future (its tag the unit's), overwritten there and returned: main reads every slot
;;     after the unit — the values its slots hold survive; only the superseded ones were released into the unit.
;; (4) the same with a vector per slot.
(defn fill! [a tag] (dotimes [j (alength a)] (aset a j (str tag "-slot-" j))) a)
(defn churn [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (str "churn-slot-" i)) x)))
(defn slots-ok? [a tag] (every? true? (map (fn [j] (= (aget a j) (str tag "-slot-" j))) (range (alength a)))))

(def a (fill! (object-array 100) "main"))
(def held (str (aget a 0) "|" (do @(future (fill! a "unit") nil) (churn 2000) "after")))
(println (= held "main-slot-0|after"))
(println (slots-ok? a "unit"))

(def b @(future (fill! (fill! (object-array 100) "u1") "u2")))
(churn 2000)
(println (slots-ok? b "u2"))

(defn vfill! [a tag] (dotimes [j (alength a)] (aset a j (vector (str tag "-a-" j) (str tag "-b-" j)))) a)
(def c @(future (vfill! (vfill! (object-array 100) "v1") "v2")))
(churn 2000)
(println (every? true? (map (fn [j] (= (aget c j) [(str "v2-a-" j) (str "v2-b-" j)])) (range 100))))
