(ns k8shapes)

;; K8 (a): where else a rung op meets a boxed consumer — the frame's tail, a vector item, an if arm joined boxed, a named
;; call's argument (not inlined). Compile with --debug and read each function's guarded body.
(defn add3 [a b c] (+ (+ a b) c))
(defn vec-item [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (* i 3))) v)))
(defn ext [x y] (str x y))
(defn named-arg [n] (loop [i 0 s ""] (if (< i n) (recur (inc i) (ext (inc i) s)) s)))
(defn call-big [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc (inc i))) acc)))

(println (add3 1 2 3) (count (vec-item 10)) (named-arg 3) (call-big + 10))
