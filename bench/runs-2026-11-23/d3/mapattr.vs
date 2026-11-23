;; lane D3: the map rows' allocation by part — the key vector, the value vector, the walk with no work, the entries
(ns mapattr
  (:require [vs.memstat :as m]))
(defn row [label n f]
  (m/lap!)
  (let [r (f) lap (m/lap!) [a _] (m/lap-bytes lap)]
    (println (str "ROW " label " B/entry=" (long (/ a n)) " allocs-by-class=" (subvec lap 0 15)))
    r))
(let [n 100000
      mp (into {} (map (fn [i] [i i])) (range n))]
  (row "rt-map-keys" n (fn [] (count (vs.core/rt-map-keys mp))))
  (row "rt-map-vals" n (fn [] (count (vs.core/rt-map-vals mp))))
  (row "reduce-kv-noop" n (fn [] (reduce-kv (fn [a k x] a) 0 mp)))
  (row "reduce-kv-sum" n (fn [] (reduce-kv (fn [a k x] (+ a x)) 0 mp)))
  (row "reduce-entries-noop" n (fn [] (reduce (fn [a e] a) 0 mp)))
  (row "map-entry-x1000" 1000 (fn [] (loop [i 0 a nil] (if (< i 1000) (recur (inc i) (vs.core/rt-map-entry i i)) a))))
  (let [km (into {} (map (fn [i] [(keyword (str "k" i)) i])) (range n))]
    (row "kw-keys rt-map-keys" n (fn [] (count (vs.core/rt-map-keys km))))
    (row "kw-keys reduce-kv-noop" n (fn [] (reduce-kv (fn [a k x] a) 0 km)))))
(println "DONE")
