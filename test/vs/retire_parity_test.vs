(ns retire-parity-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The retire's JS VALUE CONTRACT against its wasm twin (vs/src/vs/kernel/wasm/retire.vs) — the half of the parity
;; tests that reads the work's NEW instrumentation rows (vs/docs/reclaim/README.md §4):
;;   (js/kr.retire_collect old new)      the number of blocks a retire of old against new would release
;;                                       (retire_tree_collect, mode 1: NOTHING is freed — old stays readable)
;;   (js/kr.retire_epoch_current)        the epoch            (js/kr.retire_epoch_inc)      the epoch after an increment
;;   (js/kr.retire_begin_read)           pin: the pinned epoch (js/kr.retire_end_read e)    unpin
;;   (js/kr.retire_readers e)            readers pinned at e   (js/kr.retire_min_safe_epoch) the lowest pinned epoch,
;;   (js/kr.retire_set_last_swept e)     the sweep floor                                      or the current one
;; and, for the cross-check of the collect mode against the free mode, the existing receipt
;;   (js/kr.retire_diff_stats old new)   -> [emitted refused-frees candidates inconclusive overflow released]
;; The clauses the committed builder can read are in retire_parity_base_test.vs.
;;
;; SINCE THE ATOM-DOMAIN TALLY (2026-10-20) neither mode frees: the collect row answers 0 and the receipt reads
;; [0 0 n 0 0 0] — n, its CANDIDATES, the blocks the twin's two modes named; the tally frees a block when its last holder
;; lets go. A value is never a candidate (the owned-blob arm is deleted). And the run's epoch moves under every won write
;; and every advancing flush, and the ring exists before the first form (the boot pins and flushes). Rewritten
;; 2026-10-21 (atom-domain Unit F, rule 13): the counts read from the candidates, the top-level ring readings each taken
;; in one form (MEASURED on the Unit E builder: two consecutive defs read the epoch 20, then 21; the first form 24).
;;
;; THE EXPECTED NUMBERS are what the JS contract names for the same logical diff — vs/src/vs/eve/retire.js at
;; 2cb9afe75^ and vs/src/vs/eve/epoch.js at 2daa7e264^ — adjusted only where vs/docs/reclaim/js-parity.md records a
;; deliberate difference; each comment gives "JS n — twin m" and the doc row ([E8], [C2], ...). For maps and sets
;; "JS n" is the knc arm's count (it read the kernel layout, retire.js:634-838); for vectors and lists, which the knc
;; arm never walked, it is the eve arms' count for the same shape (retire.js:470-616), unless a mode is named.
;;
;; THE EPOCH TESTS COME FIRST, AND THEY READ BEFORE THEY ASSERT. A linked program's test driver writes atoms of its own: every
;; `is` is two won CASes on its result atoms (vs1_clojure_test.vs report-pass!), each a pinned committed write that advances the
;; epoch by one, retires and calls the sweep (which moves the sweep floor). So no epoch value survives an `is`: each deftest
;; below reads everything it needs into a `let` -- no `is` between its first epoch operation and its last -- and asserts
;; afterwards; the two tests that read the ring as the program found it run as top-level forms before the first `is`, each
;; sequence in ONE form (a def is a write: it moves the epoch). Every epoch assertion is relative to the epoch it reads, and
;; every test unpins what it pins.

(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
(defn table [n] (zipmap (range n) (map (fn [i] (* 10 i)) (range n))))
(defn kmap [ks] (zipmap ks (range 1 (inc (count ks)))))
(defn lst3 [] (list (inc 0) (inc 1) (inc 2)))
(def blob-size 12000)
(def base-text (apply str (repeat blob-size "x")))
(defn blob [i] (str base-text i))
(defn blob-of? [s i]
  (and (string? s)
       (= (+ blob-size (count (str i))) (count s))
       (= (str i) (subs s blob-size))))
(defn collect [old new] (js/kr.retire_collect old new))
;; the blocks the diff names (its candidates), nothing freed
(defn named [old new] (nth (js/kr.retire_diff_stats old new) 2))
(defn churn []
  (doall (map (fn [_] (vecof 32)) (range 40)))
  (doall (map (fn [i] (zipmap [i (+ i 1)] [i i])) (range 200)))
  (doall (map (fn [_] (zipmap (range 40) (range 40))) (range 20))))
;; an epoch nobody pins in this file: it is unpinned before the ring exists
(def stray (+ (js/kr.retire_epoch_current) 1000))

;; ── the ring as the program finds it, then a pin of the run's epoch, one increment, the unpin — each read in one form
(def ring0 (let [c (js/kr.retire_epoch_current)
                 mn (js/kr.retire_min_safe_epoch)
                 r (js/kr.retire_readers stray)
                 _ (js/kr.retire_end_read stray)
                 r2 (js/kr.retire_readers stray)
                 c2 (js/kr.retire_epoch_current)]
             {:c c :min mn :readers r :readers2 r2 :c2 c2}))
(def e11 (let [c (js/kr.retire_epoch_current)
               p (js/kr.retire_begin_read)
               _ (js/kr.retire_epoch_inc)
               mn (js/kr.retire_min_safe_epoch)
               _ (js/kr.retire_end_read p)
               r (js/kr.retire_readers p)
               cur (js/kr.retire_epoch_current)
               mn2 (js/kr.retire_min_safe_epoch)]
           {:c c :p p :min mn :readers r :cur cur :min2 mn2}))

;; ── the epoch ring ──────────────────────────────────────────────────────────────────────────────────────────────

;; [E9][E7][E6] no reader pinned: min-safe answers the current epoch (epoch.js:221-222), and an unpin of an epoch nobody
;; pinned changes nothing — JS a no-op before the ring (epoch.js:206-209); the twin's counter never goes below 0
;; (retire.vs rt_ring_dec). (Read at the top of the file, in one form.)
(deftest an-unpinned-ring
  (is (= (:c ring0) (:min ring0)))                    ;; JS current — twin current: SAME [E9]
  (is (= 0 (:readers ring0)))                         ;; [E7]
  (is (= 0 (:readers2 ring0)))                        ;; the stray unpin left no count [E6]
  (is (= (:c ring0) (:c2 ring0))))                    ;; JS no-op — twin no-op: SAME [E6]

;; [E11] (the work's fix — vs/docs/reclaim/js-parity.md §4 S-1): a reader pinned before an increment is seen — JS
;; (epoch.js:225) and the twin before the fix scanned from max(lastSwept, 1), so a reader at epoch 0 was missed. The run's
;; epoch is past 0 before its first form now (the boot's flushes), so the clause reads the law at the run's epoch.
(deftest a-reader-pinned-at-the-runs-epoch-is-seen
  (is (= (:c e11) (:p e11)))
  (is (= (:p e11) (:min e11)))
  (is (= 0 (:readers e11)))
  (is (= (:cur e11) (:min2 e11))))

;; [E3][E4][E5][E6][E7] the counter and one epoch's readers. JS incrementEpoch answers the NEW epoch
;; (epoch.js:143-146), beginRead the epoch it pinned after incrementing its slot (epoch.js:194-201), endRead
;; decrements it (epoch.js:206-209) — twin: retire.vs:1122-1123, 1141-1148, 1150-1155, 1157-1160.
(deftest pin-and-unpin
  (let [c0 (js/kr.retire_epoch_current)
        e1 (js/kr.retire_epoch_inc)
        cur1 (js/kr.retire_epoch_current)
        p (js/kr.retire_begin_read)                   ;; the ring exists since the epoch-0 pin
        r1 (js/kr.retire_readers p)
        _ (js/kr.retire_begin_read)
        r2 (js/kr.retire_readers p)                   ;; a second reader at the same epoch
        _ (js/kr.retire_end_read p)
        r3 (js/kr.retire_readers p)
        _ (js/kr.retire_end_read p)
        r4 (js/kr.retire_readers p)
        rs (js/kr.retire_readers stray)]
    (is (= (+ c0 1) e1))                              ;; JS c0+1 — twin c0+1: SAME [E3]
    (is (= e1 cur1))                                  ;; [E4]
    (is (= e1 p))                                     ;; JS the current epoch — twin the same: SAME [E5]
    (is (= 1 r1))                                     ;; [E7]
    (is (= 2 r2))
    (is (= 1 r3))                                     ;; [E6]
    (is (= 0 r4))
    (is (= 0 rs))))                                   ;; the unpin before the ring existed left no count [E6]

;; [E8] getMinSafeEpoch: the first epoch from max(lastSwept, 1) to the current one with a reader, else the current
;; epoch (epoch.js:219-232) — twin retire.vs:1166-1180, "eve getMinSafeEpoch verbatim".
(deftest min-safe-is-the-lowest-pinned-epoch
  (let [_ (js/kr.retire_epoch_inc)                    ;; every pin here is at an epoch >= 1
        e1 (js/kr.retire_begin_read)
        _ (js/kr.retire_epoch_inc)
        _ (js/kr.retire_epoch_inc)
        e2 (js/kr.retire_begin_read)
        _ (js/kr.retire_epoch_inc)
        m1 (js/kr.retire_min_safe_epoch)
        _ (js/kr.retire_end_read e1)
        m2 (js/kr.retire_min_safe_epoch)
        _ (js/kr.retire_end_read e2)
        cur (js/kr.retire_epoch_current)
        m3 (js/kr.retire_min_safe_epoch)]
    (is (= (+ e1 2) e2))
    (is (= e1 m1))                                    ;; JS e1 — twin e1: SAME [E8]
    (is (= e2 m2))                                    ;; JS e2 — twin e2: SAME
    (is (= cur m3))))                                 ;; no reader: the current epoch

;; [E10] the sweep floor: the min-safe scan starts at lastSwept (epoch.js:153-156, 224-225) — twin
;; retire.vs:1162-1164, 1171-1173.
(deftest the-sweep-floor
  (let [_ (js/kr.retire_epoch_inc)
        e (js/kr.retire_begin_read)
        _ (dotimes [_ 3] (js/kr.retire_epoch_inc))
        m1 (js/kr.retire_min_safe_epoch)
        _ (js/kr.retire_set_last_swept (+ e 1))
        cur (js/kr.retire_epoch_current)
        m2 (js/kr.retire_min_safe_epoch)
        _ (js/kr.retire_set_last_swept 0)
        m3 (js/kr.retire_min_safe_epoch)
        _ (js/kr.retire_end_read e)
        cur2 (js/kr.retire_epoch_current)
        m4 (js/kr.retire_min_safe_epoch)]
    (is (= e m1))
    (is (= cur m2))                                   ;; JS current — twin current: SAME [E10]
    (is (= e m3))                                     ;; a floor of 0 scans from 0 (the fix, [E11]); e is still the lowest pinned
    (is (= cur2 m4))))

;; [E1][E13] the ring geometry: 262,144 counters, slot = epoch mod 262,144 (constants.js:143, epoch.js:165-168) —
;; twin retire.vs:177-178, 1138-1139. An epoch a whole ring away reads (and unpins) the same counter.
(deftest the-ring-has-262144-slots
  (let [_ (js/kr.retire_epoch_inc)
        e (js/kr.retire_begin_read)
        r0 (js/kr.retire_readers e)
        r1 (js/kr.retire_readers (+ e 262144))        ;; JS 1 — twin 1: SAME [E1]
        r2 (js/kr.retire_readers (+ e 524288))
        r3 (js/kr.retire_readers (+ e 131072))
        r4 (js/kr.retire_readers (+ e 1))
        _ (js/kr.retire_end_read (+ e 262144))        ;; an alias unpins the same counter [E13]
        r5 (js/kr.retire_readers e)]
    (is (= 1 r0))
    (is (= 1 r1))
    (is (= 1 r2))
    (is (= 0 r3))
    (is (= 0 r4))
    (is (= 0 r5))))

;; [E13] a reader a whole ring behind: its counter is also the current epoch's. Scanned from 1, its own epoch comes
;; first; with the floor above it, the scan meets it at its alias — the current epoch. JS and twin alike (the same
;; geometry, the same scan).
(deftest a-reader-one-ring-behind
  (let [_ (js/kr.retire_epoch_inc)
        e (js/kr.retire_begin_read)
        _ (dotimes [_ 262144] (js/kr.retire_epoch_inc))
        c (js/kr.retire_epoch_current)
        r1 (js/kr.retire_readers c)
        m1 (js/kr.retire_min_safe_epoch)
        _ (js/kr.retire_set_last_swept (+ e 1))
        m2 (js/kr.retire_min_safe_epoch)
        _ (js/kr.retire_set_last_swept 0)
        _ (js/kr.retire_end_read e)
        m3 (js/kr.retire_min_safe_epoch)]
    (is (= (+ e 262144) c))
    (is (= 1 r1))
    (is (= e m1))                                     ;; JS e — twin e: SAME
    (is (= c m2))                                     ;; JS c — twin c: SAME [E13]
    (is (= c m3))))

;; ── the deferred-collect mode ───────────────────────────────────────────────────────────────────────────────────

;; [C1] collectRetireOffsets "Does NOT free — returns an array of offsets to free later" (retire.js:618-632) —
;; twin retire_tree_collect, mode 1. Since the tally the diff frees nothing in either mode; what it names is the
;; receipt's candidates.
(deftest collect-frees-nothing
  (let [m (kmap [:a :b :c]) m2 (assoc m :b 20)]
    (is (= 0 (collect m nil)))                        ;; the collect row: 0 since the tally
    (is (= 2 (named m nil)))                          ;; root + node — JS 5 (+ 3 boxes) — twin 2 [M1][O2]
    (is (= 2 (named m m2)))                           ;; JS 3 (+ the box of 2) — twin 2 [M2][O2]
    (is (= 2 (named m m2)))                           ;; the same again: nothing was freed
    (is (= 0 (named m m)))                            ;; JS 0 (retire.js:627-629) — twin 0: SAME [A1]
    (churn)
    (is (= {:a 1 :b 2 :c 3} m))
    (is (= {:a 1 :b 20 :c 3} m2)))
  (let [b (blob 1)]
    ;; JS collect 0, JS free mode 1 — twin 1 before the tally; a value is never a candidate now [O1][C2]
    (is (= 0 (named b nil)))
    (is (= 0 (named 5 nil)))                          ;; a cached box — JS collect 0 — twin 0: SAME [O1]
    (churn)
    (is (blob-of? b 1)))
  ;; root + 3 nodes: JS collect 0 for a KERNEL list, the root alone for an eve one; JS free mode 4 — twin 4 [L1][C2]
  (is (= 4 (named (lst3) nil))))

;; [C2] one walker for both modes: the twin's collect named what its free mode released (rt_run, mode 0 or 1). Since the
;; tally neither releases anything — both 0 — and the receipt's candidates are that count. Each pair is built twice: one
;; copy is collected, an identical copy diffed. JS: two walkers — the collect mode answered a vector's or a list's ROOT
;; alone (retire.js:815-819).
(defn collect-and-free [mk]
  (let [p1 (mk)
        c  (collect (nth p1 0) (nth p1 1))
        p2 (mk)
        s  (js/kr.retire_diff_stats (nth p2 0) (nth p2 1))]
    [c (nth s 0) (nth s 2)]))
(deftest collect-and-the-diff-name-the-same-and-free-nothing
  (is (= [0 0 2] (collect-and-free (fn [] (let [m (kmap [:a :b :c])] [m (assoc m :b 20)])))))   ;; JS 3 — twin 2 [M2]
  (is (= [0 0 3] (collect-and-free (fn [] (let [m (zipmap [0 31 1] [0 310 10])] [m (assoc m 31 :x)])))))   ;; JS 4 — twin 3 [M3]
  (is (= [0 0 2] (collect-and-free (fn [] (let [v (vecof 40)] [v (conj v 40)])))))      ;; JS 1 (root) — twin 2 [V2][C2]
  (is (= [0 0 3] (collect-and-free (fn [] (let [v (vecof 100)] [v (assoc v 5 :x)])))))  ;; JS 1 — twin 3 [V2][C2]
  (is (= [0 0 2] (collect-and-free (fn [] (let [v (vecof 96)] [v (conj v 96)])))))      ;; JS 1 — twin 2 [V3][C2]
  (is (= [0 0 1] (collect-and-free (fn [] (let [v (vecof 64)] [v (conj v 64)])))))      ;; JS 1 — twin 1: SAME [V3]
  (is (= [0 0 3] (collect-and-free (fn [] [(vecof 60) []]))))                            ;; JS 1 — twin 3 [V5][C2]
  (is (= [0 0 2] (collect-and-free (fn [] (let [m (zipmap [:k] [(blob 2)])] [m (assoc m :k 7)])))))   ;; JS 3 — twin 3 — now 2: never the blob [O2]
  (is (= [0 0 2] (collect-and-free (fn [] (let [m (kmap [:x])] [m (assoc m :prev m)])))))   ;; JS 2 — twin 0, both reached — now named [K3]
  (is (= [0 0 1] (collect-and-free (fn [] (let [l (lst3)] [l (conj l 0)])))))           ;; JS 1 — twin 0, inconclusive — now the root [L3]
  (is (= [0 0 6] (collect-and-free (fn [] [(vecof 100) nil])))))                         ;; JS 106 — twin 6 [V1][O2]

;; [M3] the path against the tree, read without freeing: a path copy names the root and the path, never a shared
;; subtree (retire.js:765-776 <-> retire.vs:495-511, 587), and a replace keeps the node count.
(deftest the-path-against-the-tree
  (let [m (zipmap [0 31 1] [0 310 10])]               ;; R, N (1 inline), C (0 and 31): see the base file
    (is (= 3 (named m nil)))                        ;; JS 6 (+ 3 boxes) — twin 3 [M1][O2]
    (is (= 2 (named m (assoc m 1 :x))))             ;; R + N, C shared — JS 3 — twin 2 [M3]
    (is (= 3 (named m (assoc m 31 :x))))            ;; R + N + C — JS 4 — twin 3 [M3]
    (is (= 3 (named m (assoc m 0 :x))))             ;; JS 4 — twin 3 [M3]
    (is (= 2 (named m (dissoc m 1))))               ;; JS 3 — twin 2 [M3]
    (is (= 3 (named m (dissoc m 0))))               ;; JS 4 — twin 3 [M3][M10]
    (is (= {0 0 31 310 1 10} m)))
  (let [m (table 300)
        w (named m nil)
        ok (fn [k] (let [m2 (assoc m k :x)
                         p  (named m m2)]
                     (and (<= 2 p)                    ;; at least the root and the root node
                          (< p w)                     ;; every shared subtree skipped
                          (= p (named m2 m))        ;; the path copy replaces the path one for one
                          (= w (named m2 nil)))))]  ;; so a replace keeps the node count
    (is (< 2 w))
    (is (every? ok (range 300)))
    (is (= w (named m nil)))                        ;; 1,200 reads later, nothing freed
    (is (every? (fn [i] (= (* 10 i) (get m i))) (range 300)))))
