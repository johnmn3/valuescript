;; ── ROW v2 + DEFER — THE STREAMED ROW FOLD AND THE DEFERRED FILE VARS (the race lane, 2026-11-15) ───────────────────
;; WHAT IT REPLACES. Pair 7's SLURP lane made every (slurp f) answer a deferred text and its split-lines a file-range,
;; two struct values no string or vector row but three reads; and ROW v1 fired on no program whose chunk fn names its
;; parameter after the lines var. MEASURED on pair 5e80a2b4 (2026-11-15, vanilla 500,000 rows): 17.6 s on one worker
;; and 13.9 s on four against pair 6's 4.0 and 2.2 (the file-range re-read and re-split on every seq step), and
;; (vec (str/split-lines (slurp f))) threw "Don't know how to create ISeq from: object".
;; THE RULE HERE. A deferred value is made in ONE place — a top-level (def T (slurp X)) of a program unit, and the
;; (def L (clojure.string/split-lines T)) that names T once — and is read by compiled code in ONE place: the row site
;; (def S (reduce RF {} (pmap CFN (partition-all N L)))) whose RF / CFN / STEP / PARSE / TENTHS are the proven 1BRC
;; shapes. Every other root form that may read T or L (rd-reads?: a free occurrence of the name — no enclosing fn or
;; let of the form binds it — or a namespace-qualified one; any form holding a dynamic name lookup) is preceded by a
;; force that sets the var's root to the string / the vector of lines it stands for, so no string row and no seq row
;; ever meets a deferred value; slurp anywhere else is pair 6's eager read (java-io-form's string branch asks
;; rd-slurp-head; java-io-call? lowers an armed literal path too). A def is deferred only when no earlier
;; root form of the compile may read its name (a fn defined above the def could otherwise run later and read it).
;; THE SITE. The row site is rewritten where it stands (rd-site-form): the helper defns of the streamed fold (the hand
;; program specs/fold-fix/race/proto/row2_helpers.vs, read here as text by the compiler's reader), the C-9 capture
;; defs of the five proven vars, and (def S (let [n N s L fb (fn [] <force L> <the site as written>)] …)): the fast
;; path when n is a positive integer, s is a file-range and the five vars hold what they held; (fb) otherwise, and
;; when the fast path answers nil (a row the byte grammar refuses, a table that fills, a short read). (fb) is the
;; site as written over the forced vector — the walk's arm A sees it there as it saw it before.
;; VS_ROW_TRACE=1 prints one line per decision. VS_F6=0 leaves the site as written (the lines var is forced there).
(declare rd-reads?)

(def rd-vars (atom nil))
(def rd-forms (atom []))
(def rd-busy (atom false))
(def rd-pending (atom nil))
(def rd-slurp-arm (atom false))
(def rd-trace-mode (atom 0))

(defn rd-trace? []
  (let [m (deref rd-trace-mode)]
    (if (= m 0)
      (let [b (= (System/getenv "VS_ROW_TRACE") "1")]
        (reset! rd-trace-mode (if b 2 1))
        b)
      (= m 2))))

(defn rd-trace! [msg]
  (if (rd-trace?) (println (str "VS_ROW_TRACE " msg)) nil))

;; ── the recognisers (ROW v1's, 2026-11-14, with: one body form required; every refusal nil or false as its caller
;; reads it; number literals compared by their text) ──
(defn f6-row-l5 [a b c d e] (make-list (accumulator-5 a b c d e)))

;; the bare name of x's head symbol, nil for anything else
(defn f6-row-hn [x]
  (if (form-list? x)
    (if (> (form-count x) 0)
      (let [h (form-nth x 0)]
        (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil))
      nil)
    nil))

;; [params body] of a defn/defn- form of ONE arity and ONE body form (a docstring and attr maps skipped), else nil
(defn f6-row-defn-parts [form]
  (if (form-list? form)
    (let [hn (f6-row-hn form)
          n (form-count form)]
      (if (or (= hn "defn") (= hn "defn-"))
        (let [i (loop [k 2]
                  (if (< k n)
                    (let [a (form-nth form k)]
                      (if (or (form-map? a) (if (js-string? a) (not (reader-symbol? a)) false)) (recur (+ k 1)) k))
                    k))]
          (if (if (= n (+ i 2)) (form-vector? (form-nth form i)) false)
            (make-vector (accumulator-2 (form-nth form i) (form-nth form (+ i 1))))
            nil))
        nil))
    nil))

;; is x the call (nm …) of clojure.core's nm at these locals — THE SYMBOL CHECK, as f6-direct-head?
(defn f6-row-call? [x nm cx]
  (f6-direct-head? x nm cx))

;; are the forms a and b the same reading: symbols by name and namespace, lists and vectors element by element,
;; anything else (a number, a string, a keyword) by its text
(declare rd-form=?)
(defn rd-form-kids=? [a b]
  (let [n (form-count a)]
    (if (= n (form-count b))
      (loop [i 0]
        (if (< i n) (if (rd-form=? (form-nth a i) (form-nth b i)) (recur (+ i 1)) false) true))
      false)))
(defn rd-form=? [a b]
  (cond
    (reader-symbol? a)
    (if (reader-symbol? b)
      (if (= (reader-symbol-name a) (reader-symbol-name b)) (= (reader-symbol-ns a) (reader-symbol-ns b)) false)
      false)
    (reader-symbol? b) false
    (form-list? a) (if (form-list? b) (rd-form-kids=? a b) false)
    (form-vector? a) (if (form-vector? b) (rd-form-kids=? a b) false)
    (or (form-list? b) (form-vector? b) (form-map? a) (form-map? b) (form-set? a) (form-set? b)) false
    :else (= (str a) (str b))))

;; is the form x the number literal k (compared by text: a reader number's own spelling)
(defn f6-row-num? [x k]
  (if (__vs-isNumberForm x) (= (str x) (str k)) false))

;; the two subs shapes of the row's parse/tenths: (subs S a) and (subs S a b), S the very symbol
(defn f6-row-subs3? [x s a cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x "subs" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (rd-form=? (form-nth x 2) a)
        false)
      false)
    false))

(defn f6-row-subs4? [x s a b cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "subs" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (if (rd-form=? (form-nth x 2) a) (rd-form=? (form-nth x 3) b) false)
        false)
      false)
    false))

;; (parse-long inner) with inner the very form
(defn f6-row-pl? [x inner cx]
  (if (if (form-list? x) (= (form-count x) 2) false)
    (if (f6-row-call? x "parse-long" cx) (rd-form=? (form-nth x 1) inner) false)
    false))

;; is the form x the string literal s (a string, no symbol)
(defn f6-row-str? [x s]
  (if (js-string? x) (if (reader-symbol? x) false (= x s)) false))

;; PT's def is the tenths shape, exact modulo the let's local names:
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
                           (f6-row-str? (form-nth e5 2) ".")
                           ;; e7: (+ (* 10 (parse-long (subs s2 0 d))) (parse-long (subs s2 (inc d))))
                           (form-list? e7) (= (form-count e7) 3) (f6-row-call? e7 "+" cx)
                           (form-list? (form-nth e7 1)) (= (form-count (form-nth e7 1)) 3)
                           (f6-row-call? (form-nth e7 1) "*" cx)
                           (f6-row-num? (form-nth (form-nth e7 1) 1) 10)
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

;; PARSE's def is (let [i (index-of L ";")] [(subs L 0 i) (PT (subs L (inc i)))]); answers PT, else nil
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
                              (if (f6-row-str? (form-nth ix 2) ";")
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

(defn f6-row-nth? [x s k cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x "nth" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (f6-row-num? (form-nth x 2) k)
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

;; (assoc! acc nm [slot0 slot1 slot2 slot3]) with the four slot forms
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
                    (f6-row-num? (form-nth vv 3) 1)
                    false)
                  false)
                false)
              false))
          false)
        false)
      false)
    false))

;; are the symbols a b c three different names
(defn rd-distinct3? [a b c]
  (if (= (reader-symbol-name a) (reader-symbol-name b))
    false
    (if (= (reader-symbol-name a) (reader-symbol-name c))
      false
      (not (= (reader-symbol-name b) (reader-symbol-name c))))))

;; STEP's def accumulates [min sum max count] over slots 0 1 2 3, seed [t t t 1]:
;; (defn STEP [acc [nm t]] (if-let [s (get acc nm)] (assoc! acc nm [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2))
;; (inc (nth s 3))]) (assoc! acc nm [t t t 1])))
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
                (if (if (reader-symbol? nm) (if (reader-symbol? t) (rd-distinct3? acc nm t) false) false)
                  (if (if (form-list? body) (= (form-count body) 4) false)
                    (if (= (f6-row-hn body) "if-let")
                      (let [bv (form-nth body 1)
                            hit (form-nth body 2)
                            miss (form-nth body 3)]
                        (if (if (form-vector? bv) (= (form-count bv) 2) false)
                          (let [s (form-nth bv 0)
                                g (form-nth bv 1)]
                            (if (if (reader-symbol? s) (if (rd-distinct3? s acc nm) (not (= (reader-symbol-name s) (reader-symbol-name t))) false) false)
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

;; CFN's def is (defn CFN [p] (persistent! (reduce STEP (transient {}) (map PARSE p)))); answers [step parse], else nil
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
                            (if (if (f6-row-call? ti "transient" cx)
                                  (if (form-map? (form-nth ti 1)) (= (form-count (form-nth ti 1)) 0) false)
                                  false)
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
                              nil)
                            nil)
                          nil))
                      nil)
                    nil))
                nil)
              nil))
          nil)))))

;; a def form whose INIT is (reduce RF INIT (pmap CFN (partition-all N SRC))), reduce / pmap / partition-all
;; clojure.core's here: answers [site rf cfn n], else nil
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

;; no meaning shift recorded after any of the vars the emission bakes in (the census, as f6-direct-lines-of reads it)
(defn f6-row-no-shift? [vars cx]
  (loop [i 0]
    (if (< i (form-count vars))
      (if (f6-direct-shift-after? (str (form-nth cx 2) (reader-symbol-name (form-nth vars i))))
        false
        (recur (+ i 1)))
      true)))

;; ── the merge shape: RF is the slot-wise merge of STEP's own aggregate ──
;; (OP (nth A I) (nth B I)), either operand order (min, max and + of two longs read the same either way)
(defn rd-nth-pair? [x op ab i cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x op cx)
      (let [a (form-nth ab 0)
            b (form-nth ab 1)]
        (if (if (f6-row-nth? (form-nth x 1) a i cx) (f6-row-nth? (form-nth x 2) b i cx) false)
          true
          (if (f6-row-nth? (form-nth x 1) b i cx) (f6-row-nth? (form-nth x 2) a i cx) false)))
      false)
    false))

;; (assoc M K V): V the symbol v when vec? is false, else [(min …0) (+ …1) (max …2) (+ …3)] over the pair ab
(defn rd-merge-assoc? [x mk v ab cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "assoc" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name (form-nth mk 0)))
        (if (f6-direct-is-sym? (form-nth x 2) (reader-symbol-name (form-nth mk 1)))
          (let [vv (form-nth x 3)]
            (if (nil? ab)
              (f6-direct-is-sym? vv (reader-symbol-name v))
              (if (if (form-vector? vv) (= (form-count vv) 4) false)
                (if (rd-nth-pair? (form-nth vv 0) "min" ab 0 cx)
                  (if (rd-nth-pair? (form-nth vv 1) "+" ab 1 cx)
                    (if (rd-nth-pair? (form-nth vv 2) "max" ab 2 cx)
                      (rd-nth-pair? (form-nth vv 3) "+" ab 3 cx)
                      false)
                    false)
                  false)
                false)))
          false)
        false)
      false)
    false))

;; (fn [m k s2] (if-let [s1 (get m k)] (assoc m k [min + max +]) (assoc m k s2)))
(defn rd-merge-fn? [f cx]
  (if (if (form-list? f) (= (form-count f) 3) false)
    (if (= (f6-row-hn f) "fn")
      (let [ps (form-nth f 1)
            body (form-nth f 2)]
        (if (if (form-vector? ps) (= (form-count ps) 3) false)
          (let [m (form-nth ps 0)
                k (form-nth ps 1)
                s2 (form-nth ps 2)]
            (if (if (reader-symbol? m) (if (reader-symbol? k) (if (reader-symbol? s2) (rd-distinct3? m k s2) false) false) false)
              (if (if (form-list? body) (= (form-count body) 4) false)
                (if (= (f6-row-hn body) "if-let")
                  (let [bv (form-nth body 1)]
                    (if (if (form-vector? bv) (= (form-count bv) 2) false)
                      (let [s1 (form-nth bv 0)
                            g (form-nth bv 1)]
                        (if (if (reader-symbol? s1)
                              (if (rd-distinct3? s1 m k) (not (= (reader-symbol-name s1) (reader-symbol-name s2))) false)
                              false)
                          (if (if (form-list? g) (= (form-count g) 3) false)
                            (if (f6-row-call? g "get" cx)
                              (if (f6-direct-is-sym? (form-nth g 1) (reader-symbol-name m))
                                (if (f6-direct-is-sym? (form-nth g 2) (reader-symbol-name k))
                                  (let [mk (make-vector (accumulator-2 m k))]
                                    (if (rd-merge-assoc? (form-nth body 2) mk s2 (make-vector (accumulator-2 s1 s2)) cx)
                                      (rd-merge-assoc? (form-nth body 3) mk s2 nil cx)
                                      false))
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
      false)
    false))

;; RF's def is (defn RF [m1 m2] (reduce-kv (fn [m k s2] …) m1 m2))
(defn rd-merge? [form cx]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      false
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (if (if (= (form-count ps) 2) (if (reader-symbol? (form-nth ps 0)) (reader-symbol? (form-nth ps 1)) false) false)
          (let [m1 (form-nth ps 0)
                m2 (form-nth ps 1)]
            (if (= (reader-symbol-name m1) (reader-symbol-name m2))
              false
              (if (if (form-list? body) (= (form-count body) 4) false)
                (if (f6-row-call? body "reduce-kv" cx)
                  (if (f6-direct-is-sym? (form-nth body 2) (reader-symbol-name m1))
                    (if (f6-direct-is-sym? (form-nth body 3) (reader-symbol-name m2))
                      (rd-merge-fn? (form-nth body 1) cx)
                      false)
                    false)
                  false)
                false)))
          false)))))

;; ── names ──
;; does the bare name nm mean clojure.core's (or the special form) in ns: no def of it here, not excluded from
;; clojure.core, not referred from another namespace, no user macro of the name
(defn rd-name-ok? [ns nm]
  (if (vs.analyzer-scope/nsc-defs-has? ns nm)
    false
    (if (vs.analyzer-scope/nsc-excluded? ns nm)
      false
      (if (nil? (vs.analyzer-scope/nsc-resolve-refer ns nm))
        (nil? (mx-macro-for-head (f6-direct-sym nm) ns))
        false))))

(defn rd-ok4? [ns a b c d]
  (if (rd-name-ok? ns a) (if (rd-name-ok? ns b) (if (rd-name-ok? ns c) (rd-name-ok? ns d) false) false) false))

;; the binders rd-reads? scopes by are the language's own here
(defn rd-binders-ok? [ns]
  (if (rd-ok4? ns "fn" "defn" "defn-" "let") (rd-name-ok? ns "loop") false))

;; every bare name the emitted site and the helper defns spell means clojure.core's here, and mmap / wasi are no alias
(defn rd-core-ok? [ns]
  (if (rd-binders-ok? ns)
    (if (rd-ok4? ns "cond" "atom" "deref" "swap!")
      (if (rd-ok4? ns "compare-and-set!" "conj" "count" "nth")
        (if (rd-ok4? ns "quot" "min" "max" "dec")
          (if (rd-ok4? ns "inc" "+" "-" "*")
            (if (rd-ok4? ns "<" ">" "=" ">=")
              (if (rd-ok4? ns "number?" "nil?" "integer?" "long")
                (if (rd-ok4? ns "bit-and" "bit-or" "bit-xor" "bit-shift-left")
                  (if (rd-ok4? ns "bit-shift-right" "unsigned-bit-shift-right" "unchecked-add" "unchecked-subtract")
                    (if (rd-ok4? ns "unchecked-multiply" "unchecked-inc" "transient" "persistent!")
                      (if (rd-ok4? ns "assoc!" "identical?" "alter-var-root" "try")
                        (if (rd-ok4? ns "subs" "parse-long" "if-let" "var")
                          (if (nil? (vs.analyzer-scope/nsc-resolve-alias ns "mmap"))
                            (nil? (vs.analyzer-scope/nsc-resolve-alias ns "wasi"))
                            false)
                          false)
                        false)
                      false)
                    false)
                  false)
                false)
              false)
            false)
          false)
        false)
      false)
    false))

;; the helper names are free in ns
(defn rd-names-free? [ns]
  (if (rd-ok4? ns "__row-pool" "__row-zero" "__row-window" "__row-take")
    (if (rd-ok4? ns "__row-give" "__row-scan" "__row-align" "__row-tail")
      (if (rd-ok4? ns "__row-last-nl" "__row-unit" "__row-merge" "__row-map")
        (rd-ok4? ns "__row-try" "__row-run" "n__f6" "s__f6")
        false)
      false)
    false))

;; ── reads ──
;; is nm a name whose lookup is made from data at run time (the forms that hold one force every deferred var)
(defn rd-dyn-name? [nm]
  (or (= nm "eval") (= nm "resolve") (= nm "ns-resolve") (= nm "requiring-resolve") (= nm "find-var")
      (= nm "intern") (= nm "ns-interns") (= nm "ns-map") (= nm "ns-publics") (= nm "ns-refers")
      (= nm "load-string") (= nm "load-file") (= nm "load-reader") (= nm "load")))

(defn rd-dyn? [x]
  (cond
    (reader-symbol? x) (rd-dyn-name? (reader-symbol-name x))
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
    (let [n (form-count x)]
      (loop [i 0]
        (if (< i n) (if (rd-dyn? (form-nth x i)) true (recur (+ i 1))) false)))
    :else false))

;; the occurrences in x of a symbol whose name part is nm — bound or free, quoted or not, any namespace part
(defn rd-count [x nm]
  (cond
    (reader-symbol? x) (if (= (reader-symbol-name x) nm) 1 0)
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
    (let [n (form-count x)]
      (loop [i 0 c 0]
        (if (< i n) (recur (+ i 1) (+ c (rd-count (form-nth x i) nm))) c)))
    :else 0))

(defn rd-reads-kids? [x nm sh from]
  (let [n (form-count x)]
    (loop [i from]
      (if (< i n) (if (rd-reads? (form-nth x i) nm sh) true (recur (+ i 1))) false))))

;; does the binding pattern p bind nm: 1 it does (the bare name as an element, at any vector depth) · 0 it does not ·
;; 2 undecided (the name stands in a map pattern, a default, a qualified spelling): read as a read
(defn rd-binds [p nm]
  (cond
    (reader-symbol? p)
    (if (= (reader-symbol-name p) nm) (if (nil? (reader-symbol-ns p)) 1 2) 0)
    (form-vector? p)
    (let [n (form-count p)]
      (loop [i 0 r 0]
        (if (< i n)
          (let [b (rd-binds (form-nth p i) nm)]
            (if (= b 2) 2 (recur (+ i 1) (if (= b 1) 1 r))))
          r)))
    :else (if (< 0 (rd-count p nm)) 2 0)))

;; one arity of a fn: its params at index i of x, its body after them
(defn rd-reads-arity? [x nm sh i]
  (let [b (rd-binds (form-nth x i) nm)]
    (if (= b 2)
      true
      (rd-reads-kids? x nm (if (= b 1) true sh) (+ i 1)))))

;; (fn name? [params] body…) · (fn name? ([params] body…)…) · the same under defn / defn- with its docstring and maps
(defn rd-reads-fn? [x nm sh]
  (let [n (form-count x)]
    (loop [i 1]
      (if (< i n)
        (let [e (form-nth x i)]
          (cond
            (reader-symbol? e) (if (= (reader-symbol-name e) nm) true (recur (+ i 1)))
            (form-vector? e) (rd-reads-arity? x nm sh i)
            (form-list? e)
            (loop [j i]
              (if (< j n)
                (let [a (form-nth x j)]
                  (if (if (form-list? a) (if (< 0 (form-count a)) (form-vector? (form-nth a 0)) false) false)
                    (if (rd-reads-arity? a nm sh 0) true (recur (+ j 1)))
                    (if (rd-reads? a nm sh) true (recur (+ j 1)))))
                false))
            :else (if (rd-reads? e nm sh) true (recur (+ i 1)))))
        false))))

;; (let [p1 e1 p2 e2 …] body…), loop the same: each init read before its pattern binds
(defn rd-reads-let? [x nm sh]
  (if (if (< 1 (form-count x)) (form-vector? (form-nth x 1)) false)
    (let [bv (form-nth x 1)
          nb (form-count bv)]
      (loop [j 0 s sh]
        (if (< (+ j 1) nb)
          (if (rd-reads? (form-nth bv (+ j 1)) nm s)
            true
            (let [b (rd-binds (form-nth bv j) nm)]
              (if (= b 2) true (recur (+ j 2) (if (= b 1) true s)))))
          (if (< j nb)
            true
            (rd-reads-kids? x nm s 2)))))
    (rd-reads-kids? x nm sh 0)))

;; may x read the var named nm: a namespace-qualified symbol of that name anywhere, or a bare one that no enclosing
;; fn / let / loop of x binds (sh: the name is bound here). Every other binder is read as none: its occurrences count.
(defn rd-reads? [x nm sh]
  (cond
    (reader-symbol? x)
    (if (= (reader-symbol-name x) nm) (if (nil? (reader-symbol-ns x)) (not sh) true) false)
    (form-list? x)
    (let [hn (f6-row-hn x)]
      (cond
        (= (form-count x) 0) false
        (nil? hn) (rd-reads-kids? x nm sh 0)
        ;; QUOTED DATA IS NO READ (pair 9, re-derived from the race lane's last log): defn's expansion carries its
        ;; param list as quoted data (:arglists (quote ([lines]))), and its symbols read as a read of the var `lines`
        (= hn "quote") false
        (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-")) (rd-reads-fn? x nm sh)
        (or (= hn "let") (= hn "let*") (= hn "loop") (= hn "loop*")) (rd-reads-let? x nm sh)
        :else (rd-reads-kids? x nm sh 0)))
    (or (form-vector? x) (form-map? x) (form-set? x)) (rd-reads-kids? x nm sh 0)
    :else false))

;; may any earlier root form of this compile read nm, or look a name up from data
(defn rd-earlier-reads? [nm]
  (let [fs (deref rd-forms)
        n (count fs)]
    (loop [i 0]
      (if (< i n)
        (let [f (nth fs i)]
          (if (rd-reads? f nm false)
            true
            (if (rd-dyn? f) true (recur (+ i 1)))))
        false))))

;; ── the record ──
(defn rd-vars-vec []
  (let [v (deref rd-vars)]
    (if (nil? v) (make-vector (reader-accum-new)) v)))

;; [name kind ns-name] joins the record (an entry of the same name and namespace is replaced)
(defn rd-record! [nm kind nsn]
  (let [old (rd-vars-vec)
        n (form-count old)]
    (reset! rd-vars
            (make-vector
              (reader-accum-push
                (loop [i 0 a (reader-accum-new)]
                  (if (< i n)
                    (let [e (form-nth old i)]
                      (recur (+ i 1)
                             (if (if (= (form-nth e 0) nm) (= (form-nth e 2) nsn) false) a (reader-accum-push a e))))
                    a))
                (make-vector (accumulator-3 nm kind nsn)))))
    nil))

;; (alter-var-root (var NS/NM) (fn [x] <the string a deferred text stands for · the lines a file-range stands for · x>))
(defn rd-force-form [nm nsn]
  (let [x (f6-direct-sym "x__row")
        if-sym (f6-direct-sym "if")]
    (f6-direct-l3 (f6-direct-sym "alter-var-root")
                  (f6-direct-l2 (f6-direct-sym "var") (vs.reader-host/sym nm nsn))
                  (f6-direct-l3 (f6-direct-sym "fn")
                                (make-vector (accumulator-1 x))
                                (f6-direct-l4 if-sym
                                              (f6-direct-l2 (f6-direct-core "deferred-text?") x)
                                              (f6-direct-l2 (f6-direct-core "materialise-text!") x)
                                              (f6-direct-l4 if-sym
                                                            (f6-direct-l2 (f6-direct-core "file-range?") x)
                                                            (f6-direct-l2 (f6-direct-core "fr-materialise-lines") x)
                                                            x))))))

;; ── the three shapes ──
;; (def NAME INIT): three elements, def itself, NAME a bare symbol carrying no :dynamic / :redef
(defn rd-def-head? [form]
  (if (if (form-list? form) (= (form-count form) 3) false)
    (let [h (form-nth form 0)
          t (form-nth form 1)]
      (if (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (= (reader-symbol-name h) "def") false) false)
        (if (if (reader-symbol? t) (nil? (reader-symbol-ns t)) false)
          (not (f1-meta-rebind? (reader-symbol-meta-form t)))
          false)
        false))
    false))

;; (def T (slurp X)), slurp the one java-io-call? lowers (clojure.core's: no local, no def, no refer of the name)
(defn rd-text-def? [form scope ns]
  (if (rd-def-head? form)
    (let [init (form-nth form 2)]
      (if (if (form-list? init) (= (form-count init) 2) false)
        (let [sh (form-nth init 0)]
          (if (if (reader-symbol? sh) (if (nil? (reader-symbol-ns sh)) (= (reader-symbol-name sh) "slurp") false) false)
            (if (java-lowering? ns)
              (if (nil? (scope-local scope "slurp"))
                (if (nil? (vs.analyzer-scope/nsc-resolve ns "slurp"))
                  (not (vs.analyzer-scope/nsc-defs-has? ns "slurp"))
                  false)
                false)
              false)
            false))
        false))
    false))

;; the head of a lowered slurp's string branch (java-io-form): core's deferred arm — a regular file answers its
;; deferred text, anything else falls through inside prog--slurp--1 to the eager read with its errors — for the ONE
;; slurp of the text def the hook armed; the written slurp (the kernel's eager read) for every other
(defn rd-slurp-head [head]
  (if (deref rd-slurp-arm)
    (do (reset! rd-slurp-arm false)
        (vs.reader-host/sym "prog--slurp--1" "vs.core"))
    head))

;; the text def deferred — recorded, its slurp's lowering armed, the form itself as written (the def-elision record
;; reads its init) — or nil: an earlier form may read the name, the name is already this namespace's, or a binder
;; head is not the language's here
(defn rd-text-rewrite [form ns]
  (let [tnm (reader-symbol-name (form-nth form 1))]
    (if (if (vs.analyzer-scope/nsc-defs-has? ns tnm)
          true
          (if (rd-binders-ok? ns) (rd-earlier-reads? tnm) true))
      (do (rd-trace! (str "text def " tnm ": read eagerly (an earlier form may read the name, or the name is taken)")) nil)
      (do (rd-record! tnm "text" (vs.analyzer-scope/nsc-name ns))
          (reset! rd-slurp-arm true)
          (rd-trace! (str "text def " tnm ": deferred"))
          form))))

(defn rd-cx [ns]
  (let [d (deref agg-defs)]
    (make-vector (accumulator-6 (make-vector (reader-accum-new))
                                (if (nil? d) (make-vector (reader-accum-new)) d)
                                (str (vs.analyzer-scope/nsc-name ns) "/")
                                (make-vector (reader-accum-new))
                                (make-vector (reader-accum-new))
                                ns))))

;; is form (def L (clojure.string/split-lines T)), T the bare symbol named tnm and named nowhere else in the form, L
;; another name no earlier form may read
(defn rd-lines-def? [form ns tnm]
  (if (rd-def-head? form)
    (let [t (f6-direct-split-lines-arg (form-nth form 2) (rd-cx ns))]
      (if (nil? t)
        false
        (if (f6-direct-is-sym? t tnm)
          (if (= (rd-count form tnm) 1)
            (let [lnm (reader-symbol-name (form-nth form 1))]
              (if (= lnm tnm)
                false
                (if (vs.analyzer-scope/nsc-defs-has? ns lnm)
                  false
                  (not (rd-earlier-reads? lnm)))))
            false)
          false)))
    false))

;; the plan's second half: the five defs and their shapes; [site rf cfn step parse tenths], else nil
(defn rd-site-plan2 [cx site rf cfn]
  (let [rfd (f6-direct-unit-def rf cx)
        cfd (f6-direct-unit-def cfn cx)]
    (if (if (nil? rfd) true (nil? cfd))
      (do (rd-trace! "site: the reducing fn or the chunk fn is no plain def of this unit") nil)
      (let [sp (f6-row-cfn? cfd cx)]
        (if (nil? sp)
          (do (rd-trace! "site: the chunk fn is not (persistent! (reduce STEP (transient {}) (map PARSE p)))") nil)
          (let [step (form-nth sp 0)
                parse (form-nth sp 1)
                sd (f6-direct-unit-def step cx)
                pd (f6-direct-unit-def parse cx)]
            (if (if (nil? sd) true (nil? pd))
              (do (rd-trace! "site: STEP or PARSE is no plain def of this unit") nil)
              (let [tenths (f6-row-parse? pd cx)]
                (if (nil? tenths)
                  (do (rd-trace! "site: PARSE's shape is refused") nil)
                  (let [td (f6-direct-unit-def tenths cx)]
                    (cond
                      (nil? td) (do (rd-trace! "site: TENTHS is no plain def of this unit") nil)
                      (not (f6-row-tenths? td cx)) (do (rd-trace! "site: TENTHS's shape is refused") nil)
                      (not (f6-row-step? sd cx)) (do (rd-trace! "site: STEP's shape is refused") nil)
                      (not (rd-merge? rfd cx)) (do (rd-trace! "site: the reducing fn is not STEP's slot-wise merge") nil)
                      (not (rd-names-free? (form-nth cx 5))) (do (rd-trace! "site: a helper name is taken") nil)
                      (not (rd-core-ok? (form-nth cx 5))) (do (rd-trace! "site: a core name the emission spells is shadowed") nil)
                      (not (f6-row-no-shift? (make-vector (accumulator-5 rf cfn step parse tenths)) cx))
                      (do (rd-trace! "site: a meaning shift follows one of the five defs") nil)
                      :else (make-vector (accumulator-6 site rf cfn step parse tenths)))))))))))))

;; the row site plan of a root form over the deferred lines var named lnm, else nil
(defn rd-site-plan [form ns lnm]
  (if (rd-def-head? form)
    (if (vs.macros/f6-on?)
      (let [cx (rd-cx ns)
            so (f6-row-site-of form cx)]
        (if (nil? so)
          (do (rd-trace! (str "site: " lnm " is read by a form that is not (def S (reduce RF INIT (pmap CFN (partition-all N " lnm "))))")) nil)
          (let [site (form-nth so 0)
                init (form-nth site 2)
                src (form-nth (form-nth (form-nth site 3) 2) 2)]
            (cond
              (not (f6-direct-is-sym? src lnm)) (do (rd-trace! "site: the source is not the lines var") nil)
              (not (= (rd-count form lnm) 1)) (do (rd-trace! "site: the lines var is named more than once") nil)
              (not (if (form-map? init) (= (form-count init) 0) false)) (do (rd-trace! "site: the init is not {}") nil)
              (not (f6-direct-simple? (form-nth so 3))) (do (rd-trace! "site: the chunk size is no simple form") nil)
              (= (reader-symbol-name (form-nth form 1)) lnm) nil
              :else (rd-site-plan2 cx site (form-nth so 1) (form-nth so 2))))))
      (do (rd-trace! "site: VS_F6=0, the site stays as written") nil))
    nil))

;; the identity terms of vars as nested ifs: (if I1 (if I2 … In false) false)
(defn rd-idents [vars]
  (loop [i (- (form-count vars) 1) acc nil]
    (if (< i 0)
      acc
      (let [t (f6-direct-ident (form-nth vars i))]
        (recur (- i 1) (if (nil? acc) t (f6-direct-l4 (f6-direct-sym "if") t acc false)))))))

;; the helper defns, read from their text by the compiler's own reader
(defn rd-helper-forms []
  (vs.reader/read-string-all (rd-helper-text) nil))

;; the rewritten root form for a planned site: (do <capture defs> <helper defns> (def S <the guarded fast path>))
(defn rd-site-form [form plan ns lnm]
  (let [site (form-nth plan 0)
        vars (make-vector (accumulator-5 (form-nth plan 1) (form-nth plan 2) (form-nth plan 3) (form-nth plan 4) (form-nth plan 5)))
        input (form-nth (form-nth site 3) 2)
        n (f6-direct-sym "n__f6")
        s (f6-direct-sym "s__f6")
        fb (f6-direct-sym "fb__row")
        m (f6-direct-sym "m__row")
        if-sym (f6-direct-sym "if")
        let-sym (f6-direct-sym "let")
        fbcall (make-list (accumulator-1 fb))
        body (f6-direct-l4 if-sym
                           (f6-direct-l4 if-sym
                                         (f6-direct-l2 (f6-direct-sym "integer?") n)
                                         (f6-direct-l3 (f6-direct-sym "<") 0 n)
                                         false)
                           (f6-direct-l4 if-sym
                                         (f6-direct-l2 (f6-direct-core "file-range?") s)
                                         (f6-direct-l4 if-sym
                                                       (rd-idents vars)
                                                       (f6-direct-l3 let-sym
                                                                     (make-vector (accumulator-2 m (f6-direct-l3 (f6-direct-sym "__row-run") s (form-nth site 2))))
                                                                     (f6-direct-l4 if-sym (f6-direct-l2 (f6-direct-sym "nil?") m) fbcall m))
                                                       fbcall)
                                         fbcall)
                           fbcall)
        fbfn (f6-direct-l4 (f6-direct-sym "fn")
                           (make-vector (reader-accum-new))
                           (rd-force-form lnm (vs.analyzer-scope/nsc-name ns))
                           site)
        newinit (f6-direct-l3 let-sym
                              (make-vector (accumulator-6 n (form-nth input 1) s (form-nth input 2) fb fbfn))
                              body)
        hs (rd-helper-forms)
        nh (form-count hs)
        caps (loop [i 0 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
               (if (< i 5)
                 (recur (+ i 1) (reader-accum-push a (vs.macros/f6-cap-defn (form-nth vars i))))
                 a))
        all (loop [i 0 a caps]
              (if (< i nh)
                (recur (+ i 1) (reader-accum-push a (form-nth hs i)))
                a))]
    (rd-trace! (str "site: " (reader-symbol-name (form-nth form 1)) " takes the streamed row fold over " lnm " (" nh " helper forms)"))
    (make-list (reader-accum-push all (make-list (accumulator-3 (form-nth form 0) (form-nth form 1) newinit))))))

;; the index in vars of the deferred var this root form is the aware reader of, -1 when none: a text var's is its
;; lines def, a lines var's the root form that names it once (the plan decides whether it is the row site)
(defn rd-aware-index [form ns vars]
  (let [nv (form-count vars)]
    (loop [i 0]
      (if (< i nv)
        (let [e (form-nth vars i)
              nm (form-nth e 0)]
          (if (= (form-nth e 1) "text")
            (if (rd-lines-def? form ns nm) i (recur (+ i 1)))
            (if (if (rd-def-head? form) (= (rd-count form nm) 1) false) i (recur (+ i 1)))))
        -1))))

;; THE HOOK'S REWRITE: the root form as it is analyzed, nil when it stands as written and is no aware reader.
;; Records a deferred text def and its lines def; forces every deferred var the form may read but the one it is the
;; aware reader of.
(defn rd-rewrite [form scope ns]
  (let [vars (rd-vars-vec)
        nv (form-count vars)
        nsn (vs.analyzer-scope/nsc-name ns)
        dyn (if (< 0 nv) (rd-dyn? form) false)
        ai0 (if (if (< 0 nv) (not dyn) false) (rd-aware-index form ns vars) -1)
        lines? (if (< ai0 0) false (= (form-nth (form-nth vars ai0) 1) "lines"))
        plan (if lines? (rd-site-plan form ns (form-nth (form-nth vars ai0) 0)) nil)
        ai (if lines? (if (nil? plan) -1 ai0) ai0)
        nf (loop [i 0 k 0]
             (if (< i nv)
               (recur (+ i 1)
                      (if (= i ai)
                        k
                        (if (if dyn true (rd-reads? form (form-nth (form-nth vars i) 0) false)) (+ k 1) k)))
               k))
        base (cond
               (not (nil? plan)) (rd-site-form form plan ns (form-nth (form-nth vars ai) 0))
               (< -1 ai) (do (rd-record! (reader-symbol-name (form-nth form 1)) "lines" nsn)
                             (rd-trace! (str "lines def " (reader-symbol-name (form-nth form 1)) ": the file-range of " (form-nth (form-nth vars ai) 0)))
                             form)
               (rd-text-def? form scope ns) (rd-text-rewrite form ns)
               :else nil)]
    (if (= nf 0)
      base
      (let [fa (loop [i 0 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
                 (if (< i nv)
                   (let [e (form-nth vars i)]
                     (recur (+ i 1)
                            (if (= i ai)
                              a
                              (if (if dyn true (rd-reads? form (form-nth e 0) false))
                                (do (rd-trace! (str "force " (form-nth e 2) "/" (form-nth e 0) " before a form that may read it"))
                                    (reader-accum-push a (rd-force-form (form-nth e 0) (form-nth e 2))))
                                a))))
                   a))]
        (make-list (reader-accum-push fa (if (nil? base) form base)))))))

;; THE HOOK (vs-analyze's arm, ahead of the whole-program walk): a root-scope form of a program unit, once — the
;; rewrite is analyzed under rd-busy, so its own children (analyzed at the same root scope) are not asked again
(defn rd-hook? [form scope ns opts]
  (if (or (form-list? form) (reader-symbol? form) (form-vector? form) (form-map? form) (form-set? form))
    (if (nil? (vs.analyzer-scope/sc-parent scope))
      (if (opt-allow-unresolved opts)
        (if (string-starts-with? (vs.analyzer-scope/nsc-name ns) "vs.")
          false
          (if (deref rd-busy)
            false
            (let [f2 (rd-rewrite form scope ns)]
              (if (form-list? form) (reset! rd-forms (conj (deref rd-forms) form)) nil)
              (if (nil? f2)
                false
                (do (reset! rd-pending f2) true)))))
        false)
      false)
    false))

(defn rd-analyze [scope ns opts]
  (let [f2 (deref rd-pending)]
    (reset! rd-pending nil)
    (reset! rd-busy true)
    (try
      (vs-analyze f2 scope ns opts)
      (finally (do (reset! rd-busy false) (reset! rd-slurp-arm false))))))
