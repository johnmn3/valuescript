(in-ns 'vs.analyzer)
(defn agg-note-def! [form ns]
  (if (form-list? form)
    (if (> (form-count form) 2)
      (let [h (form-nth form 0)
            nmf (form-nth form 1)]
        (if (if (reader-symbol? h)
              (if (nil? (reader-symbol-ns h)) (reader-symbol? nmf) false)
              false)
          (let [hn (reader-symbol-name h)
                nm (reader-symbol-name nmf)]
            (if (or (= hn "defn") (= hn "defn-") (= hn "def") (= hn "defmacro"))
              (let [n (form-count form)
                    a2 (form-nth form 2)
                    attr (cond
                           (form-map? a2) a2
                           (if (and (js-string? a2) (not (reader-symbol? a2)))
                             (if (> n 3) (form-map? (form-nth form 3)) false)
                             false)
                           (form-nth form 3) :else
                           nil)
                    q (str (vs.analyzer-scope/nsc-name ns) "/" nm)
                    cur (deref agg-defs)
                    old (if (nil? cur)
                          nil
                          (loop [i 0]
                            (if (< i (form-count cur))
                              (if (= (form-nth (form-nth cur i) 0) q)
                                (form-nth cur i)
                                (recur (+ i 1)))
                              nil)))]
                (cond
                  (nil? old)
                  (do (reset! agg-defs
                          (make-vector (reader-accum-push (if (nil? cur)
                                                            (reader-accum-new)
                                                            (f1-acc-from cur 0
                                                                         (form-count cur)))
                                                          (make-vector (accumulator-5 q form
                                                                         (agg-flags hn
                                                                           nmf
                                                                           attr
                                                                           form
                                                                           ns)
                                                                         (agg-verdict-of q)
                                                                         (agg-census-text form))))))
                      (reset! agg-def-epochs
                              (agg-vec-append (deref agg-def-epochs)
                                              (make-vector (accumulator-2 q (deref agg-mark-epoch))))))
                  ;; THE WALK'S OWN REWRITE IS NOT A SECOND DEFINITION (2026-11-14; f1-note-def!'s rule, f1-walk-q): the
                  ;; rewritten form of the def the walk is rewriting — and that form's def expansion — is analyzed again
                  ;; while the walk is busy and reaches here as a root-scope form with another text than its source's.
                  ;; Noted, it marked the name :twice-defined and dropped its form: MEASURED on dev image
                  ;; 9fe98806b43f3304, the entry of a unit defn holding a recognised P1 site (vanilla's fold-chunk shape)
                  ;; read `form-nil flags [:twice-defined]` once its own lowering was analyzed, so every later reader of
                  ;; that def — the seed gate's proof (b) (macros.vs -agg-def-fold-p1?), the direct fold walk's chunk fn —
                  ;; refused the very defn the aggregation walk had just lowered. The entry keeps the source form.
                  (if (deref auto-walk-busy) (= (deref f1-walk-q) q) false) nil
                  (= (str (form-nth old 1)) (str form)) nil
                  (agg-defn-expansion? (form-nth old 1) form) nil
                  :else
                  (reset! agg-defs
                          (make-vector (loop [i 0
                                              a (reader-accum-new)]
                                         (if (< i (form-count cur))
                                           (recur (+ i 1)
                                                  (reader-accum-push a
                                                                     (if
                                                                       (= (form-nth
                                                                            (form-nth
                                                                              cur
                                                                              i)
                                                                            0) q)
                                                                       (make-vector
                                                                         (accumulator-4 q
                                                                           nil
                                                                           [:twice-defined]
                                                                           "unknown"))
                                                                       (form-nth cur i))))
                                           a))))))
              nil))
          nil))
      nil)
    nil))
