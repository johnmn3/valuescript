;; ── F6 DIRECT — the compiler finds the fold by walking the form ──
;; The operator's rule: walk every form; the operator is the word reduce; you know what to do. The walk runs in
;; agg-walk-top's result handling, ahead of f6-pb-subst, over the form the aggregation walk answered.
;;   A.  (reduce rf init (pmap chunk-fn (partition-all n src))), rf and chunk-fn unit defns: the partition's chunks
;;       are the fold engine's units (vs.core/prog-h-fold-site: prog-h-fold-slices' units under REDUCE's combine),
;;       chunk-fn the slice fn, rf applied to the partials in chunk order from init, a reduced answer stopping it —
;;       the reduce's own order of application and its own stop, so NO algebra is assumed of rf. Taken
;;       when src is a realized, counted source (vs.core/prog-h-fold-counted?); any other src keeps pmap's window.
;;   A'. the same site whose src is a unit def written (def src (split-lines text)), text a unit def: the chunks are
;;       LineRanges of n lines over the text's ONE leaf (vs.core/prog-h-fold-line-chunks) — partition-all's own
;;       chunking, no line made on the caller, each worker walking its own byte range (the aggregation loop's line
;;       arm, macros.vs -agg-loop). Taken when chunk-fn reads its one parameter exactly once, as the collection of a
;;       clojure.core seq consumer — the position where a seq of lines and a vector of the same lines read alike —
;;       and while src, text and chunk-fn hold what their capture defs froze when the unit loaded (C-9).
;; A let whose binding holds a pure pipeline used once, as a later consumer's collection, is reorganised first
;; (VSv1's auto-par-fuse phase 3, cross-binding fusion): the binding is inlined into its consumer, so the chain
;; reaches the fused fold (F1) whole. Anything else is left exactly as written — as is a site under quote /
;; comment / no-fuse / a user macro call, or one whose names an enclosing binder shadows.
;; cx — what does not change down the walk, ONE vector form [bound defs qprefix caps cnames ns]: AT MOST 7 FIXED
;; PARAMS (macros.vs -agg-extract-3). A defn past eight params is re-framed six plus a rest, and every call of it
;; inside the compiler image packs its tail through a by-name cons no member serves: MEASURED 2026-11-14 on dev image
;; 9fe98806b43f3304 — (defn zz9 [a b c d e f g h i] …) called from a defn answered `E vs.core/cons-cell`, the
;; eight-param twin its value. The first form of this walk had a nine-param and a twelve-param emit fn: every
;; program holding a (reduce f init coll) failed to compile on exactly that row.

(def f6-walk-ns (atom nil))

(defn f6-direct-l2 [a b] (make-list (accumulator-2 a b)))
(defn f6-direct-l3 [a b c] (make-list (accumulator-3 a b c)))
(defn f6-direct-l4 [a b c d] (make-list (accumulator-4 a b c d)))
(defn f6-direct-l6 [a b c d e f] (make-list (accumulator-6 a b c d e f)))
(defn f6-direct-sym [nm] (vs.reader-host/sym nm nil))
(defn f6-direct-core [nm] (vs.reader-host/sym nm "vs.core"))

(defn f6-direct-syms [x acc]
  ;; every symbol name inside a binder form (a params vector, a let
  ;; binding name), destructuring included; literals skipped
  (cond
    (reader-symbol? x) (reader-accum-push acc (reader-symbol-name x))
    (form-vector? x) (loop [i 0 a acc]
                       (if (< i (form-count x)) (recur (+ i 1) (f6-direct-syms (form-nth x i) a)) a))
    (form-list? x) (loop [i 0 a acc]
                     (if (< i (form-count x)) (recur (+ i 1) (f6-direct-syms (form-nth x i) a)) a))
    (form-map? x) (loop [i 0 a acc]
                    (if (< i (form-count x)) (recur (+ i 1) (f6-direct-syms (form-nth x i) a)) a))
    :else acc))

(defn f6-direct-bound? [bound nm]
  (loop [i 0]
    (if (< i (form-count bound))
      (if (= (form-nth bound i) nm) true (recur (+ i 1)))
      false)))

(defn f6-direct-head [x]
  ;; [bare-name core-ok?] for a list's head symbol, else [nil false]
  (if (and (form-list? x) (> (form-count x) 0))
    (let [h (form-nth x 0)]
      (if (reader-symbol? h)
        (make-vector (accumulator-2 (reader-symbol-name h)
                                    (let [n (reader-symbol-ns h)]
                                      (or (nil? n) (= n "clojure.core")))))
        (make-vector (accumulator-2 nil false))))
    (make-vector (accumulator-2 nil false))))

(defn f6-direct-pushv [a v]
  (let [old (deref a)]
    (reset! a (make-vector (reader-accum-push (f1-acc-from old 0 (form-count old)) v)))))

;; cx with another bound
(defn f6-direct-cx [bound cx]
  (make-vector (accumulator-6 bound (form-nth cx 1) (form-nth cx 2) (form-nth cx 3) (form-nth cx 4) (form-nth cx 5))))

;; does x's head name clojure.core's nm here — THE SYMBOL CHECK (f1-core-head?: no local, no def of this namespace,
;; referred from clojure.core, no user macro of the name)
(defn f6-direct-head? [x nm cx]
  (if (if (form-list? x) (> (form-count x) 0) false)
    (f1-core-head? (form-nth x 0) nm (form-nth cx 0) (form-nth cx 5))
    false))

(defn f6-direct-def-ent [defs qname]
  (loop [i 0]
    (if (< i (form-count defs))
      (let [e (form-nth defs i)]
        (if (= (form-nth e 0) qname) e (recur (+ i 1))))
      nil)))

(defn f6-direct-flag? [flags kw]
  (loop [i 0]
    (if (< i (form-count flags))
      (if (= (form-nth flags i) kw) true (recur (+ i 1)))
      false)))

;; the def FORM the bare symbol x names: a def of this unit, defined once (agg-note-def! keeps no form for a name
;; defined again), neither dynamic nor a macro, and no local of the name here; nil for anything else
(defn f6-direct-unit-def [x cx]
  (if (reader-symbol? x)
    (if (nil? (reader-symbol-ns x))
      (if (f6-direct-bound? (form-nth cx 0) (reader-symbol-name x))
        nil
        (let [e (f6-direct-def-ent (form-nth cx 1) (str (form-nth cx 2) (reader-symbol-name x)))]
          (if (nil? e)
            nil
            (if (or (f6-direct-flag? (form-nth e 2) :dynamic) (f6-direct-flag? (form-nth e 2) :macro))
              nil
              (form-nth e 1)))))
      nil)
    nil))

;; a form whose evaluation is nothing observable and may be written twice: a literal, a symbol, an empty collection
(defn f6-direct-simple? [x]
  (cond
    (null-form? x) true
    (reader-symbol? x) true
    (reader-keyword? x) true
    (__vs-isNumberForm x) true
    (js-string? x) true
    (= x true) true
    (= x false) true
    (or (form-vector? x) (form-map? x) (form-set? x)) (= (form-count x) 0)
    :else false))

;; the init form of (def name init) / (def name "doc" init), nil for any other form
(defn f6-direct-def-init [form]
  (if (if (form-list? form) (> (form-count form) 2) false)
    (let [h (form-nth form 0)]
      (if (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (= (reader-symbol-name h) "def") false) false)
        (form-nth form (- (form-count form) 1))
        nil))
    nil))

;; the argument T of a (split-lines T) call of clojure.string's (bare through a refer, or through its alias), else nil
(defn f6-direct-split-lines-arg [x cx]
  (if (if (form-list? x) (= (form-count x) 2) false)
    (let [h (form-nth x 0)]
      (if (reader-symbol? h)
        (if (= (reader-symbol-name h) "split-lines")
          (if (if (nil? (reader-symbol-ns h)) (f6-direct-bound? (form-nth cx 0) "split-lines") false)
            nil
            (if (= (f1-qname h (form-nth cx 5)) "clojure.string/split-lines") (form-nth x 1) nil))
          nil)
        nil))
    nil))

;; is a meaning shift recorded after q's definition (the O6.2 census, agg-census-root!: an alter-var-root /
;; with-redefs / binding / intern / in-ns … head, a with-redefs binder, a user macro call, in a later root form or
;; the site's own): the def may then hold another value than its init computed, and the line source is refused.
;; A name the census holds no definition of is refused the same way.
(defn f6-direct-shift-after? [q]
  (let [cen (deref agg-census)]
    (if (nil? cen)
      true
      (let [n (form-count cen)
            at (loop [i 0 r -1]
                 (if (< i n)
                   (let [e (form-nth cen i)]
                     (recur (+ i 1) (if (if (= (form-nth e 0) q) (= (form-nth e 4) :def) false) (form-nth e 1) r)))
                   r))]
        (if (< at 0)
          true
          (loop [i 0]
            (if (< i n)
              (let [e (form-nth cen i)]
                (if (if (> (form-nth e 1) at) (not (= (form-nth e 4) :def)) false)
                  true
                  (recur (+ i 1))))
              false)))))))

;; === the let reorganisation (VSv1 auto-par-fuse phase 3, cross-binding fusion; injest's lineage) ===
;; A binding whose value is a PURE pipeline — clojure.core map / filter / remove / keep stages, each step fn pure by
;; F1's gate (f1-step-pure?), the whole value pure (f1-purity: its seed too, so moving its evaluation is nothing
;; observable) — and whose name is used exactly once, as the collection of a later reduce / transduce / stage call
;; or a thread's seed, is inlined there and the binding dropped. loop is exempt: its bindings are re-read per
;; iteration by design.

(defn f6-apar-l1 [a]
  (make-list (reader-accum-push (reader-accum-new) a)))

(defn f6-apar-v3 [a b c]
  (make-vector (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-new) a) b) c)))

(defn f6-apar-drop-last [x]
  ;; x minus its last element, as a list: a nested stage call
  ;; (map f coll) spells its transducer as (map f)
  (make-list (loop [i 0 a (reader-accum-new)]
               (if (< i (- (form-count x) 1))
                 (recur (+ i 1) (reader-accum-push a (form-nth x i)))
                 a))))

(defn f6-apar-stage? [step bound]
  ;; a spelled transducer step (map f) / (filter p) / (remove p) / (keep f) joins when its head is clojure.core's at
  ;; this point of the walk (THE SYMBOL CHECK) and F1's purity gate proves its fn pure
  (let [ns (deref f6-walk-ns)]
    (if (nil? ns)
      false
      (if (nil? (f1-step-kind step 2 bound ns))
        false
        (f1-step-pure? (form-nth step 1) bound ns)))))

(defn f6-apar-spell [el]
  ;; a thread element as a transducer spelling: a call spells as itself
  (if (reader-symbol? el) (f6-apar-l1 el) el))

(defn f6-apar-thread-steps [x from to bound]
  ;; the spelled, judged steps of thread elements from..to, or nil
  (loop [i from a (reader-accum-new)]
    (if (< i to)
      (let [s (f6-apar-spell (form-nth x i))]
        (if (f6-apar-stage? s bound)
          (recur (+ i 1) (reader-accum-push a s))
          nil))
      (make-vector a))))

(defn f6-apar-unroll [x bound]
  ;; [seed steps terminal] — terminal is [rf init has-init] for a
  ;; thread-carried reduce, else nil; steps are spelled transducer
  ;; forms in data-flow order. A form that is no chain at all
  ;; answers [x [] nil]: itself as a zero-step seed.
  (if (not (form-list? x))
    (f6-apar-v3 x (make-vector (reader-accum-new)) nil)
    (let [hd (f6-direct-head x)
          hn (form-nth hd 0)
          n (form-count x)]
      (cond
        ;; thread-last: steps already spelled; a trailing
        ;; (reduce rf init?) rides as the terminal
        (= hn "->>")
        (if (< n 2)
          nil
          (let [last-form (form-nth x (- n 1))
                lh (f6-direct-head last-form)
                term? (and (form-list? last-form) (= (form-nth lh 0) "reduce") (form-nth lh 1)
                           (or (= (form-count last-form) 2) (= (form-count last-form) 3)))
                steps (f6-apar-thread-steps x 2 (if term? (- n 1) n) bound)]
            (if (nil? steps)
              nil
              (f6-apar-v3 (form-nth x 1) steps
                          (if term?
                            (f6-apar-v3 (form-nth last-form 1)
                                        (if (= (form-count last-form) 3) (form-nth last-form 2) nil)
                                        (= (form-count last-form) 3))
                            nil)))))
        ;; thread-first: no legal reduce terminal (the threaded
        ;; value would land in the reducer's slot)
        (= hn "->")
        (if (< n 2)
          nil
          (let [steps (f6-apar-thread-steps x 2 n bound)]
            (if (nil? steps)
              nil
              (f6-apar-v3 (form-nth x 1) steps nil))))
        ;; a nested stage call whose collection unrolls
        (and (= n 3) (f6-apar-stage? (f6-apar-drop-last x) bound))
        (let [inner (f6-apar-unroll (form-nth x (- n 1)) bound)]
          (if (or (nil? inner) (not (nil? (form-nth inner 2))))
            nil
            (f6-apar-v3 (form-nth inner 0)
                        (make-vector (reader-accum-push (f1-acc-from (form-nth inner 1) 0 (form-count (form-nth inner 1)))
                                                        (f6-apar-drop-last x)))
                        nil)))
        :else (f6-apar-v3 x (make-vector (reader-accum-new)) nil)))))

(defn f6-direct-extend-fn [x bound]
  ;; bound + every param name of a fn / defn form, all arities
  (make-vector
    (loop [i 0 a (f1-acc-from bound 0 (form-count bound))]
      (if (< i (form-count x))
        (let [e (form-nth x i)]
          (recur (+ i 1)
                 (cond
                   (form-vector? e) (f6-direct-syms e a)
                   (and (form-list? e) (> (form-count e) 0) (form-vector? (form-nth e 0)))
                   (f6-direct-syms (form-nth e 0) a)
                   :else a)))
        a))))

(defn f6-apar-binder-binds? [x hn nm]
  (cond
    (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-"))
    (f6-direct-bound? (f6-direct-extend-fn x (make-vector (reader-accum-new))) nm)
    (or (= hn "let") (= hn "let*") (= hn "loop") (= hn "binding"))
    (let [bv (form-nth x 1)]
      (if (form-vector? bv)
        (loop [j 0]
          (if (< j (form-count bv))
            (if (f6-direct-bound? (make-vector (f6-direct-syms (form-nth bv j) (reader-accum-new))) nm)
              true
              (recur (+ j 2)))
            false))
        false))
    :else false))

(declare f6-apar-uses)

(defn f6-apar-uses-children [x nm]
  (loop [i 0 s 0]
    (if (< i (form-count x))
      (let [u (f6-apar-uses (form-nth x i) nm)]
        (if (< u 0) -1 (recur (+ i 1) (+ s u))))
      s)))

(defn f6-apar-uses [x nm]
  ;; occurrences of the bare symbol nm in x; -1 when any inner
  ;; binder shadows nm (the merge then refuses). Quoted subtrees
  ;; are data: skipped, neither counted nor blocking.
  (cond
    (reader-symbol? x)
    (if (and (= (reader-symbol-name x) nm) (nil? (reader-symbol-ns x))) 1 0)
    (form-list? x)
    (let [hd (f6-direct-head x)
          hn (form-nth hd 0)]
      (cond
        (= hn "quote") 0
        (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-") (= hn "let") (= hn "let*") (= hn "loop") (= hn "binding"))
        (if (f6-apar-binder-binds? x hn nm) -1 (f6-apar-uses-children x nm))
        :else (f6-apar-uses-children x nm)))
    (or (form-vector? x) (form-map? x)) (f6-apar-uses-children x nm)
    :else 0))

(declare f6-apar-subst)

(defn f6-apar-subst-children [x nm rhs vec?]
  (loop [i 0 a (reader-accum-new) done false]
    (if (< i (form-count x))
      (if done
        (recur (+ i 1) (reader-accum-push a (form-nth x i)) true)
        (let [r (f6-apar-subst (form-nth x i) nm rhs)]
          (recur (+ i 1) (reader-accum-push a (form-nth r 0)) (= (form-nth r 1) 1))))
      (make-vector (accumulator-2 (if vec? (make-vector a) (make-list a)) (if done 1 0))))))

(defn f6-apar-subst [x nm rhs]
  ;; [x' status] — rhs replaces the single use of nm, but only in
  ;; a seed slot: the collection argument of a reduce / transduce
  ;; / stage call, or a thread's seed element. A use anywhere else
  ;; (or under any binder, or in a map literal) reports 0 and the
  ;; merge refuses. Quoted subtrees are untouched data.
  (cond
    (form-list? x)
    (let [hd (f6-direct-head x)
          hn (form-nth hd 0)
          n (form-count x)]
      (cond
        (= hn "quote") (make-vector (accumulator-2 x 0))
        (and (> n 1) (reader-symbol? (form-nth x (- n 1)))
             (= (reader-symbol-name (form-nth x (- n 1))) nm)
             (nil? (reader-symbol-ns (form-nth x (- n 1))))
             (or (= hn "reduce") (= hn "transduce")
                 (= (vs.macros/f6-stage-recipe (f6-apar-drop-last x)) :stateless)))
        (make-vector (accumulator-2 (make-list (loop [i 0 a (reader-accum-new)]
                                                 (if (< i n)
                                                   (recur (+ i 1) (reader-accum-push a (if (= i (- n 1)) rhs (form-nth x i))))
                                                   a)))
                                    1))
        (and (or (= hn "->>") (= hn "->")) (> n 1)
             (reader-symbol? (form-nth x 1))
             (= (reader-symbol-name (form-nth x 1)) nm)
             (nil? (reader-symbol-ns (form-nth x 1))))
        (make-vector (accumulator-2 (make-list (loop [i 0 a (reader-accum-new)]
                                                 (if (< i n)
                                                   (recur (+ i 1) (reader-accum-push a (if (= i 1) rhs (form-nth x i))))
                                                   a)))
                                    1))
        (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-") (= hn "let") (= hn "let*") (= hn "loop") (= hn "binding"))
        (make-vector (accumulator-2 x 0))
        :else (f6-apar-subst-children x nm rhs false)))
    (form-vector? x) (f6-apar-subst-children x nm rhs true)
    :else (make-vector (accumulator-2 x 0))))

(defn f6-apar-extend-one [bound nm-form]
  (make-vector (f6-direct-syms nm-form (f1-acc-from bound 0 (form-count bound)))))

;; is the binding's value a pure pipeline at this point: it unrolls to one stage or more, and F1's gate reads the
;; whole of it — the seed's evaluation included — pure
(defn f6-apar-pipeline? [rhs bound]
  (let [ns (deref f6-walk-ns)]
    (if (nil? ns)
      false
      (let [u (f6-apar-unroll rhs bound)]
        (if (nil? u)
          false
          (if (> (form-count (form-nth u 1)) 0)
            (= (f1-purity rhs bound ns) "pure")
            false))))))

(defn f6-apar-merge-once [bv body bound]
  ;; [bv' body' changed?] — one reorganization: a binding whose
  ;; value is a pure pipeline and whose name is used exactly
  ;; once, in a seed slot, across the later inits and the body is
  ;; inlined there and the binding dropped
  (loop [j 0 bacc bound]
    (if (< (+ j 1) (form-count bv))
      (let [nm-form (form-nth bv j)
            rhs (form-nth bv (+ j 1))]
        (if (if (if (reader-symbol? nm-form) (nil? (reader-symbol-ns nm-form)) false)
              (f6-apar-pipeline? rhs bacc)
              false)
          (let [nm (reader-symbol-name nm-form)
                rebinds (loop [k (+ j 2)]
                          (if (< k (form-count bv))
                            (if (f6-direct-bound? (make-vector (f6-direct-syms (form-nth bv k) (reader-accum-new))) nm)
                              true
                              (recur (+ k 2)))
                            false))
                rest (loop [k (+ j 2) a (reader-accum-new)]
                       (if (< (+ k 1) (form-count bv))
                         (recur (+ k 2) (reader-accum-push a (form-nth bv (+ k 1))))
                         (loop [m 0 a2 a]
                           (if (< m (form-count body))
                             (recur (+ m 1) (reader-accum-push a2 (form-nth body m)))
                             (make-vector a2)))))
                uses (loop [m 0 s 0]
                       (if (< m (form-count rest))
                         (let [uu (f6-apar-uses (form-nth rest m) nm)]
                           (if (< uu 0) -1 (recur (+ m 1) (+ s uu))))
                         s))]
            (if (and (not rebinds) (= uses 1))
              (let [sub (loop [m 0 a (reader-accum-new) done false]
                          (if (< m (form-count rest))
                            (if done
                              (recur (+ m 1) (reader-accum-push a (form-nth rest m)) true)
                              (let [r (f6-apar-subst (form-nth rest m) nm rhs)]
                                (recur (+ m 1) (reader-accum-push a (form-nth r 0)) (= (form-nth r 1) 1))))
                            (make-vector (accumulator-2 (make-vector a) done))))]
                (if (form-nth sub 1)
                  (let [all (form-nth sub 0)
                        pj (quot j 2)
                        n-later (- (form-count all) (form-count body))
                        bv2 (make-vector
                              (loop [p 0 a (reader-accum-new)]
                                (if (< (+ (* p 2) 1) (form-count bv))
                                  (if (= p pj)
                                    (recur (+ p 1) a)
                                    (let [init2 (if (< p pj)
                                                  (form-nth bv (+ (* p 2) 1))
                                                  (form-nth all (- p (+ pj 1))))]
                                      (recur (+ p 1) (reader-accum-push (reader-accum-push a (form-nth bv (* p 2))) init2))))
                                  a)))
                        body2 (make-vector
                                (loop [m 0 a (reader-accum-new)]
                                  (if (< m (form-count body))
                                    (recur (+ m 1) (reader-accum-push a (form-nth all (+ n-later m))))
                                    a)))]
                    (f6-apar-v3 bv2 body2 true))
                  (recur (+ j 2) (f6-apar-extend-one bacc nm-form))))
              (recur (+ j 2) (f6-apar-extend-one bacc nm-form))))
          (recur (+ j 2) (f6-apar-extend-one bacc nm-form))))
      (f6-apar-v3 bv body false))))

(defn f6-apar-merge-all [bv body bound]
  ;; merge-once to a fixpoint; each merge drops one binding
  (loop [b bv d body changed false]
    (let [r (f6-apar-merge-once b d bound)]
      (if (form-nth r 2)
        (recur (form-nth r 0) (form-nth r 1) true)
        (f6-apar-v3 b d changed)))))

;; the reorganised (let …) form, or nil when no binding moved
(defn f6-direct-let [x cx]
  (if (if (or (f6-direct-head? x "let" cx) (f6-direct-head? x "let*" cx)) (> (form-count x) 2) false)
    (let [bv (form-nth x 1)]
      (if (form-vector? bv)
        (let [body (make-vector (f1-acc-from x 2 (form-count x)))
              m (f6-apar-merge-all bv body (form-nth cx 0))]
          (if (form-nth m 2)
            (make-list (loop [i 0 a (accumulator-2 (form-nth x 0) (form-nth m 0))]
                         (if (< i (form-count (form-nth m 1)))
                           (recur (+ i 1) (reader-accum-push a (form-nth (form-nth m 1) i)))
                           a)))
            nil))
        nil))
    nil))

;; === arm A / A' ===

;; is h clojure.core's map / filter / remove / keep / mapcat / reduce / transduce / into at these locals
(defn f6-direct-seq-head? [h locals ns]
  (or (f1-core-head? h "map" locals ns) (f1-core-head? h "filter" locals ns) (f1-core-head? h "remove" locals ns)
      (f1-core-head? h "keep" locals ns) (f1-core-head? h "mapcat" locals ns) (f1-core-head? h "reduce" locals ns)
      (f1-core-head? h "transduce" locals ns) (f1-core-head? h "into" locals ns)))

(defn f6-direct-is-sym? [x nm]
  (if (reader-symbol? x) (if (nil? (reader-symbol-ns x)) (= (reader-symbol-name x) nm) false) false))

(declare f6-direct-seqpos?)

(defn f6-direct-seqpos-kids? [x nm locals]
  (let [l2 (if (form-list? x) (f1-form-locals x locals) locals)]
    (loop [i 0]
      (if (< i (form-count x))
        (if (f6-direct-seqpos? (form-nth x i) nm l2) true (recur (+ i 1)))
        false))))

;; does the bare symbol nm stand, somewhere in x, as the collection of a clojure.core seq consumer: the last item of
;; a map / filter / remove / keep / mapcat / reduce / transduce / into call of three items or more, or the seed of a
;; ->> whose first step is such a call
(defn f6-direct-seqpos? [x nm locals]
  (cond
    (form-list? x)
    (let [n (form-count x)
          ns (deref f6-walk-ns)
          h (if (> n 0) (form-nth x 0) nil)]
      (if (if (> n 2) (if (f6-direct-is-sym? (form-nth x (- n 1)) nm) (f6-direct-seq-head? h locals ns) false) false)
        true
        (if (if (> n 2)
              (if (f6-direct-is-sym? (form-nth x 1) nm)
                (if (f1-core-head? h "->>" locals ns)
                  (let [s2 (form-nth x 2)]
                    (if (if (form-list? s2) (> (form-count s2) 0) false)
                      (f6-direct-seq-head? (form-nth s2 0) locals ns)
                      false))
                  false)
                false)
              false)
          true
          (f6-direct-seqpos-kids? x nm locals))))
    (form-vector? x) (f6-direct-seqpos-kids? x nm locals)
    :else false))

;; a unit defn the engine may hand a LineRange chunk: (defn name doc? attr? [p] body…), ONE fixed param, a plain
;; symbol, read exactly once in the body (f6-apar-uses: an inner binder of the name refuses), at a seq-consumer position
(defn f6-direct-line-fn? [form]
  (if (if (form-list? form) (> (form-count form) 3) false)
    (let [h (form-nth form 0)
          hn (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) "") "")]
      (if (or (= hn "defn") (= hn "defn-"))
        (let [n (form-count form)
              i (loop [k 2]
                  (if (< k n)
                    (let [a (form-nth form k)]
                      (if (or (form-map? a) (if (js-string? a) (not (reader-symbol? a)) false))
                        (recur (+ k 1))
                        k))
                    k))]
          (if (if (< i n) (form-vector? (form-nth form i)) false)
            (let [ps (form-nth form i)]
              (if (if (= (form-count ps) 1) (reader-symbol? (form-nth ps 0)) false)
                (let [p (form-nth ps 0)
                      nm (reader-symbol-name p)]
                  (if (if (nil? (reader-symbol-ns p)) (not (= nm "&")) false)
                    (let [uses (loop [k (+ i 1) s 0]
                                 (if (< k n)
                                   (let [u (f6-apar-uses (form-nth form k) nm)]
                                     (if (< u 0) -1 (recur (+ k 1) (+ s u))))
                                   s))
                          locals (make-vector (accumulator-1 nm))]
                      (if (= uses 1)
                        (loop [k (+ i 1)]
                          (if (< k n)
                            (if (f6-direct-seqpos? (form-nth form k) nm locals) true (recur (+ k 1)))
                            false))
                        false))
                    false))
                false))
            false))
        false))
    false))

;; the text symbol T when src is a bare symbol naming a unit def written (def src (split-lines T)), T a bare symbol
;; naming a plain unit def not shadowed at the site, and no meaning shift follows either definition; else nil
(defn f6-direct-lines-of [src cx]
  (let [d (f6-direct-unit-def src cx)
        init (if (nil? d) nil (f6-direct-def-init d))
        t (if (nil? init)
            nil
            (f6-direct-split-lines-arg init (f6-direct-cx (make-vector (reader-accum-new)) cx)))]
    (if (nil? t)
      nil
      (if (nil? (f6-direct-unit-def t cx))
        nil
        (if (f6-direct-shift-after? (str (form-nth cx 2) (reader-symbol-name src)))
          nil
          (if (f6-direct-shift-after? (str (form-nth cx 2) (reader-symbol-name t)))
            nil
            t))))))

;; (clojure.core/identical? (clojure.core/deref (var s)) s__f6cap) — the C-9 check, the aggregation walk's spelling
(defn f6-direct-ident [s]
  (f6-direct-l3 (vs.reader-host/sym "identical?" "clojure.core")
                (f6-direct-l2 (vs.reader-host/sym "deref" "clojure.core") (f6-direct-l2 (f6-direct-sym "var") s))
                (f6-direct-sym (str (reader-symbol-name s) "__f6cap"))))

;; the capture defns of vars (a vector of bare symbols), each once per walked form, for the fresh-defs assembly
;; (agg-fresh-defs keeps one per unit)
(defn f6-direct-caps! [vars cx]
  (let [caps (form-nth cx 3)
        cnames (form-nth cx 4)]
    (loop [i 0]
      (if (< i (form-count vars))
        (let [v (form-nth vars i)
              nm (str (reader-symbol-name v) "__f6cap")]
          (if (f6-direct-bound? (deref cnames) nm)
            (recur (+ i 1))
            (do (f6-direct-pushv caps (vs.macros/f6-cap-defn v))
                (f6-direct-pushv cnames nm)
                (recur (+ i 1)))))
        nil))))

;; the site as written over a chunk size and a source: (reduce RF INIT (pmap CFN (partition-all n s))), every head
;; the site's own symbol
(defn f6-direct-orig [site n s]
  (let [coll (form-nth site 3)
        input (form-nth coll 2)]
    (f6-direct-l4 (form-nth site 0) (form-nth site 1) (form-nth site 2)
                  (f6-direct-l3 (form-nth coll 0) (form-nth coll 1)
                                (f6-direct-l3 (form-nth input 0) n s)))))

;; (vs.core/prog-h-fold-site RF CFN slices INIT (fn [] orig)) — rf and chunk-fn handed over as the VALUES the site
;; wrote them as (the reduce's first operand, pmap's first operand). MEASURED on pair 23818e80 (2026-11-14,
;; bench/wr/wr_probe.vs, fold_site_test): this runtime reads a var named in value position and a var called in call
;; position by different rules once a with-redefs form has named it, so a (fn [c] (CFN c)) wrapper answered the
;; redefined fn where the written (pmap CFN …) answered the first one. The site keeps the written operands.
(defn f6-direct-engine [site slices orig]
  (let [fn-sym (f6-direct-sym "fn")]
    (f6-direct-l6 (f6-direct-core "prog-h-fold-site")
                  (form-nth site 1)
                  (form-nth (form-nth site 3) 1)
                  slices
                  (form-nth site 2)
                  (f6-direct-l3 fn-sym (make-vector (reader-accum-new)) orig))))

;; VS_F6_LINES: "1" lets a site take arm A' (its chunks cut as LineRanges over the text's leaf); anything else, unset
;; included, sends every site to arm A (the written partitions as the engine's units). Read once a process, as
;; f6-fwd-read reads VS_F6_FWD. OFF by measurement — pair 07fa0eee, 2026-11-14, main's vanilla_1brc.vs, 500,000 rows:
;; with arm A' the fold phase read 17,124 ms on one worker and 15,856 ms on four, against 5,764 and 3,757 for the form
;; as written. Two costs, both on the caller: the chunk cutter's byte loop in core.vs ran 1.5 us a byte (10,509 ms for
;; the 500,000 lines; the same loop in a user defn with its operands cast to long took 22 ms), and every LineRange
;; chunk stores the text in a struct slot, which hashes the WHOLE text (41 ms a chunk over 6.85 MB — five structs
;; 207 ms, 25 vectors holding the text 1,061 ms, 25 vectors holding one LineRange of it 0.7 ms; probes/proto/
;; proto10.vs). The arm comes back on when its chunks are number triples walked by a twin of the chunk fn that takes
;; the leaf as an operand (specs/fold-fix/STATUS.md, the entry of this date).
(def f6-lines-mode (atom 0))
(defn f6-lines-on? []
  (let [m (deref f6-lines-mode)]
    (if (= m 0)
      (let [b (= (System/getenv "VS_F6_LINES") "1")]
        (reset! f6-lines-mode (if b 2 1))
        b)
      (= m 2))))

(defn f6-direct-emit-a [site cx]
  (let [coll (form-nth site 3)
        cfn (form-nth coll 1)
        input (form-nth coll 2)
        nform (form-nth input 1)
        src (form-nth input 2)
        n (f6-direct-sym "n__f6")
        s (f6-direct-sym "s__f6")
        cs (f6-direct-sym "cs__f6")
        let-sym (f6-direct-sym "let")
        if-sym (f6-direct-sym "if")
        t (if (f6-lines-on?) (f6-direct-lines-of src cx) nil)
        line? (if (nil? t) false (f6-direct-line-fn? (f6-direct-unit-def cfn cx)))]
    (if line?
      ;; A': (let [n N cs (if <src, text, chunk-fn unchanged> (line-chunks text n) nil)] (if cs <engine over cs> <site>))
      (let [orig (f6-direct-orig site n src)]
        (f6-direct-caps! (make-vector (accumulator-3 src t cfn)) cx)
        (f6-direct-l3 let-sym
                      (make-vector (accumulator-4 n nform
                                                  cs (f6-direct-l4 if-sym (f6-direct-ident src)
                                                                   (f6-direct-l4 if-sym (f6-direct-ident t)
                                                                                 (f6-direct-l4 if-sym (f6-direct-ident cfn)
                                                                                               (f6-direct-l3 (f6-direct-core "prog-h-fold-line-chunks") t n)
                                                                                               nil)
                                                                                 nil)
                                                                   nil)))
                      (f6-direct-l4 if-sym cs (f6-direct-engine site cs orig) orig)))
      ;; A: (let [n N s SRC] (if (counted? s) <engine over (partition-all n s)> <site>))
      (let [orig (f6-direct-orig site n s)]
        (f6-direct-l3 let-sym
                      (make-vector (accumulator-4 n nform s src))
                      (f6-direct-l4 if-sym (f6-direct-l2 (f6-direct-core "prog-h-fold-counted?") s)
                                    (f6-direct-engine site (f6-direct-l3 (form-nth input 0) n s) orig)
                                    orig))))))

;; the rewritten form for (reduce RF INIT (pmap CFN (partition-all N SRC))), or nil to leave it as written: reduce,
;; pmap and partition-all clojure.core's here; RF and CFN unit defns, neither holding `reduced` (the engine's combine
;; reads a reduced PARTIAL as its stop — a site whose fns can make one keeps reduce's own reading); INIT a form that
;; may be written twice (the rerun thunk carries the site)
(defn f6-direct-arm-a [site cx]
  (if (if (f6-direct-head? site "reduce" cx) (= (form-count site) 4) false)
    (let [rf (form-nth site 1)
          init (form-nth site 2)
          coll (form-nth site 3)]
      (if (if (f6-direct-head? coll "pmap" cx) (= (form-count coll) 3) false)
        (let [cfn (form-nth coll 1)
              input (form-nth coll 2)]
          (if (if (f6-direct-head? input "partition-all" cx) (= (form-count input) 3) false)
            (let [rfd (f6-direct-unit-def rf cx)
                  cfd (f6-direct-unit-def cfn cx)]
              (if (if (nil? rfd)
                    false
                    (if (nil? cfd)
                      false
                      (if (f6-direct-simple? init)
                        (if (vs.macros/f6-reduced-scan rfd 0) false (not (vs.macros/f6-reduced-scan cfd 0)))
                        false)))
                (f6-direct-emit-a site cx)
                nil))
            nil))
        nil))
    nil))

(declare f6-direct-walk)

;; x's elements walked: an accumulator of all of x, or nil when none changed (an unchanged form keeps its own
;; object — its locations and its metadata). The children of a binding form see its names (f1-form-locals,
;; over-approximated: a name bound anywhere in the form shadows, and a site under it is left as written).
(defn f6-direct-kids [x cx]
  (let [cx2 (if (form-list? x) (f6-direct-cx (f1-form-locals x (form-nth cx 0)) cx) cx)
        n (form-count x)]
    (loop [i 0 changed false a (reader-accum-new)]
      (if (< i n)
        (let [e (form-nth x i)
              w (f6-direct-walk e cx2)]
          (recur (+ i 1) (if (nil? w) changed true) (reader-accum-push a (if (nil? w) e w))))
        (if changed a nil)))))

;; x walked: the rewritten form, nil when nothing in it changed
(defn f6-direct-walk [x cx]
  (cond
    (form-list? x)
    (let [h (if (> (form-count x) 0) (form-nth x 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
      (cond
        (= (form-count x) 0) nil
        (if (nil? hn) false (or (auto-walk-skip-head? hn) (= hn "comment"))) nil
        (if (reader-symbol? h) (not (nil? (mx-macro-for-head h (form-nth cx 5)))) false) nil
        :else
        (let [em (f6-direct-arm-a x cx)]
          (if (nil? em)
            (let [m (f6-direct-let x cx)]
              (if (nil? m)
                (let [a (f6-direct-kids x cx)]
                  (if (nil? a) nil (make-list a)))
                (let [w (f6-direct-walk m cx)]
                  (if (nil? w) m w))))
            em))))
    (form-vector? x)
    (let [a (f6-direct-kids x cx)]
      (if (nil? a) nil (make-vector a)))
    :else nil))

(defn f6-direct-top [form w ns]
  ;; [walked-form cap-defns] — cap defns join agg-walk-top's
  ;; fresh-defs assembly beside the walk's own helpers and caps
  (if (not (vs.macros/f6-on?))
    (make-vector (accumulator-2 w (make-vector (reader-accum-new))))
    (let [caps (atom (make-vector (reader-accum-new)))
          cnames (atom (make-vector (reader-accum-new)))
          d (deref agg-defs)
          _ (reset! f6-walk-ns ns)
          cx (make-vector (accumulator-6 (make-vector (reader-accum-new))
                                         (if (nil? d) (make-vector (reader-accum-new)) d)
                                         (str (vs.analyzer-scope/nsc-name ns) "/")
                                         caps cnames ns))
          w2 (f6-direct-walk w cx)]
      (reset! f6-walk-ns nil)
      (make-vector (accumulator-2 (if (nil? w2) w w2) (deref caps))))))

