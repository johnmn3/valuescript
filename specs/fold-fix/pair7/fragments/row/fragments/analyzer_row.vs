;; ── ARM R — THE ROW (the ROW lane, 2026-11-14; DESIGN: lanes/ROW/DESIGN.md) ───────────────────────────────────────────
;; Arm A' (VS_F6_LINES) cuts a site's chunks as LineRanges and walks each chunk's rows as strings: it pays the row's
;; strings like the written form. Arm R fires on the same site when the unit's chunk fn is the 1BRC row shape —
;; (persistent! (reduce STEP (transient {}) (map PARSE lines))) with PARSE the index-of/subs pair and STEP the
;; [min sum max count] accumulator of DESIGN §1 — and emits the hand prototype's shape instead: the site's chunks as
;; [lo hi] NUMBER pairs over the text's leaf (cut by __row-skip, a byte loop in the unit), each chunk folded by
;; __row-chunk, a twin of the chunk fn that takes the leaf as an operand and folds the rows from bytes into a window
;; table (__row-fold: no call in its loop), or — a row the byte grammar refuses, or the table past half full — by the
;; user's own chunk fn over the LineRange of the same bytes. The lines def is rewritten where it stands to the
;; LineRange over the text (its only reader is this site, counted), so split-lines never runs; every non-fast path
;; is arm A' over that LineRange. Recognition is all-or-nothing: any clause of DESIGN §1 unproven, arm R is nil and
;; the site takes the arms it took before. Every defn here takes the walk context or at most 3 params — the 8-fixed-
;; parameter reframe that killed the first walk (fermi 05:27) is not re-armed.
;; FIRST-SESSION CHECKS (named in DESIGN §5 as V2/V3): the fresh-defs channel carrying these helper defns; quoted
;; template forms as data in this band; accumulator-5; the char literal's str spelling ("-" or "\\-": either is
;; accepted below, neither assumed); number-literal equality on reader forms.
;; These names are called above their defns. The pair-6 builder reports
;; "Unable to resolve symbol" for each, and stops at the first such name in
;; a form, so a mint only shows the earliest one. The full set, from the
;; fragment (every call that stands above its defn): f6-row-assoc?,
;; f6-row-slot?, f6-row-nth?, f6-row-sum?, f6-row-seed?, f6-row-single-use?,
;; f6-row-no-collide?, f6-row-no-shift?, f6-row-clone-kids, and
;; f6-direct-walk (whose own declare stands later, below this fragment;
;; apply_row.py removes that later one). One declare per name, the same
;; form the file already uses, before the first call.
(declare f6-apar-uses)
(declare f6-row-assoc?)
(declare f6-row-slot?)
(declare f6-row-nth?)
(declare f6-row-sum?)
(declare f6-row-seed?)
(declare f6-row-single-use?)
(declare f6-row-no-collide?)
(declare f6-row-no-shift?)
(declare f6-row-clone-kids)
(declare f6-direct-walk)

(defn f6-row-l5 [a b c d e] (make-list (accumulator-5 a b c d e)))

;; the bare name of x's head symbol, nil for anything else
(defn f6-row-hn [x]
  (if (form-list? x)
    (if (> (form-count x) 0)
      (let [h (form-nth x 0)]
        (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil))
      nil)
    nil))

;; [params body] of a defn/defn- form (docstring and attr maps skipped, as f6-direct-line-fn? skips them), else nil
(defn f6-row-defn-parts [form]
  (if (form-list? form)
    (let [hn (f6-row-hn form)
          n (form-count form)]
      (if (or (= hn "defn") (= hn "defn-"))
        (let [i (loop [k 2]
                  (if (< k n)
                    (let [a (form-nth form k)]
                      (if (or (form-map? a) (js-string? a)) (recur (+ k 1)) k))
                    k))]
          (if (if (< i n) (form-vector? (form-nth form i)) false)
            (make-vector (accumulator-2 (form-nth form i) (form-nth form (- n 1))))
            nil))
        nil))
    nil))

;; is x the call (nm …) of clojure.core's nm at these locals — THE SYMBOL CHECK, as f6-direct-head?
(defn f6-row-call? [x nm cx]
  (f6-direct-head? x nm cx))

;; the two subs shapes of the row's parse/tenths: (subs S a) and (subs S a b), S the very symbol
(defn f6-row-subs3? [x s a cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x "subs" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (= (str (form-nth x 2)) (str a))
        false)
      false)
    false))

(defn f6-row-subs4? [x s a b cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "subs" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (if (= (str (form-nth x 2)) (str a)) (= (str (form-nth x 3)) (str b)) false)
        false)
      false)
    false))

;; (parse-long inner) with inner the very form
(defn f6-row-pl? [x inner cx]
  (if (if (form-list? x) (= (form-count x) 2) false)
    (if (f6-row-call? x "parse-long" cx) (= (str (form-nth x 1)) (str inner)) false)
    false))

;; DESIGN §1 clause 6: PT's def is the tenths shape, exact modulo the let's local names (captured, not assumed):
;; (let [neg (= (first S) \-) s2 (if neg (subs S 1) S) d (str/index-of s2 ".")
;;       v (+ (* 10 (parse-long (subs s2 0 d))) (parse-long (subs s2 (inc d))))] (if neg (- v) v))
(defn f6-row-tenths? [form cx]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      false
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (and (= (form-count ps) 1)
             (reader-symbol? (form-nth ps 0))
             (form-list? body)
             (= (form-count body) 3)
             (= (f6-row-hn body) "let")
             (let [s (form-nth ps 0)
                   bv (form-nth body 1)
                   out (form-nth body 2)]
               (and (form-vector? bv)
                    (= (form-count bv) 8)
                    (let [neg (form-nth bv 0) e1 (form-nth bv 1) s2 (form-nth bv 2) e3 (form-nth bv 3)
                          d (form-nth bv 4) e5 (form-nth bv 5) v (form-nth bv 6) e7 (form-nth bv 7)]
                      (and (reader-symbol? neg) (reader-symbol? s2) (reader-symbol? d) (reader-symbol? v)
                           ;; e1: (= (first S) \-)
                           (form-list? e1) (= (form-count e1) 3) (f6-row-call? e1 "=" cx)
                           (form-list? (form-nth e1 1)) (= (form-count (form-nth e1 1)) 2)
                           (f6-row-call? (form-nth e1 1) "first" cx)
                           (f6-direct-is-sym? (form-nth (form-nth e1 1) 1) (reader-symbol-name s))
                           (let [cs (str (form-nth e1 2))] (or (= cs "-") (= cs "\\-")))
                           ;; e3: (if neg (subs S 1) S)
                           (form-list? e3) (= (form-count e3) 4) (= (f6-row-hn e3) "if")
                           (f6-direct-is-sym? (form-nth e3 1) (reader-symbol-name neg))
                           (f6-row-subs3? (form-nth e3 2) s 1 cx)
                           (f6-direct-is-sym? (form-nth e3 3) (reader-symbol-name s))
                           ;; e5: (str/index-of s2 ".")
                           (form-list? e5) (= (form-count e5) 3)
                           (= (f1-qname (form-nth e5 0) (form-nth cx 5)) "clojure.string/index-of")
                           (f6-direct-is-sym? (form-nth e5 1) (reader-symbol-name s2))
                           (= (form-nth e5 2) ".")
                           ;; e7: (+ (* 10 (parse-long (subs s2 0 d))) (parse-long (subs s2 (inc d))))
                           (form-list? e7) (= (form-count e7) 3) (f6-row-call? e7 "+" cx)
                           (form-list? (form-nth e7 1)) (= (form-count (form-nth e7 1)) 3)
                           (f6-row-call? (form-nth e7 1) "*" cx)
                           (= (form-nth (form-nth e7 1) 1) 10)
                           (f6-row-pl? (form-nth (form-nth e7 1) 2)
                                       (f6-direct-l4 (f6-direct-sym "subs") s2 0 d) cx)
                           (f6-row-pl? (form-nth e7 2)
                                       (f6-direct-l3 (f6-direct-sym "subs") s2
                                                     (f6-direct-l2 (f6-direct-sym "inc") d)) cx)
                           ;; out: (if neg (- v) v)
                           (form-list? out) (= (form-count out) 4) (= (f6-row-hn out) "if")
                           (f6-direct-is-sym? (form-nth out 1) (reader-symbol-name neg))
                           (form-list? (form-nth out 2)) (= (form-count (form-nth out 2)) 2)
                           (f6-row-call? (form-nth out 2) "-" cx)
                           (f6-direct-is-sym? (form-nth (form-nth out 2) 1) (reader-symbol-name v))
                           (f6-direct-is-sym? (form-nth out 3) (reader-symbol-name v)))))))))))

;; DESIGN §1 clause 5: PARSE's def is (let [i (index-of L ";")] [(subs L 0 i) (PT (subs L (inc i)))]); answers PT, else nil
(defn f6-row-parse? [form cx]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      nil
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (if (if (= (form-count ps) 1) (reader-symbol? (form-nth ps 0)) false)
          (let [l (form-nth ps 0)]
            (if (if (form-list? body) (= (form-count body) 3) false)
              (if (= (f6-row-hn body) "let")
                (let [bv (form-nth body 1)
                      res (form-nth body 2)]
                  (if (if (form-vector? bv) (= (form-count bv) 2) false)
                    (let [i (form-nth bv 0)
                          ix (form-nth bv 1)]
                      (if (reader-symbol? i)
                        (if (if (form-list? ix) (= (form-count ix) 3) false)
                          (if (= (f1-qname (form-nth ix 0) (form-nth cx 5)) "clojure.string/index-of")
                            (if (f6-direct-is-sym? (form-nth ix 1) (reader-symbol-name l))
                              (if (= (form-nth ix 2) ";")
                                (if (if (form-vector? res) (= (form-count res) 2) false)
                                  (if (f6-row-subs4? (form-nth res 0) l 0 i cx)
                                    (let [call (form-nth res 1)]
                                      (if (if (form-list? call) (= (form-count call) 2) false)
                                        (let [pt (form-nth call 0)]
                                          (if (reader-symbol? pt)
                                            (if (nil? (reader-symbol-ns pt))
                                              (if (f6-row-subs3? (form-nth call 1) l (f6-direct-l2 (f6-direct-sym "inc") i) cx)
                                                pt
                                                nil)
                                              nil)
                                            nil))
                                        nil))
                                    nil)
                                  nil)
                                nil)
                              nil)
                            nil)
                          nil)
                        nil))
                    nil))
                nil)
              nil))
          nil)))))

;; DESIGN §1 clause 7: STEP's def accumulates [min sum max count] over slots 0 1 2 3, seed [t t t 1]
(defn f6-row-step? [form cx]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      false
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (if (if (= (form-count ps) 2) (reader-symbol? (form-nth ps 0)) false)
          (let [acc (form-nth ps 0)
                dp (form-nth ps 1)]
            (if (if (form-vector? dp) (= (form-count dp) 2) false)
              (let [nm (form-nth dp 0)
                    t (form-nth dp 1)]
                (if (if (reader-symbol? nm) (reader-symbol? t) false)
                  (if (if (form-list? body) (= (form-count body) 4) false)
                    (if (= (f6-row-hn body) "if-let")
                      (let [bv (form-nth body 1)
                            hit (form-nth body 2)
                            miss (form-nth body 3)]
                        (if (if (form-vector? bv) (= (form-count bv) 2) false)
                          (let [s (form-nth bv 0)
                                g (form-nth bv 1)]
                            (if (reader-symbol? s)
                              (if (if (form-list? g) (= (form-count g) 3) false)
                                (if (f6-row-call? g "get" cx)
                                  (if (f6-direct-is-sym? (form-nth g 1) (reader-symbol-name acc))
                                    (if (f6-direct-is-sym? (form-nth g 2) (reader-symbol-name nm))
                                      (if (f6-row-assoc? hit acc nm s t cx)
                                        (f6-row-seed? miss acc nm t cx)
                                        false)
                                      false)
                                    false)
                                  false)
                                false)
                              false))
                          false))
                      false)
                    false)
                  false))
              false))
          false)))))

;; (assoc! acc nm [slot0 slot1 slot2 slot3]) with the four slot forms of clause 7
(defn f6-row-assoc? [x acc nm s t cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "assoc!" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name acc))
        (if (f6-direct-is-sym? (form-nth x 2) (reader-symbol-name nm))
          (let [vv (form-nth x 3)]
            (if (if (form-vector? vv) (= (form-count vv) 4) false)
              (if (f6-row-slot? (form-nth vv 0) "min" t s 0 cx)
                (if (f6-row-sum? (form-nth vv 1) s t cx)
                  (if (f6-row-slot? (form-nth vv 2) "max" t s 2 cx)
                    (f6-row-slot? (form-nth vv 3) "inc" nil s 3 cx)
                    false)
                  false)
                false)
              false))
          false)
        false)
      false)
    false))

;; (OP t (nth s k)) for min/max; (inc (nth s 3)) when OP is "inc" (t is nil then)
(defn f6-row-slot? [x op t s k cx]
  (if (= op "inc")
    (if (if (form-list? x) (= (form-count x) 2) false)
      (if (f6-row-call? x "inc" cx) (f6-row-nth? (form-nth x 1) s k cx) false)
      false)
    (if (if (form-list? x) (= (form-count x) 3) false)
      (if (f6-row-call? x op cx)
        (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name t))
          (f6-row-nth? (form-nth x 2) s k cx)
          false)
        false)
      false)))

;; (+ (nth s 1) t) — the sum slot, in the written order
(defn f6-row-sum? [x s t cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x "+" cx)
      (if (f6-row-nth? (form-nth x 1) s 1 cx)
        (f6-direct-is-sym? (form-nth x 2) (reader-symbol-name t))
        false)
      false)
    false))

(defn f6-row-nth? [x s k cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x "nth" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (= (form-nth x 2) k)
        false)
      false)
    false))

;; (assoc! acc nm [t t t 1])
(defn f6-row-seed? [x acc nm t cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "assoc!" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name acc))
        (if (f6-direct-is-sym? (form-nth x 2) (reader-symbol-name nm))
          (let [vv (form-nth x 3)]
            (if (if (form-vector? vv) (= (form-count vv) 4) false)
              (if (f6-direct-is-sym? (form-nth vv 0) (reader-symbol-name t))
                (if (f6-direct-is-sym? (form-nth vv 1) (reader-symbol-name t))
                  (if (f6-direct-is-sym? (form-nth vv 2) (reader-symbol-name t))
                    (= (form-nth vv 3) 1)
                    false)
                  false)
                false)
              false))
          false)
        false)
      false)
    false))

;; DESIGN §1 clause 4: CFN's def is (defn CFN [p] (persistent! (reduce STEP (transient {}) (map PARSE p))));
;; answers [step parse], else nil
(defn f6-row-cfn? [form cx]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      nil
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (if (if (= (form-count ps) 1) (reader-symbol? (form-nth ps 0)) false)
          (let [p (form-nth ps 0)]
            (if (if (form-list? body) (= (form-count body) 2) false)
              (if (f6-row-call? body "persistent!" cx)
                (let [r (form-nth body 1)]
                  (if (if (form-list? r) (= (form-count r) 4) false)
                    (if (f6-row-call? r "reduce" cx)
                      (let [step (form-nth r 1)
                            ti (form-nth r 2)
                            m (form-nth r 3)]
                        (if (reader-symbol? step)
                          (if (if (form-list? ti) (= (form-count ti) 2) false)
                            (if (f6-row-call? ti "transient" cx)
                              (if (if (form-list? m) (= (form-count m) 3) false)
                                (if (f6-row-call? m "map" cx)
                                  (if (f6-direct-is-sym? (form-nth m 2) (reader-symbol-name p))
                                    (let [parse (form-nth m 1)]
                                      (if (reader-symbol? parse)
                                        (make-vector (accumulator-2 step parse))
                                        nil))
                                    nil)
                                  nil)
                                nil)
                              false)
                            false)
                          nil))
                      nil)
                    nil))
                nil)
              nil))
          nil)))))

;; a def form whose INIT is arm A's site over src: answers [site rf cfn n], else nil (DESIGN §1 clause 1, slice 1:
;; the site is the def's init form, as in vanilla; a site nested in a later form is a later slice)
(defn f6-row-site-of [form cx]
  (let [init (f6-direct-def-init form)]
    (if (nil? init)
      nil
      (if (if (form-list? init) (= (form-count init) 4) false)
        (if (f6-direct-head? init "reduce" cx)
          (let [coll (form-nth init 3)]
            (if (if (form-list? coll) (= (form-count coll) 3) false)
              (if (f6-direct-head? coll "pmap" cx)
                (let [input (form-nth coll 2)]
                  (if (if (form-list? input) (= (form-count input) 3) false)
                    (if (f6-direct-head? input "partition-all" cx)
                      (make-vector (accumulator-4 init (form-nth init 1) (form-nth coll 1) (form-nth input 1)))
                      nil)
                    nil))
                nil)
              nil))
          nil)
        nil))))

;; THE PLAN (DESIGN §1): [src t rf cfn step parse] as the site's own symbol forms, or nil (tenths was proven inside
;; and is re-derived by the emitter from parse's def). A pure function
;; of the unit's defs, so the lines def and the site def find the same plan whichever the walk reaches first.
(defn f6-row-plan [cx]
  (let [defs (form-nth cx 1)
        nd (form-count defs)
        ;; clause 2: a lines def whose text fermi's own lines-of proves
        src (loop [i 0]
              (if (< i nd)
                (let [e (form-nth defs i)
                      f (form-nth e 1)]
                  (if (if (form-list? f) (= (f6-row-hn f) "def") false)
                    (let [nm (form-nth f 1)]
                      (if (reader-symbol? nm)
                        (if (nil? (f6-direct-lines-of nm cx)) (recur (+ i 1)) nm)
                        (recur (+ i 1))))
                    (recur (+ i 1))))
                nil))]
    (if (nil? src)
      nil
      (let [t (f6-direct-lines-of src cx)
            ;; clause 1: a def whose init is the site over src
            found (loop [i 0]
                    (if (< i nd)
                      (let [f (form-nth (form-nth defs i) 1)
                            so (f6-row-site-of f cx)]
                        (if (nil? so)
                          (recur (+ i 1))
                          (let [input (form-nth (form-nth so 0) 3)
                                part (form-nth input 2)]
                            (if (f6-direct-is-sym? (form-nth part 2) (reader-symbol-name src))
                              so
                              (recur (+ i 1))))))
                      nil))]
        (if (nil? found)
          nil
          (let [site (form-nth found 0)
                rf (form-nth found 1)
                cfn (form-nth found 2)
                n (form-nth found 3)
                rfd (f6-direct-unit-def rf cx)
                cfd (f6-direct-unit-def cfn cx)]
            (if (if (nil? rfd) false (if (nil? cfd) false (f6-direct-simple? (form-nth site 2))))
              (if (if (vs.macros/f6-reduced-scan rfd 0) false (not (vs.macros/f6-reduced-scan cfd 0)))
                (let [sp (f6-row-cfn? cfd cx)]
                  (if (nil? sp)
                    nil
                    (let [step (form-nth sp 0)
                          parse (form-nth sp 1)
                          sd (f6-direct-unit-def step cx)
                          pd (f6-direct-unit-def parse cx)]
                      (if (if (nil? sd) false (nil? pd))
                        nil
                        (let [tenths (f6-row-parse? pd cx)]
                          (if (nil? tenths)
                            nil
                            (let [td (f6-direct-unit-def tenths cx)]
                              (if (nil? td)
                                nil
                                (if (f6-row-tenths? td cx)
                                  (if (f6-row-step? sd cx)
                                    (if (f6-row-single-use? src cx)
                                      (if (f6-row-no-collide? cx)
                                        (if (f6-row-no-shift? (make-vector (accumulator-5 rf cfn step parse tenths)) cx)
                                          (make-vector (accumulator-6 src t rf cfn step parse))
                                          nil)
                                        nil)
                                      nil)
                                    nil)
                                  nil)))))))))
                nil)
              nil)))))))

;; uses of the unit var nm inside one def form: a single-arity defn whose params bind nm reaches the var nowhere
;; (the params scope the whole body), so 0 -- vanilla_main's (defn fold-chunk [lines] ...) beside (def lines ...);
;; otherwise f6-apar-uses, -1 still refusing any inner binder it cannot scope
(defn f6-row-def-uses [f nm]
  (let [parts (f6-row-defn-parts f)]
    (if (if (nil? parts)
          false
          (f6-direct-bound? (make-vector (f6-direct-syms (form-nth parts 0) (reader-accum-new))) nm))
      0
      (f6-apar-uses f nm))))

;; clause 3: src's name occurs exactly once across the unit's def forms but its own def's, and no inner binder of
;; the name anywhere (f6-apar-uses answers -1 then) -- a defn whose own params rebind the name counts 0 (f6-row-def-uses)
(defn f6-row-single-use? [src cx]
  (let [defs (form-nth cx 1)
        nm (reader-symbol-name src)
        q (str (form-nth cx 2) nm)]
    (loop [i 0 total 0]
      (if (< i (form-count defs))
        (let [e (form-nth defs i)]
          (if (= (form-nth e 0) q)
            (recur (+ i 1) total)
            (let [u (f6-row-def-uses (form-nth e 1) nm)]
              (if (< u 0) false (recur (+ i 1) (+ total u))))))
        (= total 1)))))

;; clause 8: the helper names are free in this unit
(defn f6-row-no-collide? [cx]
  (let [defs (form-nth cx 1)
        names (make-vector (accumulator-6 "__row-skip" "__row-fold" "__row-table-map" "__row-clear" "__row-take-window" "__row-chunk"))]
    (loop [i 0]
      (if (< i (form-count names))
        (if (nil? (f6-direct-def-ent defs (str (form-nth cx 2) (form-nth names i))))
          (recur (+ i 1))
          false)
        (if (nil? (f6-direct-def-ent defs (str (form-nth cx 2) "__row-windows")))
          (nil? (f6-direct-def-ent defs (str (form-nth cx 2) "__row-refused")))
          false)))))

;; no meaning shift recorded after any of the vars the emission bakes in (the census agg-census, as lines-of reads it)
(defn f6-row-no-shift? [vars cx]
  (loop [i 0]
    (if (< i (form-count vars))
      (if (f6-direct-shift-after? (str (form-nth cx 2) (reader-symbol-name (form-nth vars i))))
        false
        (recur (+ i 1)))
      true)))

;; x with the template placeholder __row-cfn__ replaced by the site's own chunk-fn symbol (index walk, as the
;; walk's own builders; maps are returned as they stand — the templates hold none)
(defn f6-row-clone [x cfn]
  (cond
    (reader-symbol? x) (if (f6-direct-is-sym? x "__row-cfn__") cfn x)
    (form-list? x) (make-list (f6-row-clone-kids x cfn))
    (form-vector? x) (make-vector (f6-row-clone-kids x cfn))
    :else x))

(defn f6-row-clone-kids [x cfn]
  (loop [i 0 a (reader-accum-new)]
    (if (< i (form-count x))
      (recur (+ i 1) (reader-accum-push a (f6-row-clone (form-nth x i) cfn)))
      a)))

;; one template's form, read from its text at each use. The templates were quoted forms. A quoted list constant in the
;; compiler image answers "page … is not resident" on the first form-nth of an element (7a-R, 2026-11-15:
;; (form-nth f6-row-tpl-windows 0) faulted at program start, the same CID every run, before any analysis). So the
;; image keeps only text, and the reader builds fresh forms in this run's slab.
(defn f6-row-tpl-read [src]
  (form-nth (form-vec (vs.reader/read-string-all src nil)) 0))

;; the eight helper defs, cloned for this site's chunk fn, into the walk's fresh-defs channel (the caps vector,
;; deduped by name through the cnames atom, as f6-direct-caps! rides it)
(defn f6-row-helpers! [cfn cx]
  (let [caps (form-nth cx 3)
        cnames (form-nth cx 4)
        tpls (make-vector (accumulator-6 f6-row-tpl-skip f6-row-tpl-fold f6-row-tpl-table-map f6-row-tpl-clear f6-row-tpl-take-window f6-row-tpl-chunk))
        names (make-vector (accumulator-6 "__row-skip" "__row-fold" "__row-table-map" "__row-clear" "__row-take-window" "__row-chunk"))]
    (loop [i 0]
      (if (< i (form-count tpls))
        (let [nm (form-nth names i)]
          (if (f6-direct-bound? (deref cnames) nm)
            (recur (+ i 1))
            (do (f6-direct-pushv caps (f6-row-clone (f6-row-tpl-read (form-nth tpls i)) cfn))
                (f6-direct-pushv cnames nm)
                (recur (+ i 1)))))
        (loop [j 0]
          (if (< j 2)
            (let [nm (if (= j 0) "__row-windows" "__row-refused")
                  tp (if (= j 0) f6-row-tpl-windows f6-row-tpl-refused)]
              (if (f6-direct-bound? (deref cnames) nm)
                (recur (+ j 1))
                (do (f6-direct-pushv caps (f6-row-tpl-read tp))
                    (f6-direct-pushv cnames nm)
                    (recur (+ j 1)))))
            nil))))))

;; DESIGN §3 level 2: arm A' over the LineRange the lines def now holds — fermi's engine, its slices cut by
;; prog-h-line-chunks over SRC, its rerun the site as written
(defn f6-row-fallback [site n src]
  (f6-direct-engine site
                    (f6-direct-l3 (f6-direct-core "prog-h-line-chunks") src n)
                    (f6-direct-orig site n src)))

;; the rewritten site for a plan site, or nil (DESIGN §2c). Called from f6-direct-arm-a in place of emit-a; arm A
;; has already proven the site's heads, counts, unit defs, reduced-freedom and simple init.
;; THE TEXT IS TAKEN AS A STRING LEAF, CHECKED (2026-11-15, the race lane): this batch's SLURP makes (slurp f) a
;; deferred text, and the first emission handed the text var to rt-strlen / line-range / __row-skip / __row-chunk as
;; it stood — a deferred text, a rope or "" there is not a flat leaf. The site binds tx = (vs.core/prog--str--1 T)
;; (a deferred text materialised once through its cell, a string itself) and takes Arm R only when tx is a
;; line-range-leaf? of at least one byte; anything else runs the site as written. The lines def is
;; (vs.core/line-range-of tx'): the LineRange for such a leaf, (split-lines s) itself otherwise — "" answers [""]
;; and the written fold throws on it exactly as before.
(defn f6-row-emit [site cx]
  (let [plan (f6-row-plan cx)]
    (if (nil? plan)
      nil
      (let [src (form-nth plan 0)
            t (form-nth plan 1)
            rf (form-nth plan 2)
            cfn (form-nth plan 3)
            parse (form-nth plan 5)
            ;; the plan carries [src t rf cfn step parse]; tenths is re-derived from parse's def (the plan
            ;; function already proved it exists and matches — this is the same pure check, read again)
            tenths (f6-row-parse? (f6-direct-unit-def parse cx) cx)
            coll (form-nth site 3)
            input (form-nth coll 2)]
        (if (if (nil? tenths)
              false
              (if (f6-direct-is-sym? (form-nth site 1) (reader-symbol-name rf))
                (if (f6-direct-is-sym? (form-nth coll 1) (reader-symbol-name cfn))
                  (f6-direct-is-sym? (form-nth input 2) (reader-symbol-name src))
                  false)
                false))
          (let [n (f6-direct-sym "n__f6")
                lim (f6-direct-sym "lim__row")
                ranges (f6-direct-sym "ranges__row")
                p (f6-direct-sym "p__row")
                acc (f6-direct-sym "acc__row")
                e (f6-direct-sym "e__row")
                r (f6-direct-sym "r__row")
                tx (f6-direct-sym "tx__row")
                fb (f6-row-fallback site n src)]
            (f6-direct-caps! (make-vector (accumulator-5 rf cfn parse tenths t)) cx)
            (f6-row-helpers! cfn cx)
            (f6-direct-l3 (f6-direct-sym "let")
                          (make-vector (accumulator-4 n (form-nth input 1) tx (f6-direct-l2 (f6-direct-core "prog--str--1") t)))
                          (f6-direct-l4 (f6-direct-sym "if")
                                        (f6-direct-l4 (f6-direct-sym "and")
                                                      (f6-direct-l2 (f6-direct-sym "number?") n)
                                                      (f6-direct-l3 (f6-direct-sym "<") 0 n)
                                                      (f6-direct-l3 (f6-direct-sym "and")
                                                                    (f6-direct-l2 (f6-direct-core "line-range-leaf?") tx)
                                                                    (f6-direct-l3 (f6-direct-sym "and")
                                                                                  (f6-direct-l3 (f6-direct-sym "<") 0 (f6-direct-l2 (f6-direct-core "rt-strlen") tx))
                                                                                  (f6-direct-l6 (f6-direct-sym "and")
                                                                    (f6-direct-ident rf)
                                                                    (f6-direct-ident cfn)
                                                                    (f6-direct-ident parse)
                                                                    (f6-direct-ident tenths)
                                                                    (f6-direct-ident t)))))
                                        (f6-direct-l3 (f6-direct-sym "let")
                                                      (make-vector (accumulator-4 lim (f6-direct-l3 (f6-direct-core "line-range-lim") tx (f6-direct-l2 (f6-direct-core "rt-strlen") tx))
                                                                                  ranges (f6-direct-l3 (f6-direct-sym "loop")
                                                                                                       (make-vector (accumulator-4 p 0 acc (make-vector (reader-accum-new))))
                                                                                                       (f6-direct-l4 (f6-direct-sym "if")
                                                                                                                     (f6-direct-l3 (f6-direct-sym "<") p lim)
                                                                                                                     (f6-direct-l3 (f6-direct-sym "let")
                                                                                                                                   (make-vector (accumulator-2 e (f6-row-l5 (f6-direct-sym "__row-skip") tx p lim n)))
                                                                                                                                   (f6-direct-l3 (f6-direct-sym "recur") e (f6-direct-l3 (f6-direct-sym "conj") acc (make-vector (accumulator-2 p e)))))
                                                                                                                     acc))))
                                                      (f6-direct-l6 (f6-direct-core "prog-h-fold-site")
                                                                    rf
                                                                    (f6-direct-l3 (f6-direct-sym "fn")
                                                                                  (make-vector (accumulator-1 r))
                                                                                  (f6-direct-l4 (f6-direct-sym "__row-chunk") tx (f6-direct-l3 (f6-direct-sym "nth") r 0) (f6-direct-l3 (f6-direct-sym "nth") r 1)))
                                                                    ranges
                                                                    (form-nth site 2)
                                                                    (f6-direct-l3 (f6-direct-sym "fn") (make-vector (reader-accum-new)) fb)))
                                        fb)))
          nil)))))

;; the walk's top, ROW's part: the plan's lines def is rewritten where it stands to the LineRange over its text
;; (DESIGN §2a); every other form goes to the walk as before. Returns the walked form, nil when unchanged —
;; f6-direct-top's own contract.
(defn f6-row-top [form w cx]
  (let [plan (f6-row-plan cx)]
    (if (nil? plan)
      (f6-direct-walk w cx)
      (let [src (form-nth plan 0)
            t (form-nth plan 1)]
        (if (if (form-list? form) (= (f6-row-hn form) "def") false)
          (if (f6-direct-is-sym? (form-nth form 1) (reader-symbol-name src))
            (f6-direct-l3 (f6-direct-sym "def")
                          src
                          (f6-direct-l2 (f6-direct-core "line-range-of") (f6-direct-l2 (f6-direct-core "prog--str--1") t)))
            (f6-direct-walk w cx))
          (f6-direct-walk w cx))))))
