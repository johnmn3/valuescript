;; splice_real_site_test.vs — O6.2's stage splice at a REAL site (C11 lane A, 2026-11-23): the analyzer's own inputs
;; (agg-defs, the census, the shifts), not agg_stage_splice_test's hand-built ones. The stage is defined ABOVE its step,
;; as vanilla 1BRC writes it (parse-line, then add-row, then the site). A spliced stage leaves its capture def
;; <stage>__aggcap in the namespace (macros.vs -agg-try-site) and builds no [k v] vector a row; a kept one builds both
;; of the vector's blocks every row (MEASURED on CP17, specs/fold-fix/probes/c11/spl2.vs: 1,201 B a row against 49 for
;; pre-built pairs). Three producers kept every stage at a real site: the defn expansion wrote {:arglists …} onto the
;; source's name symbol (macros.vs defn-name-meta; -agg-splice-spine-ok? then read every defn as name-meta'd), the
;; census noted that expansion as a second :def (analyzer.vs agg-census-root!), and clause D refused any def between
;; the stage and the site, the step's own included (macros.vs -agg-barrier-interval-ok?).
(ns splice-real-site-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.memstat :as ms]))

(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))

(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn generic-chunk [lines]
  (persistent! (reduce (fn [a l] (add-row a (parse-line l))) (transient {}) lines)))

(def lines (vec (for [i (range 4000)] (str (nth ["Abha" "Bern" "Cairo" "Dakar"] (mod i 4)) ";" (if (odd? i) "-" "") (mod i 97) "." (mod i 10)))))

(deftest the-stage-splices-at-a-real-site
  (is (some? (resolve 'splice-real-site-test/parse-line__aggcap))
      "the site took parse-line's body: its capture def exists")
  (is (= (generic-chunk lines) (fold-chunk lines)) "the spliced fold answers the generic fold's map"))

(deftest the-row-builds-no-vector
  (ms/lap!)
  (fold-chunk lines)
  (let [l (ms/lap!)]
    (is (< (nth l 7) 400) "class-7 blocks over 4,000 rows: the [name t] vector is not built (a kept stage: ~8,000)")))
