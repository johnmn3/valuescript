;; agg_stage_splice_test.vs — O6.2's F5-site case (vanilla speed unit, 2026-11-10; CHANGE-LIST §3.D). A P1 site whose
;; last stage is (map g …), g a pure single-arity defn of the unit whose every tail is a vector literal [e0 e1], is
;; lowered with g's body spliced into the row (macros.vs -agg-splice-of, -agg-splice-tails, -agg-row): the [name t]
;; vector the step took apart with (nth y 0 nil) / (nth y 1 nil) is never built, and the site's guard tests g's var
;; against g's own capture def as it tests the step's. Every other shape keeps the call (today's form).
;; This file pins:
;;   - THE WALK, the compile-time witness: vs.macros/agg-walk-form over read forms. Vanilla's stage and the window test's
;;     row-of are spliced in all three arms (window, indexed, seq): no (nth y__agg…) read, <g>__aggcap among the capture
;;     defs, the guard testing both vars. Each refusal shape keeps (nth y__agg1_ 0 nil) and gets no stage cap.
;;   - THE ANSWERS: each spliced and each refused shape, fused, answers the fold under no-fuse over a LIST copy of its rows
;;     (no fused site, no window, no door: a path neither O2.2 nor this splice touches) — over a vector, its partition-all
;;     chunks, a subvec, a lazy seq and a list; a stage that throws on row k (the same exception type and message); a
;;     Double mid-chunk (the deopt).
;;   - REDEFINITION. MEASURED on the installed pair 756da5f9 before the splice (scratchpad speed/impl/d/redef/ and redef2/,
;;     3:15-3:17 AM ET), vanilla's stage and step shapes, each fused fold beside the same fold under no-fuse:
;;       * alter-var-root of the stage at run time, and a top-level alter-var-root of the stage or of the step between its
;;         defn and the site: fused and no-fuse alike answer the ORIGINAL fns. A defn's symbol is linked directly in value
;;         position as in call position — after the alter, (row-a "z;9.9") answered ["z" 99] and ((deref (var row-a))
;;         "z;9.9") ["A:z;9.9" 70] — so (map stage xs) never reads the var. Green before the splice; spliced, the guard sends
;;         the site to orig, which answers as no-fuse: green.
;;       * with-redefs of the stage named in an EARLIER form (so the site's call reads the var): fused answered the
;;         redefined fn, no-fuse the original — a value-position read is linked directly even for a with-redefs'd name.
;;         RED before the splice. Spliced, the guard fails under the with-redefs and orig runs: it answers as no-fuse.
;;         Neither path gives Clojure's answer there (the redefined fn) until a with-redefs'd name read in value position
;;         reads its var (the analyzer; D62's class, measured for core fns 2026-11-10 2:50 AM ET); this row pins the
;;         rewrite-off equality, which holds then too.
;;         THE MOVED ANSWER, exactly (filed against D19 / O1.5): the site's last stage is (map g …) with g admitted by
;;         -agg-splice-of; g's bare name is with-redefs-marked in its own namespace — by a with-redefs or with-redefs-fn in
;;         an earlier root form, or a with-redefs-fn map binder in the site's own root form; g's root is moved around the
;;         site (with-redefs, with-redefs-fn, alter-var-root). There the fused answer moves from the redefined g
;;         (Clojure's) to the original g (no-fuse's). Unchanged: a with-redefs from another namespace, and a with-redefs
;;         vector binder in the site's own form (that site is not lowered). The splice also removes today's mixed answer
;;         in that class once a row deopts (the review's probe m.vs: redefined rows before the deopt, original after).
;;         SINCE THE REDEF SCAN (af332ff1729) a name a with-redefs or with-redefs-fn of the unit binds is read through its var,
;;         in call and in value position: fused and no-fuse answer Clojure's there.
;;   - THE PRIMITIVE HINTS (the review's findings, 2026-11-10): a stage whose call converts — a fixed param's own ^long /
;;     ^double, a ^long / ^double return hint on the params vector, the defn's name or a named fn literal's own name — is
;;     flagged :prim-hint by analyzer.vs agg-prim-hint? and keeps the call (the splice's let converts nothing): the walk
;;     rows hand the flag in; the answer rows, compiled as real sites, check the analyzer computes it.
;;   - THE MEANING SHIFTS (the review's finding, 2026-11-10): a with-redefs mark of a name the stage calls, a declare of
;;     it, a mid-file refer, written between the stage and its site, would give the spliced copy another meaning than the
;;     stage's defn has; analyzer.vs notes each (agg-shifts) and the site keeps the call. The walk rows hand the record in;
;;     the answer rows (the last section: the declare and the refer change the rest of the file) compile the real shapes.
;;   - THE SPLICE BARRIER (O6.2-SPLICE-BARRIER-DESIGN.md): admission is a proof bundle over the analyzer's census
;;     (analyzer.vs agg-census / agg-census-root!); the walk rows hand a test-side census in (census-of below,
;;     mirroring it), and agg_splice_barrier_test.vs carries the D67 probes P1-P9 and the positive control.
;;   - THE EXECUTION WITNESS: the fused path ran (vs.ThreadUnsafePscr/stats claims a run).
;; MEASURED on the installed pair 756da5f9, before the splice (this file compiled and run there, 3:48 AM ET): 59 passed,
;; 14 failed — the 13 walk assertions that look for the splice and the with-redefs row; every answer row and every kept
;; row green. The edited walk, its forms extracted verbatim from macros.vs and run in the evaluator on the same pair
;; (scratchpad speed/impl/d/walk/check2.out, 3:50 AM ET), answers all 36 of this file's walk assertions true; its emitted
;; fold-chunk, compiled and run there with the window door off (speed/impl/d/e2e/, 3:52 AM ET), answered 15 of 15 rows as
;; the unfused fold — vector, seq, list, chunks, subvec, empty, two deopts, a throwing row, alter-var-root, with-redefs.
;; With the review's fixes (scratchpad landing/speed/impl/dfix/, 5:41-5:49 AM ET): the edited walk, extracted the same
;; way, answers all 46 walk assertions true (check.out; agg-walk-form now takes the record as a fifth argument, which the
;; installed pair's agg-walk-form does not, so the walk rows need the new pair); the hint and shift answer rows, compiled
;; there, each answered as
;; no-fuse (cur.log: the call form, unspliced); analyzer.vs agg-prim-hint?, extracted, flags exactly the hinted stages of
;; 17 read forms (an_check3.out).
(ns agg-stage-splice-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; O6.2's splice is OFF by default (macros.vs f5-splice-on?: VS_F5_SPLICE=1 turns it on) until its admission is sound by
;; construction (the fix review, 2026-11-10). THE WALK rows drive vs.macros/agg-walk-form in this process, so they turn the
;; switch on here and pin the machinery itself; THE ANSWERS rows compare whatever the compiler lowered this file's sites to
;; with the no-fuse oracle — the landing runs this file twice, as is and with VS_F5_SPLICE=1 (spliced sites).
(vs.macros/f5-splice-force! true)

;; ── vanilla_1brc.vs's step and stage ─────────────────────────────────────────────────────────────────────────────────
(defn parse-tenths
  [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

;; THE ORACLE: the same fold under no-fuse, over a LIST copy of the rows
(defn oracle [stage lines]
  (no-fuse (persistent! (reduce add-row (transient {}) (map stage (apply list lines))))))

(def lines-v ["oslo;5.0" "oslo;9.1" "bergen;3.3" "oslo;-2.0" "bergen;7.7" "troms;0.0" "oslo;-0.4" "bergen;12.9"])
(def many (vec (for [i (range 6000)] (str "s" (mod (* i 7919) 97) ";" (- (mod (* i 31) 199) 99) "." (mod i 10)))))
(def pairs (vec (for [i (range 600)] [(str "k" (mod i 7)) (- (mod (* i 37) 200) 100)])))

;; ── THE WALK ─────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- rd [s] (vs.reader/read-string s nil))

(def add-row-src
  "(defn add-row [acc [name t]] (if-let [s (get acc name)] (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))]) (assoc! acc name [t t t 1])))")
(def row-src
  "(defn row [line] (let [i (str/index-of line \";\")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))")

(defn- census-of
  "the test-side mirror of analyzer.vs agg-census-root! / agg-census-pack (the extraction discipline
  agg-prim-hint? was checked under): the census pack [entries def-epochs mark-epochs epoch root-idx] for
  walk-s's synthetic unit -- add-row at root 0, each def of defs at the next root in note order, every def
  a depth-0 :def event whose hash is its SOURCE TEXT (the text carries the metadata, as agg-census-text's
  hash does), no marks, the site's root far past them (1000000). Def entries handed to the walk carry the
  same text as item 4, where agg-note-def! puts agg-census-text's hash."
  [defs]
  [(into [["w/add-row" 0 0 add-row-src :def]]
         (map-indexed (fn [i d] [(nth d 0) (+ i 1) 0 (nth d 1) :def]) defs))
   (into [["w/add-row" 0]] (map (fn [d] [(nth d 0) 0]) defs))
   []
   0
   1000000])

(defn- walk-sc
  "walk-s with an explicit census pack (the barrier's probes build their own: extra events, marks)."
  [defs params coll shifts census]
  (let [fold (rd (str "(defn fold-x [" params "] (persistent! (reduce add-row (transient {}) " coll ")))"))
        ds (into [["w/add-row" (rd add-row-src) [] "pure" add-row-src]]
                 (mapv (fn [d] [(nth d 0) (if (nil? (nth d 1)) nil (rd (nth d 1))) (nth d 2) "pure" (nth d 1)]) defs))
        r (vs.macros/agg-walk-form fold ds "w/" [] shifts census)]
    [(pr-str (nth r 0)) (pr-str (nth r 2))]))

(defn- walk-s
  "vs.macros/agg-walk-form over (defn fold-x [<params>] (persistent! (reduce add-row (transient {}) <coll>))), qprefix
  \"w/\", the unit's defs in note order: add-row (index 0), then each [qname src flags] of defs (src nil for a
  twice-defined name), every one noted pure; shifts the analyzer's meaning-shift record (analyzer.vs agg-shifts: [qname
  n] entries, n the count of noted defs when the change happened). Answers [the lowered form printed, the capture defs
  printed]. The census is census-of's mirror of the same unit."
  [defs params coll shifts]
  (walk-sc defs params coll shifts (census-of defs)))

(defn- walk [defs params coll] (walk-s defs params coll []))

(defn- walk1 [src] (walk [["w/row" src []]] "lines" "(map row lines)"))

(defn- occurrences [s sub]
  (loop [i 0 n 0]
    (let [j (str/index-of s sub i)]
      (if (nil? j) n (recur (+ j 1) (inc n))))))

(defn- lowered? [f] (str/includes? f "(add-row__agg tab__agg1 k__agg1 v__agg1)"))

;; spliced: no vector read, the guard tests g's var against g's cap, and g's cap def is among the caps
(defn- spliced? [[f caps] g]
  (and (lowered? f)
       (not (str/includes? f "(clojure.core/nth y__agg1_"))
       (str/includes? f (str "(clojure.core/identical? (clojure.core/deref (var " g ")) " g "__aggcap)"))
       (str/includes? caps (str "(def " g "__aggcap (clojure.core/deref (var " g ")))"))))

;; kept: today's form — the call, the vector read, the step's guard alone, no stage cap (the cap DEF is looked for:
;; the step's add-row__aggcap holds row__aggcap as a substring)
(defn- kept? [[f caps] g]
  (and (lowered? f)
       (str/includes? f "(clojure.core/nth y__agg1_")
       (not (str/includes? f (str "(var " g ")")))
       (not (str/includes? caps (str "(def " g "__aggcap ")))))

(deftest the-walk-splices-vanillas-stage
  (let [[f caps] (walk1 row-src)]
    (is (spliced? [f caps] "row"))
    ;; four arms since 2026-11-14: -agg-loop's LINE arm (a LineRange source walked by byte offset, the direct fold
    ;; walk's arm A') stands ahead of the three this row first counted; the stage is spliced into it like the others
    (testing "the body in each of the four arms (line, window, indexed, seq), its tail binding the step's key and value"
      (is (= 4 (occurrences f (str "(let (line x__agg1) (let (i (str/index-of line \";\")) "
                                   "(let (k__agg1 (subs line 0 i) v__agg1 (parse-tenths (subs line (inc i)))) "
                                   "(let (o__agg1 (add-row__agg tab__agg1 k__agg1 v__agg1))")))))
    (testing "the guard: the step's test, then the stage's, else orig"
      (is (str/includes? f (str "(if (if (clojure.core/identical? (clojure.core/deref (var add-row)) add-row__aggcap) "
                                "(clojure.core/identical? (clojure.core/deref (var row)) row__aggcap) false)"))))
    (testing "the deopt's continuation still maps the stage by name"
      (is (str/includes? f "(map row (clojure.core/drop i__agg1 s__agg1))")))))

(deftest the-walk-splices-other-admitted-shapes
  (testing "partition_all_window_test.vs's row-of"
    (is (spliced? (walk1 "(defn row [r] [(nth r 0) (nth r 1)])") "row"))
    (is (str/includes? (first (walk1 "(defn row [r] [(nth r 0) (nth r 1)])"))
                       "(let (r x__agg1) (let (k__agg1 (nth r 0) v__agg1 (nth r 1))")))
  (testing "a let of two names, a tail if with an else, a do, a let*"
    (is (spliced? (walk1 "(defn row [line] (let [i (str/index-of line \";\") v (subs line (+ i 1))] [(subs line 0 i) (if (= v \"x\") 2.5 (parse-long v))]))") "row"))
    (is (spliced? (walk1 "(defn row [line] (if (str/index-of line \";\") [(subs line 0 1) 1] [line 0]))") "row"))
    (is (spliced? (walk1 "(defn row [line] (do [(subs line 0 1) 1]))") "row"))
    (is (spliced? (walk1 "(defn row [line] (let* [i 1] [(subs line 0 i) i]))") "row")))
  (testing "a quoted name is data"
    (is (spliced? (walk1 "(defn row [line] [(subs line 0 1) (count '(reduce map))])") "row")))
  (testing "a site local named as the param or as a let-bound name of the body: bound in the body, not free"
    (is (spliced? (walk [["w/row" row-src []]] "lines line" "(map row lines)") "row"))
    (is (spliced? (walk [["w/row" row-src []]] "lines i" "(map row lines)") "row")))
  (testing "the last stage of two"
    (is (spliced? (walk [["w/keep?" "(defn keep? [l] (pos? (count l)))" []] ["w/row" row-src []]]
                        "lines" "(map row (filter keep? lines))")
                  "row"))))

(deftest the-walk-keeps-every-other-shape
  (testing "CHANGE-LIST §3.D's refusals"
    (is (kept? (walk1 "(defn row ([line] [(subs line 0 1) 0]) ([line z] [(subs line 0 1) z]))") "row") "multi-arity")
    (is (kept? (walk1 "(defn row [line & more] [(subs line 0 1) 1])") "row") "variadic")
    (is (kept? (walk1 "(defn row [[c :as line]] [(str c) (count line)])") "row") "a destructuring param")
    (is (kept? (walk1 "(defn row [line] (vector (subs line 0 1) 1))") "row") "a tail that is no literal")
    (is (kept? (walk1 "(defn row [line] [(subs line 0 1) 1 2])") "row") "a 3-element literal")
    (is (kept? (walk1 "(defn row [line] (if (str/index-of line \";\") [(subs line 0 1) 1]))") "row") "an if without an else")
    (is (kept? (walk [["other.ns/row" "(defn row [line] [(subs line 0 1) 1])" []]] "lines" "(map other.ns/row lines)")
               "other.ns/row")
        "a stage of another namespace")
    (is (kept? (walk1 "(defn row [line] (let [map (str/index-of line \";\")] [(subs line 0 map) 1]))") "row")
        "a body that binds map")
    (is (kept? (walk [["w/row" row-src []]] "lines parse-tenths" "(map row lines)") "row")
        "a site local shadowing a free symbol of the body")
    (is (kept? (walk [["w/row" row-src []]] "lines subs" "(map row lines)") "row")
        "a site local shadowing a free head of the body")
    (is (kept? (walk [["w/row" row-src [:dynamic]]] "lines" "(map row lines)") "row") "a ^:dynamic stage")
    (is (kept? (walk1 "(defn row [line] (let [i (loop [j 0] (if (= (nth line j) \\;) j (recur (inc j))))] [(subs line 0 i) 1]))") "row")
        "loop and recur"))
  (testing "this unit's further refusals (each only refuses)"
    (is (kept? (walk1 "(defn row [line] (let [[reduce] [1]] [(subs line 0 1) reduce]))") "row")
        "a destructured binding of a name the row writes (reduce)")
    (is (kept? (walk1 "(defn row [line] (let [tab__agg1 1] [(subs line 0 1) tab__agg1]))") "row") "an __agg name")
    (is (kept? (walk1 "(defn row [line] [(subs line 0 1) ((fn [x] x) 1)])") "row") "a fn in the body")
    (is (kept? (walk1 "(defn row [line] (let [me row] [(subs line 0 1) 1]))") "row") "the stage's own name")
    (is (kept? (walk [["w/row" "(def row (fn h [line] [(subs line 0 1) (count [h])]))" []]] "lines" "(map row lines)") "row")
        "a named fn's own name")
    (is (kept? (walk1 "(defn row [line] [(subs line 0 1) (count (apply map vector [[1]]))])") "row")
        "a name the row writes, in value position")
    (is (kept? (walk [["w/row" "(defn row [line] [(late line) 1])" []] ["w/late" "(defn late [l] (subs l 0 1))" []]]
                     "lines" "(map row lines)")
               "row")
        "a free name defined after the stage")
    (is (kept? (walk [["w/mymac" "(defmacro mymac [x] x)" [:macro]] ["w/row" "(defn row [line] [(mymac line) 1])" []]]
                     "lines" "(map row lines)")
               "row")
        "a unit macro")
    (is (kept? (walk [["w/tw" nil [:twice-defined]] ["w/row" "(defn row [line] [(tw line) 1])" []]] "lines" "(map row lines)")
               "row")
        "a twice-defined name")
    (is (kept? (walk [["w/keep?" "(defn keep? [l] (some? l))" []] ["w/row" row-src []]]
                     "lines" "(filter keep? (map row lines))")
               "row")
        "a map that is not the last stage")))

;; a stage whose call converts (analyzer.vs agg-prim-hint? flags its def :prim-hint; these rows hand the flag in as the
;; walk receives it): the call is kept, which converts
(deftest the-walk-keeps-a-stage-whose-call-converts
  (is (kept? (walk [["w/row" "(defn row [^long x] [(str \"k\" x) 1])" [:prim-hint]]] "lines" "(map row lines)") "row")
      "a fixed ^long param")
  (is (kept? (walk [["w/row" "(def row (fn [^double x] [(str x) 1]))" [:prim-hint]]] "lines" "(map row lines)") "row")
      "(def g (fn [^double x] …))")
  (is (kept? (walk [["w/row" "(defn ^long row [x] [x 1])" [:prim-hint]]] "lines" "(map row lines)") "row")
      "a ^long return hint")
  (testing "the same stage unflagged splices: the flag is what refuses"
    (is (spliced? (walk [["w/row" "(defn row [^long x] [(str \"k\" x) 1])" []]] "lines" "(map row lines)") "row"))))

;; a meaning shift after the stage was noted (analyzer.vs agg-shifts): the copy at the site would be analyzed under the
;; namespace's later state, so the call is kept. The defs in note order: w/add-row 0, w/h 1, w/row 2 — n against 2.
(deftest the-walk-reads-the-meaning-shifts
  (let [ds [["w/h" "(defn h [s] (str s))" []] ["w/row" "(defn row [line] [(h line) 1])" []]]]
    (is (kept? (walk-s ds "lines" "(map row lines)" [["w/h" 3]]) "row")
        "a with-redefs mark of h after the stage was noted (n 3 > 2)")
    (is (spliced? (walk-s ds "lines" "(map row lines)" [["w/h" 2]]) "row")
        "the same mark before it (n 2: the stage's defn was analyzed under the mark)")
    (is (kept? (walk-s ds "lines" "(map row lines)" [["w/" 3]]) "row")
        "a refers change or an ns form after the stage: every name of the namespace")
    (is (spliced? (walk-s ds "lines" "(map row lines)" [["v/" 9] ["v/h" 9]]) "row")
        "another namespace's shifts")
    (is (spliced? (walk-s ds "lines" "(map row lines)" [["w/other" 9]]) "row")
        "a name the body does not read"))
  (is (kept? (walk-s [["w/row" "(defn row [line] [(str line) (abs (count line))])" []]] "lines" "(map row lines)"
                     [["w/abs" 2]])
             "row")
      "a declare of a core name the body calls, after the stage (row at 1, n 2)"))

;; ── THE ANSWERS ──────────────────────────────────────────────────────────────────────────────────────────────────────
(deftest vanillas-stage-answers-the-unfused-fold
  (testing "a vector, its partition-all chunks, a subvec, a lazy seq, a list"
    (is (= (oracle parse-line lines-v) (fold-chunk lines-v)))
    (is (= (oracle parse-line many) (fold-chunk many)))
    (is (= (mapv #(oracle parse-line %) (partition-all 2000 many)) (mapv fold-chunk (partition-all 2000 many))))
    (is (= (oracle parse-line (subvec many 7 5000)) (fold-chunk (subvec many 7 5000))))
    (is (= (oracle parse-line many) (fold-chunk (map identity many))))
    (is (= (oracle parse-line many) (fold-chunk (apply list many))))
    (is (= {} (fold-chunk []))))
  (testing "THE EXECUTION WITNESS: a lowered site claimed a PSCR run on this thread"
    (is (< 0 (first (vs.ThreadUnsafePscr/stats))))))

(defn row-of [r] [(nth r 0) (nth r 1)])
(defn fold-pairs [rows] (persistent! (reduce add-row (transient {}) (map row-of rows))))

(deftest row-of-answers-the-unfused-fold
  (is (= (oracle row-of pairs) (fold-pairs pairs)))
  (is (= (mapv #(oracle row-of %) (partition-all 250 pairs)) (mapv fold-pairs (partition-all 250 pairs)))))

;; the refused shapes, compiled as sites of this unit: each fused fold answers the unfused one
(defn row-ma
  ([line] (row-ma line 0))
  ([line z] (let [i (str/index-of line ";")] [(subs line 0 i) (+ z (parse-tenths (subs line (inc i))))])))
(defn fold-ma [lines] (persistent! (reduce add-row (transient {}) (map row-ma lines))))
(defn row-va [line & more] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn fold-va [lines] (persistent! (reduce add-row (transient {}) (map row-va lines))))
(defn row-ds [[k x]] [k x])
(defn fold-ds [rows] (persistent! (reduce add-row (transient {}) (map row-ds rows))))
(defn row-nl [line] (let [i (str/index-of line ";")] (vector (subs line 0 i) (parse-tenths (subs line (inc i))))))
(defn fold-nl [lines] (persistent! (reduce add-row (transient {}) (map row-nl lines))))
(defn row-3 [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i))) :third]))
(defn fold-3 [lines] (persistent! (reduce add-row (transient {}) (map row-3 lines))))
(defn row-ie [line] (let [i (str/index-of line ";")] (if i [(subs line 0 i) (parse-tenths (subs line (inc i)))])))
(defn fold-ie [lines] (persistent! (reduce add-row (transient {}) (map row-ie lines))))
(defn fold-core [rows] (persistent! (reduce add-row (transient {}) (map identity rows))))
(defn row-map [line] (let [map (str/index-of line ";")] [(subs line 0 map) (parse-tenths (subs line (inc map)))]))
(defn fold-map [lines] (persistent! (reduce add-row (transient {}) (map row-map lines))))
(defn fold-shadow [lines parse-tenths] (persistent! (reduce add-row (transient {}) (map parse-line lines))))
(defn fold-shadow-subs [lines subs] (persistent! (reduce add-row (transient {}) (map parse-line lines))))
(defn ^:dynamic row-dyn [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn fold-dyn [lines] (persistent! (reduce add-row (transient {}) (map row-dyn lines))))
(defn row-lp [line]
  (let [i (loop [j 0] (if (= (subs line j (inc j)) ";") j (recur (inc j))))]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn fold-lp [lines] (persistent! (reduce add-row (transient {}) (map row-lp lines))))

(deftest every-refused-shape-answers-the-unfused-fold
  (is (= (oracle row-ma lines-v) (fold-ma lines-v)) "multi-arity")
  (is (= (oracle row-va lines-v) (fold-va lines-v)) "variadic")
  (is (= (oracle row-ds pairs) (fold-ds pairs)) "a destructuring param")
  (is (= (oracle row-nl lines-v) (fold-nl lines-v)) "a tail that is no literal")
  (is (= (oracle row-3 lines-v) (fold-3 lines-v)) "a 3-element literal")
  (is (= (oracle row-ie lines-v) (fold-ie lines-v)) "an if without an else")
  (is (= (oracle identity pairs) (fold-core pairs)) "a stage of another namespace (clojure.core)")
  (is (= (oracle row-map lines-v) (fold-map lines-v)) "a body that binds map")
  (is (= (oracle parse-line lines-v) (fold-shadow lines-v (fn [s] -999))) "a site local shadowing a free symbol")
  (is (= (oracle parse-line lines-v) (fold-shadow-subs lines-v (fn [& xs] "X"))) "a site local shadowing a free head")
  (is (= (oracle row-dyn lines-v) (fold-dyn lines-v)) "a ^:dynamic stage")
  (is (= (oracle row-lp lines-v) (fold-lp lines-v)) "loop and recur")
  (is (= (oracle row-lp many) (fold-lp many)) "loop and recur, 6,000 rows"))

;; a stage that throws on a row: the same exception, its type and message, from the fused fold as from the unfused one
(defn- caught [f rows] (try [:ok (f rows)] (catch :default e [:threw (:vs-type e) (ex-message e)])))

(deftest a-stage-that-throws-on-row-k
  (let [bad (assoc lines-v 3 "no-separator")]
    (is (= :threw (first (caught fold-chunk bad))))
    (is (= (caught #(oracle parse-line %) bad) (caught fold-chunk bad)))
    (is (= (caught #(oracle parse-line %) (assoc many 4500 "no-separator")) (caught fold-chunk (assoc many 4500 "no-separator")))
        "past the first 4096-row block")))

;; a Double mid-chunk: the helper's int32 door refuses the row and the rest of the chunk runs generically (the deopt)
(defn row-dbl [line]
  (let [i (str/index-of line ";")
        v (subs line (inc i))]
    [(subs line 0 i) (if (= v "x") 2.5 (parse-tenths v))]))
(defn fold-dbl [lines] (persistent! (reduce add-row (transient {}) (map row-dbl lines))))

(deftest a-deopt-mid-chunk
  (let [withx (assoc many 4500 "s7;x")]
    (is (= (oracle row-dbl withx) (fold-dbl withx)) "a vector")
    (is (= (mapv #(oracle row-dbl %) (partition-all 2000 withx)) (mapv fold-dbl (partition-all 2000 withx)))
        "chunks: the third deopts on its row 500")
    (is (= (oracle row-dbl withx) (fold-dbl (map identity withx))) "a lazy seq")
    (is (= (oracle row-dbl (subvec withx 100 5000)) (fold-dbl (subvec withx 100 5000))) "a subvec")
    (is (= (oracle row-dbl (assoc lines-v 2 "bergen;x")) (fold-dbl (assoc lines-v 2 "bergen;x"))) "the third of eight rows")))

;; ── REDEFINITION ─────────────────────────────────────────────────────────────────────────────────────────────────────
;; alter-var-root of the stage at run time: the fused fold answers as the unfused fold, while the var is moved and after
;; it holds its first fn again (the guard passes once more)
(defn row-avr [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn fold-avr [lines] (persistent! (reduce add-row (transient {}) (map row-avr lines))))
(defn oracle-avr [lines] (no-fuse (persistent! (reduce add-row (transient {}) (map row-avr (apply list lines))))))

(deftest redefining-the-stage-at-run-time
  (let [orig (deref (var row-avr))
        before (fold-avr lines-v)]
    (is (= (oracle-avr lines-v) before))
    (try
      (alter-var-root (var row-avr) (fn [_] (fn [line] [(str "R:" line) 70])))
      (is (= (oracle-avr lines-v) (fold-avr lines-v)) "the stage's var moved")
      (is (= (oracle-avr many) (fold-avr many)) "the stage's var moved, 6,000 rows")
      (finally (alter-var-root (var row-avr) (fn [_] orig))))
    (is (= before (fold-avr lines-v)) "the var holds its first fn again")))

;; with-redefs of the stage named in a form before the site's: the site's call reads the var (analyzer.vs
;; mark-redef-vars!), so the fused site answers Clojure's redefined fn. MEASURED 2026-11-10 on candidate c0ed2a39 (the
;; splice off, its default): fused {"W:oslo;5.0" [30 30 30 1] …}, Clojure's answer; the unfused fold reads row-wr in VALUE
;; position, which VS links directly, and answers the original fn — D62 (a value-position read of a with-redefs'd name
;; ignores the redef), pinned with D62's fix, which needs D61's var-get first. With VS_F5_SPLICE=1 the spliced site
;; answers the original too (the splice inlines the stage's own body): one more admission the allowlist barrier refuses.
(declare fold-wr oracle-wr)
(defn row-wr [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn- under-redefs [lines]
  (with-redefs [row-wr (fn [line] [(str "W:" line) 30])]
    [(fold-wr lines) (oracle-wr lines)]))
(defn fold-wr [lines] (persistent! (reduce add-row (transient {}) (map row-wr lines))))
(defn oracle-wr [lines] (no-fuse (persistent! (reduce add-row (transient {}) (map row-wr (apply list lines))))))

(defn- clj-wr [lines] (no-fuse (persistent! (reduce add-row (transient {}) (map (fn [line] [(str "W:" line) 30]) (apply list lines))))))
(deftest with-redefs-of-the-stage
  (let [[fused unfused] (under-redefs lines-v)]
    (is (= (clj-wr lines-v) fused) "under with-redefs: the fused site answers Clojure's redefined stage"))
  (is (= (oracle-wr lines-v) (fold-wr lines-v)) "after it"))

;; THE BARRIER'S RESTATED ROW (design SS4): the row above pins, for the splice-off candidate, fused =
;; Clojure's redefined answer. Under the barrier the site is REFUSED (clause F1: the stage is in the
;; redef-mark set), so the fused site is the unspliced F5 site -- the path that answered Clojure's answer
;; on c0ed2a39 -- and the answer expectation STANDS. This walk row asserts the refusal itself: a census
;; whose mark-epochs record the stage's mark keeps the site (no stage cap). If the unspliced path ever
;; stops answering Clojure's answer on a minted pair, that is D62 surfacing, not a barrier failure --
;; name it, do not tune the probe.
(deftest the-walk-keeps-a-with-redefs-marked-stage
  (let [ds [["w/row" row-src []]]
        c0 (census-of ds)
        census [(nth c0 0) (nth c0 1) [["w/row" 1]] 1 (nth c0 4)]]
    (is (kept? (walk-sc ds "lines" "(map row lines)" [] census) "row")
        "a stage in the redef-mark set (F1): kept, no stage cap")))

;; ── THE PRIMITIVE HINTS ──────────────────────────────────────────────────────────────────────────────────────────────
;; A call of each of these stages converts: a fixed param's own ^long / ^double (Clojure's checked casts at arity entry)
;; or a ^long return hint (the params vector's, the defn's name's, a named fn literal's own name's). The splice would bind
;; the param with a let, which converts nothing, so analyzer.vs agg-prim-hint? flags each def :prim-hint and the site
;; keeps the call. MEASURED on the installed pair 756da5f9, before the fix (scratchpad landing/speed/impl/dfix/cur.log,
;; 5:41 AM ET): every row below, fused, answered as no-fuse (the call converts); the review measured the splice's
;; answers, spliced by hand (review-gen/hsite.log, verify-hint/vsite.log): {"k1.5" [7 7 7 1] …} for the ^long stage over
;; [1.5 2.5 1.0 2.0], a fold where NullPointerException / ClassCastException are due, [1 6 3 3] for [1.0 6.0 3.0 3].
(defn row-l [^long x] [(str "k" x) 1])
(defn fold-l [xs] (persistent! (reduce add-row (transient {}) (map row-l xs))))
(defn row-l7 [^long x] [(str "k" x) 7])
(defn fold-l7 [xs] (persistent! (reduce add-row (transient {}) (map row-l7 xs))))
(defn row-d [^double x] [(str x) 1])
(defn fold-d [xs] (persistent! (reduce add-row (transient {}) (map row-d xs))))
(defn row-dt [^double t] ["all" t])
(defn fold-dt [xs] (persistent! (reduce add-row (transient {}) (map row-dt xs))))
(def row-g (fn [^double x] [(str x) 1]))
(defn fold-g [xs] (persistent! (reduce add-row (transient {}) (map row-g xs))))
(defn ^long row-rn [x] ["all" x])
(defn fold-rn [xs] (persistent! (reduce add-row (transient {}) (map row-rn xs))))
(defn row-rv ^long [x] ["all" x])
(defn fold-rv [xs] (persistent! (reduce add-row (transient {}) (map row-rv xs))))
(def row-fn (fn ^long rfn [x] ["all" x]))
(defn fold-fn [xs] (persistent! (reduce add-row (transient {}) (map row-fn xs))))

(def cce-string "class java.lang.String cannot be cast to class java.lang.Number")
(def cce-vector "class clojure.lang.PersistentVector cannot be cast to class java.lang.Number")

(deftest a-stage-whose-call-converts-answers-the-unfused-fold
  (testing "a fixed ^long param"
    (let [f (caught fold-l [1.7 2.2 1.9])]
      (is (= (caught #(oracle row-l %) [1.7 2.2 1.9]) f))
      (is (= [:ok {"k1" [1 2 1 2], "k2" [1 1 1 1]}] f)))
    (let [f (caught fold-l [1.7 2 3.2 2])]
      (is (= (caught #(oracle row-l %) [1.7 2 3.2 2]) f))
      (is (= [:ok {"k1" [1 1 1 1], "k2" [1 2 1 2], "k3" [1 1 1 1]}] f)))
    (let [f (caught fold-l [1 nil 2])]
      (is (= (caught #(oracle row-l %) [1 nil 2]) f))
      (is (= [:threw "java.lang.NullPointerException"] (subvec f 0 2))))
    (let [f (caught fold-l ["a"])]
      (is (= (caught #(oracle row-l %) ["a"]) f))
      (is (= [:threw "java.lang.ClassCastException" cce-string] f)))
    (let [f (caught fold-l7 [1.5 2.5 1.0 2.0])]
      (is (= (caught #(oracle row-l7 %) [1.5 2.5 1.0 2.0]) f))
      (is (= [:ok {"k1" [7 14 7 2], "k2" [7 14 7 2]}] f)))
    (is (= (caught #(oracle row-l7 %) [nil]) (caught fold-l7 [nil])))
    (is (= (caught #(oracle row-l7 %) ["a"]) (caught fold-l7 ["a"]))))
  (testing "a fixed ^double param"
    (let [f (caught fold-d [5 6 5])]
      (is (= (caught #(oracle row-d %) [5 6 5]) f))
      (is (= [:ok {"5.0" [1 2 1 2], "6.0" [1 1 1 1]}] f)))
    (let [f (caught fold-dt [1 2 3])]
      (is (= (caught #(oracle row-dt %) [1 2 3]) f))
      (is (= [:ok {"all" [1.0 6.0 3.0 3]}] f)))
    (is (= (caught #(oracle row-dt %) (list 1 2 3)) (caught fold-dt (list 1 2 3))) "a list")
    (let [f (caught fold-dt [1 2 3 2])]
      (is (= (caught #(oracle row-dt %) [1 2 3 2]) f))
      (is (= [:ok {"all" [1.0 8.0 3.0 4]}] f))))
  (testing "(def g (fn [^double x] …))"
    (let [f (caught fold-g [5 6 5])]
      (is (= (caught #(oracle row-g %) [5 6 5]) f))
      (is (= [:ok {"5.0" [1 2 1 2], "6.0" [1 1 1 1]}] f))))
  (testing "a ^long return hint: on the defn's name, on the params vector, on a named fn literal's own name"
    (let [f (caught fold-rn [1 2])]
      (is (= (caught #(oracle row-rn %) [1 2]) f))
      (is (= [:threw "java.lang.ClassCastException" cce-vector] f)))
    (let [f (caught fold-rv [1 2])]
      (is (= (caught #(oracle row-rv %) [1 2]) f))
      (is (= [:threw "java.lang.ClassCastException" cce-vector] f)))
    (let [f (caught fold-fn [1 2])]
      (is (= (caught #(oracle row-fn %) [1 2]) f))
      (is (= [:threw "java.lang.ClassCastException" cce-vector] f)))))

;; ── THE MEANING SHIFTS ───────────────────────────────────────────────────────────────────────────────────────────────
;; The spliced body is analyzed again at the site, under the namespace's state there. A change between the stage's defn
;; and the site — a with-redefs mark of a name the body calls, a declare of it, a mid-file refer — would give the copy
;; another meaning than the stage's defn has, so analyzer.vs notes each (agg-shifts) and the site keeps the call. Each
;; row's name is one the stage calls and this file does not otherwise use; the declare and the refer change the rest of
;; the file, so they come last. MEASURED on the installed pair 756da5f9, before the fix (scratchpad
;; landing/speed/impl/dfix/cur.log, 5:41 AM ET): every row answered as no-fuse (the call); the review's compiled probes,
;; re-run there (review-probes.log, 5:51 AM ET): the with-redefs shape spliced by hand answered {"R" [1 2 1 2]} where
;; no-fuse answers {"a" [1 1 1 1], "b" [1 1 1 1]}, and one body read (count "abc") as 3 before a (declare count), 42 after.
;; THE REDEFINED CALLEE (JVM Clojure 1.12.0, 2026-12-25: {"R" [1 3 1 3]} for both shapes below): h is redefined around the
;; fold, so g's call of it reads the var and every row's name is "R" — THE REDEF SCAN (af332ff1729, docs/semantics.md, "A name
;; the unit REDEFINES WITHOUT A SECOND DEF"). Until that landing g's call of h was linked directly and the two rows read the
;; original's answer, {"h:a" [1 2 1 2], "h:b" [1 1 1 1]}. The declare and the refer rows change no root and read as before.
(defn h-mk [s] (str "h:" s))
(defn g-mk [line] [(h-mk line) 1])
(declare fold-mk oracle-mk)
(defn- under-mk [lines] (with-redefs [h-mk (fn [s] "R")] [(fold-mk lines) (oracle-mk lines)]))
(defn fold-mk [lines] (persistent! (reduce add-row (transient {}) (map g-mk lines))))
(defn oracle-mk [lines] (no-fuse (persistent! (reduce add-row (transient {}) (map g-mk (apply list lines))))))

(defn h-wf [s] (str "h:" s))
(defn g-wf [line] [(h-wf line) 1])
(defn- under-wf [lines]
  (with-redefs-fn {#'h-wf (fn [s] "R")}
    (fn [] [(persistent! (reduce add-row (transient {}) (map g-wf lines)))
            (no-fuse (persistent! (reduce add-row (transient {}) (map g-wf (apply list lines)))))])))

(defn g-dc [line] [(str line) (abs (- (count line) 6))])
(declare abs)
(defn fold-dc [lines] (persistent! (reduce add-row (transient {}) (map g-dc lines))))
(defn oracle-dc [lines] (no-fuse (persistent! (reduce add-row (transient {}) (map g-dc (apply list lines))))))
(defn abs [x] -1)

(defn g-rf [line] [(str (reverse line)) 1])
(refer 'clojure.string :only '[reverse])
(defn fold-rf [lines] (persistent! (reduce add-row (transient {}) (map g-rf lines))))
(defn oracle-rf [lines] (no-fuse (persistent! (reduce add-row (transient {}) (map g-rf (apply list lines))))))

(deftest a-meaning-shift-between-the-stage-and-its-site
  (testing "a with-redefs of a fn the stage calls, written between the stage and the site"
    (let [[fused unfused] (under-mk ["a" "b" "a"])]
      (is (= unfused fused))
      (is (= {"R" [1 3 1 3]} fused)))
    (is (= (oracle-mk ["a" "b"]) (fold-mk ["a" "b"])) "after it"))
  (testing "a with-redefs-fn map binder around a fn that holds the site, in the site's own form"
    (let [[fused unfused] (under-wf ["a" "b" "a"])]
      (is (= unfused fused))
      (is (= {"R" [1 3 1 3]} fused))))
  (testing "a declare of a core name the stage calls, between the stage and its site"
    (is (= (oracle-dc ["a" "bcd" "a"]) (fold-dc ["a" "bcd" "a"])))
    (is (= {"a" [5 10 5 2], "bcd" [3 3 3 1]} (fold-dc ["a" "bcd" "a"]))))
  (testing "a mid-file refer of a name the stage calls (clojure.string/reverse over clojure.core's)"
    (is (= (oracle-rf ["ab" "cd" "ab"]) (fold-rf ["ab" "cd" "ab"])))
    (is (= 2 (count (fold-rf ["ab" "cd" "ab"]))))))
