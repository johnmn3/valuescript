(ns registry-10k
  "FORMAT-DECISIONS §12 (2026-10-24): one domain holds 10,000 named atoms — each claims its own slot, the slot table grows
   past the 256 the .root header holds (root word 20, by CAS), every value reads back, and the domain reopened finds them.
   Run under vs-eve-host (vs/test-hosts/eve-mmap/registry_test.py): EVE_BASE names the domain's files, under an
   --eve-root the host maps. One line a fact, for the driver."
  (:require [vs.eve-disk :as ed]))

(def base (System/getenv "EVE_BASE"))
(def n 10000)

(let [t0 (System/currentTimeMillis)
      d (ed/join! base)
      atoms (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc (ed/named-atom d (str "l24/a" i)))) acc))
      t1 (System/currentTimeMillis)]
  (println (str "claimed " n " " (- t1 t0) "ms"))
  (println (str "capacity " (ed/slot-capacity d)))
  (println (str "distinct-slots " (count (distinct (map :slot atoms)))))
  (dotimes [i n] (ed/reset-value! (nth atoms i) (str "v" i)))
  (println (str "written " (- (System/currentTimeMillis) t1) "ms"))
  (println (str "distinct-values " (count (distinct (map ed/value atoms)))))
  (println (str "a9999 " (ed/value (ed/named-atom d "l24/a9999"))))
  (ed/close! d))

(let [d (ed/join! base)]
  (println (str "reopened-capacity " (ed/slot-capacity d)))
  (println (str "reopened-a4242 " (ed/value (ed/named-atom d "l24/a4242"))))
  (println (str "reopened-distinct-slots "
                (count (distinct (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc (:slot (ed/named-atom d (str "l24/a" i))))) acc))))))
  (ed/close! d))
