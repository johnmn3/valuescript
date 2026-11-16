;; ── F6 ROUTE U — a hinted site whose combiner is a USER merge fn (HINTS, 2026-11-14) ──
;; The macros classifier cannot admit this site: f6-combiner-decision answers nil for any hint
;; with no table op, and the merge-grammar proof the admission stands on (vs.macros/f6-merge-form?)
;; runs over the combiner's DEF FORM — state only the analyzer holds (agg-defs). Route U therefore
;; lives here, at f1-emit's offer point, over the same SPEC the producer is offered. Admission
;; (ALL of): the step f is a bare symbol carrying a ^{:combiner H} hint (vs.macros/f6-hint reads
;; its reader meta form); H is a bare symbol with no table op; H and f are both direct callees
;; here (f1-direct?: this unit's own defs, no local of the name); H's noted def carries none of
;; :dynamic / :macro / :twice-defined and its form parses under the merge grammar
;; (vs.macros/f6-merge-form? — the parse -agg-admit computes and declines to lower; a parse used
;; as a soundness check, exactly the direct walk's Arm A use of it); the site init is a
;; (transient <empty map/vector literal>) — the merge grammar's accumulator is a transient table,
;; so each slice folds into a FRESH transient and the combiner merges persistent! partials, the
;; written pipeline's own discipline (fold-chunk's, and idiomatic_1brc_fold.vs's comment: a worker
;; chunk-fn persistent!'s before crossing); the site's stages spell (the fixed f6-xf-spell) —
;; their purity is F1's own gate, already proven for the SPEC to exist. Emission is the fold-site
;; engine with H as its combiner: slices are (split x) of the chain's base; a slice's partial is
;; (persistent! (reduce f init (sequence xf c))) — (reduce f init c) when there is no xf; the
;; combine starts from the site init evaluated once; the site as written is the rerun thunk. No
;; numeric regrouping is asserted anywhere: the merge grammar's field-wise parse is the proof
;; that merging per-slice partials in slice order answers what folding the whole source answers,
;; and the hint is the user's claim that f's partials are H-mergeable (VSv1 auto-par-fuse
;; phase 5's split-merge promotion, injest's lineage). Anything refused keeps f1-emit's
;; producer offer and then the F1 lowering, byte-for-byte. AT MOST 7 FIXED PARAMS throughout
;; (macros.vs -agg-extract-3): f6-route-u packs the site into its SPEC, as f1-emit hands it over.

(defn f6u-l2 [a b] (make-list (accumulator-2 a b)))
(defn f6u-l3 [a b c] (make-list (accumulator-3 a b c)))
(defn f6u-l4 [a b c d] (make-list (accumulator-4 a b c d)))
(defn f6u-l6 [a b c d e f] (make-list (accumulator-6 a b c d e f)))

(defn f6u-def-ent [qname]
  ;; the agg-defs entry [qname form flags] of a qualified name, or nil
  (let [defs (deref agg-defs)]
    (if (nil? defs)
      nil
      (loop [i 0]
        (if (< i (form-count defs))
          (let [e (form-nth defs i)]
            (if (= (form-nth e 0) qname) e (recur (+ i 1))))
          nil)))))

(defn f6u-transient-init? [init locals ns]
  ;; the merge accumulator's written seed: (transient {}) or (transient []) — a fresh
  ;; transient per evaluation, an empty table literal inside; anything else is refused
  (if (and (form-list? init) (= (form-count init) 2)
           (f1-core-head? (form-nth init 0) "transient" locals ns))
    (let [a (form-nth init 1)]
      (or (and (form-map? a) (= (form-count a) 0))
          (and (form-vector? a) (= (form-count a) 0))))
    false))

(defn f6-route-u [spec locals ns orig]
  ;; the fold-site emission for a user-combiner SPEC site, or nil (refusal — the caller
  ;; offers the site to the producer, then lowers it as today). spec is f1-emit's SPEC
  ;; vector [mode f init kinds fns x direct k helper bodies], its parts already walked.
  (let [f (form-nth spec 1)
        init (form-nth spec 2)
        x (form-nth spec 5)
        hint (if (reader-symbol? f) (vs.macros/f6-hint f) nil)]
    (if (or (nil? hint) (not (reader-symbol? hint))
            (not (nil? (reader-symbol-ns hint)))
            (not (nil? (vs.macros/f6-combiner-op hint))))
      nil
      (let [ent (f6u-def-ent (str (vs.analyzer-scope/nsc-name ns) "/"
                                  (reader-symbol-name hint)))]
        (if (or (nil? ent)
                (not (f1-direct? hint locals ns))
                (not (f1-direct? f locals ns))
                (f1-flags-has? (form-nth ent 2) :dynamic)
                (f1-flags-has? (form-nth ent 2) :macro)
                (f1-flags-has? (form-nth ent 2) :twice-defined)
                (not (vs.macros/f6-merge-form? (form-nth ent 1)))
                (not (f6u-transient-init? init locals ns)))
          nil
          (let [xf (vs.macros/f6-xf-spell (form-nth spec 3) (form-nth spec 4))]
            (if (or (nil? xf) (= xf "refuse"))
              nil
              (let [c (vs.reader-host/sym "c" nil)
                    step (if (= xf "none")
                           c
                           (f6u-l3 (vs.reader-host/sym "sequence" "vs.core") xf c))
                    slice-fn (f6u-l3 (vs.reader-host/sym "fn" nil)
                                     (make-vector (accumulator-1 c))
                                     (f6u-l2 (vs.reader-host/sym "persistent!" "clojure.core")
                                             (f6u-l4 (vs.reader-host/sym "reduce" "clojure.core")
                                                     f init step)))]
                (f6u-l6 (vs.reader-host/sym "prog-h-fold-site" "vs.core")
                        hint slice-fn
                        (f6u-l2 (vs.reader-host/sym "split" "vs.core") x)
                        init
                        (f6u-l3 (vs.reader-host/sym "fn" nil)
                                (make-vector (reader-accum-new))
                                orig))))))))))
