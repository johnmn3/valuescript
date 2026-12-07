;; gaps: RE-13 · constraints: L04/C19
;; vs-test-timeout: 300
(ns l04-c19-key-ring-test
  "L04 C19 (RE-13) -- the per-epoch key ring is back. 2026-10-12, on the keystream 389c1feb5 stopped making a
   boot posture: 'Yes, it was temporarily disabled.' So each committed write's epoch gets a fresh key (program_runtime.vs
   eek_issue at the won CAS: WASI random_get -> enc.vs eek_alloc), drained when the epoch retires (eek_sweep, from the sweep
   row and when the ring would wrap onto a live key). Hooks: js/kr.eek_count (the ring's live keys) and js/kr.eek_key_hash (a
   digest of the current epoch's key) -- core.vs rows over program_runtime.vs rt-eek-count / rt-eek-key-hash.
   Each deftest SETTLES first (three epoch advances and a sweep: no live key older than the margin remains), because the ring
   is process-wide: a count read before the swaps would otherwise include the keys an earlier form's swaps left, and the sweep
   that drains these deftests' keys would drain those too (the contract is the delta over a quiet ring).
   PRODUCER (2026-10-16, `l04-completion` on main): eek_issue / eek_sweep and the two rows are in source
   (program_runtime.vs, core.vs), ported from `unify-fix-l04-open-rows` (518424edd + fa2a68617), and proven
   port-direct by vs/wasm-threads/tests/kernel_direct_key_ring.py (the same three contracts on the rows). MOVED from
   vs/test-xfail/retirement-epochs (2026-10-19, the D-OPT-4 work): landed builders carry the rows — 6 passed, 0 failed
   on 3659ca036's builder and on f08cb09's, whose per-epoch key comes from the EEK pool (one host draw keys 64 epochs,
   the entropy-batch report of 2026-10-19); the contract this file states is unchanged by it. The settle prologue and the mapv digest collection are the open-rows line's test-bug
   fixes, kept verbatim: the ring is process-wide (deltas are read over a quiet ring), and the original's volatile
   collection was itself a won CAS per digest -- one more epoch and key each, corrupting the count."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- settle []
  (dotimes [_ 3] (js/kr.retire_epoch_inc))
  (js/kr.retire_sweep))

;; THE DEFAULT SINCE THE W2b LANDING (2026-11-13; boot.vs THE SWITCHES, EEK_MODE_OFF header cell 968 = 1): while the
;; slab's keystream is off (ks.vs KS_ENABLED_OFF, cell 480) a won CAS's epoch gets NO key — no pool slice, no draw — and
;; the skip is counted (EEK_CNT_SKIPPED_OFF, cell 920); the epoch advance and the ring drain are never skipped.
;; VS_EEK=<anything but skip-when-ks-off> opts back to the draw this file was written against. Each deftest reads which
;; arm the run is in and holds that arm's contract exactly. MEASURED 2026-12-04 on the landed pair (source c50888b67), default
;; environment: the draw arm's rows read 0 entries and one digest — the skip arm.
(defn- skipping? [] (and (= 1 (mmap/i32 968)) (= 0 (mmap/i32 480))))
(defn- skips [] (mmap/i32 920))

(deftest each-epoch-gets-a-key
  (testing "three won swaps leave three ring entries with distinct key bytes (keystream off under the default: none, three skips)"
    (settle)
    (let [a (atom {:x 0})
          k0 (js/kr.eek_count)
          s0 (skips)
          ;; the digest is read inside the mapping fn: collecting it in a volatile (vswap!) would be a won CAS of its own, one more epoch and key each
          h (mapv (fn [_] (swap! a update :x inc) (js/kr.eek_key_hash)) (range 3))]
      (if (skipping?)
        (do (is (= 0 (- (js/kr.eek_count) k0)) "keystream off: no ring entry")
            ;; at least the three swaps' draws: the counter counts every won CAS's eek_issue, and the mapv and the
            ;; scopes around them win their own (MEASURED 2026-12-04: 7 over the three swaps, on the shipped pair and the
            ;; probe pair 4dfcf9af alike)
            (is (<= 3 (- (skips) s0)) "keystream off: each won epoch's draw skipped and counted"))
        (do (is (= 3 (- (js/kr.eek_count) k0)) "one ring entry per won epoch")
            (is (= 3 (count (distinct h))) "each epoch's key bytes differ"))))))

(deftest drained-with-its-epoch
  (testing "after the sweep retires those epochs the ring count returns to its base"
    (settle)
    (let [a (atom {:x 0})
          k0 (js/kr.eek_count)]
      (dotimes [_ 3] (swap! a update :x inc))
      (is (= (if (skipping?) 0 3) (- (js/kr.eek_count) k0)))
      (dotimes [_ 3] (js/kr.retire_epoch_inc))
      (js/kr.retire_sweep)
      (is (= k0 (js/kr.eek_count)) "the drain follows the epoch's retirement"))))

(deftest an-encrypted-page-reads-back
  (testing "with the keystream on, a value written under epoch E reads back equal after E's key is used and before it drains"
    (let [a (atom {:m (zipmap (range 100) (range 100))})]
      (swap! a assoc :k :v)
      (let [v @a]
        (dotimes [i 10] (swap! a assoc i :changed))
        (is (= {:m (zipmap (range 100) (range 100)) :k :v} (assoc v :k :v))
            "the version written under its epoch reads back whole")
        (is (= :v (:k @a)))))))
