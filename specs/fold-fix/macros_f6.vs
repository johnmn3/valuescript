(def f6-mode (atom 0))

(defn f6-on? []
  (let [m (deref f6-mode)]
    (if (= m 0)
      (let [b (not (= (System/getenv "VS_F6") "0"))]
        (reset! f6-mode (if b 2 1))
        b)
      (= m 2))))

(defn f6-sym-named? [f nm]
  (or (sym-named? f nm) (-val-eq f (vs.reader-host/sym nm "clojure.core"))))

(defn f6-combiner-op [f]
  (cond
    (f6-sym-named? f "+") "add"
    (f6-sym-named? f "*") "mul"
    (f6-sym-named? f "min") "min"
    (f6-sym-named? f "max") "max"
    (f6-sym-named? f "conj") "conj"
    :else nil))

(defn f6-long-lit [x]
  (if (vs.form-runtime/isNumberForm x)
    (if (= (vs.core/rt-litkind x) 0) x js/undefined)
    js/undefined))

(defn f6-abs [x]
  (if (< x 0) (- 0 x) x))

;; A fn form the classifier takes as pure: a bare or clojure.core symbol of this roster (total, effect-free core fns).
;; The purity walk is not asked here: it reads a form's fusion flags through -obj's (.-length kvs), and that read
;; traps in this builder — MEASURED 2026-11-14 on pair 2acb8a66: `(def b (reduce ^{:combiner +} + 0 (range 100000)))`
;; stopped the compile with `unreachable` under f6-src-inline? -> the purity entry -> purity-infer -> readFusionFlags
;; -> -obj -> leg:host.property-get -> flen. A fn outside the roster is refused: the site runs as written.
(defn- -f6-pure-fn? [f]
  (if (f6-sym-named? f "inc") true
    (if (f6-sym-named? f "dec") true
      (if (f6-sym-named? f "+") true
        (if (f6-sym-named? f "*") true
          (if (f6-sym-named? f "-") true
            (if (f6-sym-named? f "min") true
              (if (f6-sym-named? f "max") true
                (if (f6-sym-named? f "identity") true
                  (if (f6-sym-named? f "odd?") true
                    (if (f6-sym-named? f "even?") true
                      (if (f6-sym-named? f "pos?") true
                        (if (f6-sym-named? f "neg?") true
                          (if (f6-sym-named? f "zero?") true
                            (f6-sym-named? f "conj")))))))))))))))

;; quot and max, spelled over + - * < > only. MEASURED 2026-11-14 on pair 1f029f78: a `quot` call compiled into this
;; namespace is not served — `VS_F5=0 vs compile` of main's vanilla_1brc.vs stops at `X 2 0 1505 quot`, from
;; -f1-let-covered?'s evenness test (the one other quot in this file) — and `max` is used nowhere else here.
;; -f6-quot: floor(a / b) for a >= 0 and b > 0, by doubling (k the largest power of two with k·b <= r, each round).
(defn- -f6-quot [a b]
  (loop [q 0
         r a]
    (if (< r b)
      q
      (let [k (loop [d b
                     k 1]
                (if (<= d (- r d)) (recur (+ d d) (+ k k)) k))]
        (recur (+ q k) (- r (* k b)))))))

(defn- -f6-max [a b] (if (> a b) a b))

;; (range a), (range a b) or (range a b c) with every argument a Long literal: a source nothing else reaches and no
;; evaluation changes — the one call shape f6-src-inline? takes without asking purity (above)
(defn- -f6-range-lits? [src]
  (if (f6-sym-named? (-fnth src 0) "range")
    (let [n (vs.form-runtime/formCount src)]
      (if (if (< n 2) true (> n 4))
        false
        (loop [i 1]
          (if (< i n)
            (if (-defined? (f6-long-lit (-fnth src i))) (recur (+ i 1)) false)
            true))))
    false))

(defn f6-range-proof [op src]
  (if (and (vs.form-runtime/isList src) (f6-sym-named? (-fnth src 0) "range"))
    (let [n (vs.form-runtime/formCount src)
          a (if (>= n 2) (f6-long-lit (-fnth src 1)) js/undefined)
          b (if (>= n 3) (f6-long-lit (-fnth src 2)) js/undefined)
          s (if (>= n 4) (f6-long-lit (-fnth src 3)) 1)]
      (if (or (not (-defined? a)) (and (>= n 3) (not (-defined? b)))
              (and (>= n 4) (not (-defined? s))))
        false
        (let [lo (if (>= n 3) a 0)
              hi (if (>= n 3) b a)
              st (if (>= n 4) s 1)]
          (if (= st 0)
            false
            (let [m (-f6-max (f6-abs lo) (f6-abs hi))
                  cnt (+ (f6-abs (- hi lo)) 1)]
              (if (-val-eq op "add")
                (<= m (-f6-quot 1152921504606846976 cnt))
                (if (<= m 1)
                  true
                  (if (>= cnt 61)
                    false
                    (loop [i 0
                           acc 1]
                      (if (< i cnt)
                        (if (<= acc (-f6-quot 1152921504606846976 m))
                          (recur (+ i 1) (* acc m))
                          false)
                        true))))))))))
    false))

(defn f6-vector-proof [op src]
  (if (vs.form-runtime/isVector src)
    (let [n (vs.form-runtime/formCount src)]
      (loop [i 0
             m 0
             ok true]
        (if (< i n)
          (let [v (f6-long-lit (-fnth src i))]
            (if (-defined? v)
              (recur (+ i 1) (-f6-max m (f6-abs v)) ok)
              (recur (+ i 1) m false)))
          (if (not ok)
            false
            (if (-val-eq op "add")
              (if (= n 0) true (<= m (-f6-quot 1152921504606846976 n)))
              (if (<= m 1)
                true
                (if (>= n 61)
                  false
                  (loop [j 0
                         acc 1]
                    (if (< j n)
                      (if (<= acc (-f6-quot 1152921504606846976 m))
                        (recur (+ j 1) (* acc m))
                        false)
                      true)))))))))
    false))

(defn f6-lattice [op src]
  (cond
    (and (vs.form-runtime/isList src) (f6-sym-named? (-fnth src 0) "range"))
    (f6-range-proof op src) (vs.form-runtime/isVector src)
    (f6-vector-proof op src) :else
    false))

(defn f6-reduced-scan [form depth]
  (cond
    (reader-symbol? form) (f6-sym-named? form "reduced")
    (or (vs.form-runtime/isList form) (vs.form-runtime/isVector form)
        (form-map? form) (vs.reader-host/isSet form))
    (if (< depth 64)
      (let [n (vs.form-runtime/formCount form)]
        (loop [i 0]
          (if (< i n)
            (if (f6-reduced-scan (-fnth form i) (+ depth 1))
              true
              (recur (+ i 1)))
            false)))
      true)
    :else false))

(defn f6-stage-veto [stage]
  (if (vs.form-runtime/isList stage)
    (let [h (-fnth stage 0)]
      (cond
        (f6-sym-named? h "take") true
        (f6-sym-named? h "take-while") true
        (f6-sym-named? h "halt-when") true
        (f6-sym-named? h "comp")
        (let [n (vs.form-runtime/formCount stage)]
          (loop [i 1]
            (if (< i n)
              (if (f6-stage-veto (-fnth stage i)) true (recur (+ i 1)))
              false)))
        :else false))
    false))

(defn f6-xf-veto [xf]
  (if (nil? xf) false (f6-stage-veto xf)))

(defn f6-xf-bounds-ok [xf]
  (cond
    (nil? xf) true
    (vs.form-runtime/isList xf)
    (let [h (-fnth xf 0)]
      (cond
        (f6-sym-named? h "filter") true
        (f6-sym-named? h "remove") true
        (f6-sym-named? h "comp")
        (let [n (vs.form-runtime/formCount xf)]
          (loop [i 1]
            (if (< i n)
              (if (f6-xf-bounds-ok (-fnth xf i)) (recur (+ i 1)) false)
              true)))
        :else false))
    :else false))

(defn f6-hint [form]
  ;; the ^{:combiner C} hint's value form, or nil. A symbol's reader metadata is kept in the reader's side table and
  ;; read as its meta FORM (vs.core/rt-reader-meta-form, -agg-sym-meta's channel); a collection form carries _meta.
  ;; MEASURED 2026-11-14 (dev image 9fe98806, the walk's own form of (reduce ^{:combiner +} + 0 (range 100000))):
  ;; (-js-get rf "_meta") on the reducer symbol answers nothing, the analyzer's reader-symbol-meta-form the map
  ;; {:combiner +} — so no hinted reduce was ever classified (pair 23818e80 under vs-mesh, 4 workers: the hinted
  ;; reduce bumps neither dispatch counter, (fold + v) spawns 4). The canonical list (rt-reduce CTX SRC XF RF INIT)
  ;; built for the classifier carries no _meta of its own when its rf is a symbol: its hint is its rf's.
  (let [m0 (if (reader-symbol? form)
             (vs.core/rt-reader-meta-form form)
             (if (-js-obj? form) (-js-get form "_meta") nil))
        m (if (and (-truthy? m0) (form-map? m0))
            m0
            (if (and (vs.form-runtime/isList form)
                     (= (vs.form-runtime/formCount form) 6)
                     (reader-symbol? (-fnth form 4)))
              (vs.core/rt-reader-meta-form (-fnth form 4))
              nil))]
    (if (and (-truthy? m) (form-map? m))
      (let [n (vs.form-runtime/formCount m)]
        (loop [i 0]
          (if (< i (- n 1))
            (if (-kw-is? (-fnth m i) "combiner")
              (-fnth m (+ i 1))
              (recur (+ i 2)))
            nil)))
      nil)))

(defn f6-stage-recipe [stage]
  (if (vs.form-runtime/isList stage)
    (let [h (-fnth stage 0)]
      (cond
        (f6-sym-named? h "map") "stateless"
        (f6-sym-named? h "filter") "stateless"
        (f6-sym-named? h "remove") "stateless"
        (f6-sym-named? h "keep") "stateless"
        (f6-sym-named? h "mapcat") "stateless"
        (f6-sym-named? h "dedupe") "split-merge"
        (f6-sym-named? h "distinct") "split-merge"
        (f6-sym-named? h "comp")
        (let [n (vs.form-runtime/formCount stage)]
          (loop [i 1
                 r "stateless"]
            (if (< i n)
              (let [sr (f6-stage-recipe (-fnth stage i))]
                (cond
                  (-val-eq sr "sequential") "sequential"
                  (-val-eq sr "split-merge") (recur (+ i 1) "split-merge")
                  :else (recur (+ i 1) r)))
              r)))
        :else "sequential"))
    "sequential"))

(defn f6-xf-recipe [xf]
  (if (nil? xf) "stateless" (f6-stage-recipe xf)))

(defn f6-combiner-decision [xf rf src hint]
  (let [hint-op (if hint (f6-combiner-op hint) nil)
        rf-op (f6-combiner-op rf)]
    (cond
      ;; a hint naming a non-table combiner refuses the site
      (and hint (nil? hint-op)) nil
      ;; no hint and a non-table reducer: nothing regroups it
      (and (nil? hint) (nil? rf-op)) nil
      ;; hint and reducer are different table ops: no contract
      (and hint rf-op (not (-val-eq hint-op rf-op))) nil
      ;; hint with a non-table reducer: purity is still proven
      (and hint (nil? rf-op)
           (not (and (-f6-pure-fn? rf)
                     (not (f6-reduced-scan rf 0)))))
      nil :else
      (let [op (if hint hint-op rf-op)
            c (if hint hint rf)]
        (if (or (-val-eq op "add") (-val-eq op "mul"))
          (if (and (f6-xf-bounds-ok xf) (f6-lattice op src)) c nil)
          c)))))

(defn f6-stage-purity [stage]
  (let [h (-fnth stage 0)]
    (cond
      (f6-sym-named? h "comp")
      (let [n (vs.form-runtime/formCount stage)]
        (loop [i 1]
          (if (< i n)
            (if (f6-stage-purity (-fnth stage i)) (recur (+ i 1)) false)
            true)))
      (or (f6-sym-named? h "map") (f6-sym-named? h "filter")
          (f6-sym-named? h "remove") (f6-sym-named? h "keep")
          (f6-sym-named? h "mapcat"))
      (-f6-pure-fn? (-fnth stage 1)) :else
      false)))

(defn f6-xf-purity [xf]
  (if (nil? xf) true (f6-stage-purity xf)))

(defn f6-src-inline? [src]
  (cond
    (vs.form-runtime/isVector src) true
    (analyzer-string? src) true
    (vs.form-runtime/isList src)
    (let [h (-fnth src 0)
          n (vs.form-runtime/formCount src)]
      (cond
        (or (f6-sym-named? h "var") (f6-sym-named? h "var-get")
            (f6-sym-named? h "deref") (f6-sym-named? h "quote"))
        false
        (or (f6-sym-named? h "map") (f6-sym-named? h "filter")
            (f6-sym-named? h "remove") (f6-sym-named? h "keep")
            (f6-sym-named? h "mapcat") (f6-sym-named? h "sequence")
            (f6-sym-named? h "eduction") (f6-sym-named? h "take")
            (f6-sym-named? h "drop"))
        (f6-src-inline? (-fnth src (- n 1))) :else
        (-f6-range-lits? src)))
    :else false))

(defn f6-src-decompose [src]
  (if (vs.form-runtime/isList src)
    (let [h (-fnth src 0)]
      (if (and (or (f6-sym-named? h "sequence") (f6-sym-named? h "eduction"))
               (= (vs.form-runtime/formCount src) 3))
        (-vec2 (-fnth src 1) (-fnth src 2))
        nil))
    nil))

;; D41 (W8 §6): the five combiner ops do not share one seeding. `fold` seeds its combine from
;; (combinef) — the 0-arity call — so a fused site's combiner must answer the op's identity at
;; 0-arity and merge a partial at 2-arity by applying the op. add/mul already do (their own
;; 0-arity IS the identity in this core) and keep the bare name; min/max have no 0-arity, and
;; conj's merge must append the partial's elements in order, never the partial as one element.
;; One emission-side table; the fold engine and its rerun thunk are untouched.
(defn- -f6-two62 [] (-list3 (-sym "bit-shift-left") 1 62))

(defn f6-seed-form [op]
  (cond (-val-eq op "add") 0
        (-val-eq op "mul") 1
        ;; Long/MAX_VALUE and Long/MIN_VALUE as forms the PROGRAM evaluates, from 2^62: a Long literal past 2^53
        ;; written in this file arrives rounded — MEASURED 2026-11-14 on pair 2acb8a66, (vs.macros/f6-seed-form "min")
        ;; called from a program answered 9223372036854776000
        (-val-eq op "min") (-list3 (-sym "+") (-list3 (-sym "-") (-f6-two62) 1) (-f6-two62))
        (-val-eq op "max") (-list3 (-sym "-") (-list3 (-sym "-") 0 (-f6-two62)) (-f6-two62))
        (-val-eq op "conj") (-vec0)
        :else nil))

(defn f6-combiner-form [c]
  ;; c is the combiner SYMBOL whose op is one of the five (f6-combiner-decision guarantees it
  ;; wherever f6-emit is reached). Answers c itself for add/mul, else a two-arity fn form whose
  ;; 0-arity is the op's seed and whose 2-arity merges by the op (conj: reduce conj, in order).
  (let [op (f6-combiner-op c)]
    (if (or (-val-eq op "add") (-val-eq op "mul"))
      c
      (-list3 (-sym "fn")
              (-list2 (-vec0) (f6-seed-form op))
              (-list2 (-vec2 (-sym "a") (-sym "p"))
                      (if (-val-eq op "conj")
                        (-list4 (-sym "reduce") c (-sym "a") (-sym "p"))
                        (-list3 c (-sym "a") (-sym "p"))))))))

(defn f6-emit [c init rf src xf]
  (let [step (if (nil? xf) rf (-list2 xf rf))
        comb (f6-combiner-form c)]
    (-list3 comb init (-list4 (-sym "fold") comb step src))))

(defn f6-capture-sym [sym]
  (let [ns (reader-symbol-ns sym)
        nm (str (reader-symbol-name sym) "__f6cap")]
    (if (nil? ns) (-sym nm) (vs.reader-host/sym nm ns))))

(defn f6-identity-term [sym]
  (let [vg (vs.reader-host/sym "var-get" "clojure.core")
        vr (vs.reader-host/sym "var" "clojure.core")]
    (-list3 (-sym "identical?") (-list2 vg (-list2 vr sym))
            (-list2 vg (-list2 vr (f6-capture-sym sym))))))

(defn f6-identity-wrap [descriptor fused original]
  (let [roles [:step :combiner :wrapper :nf]
        terms (loop [i 0
                     acc (-acc0)]
                (if (< i 4)
                  (let [v (get descriptor (-fnth roles i) nil)]
                    (if (reader-symbol? v)
                      (recur (+ i 1) (-acc-push acc (f6-identity-term v)))
                      (recur (+ i 1) acc)))
                  (-make-vector acc)))]
    (if (= (vs.form-runtime/formCount terms) 0)
      fused
      (-list4 (-sym "if")
              (-make-list (loop [i 0
                                 acc (-acc-push (-acc0) (-sym "and"))]
                            (if (< i (vs.form-runtime/formCount terms))
                              (recur (+ i 1) (-acc-push acc (-fnth terms i)))
                              acc)))
              fused original))))

(defn f6-classify [form]
  (if (not (= (vs.form-runtime/formCount form) 6))
    form
    (let [ctx-form (-fnth form 1)
          ctx (if (reader-keyword? ctx-form) (.-name ctx-form) nil)
          src0 (-fnth form 2)
          xf0 (-fnth form 3)
          rf (-fnth form 4)
          init (-fnth form 5)
          xf (if (or (nil? xf0) (sym-named? xf0 "nil")) nil xf0)
          dec (if (nil? xf) (f6-src-decompose src0) nil)
          xf2 (if dec (-fnth dec 0) xf)
          src (if dec (-fnth dec 1) src0)
          hint (f6-hint form)]
      (cond
        (nil? ctx) form
        (-val-eq ctx "run") form
        (f6-xf-veto xf2) form
        ;; the corrected fusion-safety rule: stage purity and
        ;; source unreachability, both required, neither implied
        ;; by consumption
        (not (f6-xf-purity xf2)) form
        (not (f6-src-inline? src)) form
        (and (-val-eq ctx "reduce") (nil? xf2) (nil? hint)) form
        (and (-val-eq ctx "transduce") (nil? (f6-combiner-op rf))) form
        ;; + and * are regrouped only inside the Long lattice (f6-lattice proves the SOURCE): a start value that is not a
        ;; Long literal — a Double, a var — would be added in another order than the written reduce adds it
        (and (or (-val-eq (f6-combiner-op (if hint hint rf)) "add") (-val-eq (f6-combiner-op (if hint hint rf)) "mul"))
             (not (-defined? (f6-long-lit init))))
        form
        (not (-val-eq (f6-xf-recipe xf2) "stateless")) form
        :else
        (let [c (f6-combiner-decision xf2 rf src hint)]
          (if (nil? c) form (f6-emit c init rf src xf2)))))))

;; ── F6 S1 — the pair-3 collation adapter ──
;; ENGINE coded this arm against C-14's sketch: a 1-ary agg-recognized?
;; answering a descriptor map, and a 1-ary agg-walk-form. The landed
;; C-14 surface is different: agg-recognise [site defs] answers
;; [kind refusal detail] over a site vector only the analyzer can
;; build (its noted-defs table, the unit's namespace, the form's macro
;; heads are analyzer state; a macros-side bridge is blocked —
;; PAIR3-PREP-REPORT §2.1 β). The S1 arm therefore lives analyzer-side:
;; f6-s1-top in analyzer.vs, inside agg-walk-top's result handling,
;; reusing that pass's single walk. What remains here is the form-level
;; machinery the glue calls: the descriptor over the landed detail,
;; the root-site shape tests, and the C-9 capture defn in F6's
;; spelling (the mirror of -agg-cap-defn).
;;
;; The descriptor: agg-recognise's detail [step-qname params key-sym
;; val-sym upd ini spec0 spec1 nf] exposes exactly ONE copied var for
;; a recognised site — the step/merge var (detail[0]). The S1 chunk
;; pipeline's vars are not copied by the lowering (the site's source
;; form evaluates at runtime, so redefinitions of them are seen
;; naturally); :nf in the detail is the value arity, a number, not a
;; var. f6-identity-wrap checks the vars the descriptor names.

(defn f6-descriptor [rf]
  {:step rf})

(defn f6-site-rf [form]
  ;; the step symbol of a root (reduce rf init src) site, or of its
  ;; (persistent! (reduce …)) wrap; nil for any other root shape
  (if (and (vs.form-runtime/isList form)
           (> (vs.form-runtime/formCount form) 0))
    (let [h (-fnth form 0)]
      (cond
        (and (reader-symbol? h) (f6-sym-named? h "reduce")
             (= (vs.form-runtime/formCount form) 4))
        (-fnth form 1)
        (and (reader-symbol? h) (f6-sym-named? h "persistent!")
             (= (vs.form-runtime/formCount form) 2)
             (vs.form-runtime/isList (-fnth form 1))
             (> (vs.form-runtime/formCount (-fnth form 1)) 0)
             (reader-symbol? (-fnth (-fnth form 1) 0))
             (f6-sym-named? (-fnth (-fnth form 1) 0) "reduce")
             (= (vs.form-runtime/formCount (-fnth form 1)) 4))
        (-fnth (-fnth form 1) 1)
        :else nil))
    nil))

(defn f6-root-lowered? [w]
  ;; the walk answers a recognised root site as (no-fuse …), or
  ;; (persistent! (no-fuse …)) for the wrapped site
  (if (and (vs.form-runtime/isList w)
           (> (vs.form-runtime/formCount w) 0))
    (let [h (-fnth w 0)]
      (cond
        (and (reader-symbol? h) (f6-sym-named? h "no-fuse")) true
        (and (reader-symbol? h) (f6-sym-named? h "persistent!")
             (= (vs.form-runtime/formCount w) 2)
             (vs.form-runtime/isList (-fnth w 1))
             (> (vs.form-runtime/formCount (-fnth w 1)) 0)
             (reader-symbol? (-fnth (-fnth w 1) 0)))
        (f6-sym-named? (-fnth (-fnth w 1) 0) "no-fuse")
        :else false))
    false))

(defn f6-cap-defn [rf]
  ;; (def <step-name>__f6cap (deref (var <rf>))) — freezes the var's root at this point of the unit's load, read
  ;; the way f6-identity-term reads it (var-get). A symbol reference is another object than the var's root
  ;; (MEASURED 2026-11-09, -agg-cap-defn's note), so (def cap rf) failed the check on every call
  (-list3 (-sym "def") (-sym (str (reader-symbol-name rf) "__f6cap"))
          (-list2 (-core-sym "deref") (-list2 (-sym "var") rf))))

;; f6-walk-top stands ABOVE f6-produce (its only caller-shaped consumer besides the
;; walk itself): the mint session compiles in the records' dependency order, and a
;; reference from a new def to a later-compiled same-file def does not resolve
;; (measured on the Landing E mint, 2026-11-13). Moved here verbatim from below
;; f6-produce for that reason; its own callees all stand above this point.
(defn f6-walk-top [form]
  (cond
    (not (f6-on?)) form
    (not (vs.form-runtime/isList form)) form
    :else
    (let [h (-fnth form 0)]
      (cond
        (or (f6-sym-named? h "rt-reduce")
            (and (reader-symbol? h) (-val-eq (reader-symbol-ns h) "vs.core")
                 (-val-eq (reader-symbol-name h) "rt-reduce")))
        (f6-classify form) :else
        form))))

;; ── F6-P: the producer (W8 §4). F1's sites and AGG's root sites never present the
;; canonical list f6-classify matches — F1 carries a SPEC vector, AGG a walked body — so the
;; classifier had no caller-shaped input outside core's own printed forms. f6-produce rebuilds
;; the canonical list (rt-reduce CTX SRC XF RF INIT) from an F1 SPEC and offers it to
;; f6-walk-top; acceptance is the classifier's own verdict (it answers a different form), and
;; every refusal falls through to the site's existing lowering byte-for-byte.
(defn f6-xf-stage-spell [kind fn]
  ;; one stage of the descriptor, spelled as the canonical XF language spells it (the inverse
  ;; reading of f6-stage-recipe's table; kind 19 is the stage fn itself). nil = unspellable.
  (cond (= kind 1)  (-list2 (-sym "map") fn)
        (= kind 2)  (-list2 (-sym "filter") fn)
        (= kind 3)  (-list2 (-sym "remove") fn)
        (= kind 4)  (-list2 (-sym "take") fn)
        (= kind 5)  (-list2 (-sym "drop") fn)
        (= kind 6)  (-list2 (-sym "keep") fn)
        (= kind 7)  (-list2 (-sym "mapcat") fn)
        (= kind 8)  (-list2 (-sym "take-while") fn)
        (= kind 9)  (-list2 (-sym "drop-while") fn)
        (= kind 11) (-list2 (-sym "partition-all") fn)
        (= kind 12) (-list2 (-sym "map-indexed") fn)
        (= kind 13) (-list2 (-sym "take-nth") fn)
        (= kind 14) (-list2 (-sym "interpose") fn)
        (= kind 15) (-list2 (-sym "partition-by") fn)
        (= kind 16) (-list1 (-sym "dedupe"))
        (= kind 17) (-list1 (-sym "distinct"))
        (= kind 18) (-list2 (-sym "keep-indexed") fn)
        (= kind 19) fn
        :else nil))

(defn f6-xf-spell [kinds fns]
  ;; the composed descriptor in meet order: zero stages answers :none, one stage the stage
  ;; itself, more the (comp …) descriptor list — the spelling canonical_form_test pins.
  ;; :refuse when any stage is unspellable.
  (let [n (vs.form-runtime/formCount kinds)]
    (if (= n 0)
      "none"
      (loop [i 0 acc (-acc0) only nil]
        (if (< i n)
          (let [s (f6-xf-stage-spell (-fnth kinds i) (-fnth fns i))]
            (if (nil? s)
              "refuse"
              (recur (+ i 1) (-acc-push acc s) s)))
          (if (= n 1)
            only
            (-make-list (-acc-into (-acc1 (-sym "comp")) acc))))))))

(defn f6-produce [spec walked meta]
  ;; spec: F1's SPEC vector [mode f init kinds fns x direct k helper]; walked: the walked
  ;; parts [mode f init kinds fns x]; meta: the site form's _meta, the combiner hint's
  ;; channel (a hint spelled on the call form is copied onto the canonical list here; the
  ;; rf's own _meta is the fallback). Answers the fused form, or nil (refusal — the caller
  ;; lowers as today).
  (let [mode (-fnth spec 0)
        rf (-fnth walked 1)
        init (-fnth walked 2)
        kinds (-fnth spec 3)
        fns (-fnth spec 4)
        src (-fnth walked 5)
        xf (f6-xf-spell kinds fns)]
    (if (or (nil? xf) (-val-eq xf "refuse"))
      nil
      (let [form (-list6 (-sym "rt-reduce") (-kw mode) src
                         (if (-val-eq xf "none") nil xf)
                         rf init)
            m (if (nil? meta) (if (-js-obj? rf) (-js-get rf "_meta") nil) meta)]
        (if (nil? m) nil (-obj-set form "_meta" m))
        (let [out (f6-walk-top form)]
          (if (-strict-eq out form)
            nil
            out))))))

(defn f6-source-reduce-fused [node]
  ;; Landing E completion (W8 S4.2): a SOURCE-level (reduce rf init src) whose
  ;; rf carries the ^{:combiner ...} hint never becomes an F1 SPEC at this pin
  ;; (f1-site builds SPECs only for chained sources and inline-step
  ;; transduces), so f6-classify never sees it and the hinted site runs
  ;; serially -- measured: (reduce ^{:combiner +} + 0 (range 100000)) bumps
  ;; neither par counter. Spell the canonical list exactly as f6-produce
  ;; spells it (the rf's _meta is the hint's channel, transferred here) and
  ;; offer it to f6-walk-top; nil on refusal, the fused form on acceptance.
  (let [rf (-fnth node 1)
        init (-fnth node 2)
        src (-fnth node 3)
        form (-list6 (-sym "rt-reduce") (-kw "reduce") src nil rf init)
        m (if (-js-obj? rf) (-js-get rf "_meta") nil)]
    (if (nil? m) nil (-obj-set form "_meta" m))
    (let [out (f6-walk-top form)]
      (if (-strict-eq out form)
        nil
        out))))

