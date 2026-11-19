(ns sp1.lib)
;; #?@ splices whose elements are lists, under a macro (when, cond), after other defns: the macro lane U3's cut of
;; eve.flat.chunk's "unsupported form ?" rows (the splice's form freed under the reader, reused — sp1.vs)
(defn e1 [v] (when v #?@(:clj [(inc 1) 3])))
(defn e2 [v] (when v #?@(:jank [7] :clj [(inc 1) 3])))
(defn e3 [v] (when v #?@(:jank [] :clj [(inc 1) 3])))
(defn e4 [v] (when v #?(:jank 7 :clj (inc 1))))
(defn e5 [v] (when v #?@(:jank [(dec 7)] :clj [(inc 1) 2])))
(defn c3 [v] (cond (nil? v) 0 #?@(:jank [] :clj [(string? v) 1]) :else 2))
