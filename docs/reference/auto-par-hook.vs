;; REFERENCE ONLY — not compiled, not part of the corpus.
;; The ->> parallel hook as it stood before lane U2.2 HOOK deleted it (CF-D5 (iii)), recovered from
;; src/vs/macros.vs at 6ef1d7ca0d^1 on 2026-11-23. Operator, 2026-11-22: "Why delete a bunch of code that teaches you
;; how things work? Leave it there for reference until you've actually replaced its functionality."
;; It is kept here until U4's automatic split covers every shape it handled (any source, not only ->>), measured.
;; Line numbers are the old file's.

;; ── macros.vs lines 540–553 ──
;; flush-par-xfs / flush-split-merge (they embed it in the expansion);
;; the min size is read by expand-auto-par-thread-last (the phase-1
;; cost gate: vector-literal seeds smaller than the threshold downgrade
;; to the sequential auto>> shape) and by auto-explain's pmap
;; diagnostic. `m-auto-par-min-size-set` validates its argument and throws its
;; fixed message for a negative, non-numeric or non-finite n (the auto-par-fuse
;; foundation tests assert that throw for -1 / 'nope' / NaN).
(defn m-auto-par-min-size-get []
  (get (-macro-state) :vs.macros/auto-par-min-size 1024))

(defn m-auto-par-min-size-set [n]
  (if (if (-finite-num? n) (>= n 0) false)
    (do (-macro-state-put! :vs.macros/auto-par-min-size n) nil)
    (-throw-err "_setAutoParMinSize: n must be a non-negative finite number")))

;; ── macros.vs lines 1424–1470 ──
    (if (-val-eq head "pmap")
      (if (> (vs.form-runtime/formCount e) 3)
        (-vec2 "serial" "pmap with multiple collections has no parallel dispatch: runs as serial map")
        (-vec2 "parallel" nil))
      (if (or (-val-eq head "pmap-sync") (-val-eq head "=>>") (-val-eq head "=>"))
        (-vec2 "parallel" nil)
        (if (-val-eq head "auto-par>>")
          (if (-gate-fires? (-fnth e 1))
            (-vec2 "sequential" "seed smaller than auto-par-min-size: fused sequentially")
            (let [steps (-tail-of e 2)
                  refused (-auto-par-refusal steps)
                  warning (if (nil? refused)
                            nil
                            (str "stateful transducer " refused " has no split-merge recipe: fused sequentially"))
                  expansion (path-thread (-fnth e 1) (transducify-auto-par steps) true)]
              (if (-form-has-sym? expansion "chunk__sm")
                (-vec2 "split-merge" warning)
                (if (nil? refused)
                  (-vec2 (if (-form-has-sym? expansion "chunk__par") "parallel" "unknown") nil)
                  (-vec2 "sequential" warning)))))
          (-vec2 "unknown" nil))))))

(defn expand-auto-explain [e]
  (let [head (-form-head-name e)
        rewritten (if (and (-truthy? head) (builtin-macro-name? head) (builtin-macro-form? head e))
                    (expand-by-name head e)
                    e)
        q (-list2 (-sym "quote") rewritten)]
    (if (or (vs.form-runtime/isList rewritten) (vs.form-runtime/isVector rewritten)
            (form-map? rewritten) (vs.reader-host/isSet rewritten))
      (let [dm (-explain-meta e)]
        (-list3 (vs.reader-host/sym "with-meta" "clojure.core") q
                (-make-map (-vec4 (vs.reader-host/keyword "dispatch" "vs") (-kw (-fnth dm 0))
                                  (vs.reader-host/keyword "warning" "vs") (-fnth dm 1)))))
      q)))

;; ── comprehensions (family F2) ────────────────────────────────────────

;; keyword named nm, IGNORING ns — buildForLoops tests `item.name === 'x'`
;; with no ns guard, unlike defn's :pre/:post. Byte-exactness needs both.
(defn kw-name-is? [k nm]
  (and (reader-keyword? k) (-val-eq (.-name k) nm)))

;; nested loop/let/when forest for for/doseq bindings.
;; `depth` numbers the temps: each REGULAR binding consumes one seq__
;; temp and modifiers consume none, so the count of regular bindings
;; seen so far is the temp offset, and expansions agree after temp

;; ── macros.vs lines 2725–2846 ──
                    (-list3 (-sym "sequence") (compose-xfs (arr-push prefix stateful)) chunk))))
              (-list2 (-sym "apply") (-sym "concat")))
            merger)]
    (if (-val-eq (vs.form-runtime/formCount followups) 0)
      r
      (arr-push r (-list2 (-sym "sequence") (compose-xfs followups))))))

;; flush one transducible group of auto-par>>: all par-safe -> the parallel
;; dispatch; a par-safe prefix (possibly empty) then distinct / dedupe / take
;; -> split-merge; any other stateful step -> sequential fusion
(defn- flush-auto-par-group [result grp]
  (let [n (vs.form-runtime/formCount grp)]
    (if (-val-eq n 0)
      result
      (let [p (-group-par-prefix grp)]
        (if (-val-eq p n)
          (flush-par-xfs result grp)
          (if (-split-merge-head? (-step-head-name (-fnth grp p)))
            (flush-split-merge result (-prefix-of grp p) (-fnth grp p) (-tail-of grp (+ p 1)))
            (flush-xfs result grp)))))))

;; the first stateful step auto-par>> refuses from the parallel path (no
;; split-merge recipe), by name; nil when every group dispatches or
;; split-merges -- auto-explain's :vs/warning
(defn- -auto-par-refusal [forms]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 grp (-vec0)]
      (if (< i n)
        (let [form (-fnth forms i)]
          (if (is-transducible? form)
            (recur (+ i 1) (arr-push grp form))
            (let [r (-group-refusal grp)]
              (if (nil? r) (recur (+ i 1) (-vec0)) r))))
        (-group-refusal grp)))))

(defn- -group-refusal [grp]
  (let [n (vs.form-runtime/formCount grp)
        p (-group-par-prefix grp)]
    (if (-val-eq p n)
      nil
      (let [nm (-step-head-name (-fnth grp p))]
        (if (-split-merge-head? nm) nil nm)))))

;; group consecutive transducible forms; each group flushes through
;; flush-auto-par-group -- VSv1's _rewindGroups with parallel=true, phase 5
;; included
(defn transducify-auto-par [forms]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 result (-vec0) grp (-vec0)]
      (if (< i n)
        (let [form (-fnth forms i)]
          (if (is-transducible? form)
            (recur (+ i 1) result (arr-push grp form))
            (recur (+ i 1)
                   (arr-push (flush-auto-par-group result grp) form)
                   (-vec0))))
        (flush-auto-par-group result grp)))))

;; the seed's compile-time size (a8f515179^:src/vs/macros.js:432-478
;; _estimateSeedSize): a vector / set / map literal's count, (range n) /
;; (range a b) with number literals, (repeat n …) / (repeatedly n …) /
;; (take n …), (vec x) / (set x) recursing, (vector …) / (list …) their
;; argument counts; anything else nil -- "null is contagious -- conservative
;; by design", so an unknown size keeps the parallel shape
(defn- -estimate-seed-size [x]
  (if (vs.form-runtime/isVector x)
    (vs.form-runtime/formCount x)
    (if (or (form-map? x) (vs.reader-host/isSet x))
      (vs.form-runtime/formCount x)
      (if (and (vs.form-runtime/isList x) (reader-symbol? (-fnth x 0)))
        (let [h (-last-segment (reader-symbol-name (-fnth x 0)))
              n (vs.form-runtime/formCount x)
              a1 (-fnth x 1)
              a2 (-fnth x 2)]
          (cond
            (-val-eq h "range") (if (-val-eq n 2)
                                  (if (-num? a1) a1 nil)
                                  (if (and (-val-eq n 3) (-num? a1) (-num? a2)) (- a2 a1) nil))
            (or (-val-eq h "repeat") (-val-eq h "repeatedly") (-val-eq h "take")) (if (-num? a1) a1 nil)
            (or (-val-eq h "vec") (-val-eq h "set")) (if (-val-eq n 2) (-estimate-seed-size a1) nil)
            (or (-val-eq h "vector") (-val-eq h "list")) (- n 1)
            :else nil))
        nil))))

;; the cost gate (phase 1, a8f515179^:src/vs/macros.js:1993-2002): a seed
;; whose estimate is known and below m-auto-par-min-size takes the sequential
;; shape; user-typed =>> is unaffected
(defn- -gate-fires? [x]
  (let [est (-estimate-seed-size x)]
    (if (-num? est) (< est (m-auto-par-min-size-get)) false)))

;; (auto>> x & forms) -- like x>>: fused sequential threading
(defn expand-auto-thread-last [x forms]
  (path-thread x (transducify-thread forms false) true))

;; (auto> x & forms) -- like x>: fused thread-first
(defn expand-auto-thread-first [x forms]
  (fused-thread-first x (transducify-thread forms false)))

;; (auto-par>> x & forms) -- par-safe groups dispatch, distinct / dedupe /
;; take after a par-safe prefix split-merge, the rest fuses sequentially. The
;; phase-1 cost gate: a seed whose compile-time size estimate (-estimate-seed-
;; size: literals, (range n), (take n …), …, not vector literals only) is
;; below m-auto-par-min-size downgrades to the auto>> (sequential) shape at
;; macroexpand time (the deleted fusor's par->xf downgrade for
;; compile-time-known seeds; L06 C11).
(defn expand-auto-par-thread-last [x forms]
  (if (-gate-fires? x)
    (path-thread x (transducify-thread forms false) true)
    (path-thread x (transducify-auto-par forms) true)))

;; ---- auto-walk (GAP-AP-05): VSv1's _autoWalk/_autoWalkInner ----
;; (1b37d45e:src/vs/macros.js:1633-1818), ported to the native expander
;; dialect. Walks a form tree rewriting ->> to auto>>/auto-par>> and ->
;; to auto> (fused). `parallel?` selects auto-par>> for ->> (default true);
;; inner loop bodies walk with false (_autoWalkSeq) so a pmap inside a pmap
;; cannot deadlock the worker mailboxes.
;; Deliberate deviation from VSv1: quoted forms are NOT walked -- rewriting
;; inside (quote ...) changes program meaning. The nested-call-chain unwinder
;; (phase-3) is not ported: it only changed emission shape, never values.

;; vector form of auto-walked forms[k..n)

;; ── macros.vs lines 4370–4380 ──
      (-val-eq name "+>>")             (path-thread (-fnth a 0) (-tail-of a 1) true)
      (-val-eq name "x>")              (fused-thread-first (-fnth a 0) (transducify-thread (-tail-of a 1) false))
      (-val-eq name "x>>")             (path-thread (-fnth a 0) (transducify-thread (-tail-of a 1) false) true)
      (-val-eq name "=>")              (fused-thread-first (-fnth a 0) (transducify-thread (-tail-of a 1) true))
      (-val-eq name "=>>")             (path-thread (-fnth a 0) (transducify-thread (-tail-of a 1) true) true)
      (-val-eq name "auto>>")           (expand-auto-thread-last (-fnth a 0) (-tail-of a 1))
      (-val-eq name "auto>")            (expand-auto-thread-first (-fnth a 0) (-tail-of a 1))
      (-val-eq name "auto-par>>")        (expand-auto-par-thread-last (-fnth a 0) (-tail-of a 1))
      (-val-eq name "auto-walk")         (expand-auto-walk a)
      (-val-eq name "auto-defn")         (expand-auto-defn (-fnth a 0) (-tail-of a 1))
      (-val-eq name "auto-ns")           (expand-auto-ns a)

;; ── macros.vs lines 4490–4496 ──
    (-val-eq name "with-precision") true         (-val-eq name "+>") true
    (-val-eq name "+>>") true                    (-val-eq name "x>") true
    (-val-eq name "x>>") true                    (-val-eq name "=>") true
    (-val-eq name "=>>") true                    (-val-eq name "auto>>") true
    (-val-eq name "auto>") true                  (-val-eq name "auto-par>>") true
    (-val-eq name "auto-walk") true              (-val-eq name "auto-defn") true
    (-val-eq name "auto-ns") true                (-val-eq name "deftest") true

;; ── macros.vs lines 4580–4590 ──
    (-val-eq name "x>")                  "vs.macros/fused-thread-first"
    (-val-eq name "x>>")                 "vs.macros/path-thread"
    (-val-eq name "=>")                  "vs.macros/fused-thread-first"
    (-val-eq name "=>>")                 "vs.macros/path-thread"
    (-val-eq name "auto>>")              "vs.macros/expand-auto-thread-last"
    (-val-eq name "auto>")               "vs.macros/expand-auto-thread-first"
    (-val-eq name "auto-par>>")          "vs.macros/expand-auto-par-thread-last"
    (-val-eq name "auto-walk")           "vs.macros/expand-auto-walk"
    (-val-eq name "auto-defn")           "vs.macros/expand-auto-defn"
    (-val-eq name "auto-ns")             "vs.macros/expand-auto-ns"
    (-val-eq name "deftest")             "vs.macros/deftest-core"

