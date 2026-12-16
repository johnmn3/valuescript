;; pscr_agg_test.vs — c-speed U2.2, L-AGG (F5a) + L-PSCR (F5p): the PSCR
;; aggregation fixtures, as vs/bench/runs-2026-11-05/cspeed/PLAN.md:782-806
;; lists them, carried whole; U2.2-CHANGES §1a rows F5a / F5p / OP68;
;; u2.2-plan/PLAN.md §1 L-AGG done-when + §8.2 F5-1..F5-6, Amendment 5.
;;
;; THE SITES SIT IN TOP-LEVEL DEFNS, not inside `is`: the walk does not
;; enter is / are / assert (canonical_form_test's rule, same walk).
;;
;; READINGS. The §A rows are BEHAVIOUR: a recognised site must answer its
;; generic form, fused or unfused, on any pair — the fused answer equalling
;; the generic answer is the assertion. The refusal rows assert PLAIN
;; semantics (the original form's answer, redefinition visible), which is
;; what a refusal means at program level; the verdict vocabulary itself
;; (:step-defn-missing, :dynamic-name, :twice-defined, …) is asserted at
;; the predicate level by the lane's session battery (L-AGG-STATUS,
;; lagg-probes/agg-probe2.vs + agg-probe3.vs: agg-recognise / agg-explain
;; over hand-built SPECs and defs). The tier a site took is read off
;; VS_F5_TRACE at compile time by the pair-2 gate (1 worker, serial
;; wasmtime), not from inside this file.
;;
;; The §B–§F rows are the cspeed fixture list. Rows that name the PSCR
;; port surface (vs.ThreadUnsafePscr/*, L-PSCR's F5p rows, surface as
;; published in L-AGG-STATUS) or a VS_STAB_VEC arm read only on the
;; assembled pair that carries the port — the same reading discipline as
;; fold_fusion_test's ARM-1 rows. The VS_STAB_VEC arm is an env variation:
;; the harness runs this file again with VS_STAB_VEC set, and the §B rows
;; must answer identically. The mesh run (4 workers × 50 tasks, tables
;; open) is F5p's own leg (U2.2-CHANGES §1a), not a row of this file.
(ns pscr-agg-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; ── the vanilla shapes (vs/bench/1brc/vanilla_1brc.vs), small data ─────────────
;; add-row's UPD is [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2))
;; (inc (nth s 3))], INI [t t t 1] — combiner bytes [0 1 2 1], spec0 16908544.
(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn row-of [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-long (subs line (+ i 1)))]))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map row-of lines))))

;; a site over ready [name t] pairs: the door fixtures' vehicle — t arrives
;; through a stage fn, so a non-long t meets the tier-1 helper's rt-long?
;; door and deopts, exactly as a parsed row would on the tier-2 path
(defn pair-id [r] r)
(defn fold-pairs [rows] (persistent! (reduce add-row (transient {}) (map pair-id rows))))
(defn generic-pairs [rows] (persistent! (reduce (fn [a r] (add-row a r)) (transient {}) rows)))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s2 0) (nth s1 0)) (+ (nth s1 1) (nth s2 1))
                                (max (nth s2 2) (nth s1 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(defn fold-chunks [lines]
  (reduce merge-stats {} (pmap fold-chunk (partition-all 2 lines))))

;; the generic answers, computed by the spellings themselves with the walk
;; unable to see a site (the step is passed as a value, not a name)
(defn generic-fold [lines]
  (persistent! (reduce (fn [a r] (add-row a r)) (transient {}) (map row-of lines))))
(defn generic-merge [lines]
  (reduce (fn [a c] (merge-stats a c)) {} (map fold-chunk (partition-all 2 lines))))

(def sample-lines ["oslo;5" "oslo;9" "oslo;-2" "bergen;3" "bergen;7" "troms;0"])

;; ── §A · recognition and refusal, as behaviour ─────────────────────────────────
(deftest p1-p2-recognised-answers
  (is (= {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]}
         (fold-chunk sample-lines)) "the P1 site answers the vanilla fold")
  (is (= (generic-fold sample-lines) (fold-chunk sample-lines))
      "fused or not, the P1 answer is the generic answer")
  (is (= (generic-merge sample-lines) (fold-chunks sample-lines))
      "the P2 site (reduce over pmap fold-chunk) answers the generic merge")
  (is (= {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]}
         (fold-chunks sample-lines))))

(deftest with-redefs-runs-the-original-form
  ;; C-9: the site-entry check compares the step var's root with the value
  ;; captured at compile time; a redefinition mismatches and the ORIGINAL
  ;; form runs — observable because the redefined step's answer differs.
  (let [orig (fold-chunk sample-lines)]
    (is (= {"oslo" [1 1 1 1]} (with-redefs [add-row (fn [acc [name t]] (assoc! acc name [1 1 1 1]))]
                                (fold-chunk ["oslo;5"])))
        "under with-redefs the site runs the original reduce with the new root")
    (is (= orig (fold-chunk sample-lines)) "and the captured root is untouched after")))

;; a ^:dynamic step is refused at recognition: the site is never lowered,
;; so a redefinition is simply visible (no capture exists to mismatch)
(defn ^:dynamic dyn-step [acc [name t]] (assoc! acc name [t t t 1]))
(defn dyn-fold [lines] (persistent! (reduce dyn-step (transient {}) (map row-of lines))))
(deftest dynamic-step-refused
  (is (= {"oslo" [5 5 5 1]} (dyn-fold ["oslo;5"])))
  (is (= {"oslo" [9 9 9 9]} (with-redefs [dyn-step (fn [acc [name t]] (assoc! acc name [9 9 9 9]))]
                              (dyn-fold ["oslo;5"])))
      "a ^:dynamic step's site stays the original form: the redefinition just applies"))

;; a twice-defined step is refused: the second definition is the meaning
(defn twice-step [acc [name t]] (assoc! acc name [t t t 1]))
(defn twice-step [acc [name t]] (assoc! acc name [7 7 7 7]))
(defn twice-fold [lines] (persistent! (reduce twice-step (transient {}) (map row-of lines))))
(deftest twice-defined-step-refused
  (is (= {"oslo" [7 7 7 7]} (twice-fold ["oslo;5"]))
      "the site was not lowered against the first body: the second definition answers"))

;; a step defined only AFTER the site (declared ahead) is not guessed at:
;; the windowed compile cannot find the step's defn at the site and the
;; original form runs (predicate-level refusal: :step-defn-missing)
(declare later-step)
(defn early-fold [lines] (persistent! (reduce later-step (transient {}) (map row-of lines))))
(defn later-step [acc [name t]] (assoc! acc name [t t t 1]))
(deftest missing-step-defn-not-guessed
  (is (= {"oslo" [5 5 5 1]} (early-fold ["oslo;5"]))
      "forward-declared step: plain reduce semantics, no lowering against an unseen body"))

;; ── §B · promotion equality (cspeed list) ──────────────────────────────────────
(defn lines-of [n]
  (map (fn [i] (str "k" (mod i 977) ";" (mod (* i 31) 89))) (range n)))
;; the generic answer folds with the transient spelling of the same step —
;; the promoted table must equal it exactly, hash included.
(deftest promotion-equality
  (doseq [n [0 1 7 8 9 413 10000]]
    (let [promoted (fold-chunk (lines-of n))
          generic (generic-fold (lines-of n))]
      (is (= generic promoted) (str "promotion = generic at n=" n))
      (is (= (hash generic) (hash promoted)) (str "equal hash at n=" n))))
  (testing "keys that lead with : or bytes 3-7"
    (let [lines [";3" ":lead;4" "\u0003x;5" "\u0007y;6"]]
      (is (= (generic-fold lines) (fold-chunk lines)))))
  (testing "8-key insertion order, a forced duplicate, and a 9th key (array-map order replay)"
    (let [lines ["a;1" "b;2" "c;3" "d;4" "e;5" "f;6" "g;7" "h;8" "a;9" "i;10"]
          promoted (fold-chunk lines)
          generic (generic-fold lines)]
      (is (= generic promoted))
      (is (= (keys generic) (keys promoted)) "the promoted order replays the insertion order")))
  ;; hm_check_canonical = 0 is the kernel-level statement of this section:
  ;; promotion is canonical — the same entries promoted in any order are
  ;; the same map. Wired to the port's check by name at collation
  ;; (L-PSCR publishes it); the fold-level observable is asserted here.
  (testing "promotion is order-independent"
    (let [a (fold-chunk (lines-of 413))
          b (fold-chunk (reverse (lines-of 413)))]
      (is (= a b)) (is (= (hash a) (hash b))))))

;; ── §C · deopt and key fixtures (cspeed list) ──────────────────────────────────
(deftest deopt-and-keys
  (testing "an integral Double 12.0 takes the generic path (the rt-long? door)"
    (is (= {"oslo" [12.0 12.0 12.0 1]} (fold-pairs [["oslo" 12.0]])))
    (is (= (generic-pairs [["oslo" 12.0]]) (fold-pairs [["oslo" 12.0]]))))
  (testing "a BigInt value takes the generic path"
    (is (= {"oslo" [12N 12N 12N 1]} (fold-pairs [["oslo" 12N]]))))
  (testing "keyword and rope keys deopt identically (answer = generic)"
    (let [rows [[:kw 5] ["rope" 3] [:kw 9]]]
      (is (= {:kw [5 14 9 2] "rope" [3 3 3 1]} (fold-pairs rows)))
      (is (= (generic-pairs rows) (fold-pairs rows)))))
  (testing "keys of 8191, 8192 (plain and escaped lead) and 8193 bytes"
    (doseq [n [8191 8192 8193]]
      (let [k (apply str (repeat n "x"))
            lines [(str k ";5") (str k ";7")]]
        (is (= (generic-fold lines) (fold-chunk lines)) (str "key length " n))))
    (let [k (str "\u0001" (apply str (repeat 8191 "x")))
          lines [(str k ";5")]]
      (is (= (generic-fold lines) (fold-chunk lines)) "8192 with an escaped lead byte")))
  (testing "cap reached: the fold past the table's cap deopts and still answers"
    (let [lines (map (fn [i] (str "cap" i ";1")) (range 5000))]
      (is (= (generic-fold lines) (fold-chunk lines)))))
  (testing "a dissoc! branch in the merge step is not a recognised shape: generic semantics"
    (let [merge-dissoc (fn [m1 m2]
                         (reduce-kv (fn [m name s2] (if (= s2 :gone) (dissoc m name) (assoc m name s2)))
                                    m1 m2))]
      (is (= {"a" [1 1 1 1]} (merge-dissoc {"a" [1 1 1 1] "b" [2 2 2 2]} {"b" :gone})))))
  (testing "a result without persistent!, then 100 assoc!, a flush and ="
    (let [t (reduce add-row (transient {}) (map row-of sample-lines))
          m (persistent! t)
          m2 (reduce (fn [mm i] (assoc mm (str "x" i) [i i i 1])) m (range 100))]
      (is (= 103 (count m2)))
      (is (= (get m2 "oslo") [-2 12 9 3]))))
  (testing "deopt after 413 keys, then 100 generic assoc! on the promoted nodes, flush, ="
    ;; the rows as PAIRS (fold-pairs / generic-pairs): the 414th row is the pair ["oslo" 12.0], which row-of cannot read —
    ;; written over (concat (lines-of 413) [["oslo" 12.0]]) with fold-chunk, row-of met that vector and
    ;; (str/index-of ["oslo" 12.0] ";") threw ClassCastException "cannot cast object", as Clojure's .indexOf of a
    ;; non-CharSequence does — the wall of this file on CP17 (C11, 2026-11-23: form-boundary bisection, then the row alone)
    (let [lines (concat (map row-of (lines-of 413)) [["oslo" 12.0]])
          promoted (fold-pairs lines)
          generic (generic-pairs lines)
          touched (reduce (fn [mm i] (assoc mm (str "k" i) [0 0 0 0])) promoted (range 100))
          gtouched (reduce (fn [mm i] (assoc mm (str "k" i) [0 0 0 0])) generic (range 100))]
      (is (= generic promoted) "the mid-fold deopt promotes what the table holds")
      (is (= gtouched touched) "and the promoted nodes take generic assoc! afterwards"))))

;; the equal-(h32, length) collision, kept separate — constructed through
;; the port surface, where the hash is an operand (reads on the assembled
;; pair): two different keys under one forged hash stay two entries.

;; ── §D · store order (cspeed list) ─────────────────────────────────────────────
;; a permuted-operand UPD: every operand is computed into a local before
;; the first store, so reading (nth s 0) after writing field 0 cannot
;; corrupt field 1's operand
(defn perm-step [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(nth s 1) (nth s 0) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
(defn perm-fold [lines] (persistent! (reduce perm-step (transient {}) (map row-of lines))))
(deftest permuted-operand-upd
  ;; the answer Clojure gives: oslo 5 → [5 5 5 1]; 9 → [5 5 9 2] (fields 0 and 1 swap, both 5); -2 → [5 5 9 3]. The row
  ;; before (C11, 2026-11-23) expected {"oslo" [12 -2 9 3]} — a min/sum answer, and one key of three — where the fold
  ;; answered exactly this map, as the generic spelling does
  (is (= {"oslo" [5 5 9 3] "bergen" [3 3 7 2] "troms" [0 0 0 1]} (perm-fold sample-lines))
      "fields swap cleanly: operands were all read before any store")
  (is (= (persistent! (reduce (fn [a r] (perm-step a r)) (transient {}) (map row-of sample-lines)))
         (perm-fold sample-lines))
      "the fused fold answers the generic spelling's map"))

;; an overflowing operand: the site answers as the generic step does. Type-system unit N (John's ruling, 2026-12-11;
;; docs/type-system/UN-one-number-system.md §2.1 D1): a long `+` wraps, so the row lands with the wrapped sum; under
;; --long-overflow throw the + throws "long overflow", the fold's frame is closed by the finally and the row never
;; lands. Either way a later fold is unaffected. Before: ArithmeticException in every program
(defn- ovf-fold []
  (try (fold-chunk ["oslo;9223372036854775807" "oslo;1"]) (catch ArithmeticException e (ex-message e))))
(defn- ovf-want []
  (if (= :throw (vs.core/long-overflow-mode)) "long overflow" {"oslo" [1 -9223372036854775808 9223372036854775807 2]}))
(deftest overflow-inside-try
  (is (= (ovf-want) (ovf-fold)) "+ overflows exactly as the generic step does")
  (is (= {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]}
         (fold-chunk sample-lines))
      "after the throw the next fold runs clean (the frame was closed)"))

;; ── §E · hashing (cspeed list) ─────────────────────────────────────────────────
(deftest hashing-rows
  (testing "the same key with t alternating 5 and 3e9: unboxed and boxed bodies hash alike"
    (let [a (fold-chunk ["oslo;5" "oslo;3000000000"])
          b (persistent! (reduce add-row (transient {}) [["oslo" 5] ["oslo" 3000000000]]))]
      (is (= a b)) (is (= (hash a) (hash b)))))
  (testing "a key length that is a multiple of 8 at a block's end"
    (doseq [n [8 16 24 4096]]
      (let [k (apply str (repeat n "y"))
            lines [(str k ";1") (str k ";2")]]
        (is (= (generic-fold lines) (fold-chunk lines)) (str "key length " n))))))

;; ── §F · lifetime and frames (cspeed list) ─────────────────────────────────────
(deftest lifetime-and-frames
  (testing "grow, close and reopen 100 times, answers stable (flat region count is the harness's read)"
    (dotimes [i 100]
      (is (= {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]}
             (fold-chunk sample-lines)))))
  (testing "the VS_STAB_VEC arm at n = 10000 with values above 4095 (env arm; §B carries the equality)"
    (let [lines (map (fn [i] (str "big" (mod i 977) ";" (+ 4096 (mod i 5000)))) (range 10000))]
      (is (= (generic-fold lines) (fold-chunk lines))))))

;; an out-of-order close traps (frames are LIFO, C-8) — port surface,
;; reads on the assembled pair. PSCRFIX2, measured on pair 6 (probe D):
;; the trap is pscr_frameof's HARD wasm trap (program_runtime.vs, the
;; pscr_close row: "the FRAME check every row runs: the handle must name
;; the live frame" — a non-live handle executes `unreachable`), not a
;; catchable exception. It aborts the program, so no in-process
;; assertion can observe it: an (is (thrown? Exception (close! t1)))
;; here kills the test process at the assertion — the same dead stop
;; the old surface produced at its open!. The trap itself is pinned at
;; program level by probe D (open! x2 answer distinct non-zero handles;
;; close! of the outer tab inside a try traps `unreachable`).
;; Asserted in process here: the handles are real and distinct, and
;; LIFO-order closes restore the frame state (a fresh frame claims).
(deftest out-of-order-close-traps
  (let [t1 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)
        t2 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)]
    (is (not= 0 t1) "the outer frame claims")
    (is (not= 0 t2) "the inner frame claims")
    (is (not= t1 t2) "the two frames are distinct")
    (vs.ThreadUnsafePscr/close! t2)
    (vs.ThreadUnsafePscr/close! t1)
    (let [t3 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)]
      (is (not= 0 t3) "after LIFO-order closes a fresh frame claims")
      (vs.ThreadUnsafePscr/close! t3))))

;; ── §G · cross-tier fixture (Amendment 5) ──────────────────────────────────────
;; one recognised site, two arrivals of t: as a bare long off a stage fn
;; (the tier-2-eligible shape) and boxed, out of a generic vector (the
;; tier-1 door). The answers are one answer; which tier ran is the
;; VS_F5_TRACE read at the pair-2 gate.
(defn boxed-rows [lines] (mapv (fn [l] (let [r (row-of l)] [(nth r 0) (nth r 1)])) lines))
(defn fold-boxed [lines]
  (persistent! (reduce add-row (transient {}) (boxed-rows lines))))
(deftest cross-tier-one-answer
  (is (= (fold-chunk sample-lines) (fold-boxed sample-lines))
      "the same site over boxed arrivals answers the unboxed fold")
  (is (= {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]}
         (fold-boxed sample-lines))))

;; ── §H · Landing C seams (W5 §2.5.4) ────────────────────────────────────────
;; fold-chunk's site is the tier-2-eligible shape (§G): when the tier door
;; opens these rows execute against the tier-2 machine as well as the
;; tier-1 helper, and the answers are one answer, read as §A reads them.
(deftest escape-lead-key-answers-generically
  ;; a ':'-led key is in the port's escape set: the tier-2 probe refuses
  ;; it up front (deopt) and the generic path answers — fused or not, one
  ;; answer, and the entry is keyed by its canonical bytes either way
  (let [lines [":oslo;5" ":oslo;9" ":bergen;3"]]
    (is (= (generic-fold lines) (fold-chunk lines)))
    (is (= {":oslo" [5 14 9 2] ":bergen" [3 3 3 1]} (fold-chunk lines))))
  ;; a byte-3-led key (also the escape set) likewise
  (let [lines ["\u0003oslo;5" "\u0003oslo;7"]]
    (is (= (generic-fold lines) (fold-chunk lines)))))

(deftest tier2-overflow-leaves-no-partial-entry
  ;; the tier-2 machine binds every field's new value into a local before
  ;; any store (locals before stores): a checked-+ overflow throws out of
  ;; the bindings with no store done. The throw aborts the fold and the
  ;; frame closes; these rows pin that no half-updated entry leaks into
  ;; the next fold over the same keys, on either tier.
  (is (= (ovf-want) (ovf-fold)) "+ overflows exactly as the generic step does, at the tier-2-shaped site too")
  (is (= {"oslo" [5 5 5 1]} (fold-chunk ["oslo;5"]))
      "the next fold over the same key starts from no entry, not a half-updated one")
  (is (= {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]}
         (fold-chunk sample-lines))
      "and the sample fold is intact after the throw"))
