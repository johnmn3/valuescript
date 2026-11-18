(ns mwm1.main (:refer-clojure :exclude [unsigned-bit-shift-right aget]))
(defmacro ^:private defcore []
  (let [names '[aget unsigned-bit-shift-right]
        core (fn [s] (symbol "clojure.core" (name s)))]
    (concat (list 'do)
            (map (fn [n] (list 'defmacro n '[& args] (list 'cons (list 'quote (core n)) 'args))) names))))
(defcore)
(defn f [x] (unsigned-bit-shift-right x 16))
(println "MWM1" (f 131072))
