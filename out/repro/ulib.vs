(ns ulib {:vs/lang true})
(defn uleb
  [s p]
  (loop [p p r 0 m 1]
    (let [c (.charCodeAt s p)]
      (if (< c 128)
        (+ r (* c m))
        (recur (+ p 1) (+ r (* (- c 128) m)) (* m 128))))))
(defn via [s p] (uleb s (+ p 1)))
