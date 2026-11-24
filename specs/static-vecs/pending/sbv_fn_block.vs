;; ---- SBV for a fn's self-recur: (fn [[a b] x] … (recur [p q] y)) → (fn [g x] (let [[t0 t1] g] (loop [[a b] [t0 t1] x x]
;; …))), the loop then on slots (sbv-loop-form): the param is read once on entry, every recur passes plain values. Only
;; where exact: fixed params (no &), no param or param vector metadata (a hint keeps its param), every non-symbol param
;; a plain vector pattern, the body holds a recur and no pre/post map, and sbv-loop-form reads every tail
(defn sbv-arity-ok? [ps]
  (if (nil? (.-_meta ps))
    (loop [i 0 hit false]
      (if (< i (form-count ps))
        (let [p (form-nth ps i)]
          (cond (reader-symbol? p) (if (or (= (reader-symbol-name p) "&") (not (nil? (reader-symbol-meta p)))) false (recur (+ i 1) hit))
                (sbv-pat? p) (recur (+ i 1) true)
                :else false))
        hit))
    false))
;; (params body…) at [from, n) of x as the rewritten pair [params' body'], or nil
(defn sbv-arity [ps x from scope nsc]
  (let [n (form-count x)]
    (if (and (sbv-arity-ok? ps) (> n from)
             (not (and (> (- n from) 1) (form-map? (form-nth x from))))
             (loop [i from] (if (< i n) (if (iife-sym-in? (form-nth x i) "recur") true (recur (+ i 1))) false)))
      (let [k (mx-next-n)
            r (loop [i 0 nps (reader-accum-new) ent (reader-accum-new) lb (reader-accum-new)]
                (if (< i (form-count ps))
                  (let [p (form-nth ps i)]
                    (if (reader-symbol? p)
                      (recur (+ i 1) (reader-accum-push nps p) ent (reader-accum-push (reader-accum-push lb p) p))
                      (let [g (vs.reader-host/sym (str "sbvp__" k "_" i) nil)
                            ts (loop [j 0 a (reader-accum-new)]
                                 (if (< j (form-count p)) (recur (+ j 1) (reader-accum-push a (vs.reader-host/sym (str "sbvp__" k "_" i "_" j) nil))) a))
                            tv (make-vector ts)]
                        (recur (+ i 1) (reader-accum-push nps g) (reader-accum-push (reader-accum-push ent tv) g)
                               (reader-accum-push (reader-accum-push lb p) tv)))))
                  (accumulator-3 nps ent lb)))
            lf (make-list (mx-acc-onto (accumulator-2 (vs.reader-host/sym "loop" nil) (make-vector (js-nth r 2))) x from n))
            sl (sbv-loop-form lf scope nsc)]
        (if (nil? sl)
          nil
          (accumulator-2 (make-vector (js-nth r 0))
                         (make-list (accumulator-3 (vs.reader-host/sym "let" nil) (make-vector (js-nth r 1)) sl)))))
      nil)))
;; the fn with its self-recurring arities on slots; nil when none is
(defn sbv-fn-form [form scope nsc]
  (let [n (form-count form)
        i0 (if (and (> n 1) (reader-symbol? (form-nth form 1))) 2 1)
        h (if (> n i0) (form-nth form i0) nil)]
    (cond
      (form-vector? h)
        (let [r (sbv-arity h form (+ i0 1) scope nsc)]
          (if (nil? r) nil
            (make-list (reader-accum-push (reader-accum-push (mx-acc-onto (reader-accum-new) form 0 i0) (js-nth r 0)) (js-nth r 1)))))
      (form-list? h)
        (loop [i i0 a (mx-acc-onto (reader-accum-new) form 0 i0) hit false]
          (if (< i n)
            (let [ar (form-nth form i)
                  r (if (and (form-list? ar) (> (form-count ar) 0) (form-vector? (form-nth ar 0))) (sbv-arity (form-nth ar 0) ar 1 scope nsc) nil)]
              (recur (+ i 1) (reader-accum-push a (if (nil? r) ar (make-list (accumulator-2 (js-nth r 0) (js-nth r 1))))) (or hit (not (nil? r)))))
            (if hit (make-list a) nil)))
      :else nil)))
