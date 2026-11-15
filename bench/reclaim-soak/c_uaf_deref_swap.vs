;; c_uaf_deref_swap — a SAFETY probe (the channels census, static): a version a program holds from a deref, then the
;; atom swapped through a fn the protocol does not know that drops part of it (swap-loop!: old is marked, the winner
;; is marked FIRST and old retires under the winner's mark). Is the held version still whole after later writes and
;; sweeps? Prints UAF-DEREF-SWAP bad <n> of <m>.
(ns c-uaf-deref-swap (:require [soak-lib :as s]))
(def a (atom {}))
(defn fill [r] (reset! a (zipmap (range 40) (map (fn [i] [r i (str "v" r "-" i)]) (range 40)))))
(defn check-one [r]
  (fill r)
  (let [x @a]
    (swap! a (fn [m] (dissoc m 3 5 7 11 13)))
    (dotimes [i 30] (swap! a assoc (+ 100 i) [i (str "w" i)]))
    (dotimes [i 200] (vec (map inc (range 20))))
    (and (= 40 (count x)) (= [r 3 (str "v" r "-3")] (get x 3)) (= [r 13 (str "v" r "-13")] (get x 13)))))
(defn run []
  (loop [r 0 bad 0]
    (if (< r 100)
      (let [u (vs.core/rt-unit-begin)
            ok (check-one r)]
        (vs.core/rt-unit-end u)
        (recur (inc r) (if ok bad (inc bad))))
      (println "UAF-DEREF-SWAP bad" bad "of 100"))))
(run)
(s/report "c_uaf_deref_swap" 0) (s/report "c_uaf_deref_swap" 1) (s/report "c_uaf_deref_swap" 2)
