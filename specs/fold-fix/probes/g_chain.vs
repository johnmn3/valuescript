(in-ns 'vs.macros)
(defn- -agg-try-site [node site wrapped wctx locals st emit?]
  (let [defs (-fnth wctx 0)
        qprefix (-fnth wctx 1)
        macroheads (-fnth wctx 2)
        k (+ (-fnth st 0) 1)
        rf (if (= (vs.form-runtime/formCount site) 4) (-fnth site 1) nil)]
    (if (not (reader-symbol? rf))
      (-vec3 (-kw "go") node st)
      (if (and (nil? (reader-symbol-ns rf))
               (-agg-local? locals (reader-symbol-name rf)))
        (-vec3 (-kw "go") node st)
        (let [qname (-agg-resolve-qname rf defs qprefix)]
          (if (nil? qname)
            (-vec3 (-kw "go") node st)
            (let [dec (-agg-decompose (-fnth site 3) macroheads locals defs
                                      qprefix)
                  kinds (if (nil? dec) (-make-vector (-acc0)) (-fnth dec 0))
                  fns (if (nil? dec) (-make-vector (-acc0)) (-fnth dec 1))
                  src (if (nil? dec) (-fnth site 3) (-fnth dec 2))
                  ih (let [init (-fnth site 2)]
                       (if (vs.form-runtime/isList init)
                         (if (> (vs.form-runtime/formCount init) 0) (-fnth init 0) nil)
                         nil))
                  tbad (if (if (reader-symbol? ih) (nil? (reader-symbol-ns ih)) false)
                         (if (-val-eq (reader-symbol-name ih) "transient")
                           (not (-agg-core-ok? "transient" locals defs qprefix macroheads))
                           false)
                         false)
                  seedr (if (if tbad true (-agg-core-shadowed? defs qprefix))
                          (-kw "core-shadowed")
                          (if (-val-eq (-agg-init-kind (-fnth site 2)) "p2")
                            (-agg-seed-refusal site defs qprefix macroheads locals)
                            nil))]
              (if (not (nil? seedr))
                (-vec3 (-kw "go") node
                       (-agg-st7 k (-fnth st 1) (-fnth st 2)
                              (-agg-vec-push (-fnth st 3)
                                             (-make-vector (-acc-push (-acc-push
                                                                        (-acc-push
                                                                          (-acc1
                                                                            qname)
                                                                          nil)
                                                                        seedr) 0)))
                              (-fnth st 4) (-fnth st 5) (-fnth st 6)))
                (if (not (loop [i 0]
                           (if (< i (vs.form-runtime/formCount fns))
                             (if (-agg-stage-pure? (-fnth fns i) locals defs
                                                   qprefix)
                               (recur (+ i 1))
                               false)
                             true)))
                  (-vec3 (-kw "go") node st)
                  (let [verdict (agg-recognise (-make-vector (-acc-push (-acc-push
                                                                          (-acc-push
                                                                            (-acc-push
                                                                              (-acc-push
                                                                                (-acc-push
                                                                                  (-acc1
                                                                                    "reduce")
                                                                                  qname)
                                                                                (-fnth
                                                                                  site
                                                                                  2))
                                                                              kinds)
                                                                            fns)
                                                                          src)
                                                                        wrapped))
                                               defs)
                        kind (-fnth verdict 0)
                        refusal (-fnth verdict 1)
                        detail (-fnth verdict 2)
                        sd0 (if (if emit? (-kw-is? kind "p1") false)
                              (-agg-splice-of kinds fns wctx locals rf (-fnth st 6))
                              nil)
                        tier (if (nil? kind) 1 (-agg-tier2? detail kind sd0))
                        st1 (-agg-st7 k (-fnth st 1) (-fnth st 2)
                                   (-agg-vec-push (-fnth st 3)
                                                  (-make-vector (-acc-push (-acc-push
                                                                             (-acc-push
                                                                               (-acc1
                                                                                 qname)
                                                                               kind)
                                                                             refusal)
                                                                           (if
                                                                             (nil?
                                                                               kind)
                                                                             0
                                                                             tier))))
                                   (-fnth st 4) (-fnth st 5) (-fnth st 6))]
                    (if (nil? kind)
                      (-vec3 (-kw "go") node st1)
                      (if (not emit?)
                        (-vec3 (-kw "stop") node st1)
                        (let [step-name (reader-symbol-name rf)
                              helpers (-fnth st1 1)
                              caps (-fnth st1 2)
                              hnames (-fnth st1 4)
                              cnames (-fnth st1 5)
                              is-p1 (-kw-is? kind "p1")
                              ;; O6.2: the last stage's splice descriptor, or nil (-agg-splice-of, beside -agg-stage-pure?)
                              sd sd0
                              hname (str step-name
                                         (if is-p1 "__agg" "__aggmerge"))
                              cname (str step-name "__aggcap")
                              helpers2 (if (-agg-in-strs? hnames hname)
                                         helpers
                                         (-agg-vec-push helpers
                                                        (if is-p1
                                                          (-agg-helper-defn step-name detail)
                                                          (-agg-merge-defn step-name
                                                                           detail))))
                              caps2 (if (-agg-in-strs? cnames cname)
                                      caps
                                      (-agg-vec-push caps
                                                     (-agg-cap-defn rf step-name)))
                              cnames2 (if (-agg-in-strs? cnames cname)
                                        cnames
                                        (-agg-vec-push cnames cname))
                              ;; a spliced stage's own capture def (agg-emit-site's guard reads it), once, as the step's
                              scname (if sd (str (-fnth sd 3) "__aggcap") nil)
                              sfresh (if sd (not (-agg-in-strs? cnames2 scname)) false)
                              ccaps (if sd
                                      (loop [i 0
                                             cs (if sfresh (-agg-vec-push caps2 (-agg-cap-defn (-fnth sd 2) (-fnth sd 3))) caps2)
                                             ns (if sfresh (-agg-vec-push cnames2 scname) cnames2)]
                                        (if (< i (vs.form-runtime/formCount (-fnth sd 4)))
                                          (let [cnm (-fnth (-fnth sd 4) i)
                                                cn (str cnm "__aggcap")]
                                            (if (-agg-in-strs? ns cn)
                                              (recur (+ i 1) cs ns)
                                              (recur (+ i 1) (-agg-vec-push cs (-agg-cap-defn (-sym cnm) cnm)) (-agg-vec-push ns cn))))
                                          (-vec2 cs ns)))
                                      nil)
                              st2 (-agg-st7 k helpers2
                                         (if (nil? ccaps)
                                           (if sfresh
                                             (-agg-vec-push caps2 (-agg-cap-defn (-fnth sd 2) (-fnth sd 3)))
                                             caps2)
                                           (-fnth ccaps 0))
                                         (-fnth st1 3)
                                         (if (-agg-in-strs? hnames hname)
                                           hnames
                                           (-agg-vec-push hnames hname))
                                         (if (nil? ccaps)
                                           (if sfresh
                                           (-agg-vec-push cnames2 scname)
                                           cnames2)
                                           (-fnth ccaps 1))
                                         (-fnth st1 6))]
                          (-vec3 (-kw "lowered")
                                 (agg-emit-site site node detail kind
                                                (-make-vector (-acc5 kinds fns src wrapped sd)) k tier)
                                 st2))))))))))))))
(defn- -agg-walk [f wctx locals st emit? top?]
  (cond
    (vs.form-runtime/isList f)
    (let [defs (-fnth wctx 0)
          qprefix (-fnth wctx 1)
          macroheads (-fnth wctx 2)
          n (vs.form-runtime/formCount f)
          h (if (> n 0) (-fnth f 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h))
               (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil)
               nil)
          hnm (if (if (nil? h) false (reader-symbol? h))
                (reader-symbol-name h)
                nil)
          hcore (if (reader-symbol? h)
                  (or (nil? (reader-symbol-ns h))
                      (-val-eq (reader-symbol-ns h) "clojure.core"))
                  false)]
      (if (or (= n 0)
              (and hn (or (-agg-skip-head? hn) (-agg-in-strs? macroheads hn))))
        (-vec2 f (if (and hn (-agg-in-strs? macroheads hn)) (-agg-st-set6 st true) st))
        (let [tried (cond
                      (and hcore (-val-eq hnm "persistent!") (= n 2)
                           (vs.form-runtime/isList (-fnth f 1))
                           (-val-eq (-agg-head-any (-fnth f 1)) "reduce")
                           (-agg-head-core-ok? h "persistent!" locals defs qprefix macroheads)
                           (-agg-head-core-ok? (-fnth (-fnth f 1) 0) "reduce" locals defs qprefix macroheads))
                      (-agg-try-site f (-fnth f 1) true wctx locals st emit?)
                      (and hcore (-val-eq hnm "reduce")
                           (-agg-head-core-ok? h "reduce" locals defs qprefix macroheads))
                      (-agg-try-site f f false wctx locals st emit?)
                      :else nil)]
          (if (and tried (not (-kw-is? (-fnth tried 0) "go")))
            (-vec2 (-fnth tried 1) (-fnth tried 2))
            (let [st0 (if tried (-fnth tried 2) st)
                  pst (if (-agg-poison-head? hn top?) (-agg-st-set6 st0 true) st0)
                  clocals (-agg-form-locals f locals)
                  walked (loop [i 0
                                changed false
                                acc (-acc0)
                                s pst]
                           (if (< i n)
                             (let [r (-agg-walk (-fnth f i) wctx clocals s emit? false)]
                               (recur (+ i 1)
                                      (if (-strict-eq (-fnth f i) (-fnth r 0))
                                        changed
                                        true)
                                      (-acc-push acc (-fnth r 0)) (-fnth r 1)))
                             (-vec3 changed acc s)))]
              (if (-fnth walked 0)
                (-vec2 (-make-list (-fnth walked 1)) (-fnth walked 2))
                (-vec2 f (-fnth walked 2))))))))
    (vs.form-runtime/isVector f)
    (let [n (vs.form-runtime/formCount f)
          walked (loop [i 0
                        changed false
                        acc (-acc0)
                        s st]
                   (if (< i n)
                     (let [r (-agg-walk (-fnth f i) wctx locals s emit? false)]
                       (recur (+ i 1)
                              (if (-strict-eq (-fnth f i) (-fnth r 0))
                                changed
                                true)
                              (-acc-push acc (-fnth r 0)) (-fnth r 1)))
                     (-vec3 changed acc s)))]
      (if (-fnth walked 0)
        (-vec2 (-make-vector (-fnth walked 1)) (-fnth walked 2))
        (-vec2 f (-fnth walked 2))))
    :else (-vec2 f st)))
(defn agg-walk-form [form defs qprefix macroheads shifts census]
  (let [st (-agg-st7 0 (-make-vector (-acc0)) (-make-vector (-acc0))
                     (-make-vector (-acc0)) (-make-vector (-acc0))
                     (-make-vector (-acc0)) false)
        r (-agg-walk form (-form-conj (-vec4 defs qprefix macroheads shifts) census) (-make-vector (-acc0)) st true true)
        stf (-fnth r 1)]
    (-make-vector (-acc-push (-acc-push (-acc-push (-acc1 (-fnth r 0))
                                                   (-fnth stf 1)) (-fnth stf 2))
                             (-fnth stf 3)))))
(in-ns 'vs.analyzer)
