;; c_uaf_local — a SAFETY probe, not a leak shape: values held only in loop locals across task units (born at depth 0,
;; rooted by no var or atom) must read whole after every round (F-L04-3's bottom close scans depth-0 births)
(ns c-uaf-local (:require [soak-lib :as s]))
(defn run []
  (let [m (zipmap (range 50) (map (fn [i] [i (str "v" i)]) (range 50)))
        v (vec (range 300))
        f (fn [x] (+ x (count v)))]
    (loop [r 1 bad 0]
      (if (<= r 200)
        (let [u (vs.core/rt-unit-begin)]
          (dotimes [i 50] (vec (map inc (range 20))))
          (vs.core/rt-unit-end u)
          (let [ok (and (= 50 (count m)) (= [7 "v7"] (get m 7)) (= 300 (count v)) (= 299 (nth v 299)) (= 301 (f 1)))]
            (recur (inc r) (if ok bad (inc bad)))))
        (println "UAF-LOCAL bad rounds" bad "of 200")))))
(run)
(s/report "c_uaf_local" 0) (s/report "c_uaf_local" 1) (s/report "c_uaf_local" 2)
