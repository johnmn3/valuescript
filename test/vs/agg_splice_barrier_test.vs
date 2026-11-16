;; agg_splice_barrier_test.vs — O6.2 SPLICE BARRIER probes P1-P9 (design
;; docs/clojure-runtime/O6.2-SPLICE-BARRIER-DESIGN.md SS4). Landing destination:
;; vs/test/vs/agg_splice_barrier_test.vs, beside agg_stage_splice_test.vs, whose
;; harness idiom this file mirrors (walk-s / census-of / spliced? / kept?).
;;
;; Each probe P1-P7 is a D67 census case: a WALK row (the load-bearing half —
;; vs.macros/agg-walk-form over read forms with a hand-built census pack,
;; expected KEPT: the (nth y__agg1_ ...) vector read present, no stage cap)
;; and, where the shape can be compiled in this file without re-contexting
;; the forms after it, an ANSWER row (fused = the no-fuse oracle over a list
;; copy). P8 is the positive control (flip gate 3): the admitted shapes
;; still splice. P9 is the skeptic probe (design SS5): a runtime-only
;; with-redefs of a HELPER around a spliced site, answered by the F3 guard
;; extension (agg-emit-site tests every closure var, not just step/stage).
;;
;; Clause map: P1 -> C+D (D67-1); P2 -> E+D+U (D67-2); P3 -> F1 (D67-3);
;; P4 -> B2 (D67-4); P5 -> C, form-hash incl. metadata (D67-5); P6 -> C+D
;; (D67-6); P7 -> C+D+E (D67-7); P8 -> admission intact; P9 -> F3.
;;
;; P5's BINDING HALF IS DROPPED, per the design's own contingency (SS4 P5)
;; and pin (ii), re-derived at the implementation pin: analyzer.vs
;; vs-analyze-symbol has no user-:dynamic read arm — the only binding-
;; sensitive symbol arms are the clojure.core dynamic vars (core-dyn-kind /
;; core-dyn-read-form, vs.core/rt-dyn) and --vs-redef call heads
;; (mark-redef-vars!). A user defn marked ^:dynamic is NOT binding-honoured
;; on the unspliced (map g ...) path, so there is no bound-fn answer for the
;; kept call form to match. Settling measurement (named, not run in this
;; exact-edits lane): on a minted pair, (binding [row (fn [line] ["B" 0])]
;; (fold ...)) over a ^:dynamic row on the UNSPLICED path — if it ever
;; answers the bound fn, restore P5's binding row.
;;
;; P6's ANSWER half is not written as real code in this file: a mid-unit
;; (ns ...) / refer form would re-context every form after it in the file
;; (agg_stage_splice_test.vs quarantines its declare/refer answer rows to
;; its last section for the same reason). P6 is walk-only here; its answer
;; half is owed at landing in a quarantined tail section or its own unit.
;;
;; Run modes, as the sibling file prescribes: as-is and with
;; VS_F5_SPLICE=1. NOT RUN before the mint (corpus code runs once minted
;; and linked) — the walk rows here are written against the same extracted-
;; walk discipline as the sibling's.
(ns agg-splice-barrier-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(vs.macros/f5-splice-force! true)

;; ── the shared step / oracle / rows (the sibling file's shapes) ─────────────────────────────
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

(defn oracle [stage lines]
  (no-fuse (persistent! (reduce add-row (transient {}) (map stage (apply list lines))))))

(def lines-v ["oslo;5.0" "oslo;9.1" "bergen;3.3" "oslo;-2.0" "bergen;7.7" "troms;0.0" "oslo;-0.4" "bergen;12.9"])

;; ── THE WALK harness (mirrors the sibling's, post-barrier) ──────────────────────────────────
(defn- rd [s] (vs.reader/read-string s nil))

(def add-row-src
  "(defn add-row [acc [name t]] (if-let [s (get acc name)] (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))]) (assoc! acc name [t t t 1])))")
(def h-src
  "(defn h [s] (parse-tenths (subs s (inc (str/index-of s \";\")))))")
(def row-src
  "(defn row [line] (let [i (str/index-of line \";\")] [(subs line 0 i) (h line)]))")
(def row-vanilla-src
  "(defn row [line] (let [i (str/index-of line \";\")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))")

(defn- census-of
  "the test-side mirror of analyzer.vs agg-census-root! / agg-census-pack, as in the sibling file:
  add-row at root 0, each def of defs at the next root in note order, every def a depth-0 :def event
  whose hash is its SOURCE TEXT (the text carries the metadata, as agg-census-text's hash does),
  no marks, the site's root far past them (1000000)."
  [defs]
  [(into [["w/add-row" 0 0 add-row-src :def]]
         (map-indexed (fn [i d] [(nth d 0) (+ i 1) 0 (nth d 1) :def]) defs))
   (into [["w/add-row" 0]] (map (fn [d] [(nth d 0) 0]) defs))
   []
   0
   1000000])

(defn- census-with
  "census-of's pack with extra ENTRIES appended and, optionally, mark-epochs / epoch replaced."
  ([defs extra] (census-with defs extra nil nil))
  ([defs extra marks epoch]
   (let [c (census-of defs)]
     [(into (nth c 0) extra) (nth c 1) (if (nil? marks) (nth c 2) marks)
      (if (nil? epoch) (nth c 3) epoch) (nth c 4)])))

(defn- walk-sc
  [defs params coll shifts census]
  (let [fold (rd (str "(defn fold-x [" params "] (persistent! (reduce add-row (transient {}) " coll ")))"))
        ds (into [["w/add-row" (rd add-row-src) [] "pure" add-row-src]]
                 (mapv (fn [d] [(nth d 0) (if (nil? (nth d 1)) nil (rd (nth d 1))) (nth d 2) "pure" (nth d 1)]) defs))
        r (vs.macros/agg-walk-form fold ds "w/" [] shifts census)]
    [(pr-str (nth r 0)) (pr-str (nth r 2))]))

(defn- walk-root
  "agg-walk-form over an ARBITRARY root form (P2/P7's prefix shapes live inside the site's own root)."
  [defs root-src shifts census macroheads]
  (let [ds (into [["w/add-row" (rd add-row-src) [] "pure" add-row-src]]
                 (mapv (fn [d] [(nth d 0) (if (nil? (nth d 1)) nil (rd (nth d 1))) (nth d 2) "pure" (nth d 1)]) defs))
        r (vs.macros/agg-walk-form (rd root-src) ds "w/" macroheads shifts census)]
    [(pr-str (nth r 0)) (pr-str (nth r 2))]))

(defn- lowered? [f] (str/includes? f "(add-row__agg tab__agg1 k__agg1 v__agg1)"))

(defn- spliced? [[f caps] g]
  (and (lowered? f)
       (not (str/includes? f "(clojure.core/nth y__agg1_"))
       (str/includes? f (str "(clojure.core/identical? (clojure.core/deref (var " g ")) " g "__aggcap)"))
       (str/includes? caps (str "(def " g "__aggcap (clojure.core/deref (var " g ")))"))))

(defn- kept? [[f caps] g]
  (and (lowered? f)
       (str/includes? f "(clojure.core/nth y__agg1_")
       (not (str/includes? f (str "(var " g ")")))
       (not (str/includes? caps (str "(def " g "__aggcap ")))))

(defn- not-spliced? [[f caps] g]
  (and (not (str/includes? caps (str "(def " g "__aggcap ")))
       (not (str/includes? f "(let (line x__agg1)"))))

(def base-defs [["w/h" h-src []] ["w/row" row-src []]])
(def fold-src "(defn fold-x [lines] (persistent! (reduce add-row (transient {}) (map row lines))))")

;; ── P1 (D67-1): a def / declare inside a fn body between stage and site ─────────────────────
(deftest p1-walk-nested-def-and-declare-refuse
  (is (kept? (walk-sc base-defs "lines" "(map row lines)" []
                      (census-with base-defs [["w/h" 3 2 "(defn mid [] (def h (fn [s] 0)))" :def]])) "row")
      "a def of the helper inside a fn body is a second census event for h (C) and a def-like event in the interval (D)")
  (is (kept? (walk-sc base-defs "lines" "(map row lines)" []
                      (census-with base-defs [["w/h" 3 2 "(declare h)" :def]])) "row")
      "a declare of the helper inside a fn body, same clauses"))

(defn h1 [s] (parse-tenths (subs s (inc (str/index-of s ";")))))
(defn row1 [line] (let [i (str/index-of line ";")] [(subs line 0 i) (h1 line)]))
(defn mid1 [] (def h1 (fn [s] 0)))
(defn fold-p1 [lines] (persistent! (reduce add-row (transient {}) (map row1 lines))))

(deftest p1-answer
  (is (= (oracle row1 lines-v) (fold-p1 lines-v)) "mid never called: fused = oracle")
  (mid1)
  (is (= (oracle row1 lines-v) (fold-p1 lines-v)) "mid called between defn and site: the kept call form answers the new h1, as the oracle does"))

;; ── P2 (D67-2): a shift earlier in the site's own root form ─────────────────────────────────
(deftest p2-walk-prefix-shifts-refuse
  (is (kept? (walk-root base-defs
                        "(do (declare h) (defn fold-x [lines] (persistent! (reduce add-row (transient {}) (map row lines)))))"
                        [] (census-of base-defs) []) "row")
      "(a) a declare child of a top-level do preceding the site's form: prefix-poison (E)")
  (is (kept? (walk-root base-defs
                        "(defn fold-x [lines] (do (with-redefs [h (fn [s] 999)] 1) (persistent! (reduce add-row (transient {}) (map row lines)))))"
                        [] (census-of base-defs) []) "row")
      "(b) a with-redefs sibling evaluated before the site in the same body: prefix-poison (E)")
  (is (kept? (walk-sc base-defs "lines" "(map row lines)" []
                      (census-with base-defs [["w/" 3 0 nil :macro]])) "row")
      "(c) a macro head in the interval poisons the unit (U): the expansion is never trusted to be shift-free")
  (is (not-spliced? (walk-root base-defs
                               "(shifty (defn fold-x [lines] (persistent! (reduce add-row (transient {}) (map row lines)))))"
                               [] (census-of base-defs) ["shifty"]) "row")
      "(c) a macro-call ancestor of the site (A): the walk does not lower through it, no stage cap"))

(defn h2 [s] (parse-tenths (subs s (inc (str/index-of s ";")))))
(defn row2 [line] (let [i (str/index-of line ";")] [(subs line 0 i) (h2 line)]))
(defn fold-p2 [lines]
  (do (with-redefs [h2 (fn [s] 999)] 1)
      (persistent! (reduce add-row (transient {}) (map row2 lines)))))

(deftest p2-answer
  (is (= (oracle row2 lines-v) (fold-p2 lines-v)) "the with-redefs sibling ran before the site: fused = oracle"))

;; ── P3 (D67-3): a with-redefs'd stage itself ────────────────────────────────────────────────
(deftest p3-walk-marked-stage-refuses
  (is (kept? (walk-sc base-defs "lines" "(map row lines)" []
                      (census-with base-defs [] [["w/row" 1]] 1)) "row")
      "the stage in the redef-mark set (mark-epochs record it): F1 refuses outright"))

(declare fold-p3 oracle-p3)
(defn row-p3 [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn- under-p3 [lines]
  (with-redefs [row-p3 (fn [line] [(str "W:" line) 30])]
    [(fold-p3 lines) (oracle-p3 lines)]))
(defn fold-p3 [lines] (persistent! (reduce add-row (transient {}) (map row-p3 lines))))
(defn oracle-p3 [lines] (no-fuse (persistent! (reduce add-row (transient {}) (map row-p3 (apply list lines))))))
(defn- clj-p3 [lines] (no-fuse (persistent! (reduce add-row (transient {}) (map (fn [line] [(str "W:" line) 30]) (apply list lines))))))

(deftest p3-answer
  (let [[fused unfused] (under-p3 lines-v)]
    (is (= (clj-p3 lines-v) fused)
        "refused (F1), the fused site is the unspliced F5 site and answers Clojure's redefined stage — the sibling file's restated expectation"))
  (is (= (oracle-p3 lines-v) (fold-p3 lines-v)) "after it"))

;; ── P4 (D67-4): a return :tag in the defn's attr map ────────────────────────────────────────
(def row-tag-src
  "(defn row {:tag long} [line] (let [i (str/index-of line \";\")] [(subs line 0 i) (h line)]))")

(deftest p4-walk-attr-map-refuses
  (is (kept? (walk-sc [["w/h" h-src []] ["w/row" row-tag-src []]] "lines" "(map row lines)" []
                      (census-of [["w/h" h-src []] ["w/row" row-tag-src []]])) "row")
      "any attr map at all refuses (B2): the barrier does not sample the map for known keys"))

(defn row-p4 {:tag long} [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn fold-p4 [lines] (persistent! (reduce add-row (transient {}) (map row-p4 lines))))

(deftest p4-answer
  (is (thrown? ClassCastException (oracle row-p4 lines-v))
      "the attr map's :tag long demands the primitive return conversion, and the body answers a vector: the written call throws ClassCastException (JVM Clojure: the same defn throws it)")
  (is (thrown? ClassCastException (fold-p4 lines-v))
      "the kept call performs the same conversion and throws the same — a splice that folded the unconverted vector would answer a map instead, which is what B2 refuses"))

;; ── P5 (D67-5): a metadata-only redefinition ────────────────────────────────────────────────
(deftest p5-walk-metadata-only-redef-refuses
  (is (kept? (walk-sc base-defs "lines" "(map row lines)" []
                      (census-with base-defs
                                   [["w/row" 3 0 "(defn ^:dynamic row [line] (let [i (str/index-of line \";\")] [(subs line 0 i) (h line)]))" :def]])) "row")
      "the re-def's census hash differs (metadata in the hash text) and it is a SECOND event: uniqueness fails (C). No binding row — see the header, pin (ii)."))

(defn row-p5 [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn ^:dynamic row-p5 [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn fold-p5 [lines] (persistent! (reduce add-row (transient {}) (map row-p5 lines))))

(deftest p5-answer
  (is (= (oracle row-p5 lines-v) (fold-p5 lines-v)) "after the metadata-only re-def: fused = oracle"))

;; ── P6 (D67-6): a same-text re-def under a new namespace context — WALK ONLY (header) ───────
(deftest p6-walk-same-text-redef-under-new-context-refuses
  (is (kept? (walk-sc base-defs "lines" "(map row lines)" []
                      (census-with base-defs
                                   [["w/" 3 0 nil :shift]
                                    ["w/row" 4 0 row-src :def]])) "row")
      "the refer is a :shift event in the interval (D) and the byte-identical re-def is a second census event (C): either alone refuses"))

;; ── P7 (D67-7): the nested-def family — WALK ONLY (answers carried by P1) ───────────────────
(deftest p7-walk-nested-defs-refuse
  (is (kept? (walk-sc base-defs "lines" "(map row lines)" []
                      (census-with base-defs [["w/h" 3 1 "(def h (fn [s] 0))" :def]])) "row")
      "a def inside a top-level let between stage and site (C+D)")
  (is (kept? (walk-sc base-defs "lines" "(map row lines)" []
                      (census-with base-defs [["w/row" 3 0 "(defonce row (fn [line] [\"X\" 0]))" :def]])) "row")
      "a defonce of the stage's own name in the interval (C)")
  (is (kept? (walk-root base-defs
                        "(defn fold-x [lines] (do (def row (fn [line] [\"X\" 0])) (persistent! (reduce add-row (transient {}) (map row lines)))))"
                        [] (census-of base-defs) []) "row")
      "a def of the stage's name inside the SITE's root before the site: prefix-poison (E)"))

;; ── P8 (positive control, flip gate 3): the admitted shapes still splice ────────────────────
(deftest p8-positive-control-still-splices
  (let [[f caps] (walk-sc base-defs "lines" "(map row lines)" [] (census-of base-defs))]
    (is (spliced? [f caps] "row") "the vanilla shape with a unit helper: still spliced under the barrier")
    (is (str/includes? caps "(def h__aggcap")
        "and the helper's capture def is minted (F3's guard extension has a var to test)"))
  (is (spliced? (walk-sc [["w/row" row-vanilla-src []]] "lines" "(map row lines)" []
                         (census-of [["w/row" row-vanilla-src []]])) "row")
      "the sibling file's vanilla stage (parse-line's shape): still spliced"))

(defn row-p8 [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn fold-p8 [lines] (persistent! (reduce add-row (transient {}) (map row-p8 lines))))

(deftest p8-answer
  (is (= (oracle row-p8 lines-v) (fold-p8 lines-v)) "fused = oracle"))

;; ── P9 (skeptic, design SS5): a runtime-only with-redefs of a HELPER ────────────────────────
(deftest p9-walk-admission-is-compile-time
  (is (spliced? (walk-sc base-defs "lines" "(map row lines)" [] (census-of base-defs)) "row")
      "no compile-time mark exists to refuse on: admission stands; the runtime half is the guard (F3)"))

(defn h9 [s] (parse-tenths (subs s (inc (str/index-of s ";")))))
(defn row9 [line] (let [i (str/index-of line ";")] [(subs line 0 i) (h9 line)]))
(defn fold-p9 [lines] (persistent! (reduce add-row (transient {}) (map row9 lines))))

(deftest p9-answer-runtime-redefs-of-helper
  (with-redefs [h9 (fn [s] 999)]
    (is (= (oracle row9 lines-v) (fold-p9 lines-v))
        "the helper's var root is moved at run time: the extended guard (step + stage + closure vars) sends the site to orig, fused = oracle"))
  (is (= (oracle row9 lines-v) (fold-p9 lines-v)) "after it"))
