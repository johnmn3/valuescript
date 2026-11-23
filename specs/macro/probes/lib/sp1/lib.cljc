(ns sp1.lib)
;; #?@ splices whose elements are lists, under a macro (when, cond), after other defns: the macro lane U3's cut of
;; eve.flat.chunk's "unsupported form ?" rows (the splice's form freed under the reader, reused — sp1.vs)
;;
;; Lint note (syntax campaign): the kondo/Splint ignores on the defns below are deliberate. The spliced
;; bodies are the probe's subject — under :clj a splice can leave a trailing value form (an "unused
;; value") and under :jank a when can have no body at all ("missing body in when"). Rewriting the
;; shapes to please the linters would change what the probe measures. Carve's report of e1..e5/c3 as
;; unused is answered in .carve/ignore: sp1.vs loads them by name.
#_{:clj-kondo/ignore [:missing-body-in-when :unused-value]}
#_{:splint/disable [lint/missing-body-in-when]}
(defn e1 [v] (when v #?@(:clj [(inc 1) 3])))
#_{:clj-kondo/ignore [:missing-body-in-when :unused-value]}
#_{:splint/disable [lint/missing-body-in-when]}
(defn e2 [v] (when v #?@(:jank [7] :clj [(inc 1) 3])))
#_{:clj-kondo/ignore [:missing-body-in-when :unused-value]}
#_{:splint/disable [lint/missing-body-in-when]}
(defn e3 [v] (when v #?@(:jank [] :clj [(inc 1) 3])))
#_{:clj-kondo/ignore [:missing-body-in-when :unused-value]}
#_{:splint/disable [lint/missing-body-in-when]}
(defn e4 [v] (when v #?(:jank 7 :clj (inc 1))))
#_{:clj-kondo/ignore [:missing-body-in-when :unused-value]}
#_{:splint/disable [lint/missing-body-in-when]}
(defn e5 [v] (when v #?@(:jank [(dec 7)] :clj [(inc 1) 2])))
(defn c3 [v] (cond (nil? v) 0 #?@(:jank [] :clj [(string? v) 1]) :else 2))
