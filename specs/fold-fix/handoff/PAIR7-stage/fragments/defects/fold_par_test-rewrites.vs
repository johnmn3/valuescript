;; fold_par_test-rewrites.vs — DEFECTS lane, item 1: staged replacements for the two
;; fold_par_test blocks fermi left red on pair 6 (61/6). Verdicts and evidence:
;; lanes/DEFECTS/STATUS.md item 1. These are drop-in replacements, not edits in place —
;; the coordinator splices them into vs/test/vs/fold_par_test.vs at pair-proof time.
;;
;; ── REPLACEMENT 1: the whole deftest s1-with-redefs-runs-the-original-form ──────────
;; The old rows asserted that a with-redefs executed at run time reaches callers
;; compiled before it. Measured on the stock pair and pairs 1, 2 and 6, walk on and
;; off (wr_probe.vs; fermi STATUS 06:29 / 10:46 / 12:45): it does not — a compiled
;; caller binds its callee's body directly, on every pair. The rows asserted
;; behaviour no pair has ever had. What the runtime DOES guarantee, and what the
;; splice barrier + C-9 machinery exists to keep, is: under any redefinition the
;; site answers exactly what the form as written answers under the same
;; redefinition. That is what these rows assert — the fold_site_test precedent
;; (fermi build 2: "compare the site with the form as written (no-fuse twins)",
;; pair 6 fold_site_test 30/30).

(deftest s1-with-redefs-matches-the-written-form
  (testing "with-redefs on each copied var: the site answers what the form as
  written (s1-serial) answers under the same redefinition — fused and written
  are one computation, whichever binding each spelling compiled to"
    (is (= (with-redefs [add-row (fn [acc _] acc)]
             (s1-serial s1-lines))
           (with-redefs [add-row (fn [acc _] acc)]
             (reduce merge-stats {} (pmap fold-chunk (partition-all 64 s1-lines))))))
    (is (= (with-redefs [fold-chunk (fn [_] {})]
             (s1-serial s1-lines))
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

;; ── REPLACEMENT 2: the dispatch testing block inside s2-hints-and-the-lattice ──────
;; Anchor (current file, replace this block whole):
;;   (testing "the site really dispatched: a plain reduce spelling spawns nothing,
;;   the classified one runs the engine (the dispatch counters are the structure;
;;   100k rows so K leaves more than one slice)"
;;     (js/kr.par_reset)
;;     (reduce + 0 (range 100000))
;;     (is (= 0 (js/kr.par_spawned)))
;;     (js/kr.par_reset)
;;     (is (= 4999950000 (reduce ^{:combiner +} + 0 (range 100000))))
;;     (is (pos? (js/kr.par_spawned))))
;;
;; The last row read spawned only. On one worker the engine counts a dispatch as
;; ONE SERIAL UNIT (core.vs: the par place is [spawned serial]; fermi pair 6:
;; 1 worker "serial 1", 4 workers "spawned 4"), and the test harness runs this
;; file on one thread — so the row failed on a harness property, not on the
;; dispatch. Dispatch is the guarantee; spawning is a function of worker count.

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
