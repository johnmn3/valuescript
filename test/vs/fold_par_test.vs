;; fold_par_test.vs — c-speed U2.2 F6 (L-ENGINE): the fold engine, the S1–S4 site
;; classifier, the recipe column. Brief §4 U2.2's fold_par_test list, carried whole,
;; plus the =>> row (U2.2-CHANGES amendment 5). Validated on probe pair 3 (the pair
;; carrying F6): the site rows need the classifier (F6a) and the engine (F6c); the
;; fold/split rows need F6c's core rows. This namespace requires no vs.thread — the
;; engine's hooks are vs.core's (the par_dispatch_drain_test discipline).
;;
;; The serial reference in every row is the UNFUSED Clojure computation, written out
;; in the test; VS_F6=0 runs the same original forms, so equality here is the
;; pair-3 VS_F6=0 equality the brief asks for, one leg of it in-process. The recipe
;; column is pinned behaviourally (par-xf-apply's arms) and by the dispatch
;; counters, not by naming core's helper rows.
(ns fold-par-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; ---------------------------------------------------------------------------
;; The engine's own rows (F6c): split, fold, the ordered combine.
;; ---------------------------------------------------------------------------

(deftest split-answers-slices
  (testing "a vector by subvec, in order, the last slice short"
    (is (= [[1 2] [3 4] [5]] (split [1 2 3 4 5] 2)))
    (is (= [[1 2 3]] (split [1 2 3] 117)))
    (is (= [[]] (split [] 4))))
  (testing "a Long range arithmetically: the slices concatenate to the range"
    (let [ss (split (range 10) 3)]
      (is (= 4 (count ss)))
      (is (= (vec (range 10)) (vec (apply concat ss)))))
    (let [ss (split (range 10 0 -3) 2)]
      (is (= [10 7 4 1] (vec (apply concat ss))))))
  (testing "an unsplittable source answers one slice, itself"
    (is (= [(list 1 2 3)] (split (list 1 2 3) 2)))))

(deftest fold-arities-and-seeding
  (testing "Eve's three arities over a range and a vector"
    (is (= 4950 (fold + (range 100))))
    (is (= 4950 (fold + + (range 100))))
    (is (= 4950 (fold 10 + + (range 100))))
    (is (= 6 (fold + [1 2 3])))
    (is (= 0 (fold + [])))
    (is (= 0 (fold + (range 0)))))
  (testing "identity seeding: the combiner's identity is each slice's seed and
  the combine's first value — INIT is applied once, never per slice"
    ;; n = 1000 forces one slice over (range 100); the expected value is
    ;; reducers' own arithmetic for that plan, written out.
    (let [cf (fn ([] 100) ([a b] (+ a b)))]
      (is (= (cf (cf) (reduce + (cf) (range 100)))
             (fold 1000 cf + (range 100)))))))

(deftest fold-reduced-and-throws
  (testing "an rf that returns reduced stops the fold, as the serial fold does"
    (let [rf (fn [a x] (if (= x 3) (reduced a) (+ a x)))]
      (is (= 3 (fold + rf (range 10))))
      (is (= 3 (reduce rf 0 (range 10))))))
  (testing "throws in slices 0, 1 and the last surface as the serial fold's"
    (let [boom (fn [k] (fn [a x] (if (= x k) (throw (ex-info (str "boom-" k) {})) (+ a x))))
          caught (fn [thunk] (try (thunk) (catch :default e (ex-message e))))]
      (is (= "boom-0" (caught #(fold + (boom 0) (range 100)))))
      (is (= "boom-50" (caught #(fold + (boom 50) (range 100)))))
      (is (= "boom-99" (caught #(fold + (boom 99) (range 100)))))))
  (testing "a throw, then a second fold in the same process answers"
    (let [caught (fn [thunk] (try (thunk) (catch :default e (ex-message e))))]
      (is (= "boom-0" (caught #(fold + (fn [a x] (if (= x 0) (throw (ex-info "boom-0" {})) (+ a x))) (range 10)))))
      (is (= 4950 (fold + (range 100)))))))

(deftest fold-on-a-nested-worker-is-the-w1-engine
  (testing "fold called inside a worker still runs the engine (identity seeding,
  ordered combine), it does not fall back to a bare reduce or deadlock"
    (is (= 4950 @(future (fold + (range 100)))))
    (is (= 4950 @(future (fold + + (vec (range 100))))))))

;; ---------------------------------------------------------------------------
;; The recipe column (F6c-3) through par-xf-apply (F6c-5): the answer is
;; (sequence xf coll) on every arm.
;; ---------------------------------------------------------------------------

(deftest par-xf-apply-recipes
  (testing "stateless stages dispatch; the answer is the sequence"
    (is (= [1 3 5 7 9] (vec (par-xf-apply (comp (map inc) (filter odd?)) (range 10)))))
    (is (= (sequence (comp (map inc) (filter odd?)) (range 5000))
           (par-xf-apply (comp (map inc) (filter odd?)) (range 5000)))))
  (testing "split-merge stages (dedupe, distinct) dispatch with their merger"
    (is (= [1 2 3 1] (vec (par-xf-apply (dedupe) [1 1 2 2 3 1 1]))))
    ;; CORRECTED (Landing E, measured): the banked row compared distinct over
    ;; (range 2000) on the left with distinct over the doubled (range 1000) on
    ;; the right — 2000 elements against exactly [0..999]; no correct
    ;; implementation can pass it. Both sides now fold the SAME input.
    (is (= (sequence (distinct) (vec (concat (range 1000) (range 1000))))
           (par-xf-apply (distinct) (vec (concat (range 1000) (range 1000))))))
    (is (= (sequence (comp (map inc) (distinct)) (range 3000))
           (par-xf-apply (comp (map inc) (distinct)) (range 3000)))))
  (testing "a sequential stage or a fn transducer runs in one sequential pass"
    (is (= [0 1 2] (vec (par-xf-apply (take 3) (range 1000)))))
    (is (= (sequence (take-while #(< % 5)) (range 100))
           (par-xf-apply (take-while #(< % 5)) (range 100))))))

;; ---------------------------------------------------------------------------
;; The S-sites (F6a). The five copied vars, vanilla's own shapes (the names in
;; the first block are vanilla's; the twin block renames them and COPIES the
;; bodies — recognition is by shape, never by name).
;; ---------------------------------------------------------------------------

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

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(def s1-lines
  (vec (map (fn [i] (str "station-" (mod i 7) ";" (mod i 13) "." (mod i 10)))
            (range 500))))

(defn s1-serial [lines]
  ;; the unfused computation: fold-chunk per 64-line chunk, merged in order,
  ;; written as plain reduces (the VS_F6=0 shape of the site)
  (reduce merge-stats {}
          (map (fn [chunk] (no-fuse (persistent! (reduce add-row (transient {}) (map parse-line chunk)))))
               (partition-all 64 lines))))

(deftest s1-vanilla-shape
  (testing "S1: (reduce merge-stats {} (pmap fold-chunk (partition-all n lines)))
  equals the serial computation"
    (is (= (s1-serial s1-lines)
           (reduce merge-stats {} (pmap fold-chunk (partition-all 64 s1-lines))))))
  (testing "S1 over the line view (split-lines' answer) equals serial"
    (let [text (str/join "\n" s1-lines)]
      (is (= (s1-serial s1-lines)
             (reduce merge-stats {} (pmap fold-chunk (partition-all 64 (str/split-lines text)))))))))

;; the renamed twin: the same shapes, the bodies copied, the names different
(defn tt-parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))

(defn tt-parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (tt-parse-tenths (subs line (inc i)))]))

(defn tt-add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn tt-fold-chunk [lines]
  (persistent! (reduce tt-add-row (transient {}) (map tt-parse-line lines))))

(defn tt-merge [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(deftest s1-renamed-twin
  (testing "a renamed-var S1 twin takes the engine and answers the same"
    (is (= (s1-serial s1-lines)
           (reduce tt-merge {} (pmap tt-fold-chunk (partition-all 64 s1-lines)))))))

(deftest s1-with-redefs-matches-the-written-form
  (testing "with-redefs on each copied var: the site answers what the form as
  written (s1-serial) answers under the same redefinition — fused and written
  are one computation, whichever binding each spelling compiled to"
    (is (= (with-redefs [add-row (fn [acc _] acc)]
             (s1-serial s1-lines))
           (with-redefs [add-row (fn [acc _] acc)]
             (reduce merge-stats {} (pmap fold-chunk (partition-all 64 s1-lines))))))
    ;; fold-chunk redefined: the form as written, kept unfused, is the expectation. s1-serial inlines its own reduce
    ;; and never calls fold-chunk, so it is no copy of the written form under this redefinition. MEASURED on JVM
    ;; Clojure 1.12.0 (2026-11-24, stream 2): (s1-serial s1-lines) under it is the 7-station map, the site is {} — the
    ;; row as it stood was false on the JVM; a pair that answered it true ignored the with-redefs at the site.
    (is (= (with-redefs [fold-chunk (fn [_] {})]
             (no-fuse (reduce merge-stats {} (pmap fold-chunk (partition-all 64 s1-lines)))))
           (with-redefs [fold-chunk (fn [_] {})]
             (reduce merge-stats {} (pmap fold-chunk (partition-all 64 s1-lines))))))
    (is (= (with-redefs [merge-stats (fn [m1 _] m1)]
             (s1-serial s1-lines))
           (with-redefs [merge-stats (fn [m1 _] m1)]
             (reduce merge-stats {} (pmap fold-chunk (partition-all 64 s1-lines))))))
    (is (= (with-redefs [parse-line (fn [_] ["station-0" 0])]
             (s1-serial s1-lines))
           (with-redefs [parse-line (fn [_] ["station-0" 0])]
             (reduce merge-stats {} (pmap fold-chunk (partition-all 64 s1-lines))))))
    (is (= (let [lines (vec (map (fn [_] "station-0;9.9") (range 500)))]
             (with-redefs [parse-tenths (fn [_] 0)]
               (s1-serial lines)))
           (let [lines (vec (map (fn [_] "station-0;9.9") (range 500)))]
             (with-redefs [parse-tenths (fn [_] 0)]
               (reduce merge-stats {} (pmap fold-chunk (partition-all 64 lines)))))))))

(deftest s1-edge-inputs
  (testing "one row, no trailing newline, CRLF — through split-lines"
    (doseq [text ["a;1.0" "a;1.0\nb;2.0" "a;1.0\r\nb;2.0\r\n"]]
      (let [lines (str/split-lines text)
            serial (reduce merge-stats {}
                           (map (fn [chunk] (no-fuse (persistent! (reduce add-row (transient {}) (map parse-line chunk)))))
                                (partition-all 64 lines)))]
        (is (= serial
               (reduce merge-stats {} (pmap fold-chunk (partition-all 64 lines))))))))
  (testing "the empty text: split-lines answers [\"\"], and the row parser —
  which requires the name;dd.d shape — throws on the empty line in BOTH
  engines, the serial fold and the pmap fold alike. Stock Clojure semantics:
  parse-tenths of \"\" reaches (subs \"\" 0 nil), an NPE in Clojure proper
  (measured in bb). CORRECTED (Landing E): the banked row fed \"\" through
  the equality comparison, where the throw escaped the row and walled the
  file; the equality claim for \"\" is the both-throw claim."
    (let [caught (fn [thunk] (try (thunk) :no-throw (catch :default e :threw)))]
      (is (= :threw (caught #(reduce merge-stats {}
                                     (map (fn [chunk] (no-fuse (persistent! (reduce add-row (transient {}) (map parse-line chunk)))))
                                          (partition-all 64 (str/split-lines "")))))))
      (is (= :threw (caught #(reduce merge-stats {} (pmap fold-chunk (partition-all 64 (str/split-lines ""))))))))))

;; the 12.0 fixture: temperatures parsed as DOUBLES. An integral Double (12.0)
;; in a slice deopts the site (regrouping would change + rounding and min/max
;; order), every partial is discarded and the original form reruns — the
;; answer is the serial computation's, byte for byte (compared as printed).
(defn parse-line-d [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (double (parse-tenths (subs line (inc i))))]))

(defn add-row-d [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn fold-chunk-d [lines]
  (persistent! (reduce add-row-d (transient {}) (map parse-line-d lines))))

(deftest s1-integral-double-deopts
  (testing "the 12.0 fixture: a double-valued S1 twin answers byte-for-byte
  what the serial computation answers (the deopt rerun, not a regrouping)"
    (let [lines (vec (map (fn [i] (str "station-" (mod i 3) ";12.0")) (range 300)))
          serial (reduce merge-stats {}
                         (map (fn [chunk] (persistent! (reduce add-row-d (transient {}) (map parse-line-d chunk))))
                              (partition-all 64 lines)))]
      (is (= (pr-str serial)
             (pr-str (reduce merge-stats {} (pmap fold-chunk-d (partition-all 64 lines)))))))))

(deftest s2-hints-and-the-lattice
  (testing "S2: a ^{:combiner} reduce over a proven Long range takes the engine"
    (is (= 4950 (reduce ^{:combiner +} + 0 (range 100))))
    (is (= 5950 (reduce ^{:combiner +} + 1000 (range 100))))
    (is (= 2432902008176640000 (reduce ^{:combiner *} * 1 (range 1 21)))))
  (testing "the site really dispatched: a plain reduce spelling dispatches
  nothing, the classified one runs the engine — spawned + serial are the
  dispatch counters (a lone worker counts its unit as serial, so the sum is
  the worker-independent read; 100k rows so K leaves more than one slice)"
    (js/kr.par_reset)
    (reduce + 0 (range 100000))
    (is (= 0 (js/kr.par_spawned)))
    (is (= 0 (js/kr.par_serial)))
    (js/kr.par_reset)
    (is (= 4999950000 (reduce ^{:combiner +} + 0 (range 100000))))
    (is (pos? (+ (js/kr.par_spawned) (js/kr.par_serial)))))
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): a long sum wraps, the wasm
  ;; instruction's answer, and a wrapped sum is the same under any grouping (1 + MAX - 1 is MAX); under --long-overflow
  ;; throw the serial fold throws at 1 + MAX, and the regrouped fold must too. Before: :threw in every program
  (testing "the overflow pairs: regrouping must not change the answer, nor which overflow
  throws — both orders answer as the serial fold answers"
    (let [caught (fn [thunk] (try (thunk) (catch :default e :threw)))
          want (if (= :throw (vs.core/long-overflow-mode)) :threw 9223372036854775807)]
      (is (= want (caught #(reduce + 0 [1 9223372036854775807 -1]))))
      (is (= want (caught #(reduce ^{:combiner +} + 0 [1 9223372036854775807 -1]))))
      (is (= 9223372036854775807 (reduce ^{:combiner +} + 0 [-1 9223372036854775807 1])))))
  (testing "Double + is refused: the regrouped answer would differ, so the
  serial form runs and its rounding is the answer"
    (is (= ##Inf (reduce + 0.0 [1e308 1e308 -1e308])))
    (is (= ##Inf (reduce ^{:combiner +} + 0.0 [1e308 1e308 -1e308])))))

(deftest s3-threaded-reduce
  (testing "S3: the reduce at the end of a ->> chain takes the engine"
    (is (= 4950 (->> (range 100) (reduce ^{:combiner +} + 0))))
    (is (= 2500 (->> (range 100) (filter odd?) (reduce ^{:combiner +} + 0))))))

(deftest s4-associative-reducers
  (testing "S4: the known-associative set regroups legally"
    (is (= (vec (range 100)) (reduce conj [] (range 100))))
    (is (= 100 (reduce min 999999 (range 100 200))))
    (is (= 199 (reduce max -1 (range 100 200))))
    (is (= 4950 (reduce + 0 (range 100))))
    (is (= 3628800 (reduce * 1 (range 1 11))))))

(deftest early-stop-exclusion
  (testing "a take in the transducer: the serial value, with no exception —
  the element past the stop is never computed in any slice"
    (is (= 18 (transduce (comp (map #(quot 10 %)) (take 3)) + 0 [1 2 3 0 5]))))
  (testing "an rf that returns reduced at a classified spelling takes the
  serial arm"
    (is (= 3 (reduce (fn [a x] (if (= x 3) (reduced a) (+ a x))) 0 (range 10))))))

(deftest gg-per-chunk-parity
  (testing "=>> keeps its per-chunk shape on the engine (decision (d)): the
  documented VSv1 parity, under the engine as under VS_F6=0"
    (is (= [0 1 2 1024 1025 1026 2048 2049 2050]
           (=>> (range 3000) (take 3))))))

(deftest d41-direct-seed-rows
  (testing "W8 §6 D41: the fused seed for min/max comes from the emission-side table.
  Measured first on the base pair (2026-11-12): (min) and (max) at 0-arity THROW, so a
  direct (fold min coll) — min itself as combinef — is the reducers contract violation,
  not a D41 case; these rows go through the table the design fixes: fused transduce
  sites whose combiner is min/max, seeded by f6-combiner-form's 0-arity"
    (is (= 100 (transduce (map identity) min 999999 (range 100 200))))
    (is (= 199 (transduce (map identity) max -999999 (range 100 200))))))

(deftest par-two-arity-reduce-first-element
  "PAR's first-element site (analyzer.vs par-emit, THE FIRST-ELEMENT SITE): a two-arity reduce over fused steps seeds
  from its first element, on F1's sequential loop and on the engine alike. Before, par-emit bound f1-reduce2's marker
  as an ordinary seed and every one of these threw ClassCastException (Object to Number) on CP33's pair. Expected
  values are JVM Clojure 1.12.0's."
  (is (= 9 (reduce + (map inc [1 2 3]))))
  (is (= 500500 (reduce + (map inc (range 1000)))))
  (is (= 50005000 (reduce + (map inc (range 10000)))))
  (is (= 249500 (reduce + (filter even? (range 1000)))))
  (is (= 10000 (reduce max (map inc (range 10000)))))
  (is (= 500500 (reduce (fn [a x] (+ a x)) (map inc (range 1000)))))
  (is (= 105 (reduce (fn [a x] (if (> a 100) (reduced a) (+ a x))) (map inc (range 1000)))))
  (testing "one element: the element, F never called; none: (F)"
    (is (= 1 (reduce + (map inc [0]))))
    (is (= 0 (reduce + (map inc []))))
    (is (= [] (reduce (fn ([] []) ([a x] (conj a x))) (map inc []))))))
