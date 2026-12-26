(ns scope-per-form-test
  "L24 — THE SCOPE PER FORM: R1 a scope opens and tosses per form,
   with elision for proven allocate-nothing forms; R2 the return survives the toss; R3 a value stored into a holder that
   outlives the form survives; R4 a throw unwinding through nested scopes leaks nothing and traps nothing. Every row reads
   the kernel through vs.core's rt-* rows (rt-memory-pages, the allocation counters, rt-kstat-block-free); the kernel-direct
   twins are vs/wasm-threads/tests/kernel_scope_spike.py."
  (:require [clojure.test :refer [deftest testing is]]))

(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
;; the same map with every version made: a map no other code can see is written in place (core.vs THE LINEAR ACCUMULATOR,
;; 2026-11-24), so `build` leaves few intermediates to free. MEASURED (2026-12-25, pair 7e9b17a4afec7c58): `build` of 2,000
;; entries makes 2,715 blocks, this one 9,163. Each write is a call of a fn read from an atom, which no compiler sees through
(def step (atom (fn [m i] (assoc m i (* i 10)))))
(defn build-versions [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (@step m i)) m)))
(defn churn [] (loop [i 0 acc 0] (if (< i 50) (recur (inc i) (+ acc (count (build 200)))) acc)))
(defn sums [s]
  (loop [i 0 a 0 f 0]
    (if (< i 16) (recur (inc i) (+ a (vs.core/rt-kstat-at s i)) (+ f (vs.core/rt-kstat-at s (+ 16 i)))) [a f])))
;; the counters' left-over by class over f's run: words 0..15 allocs by class, 16..31 frees; [[class allocs-minus-frees] …] for the
;; classes with blocks left (a class freed more than it allocated in the window — a flush of an earlier block — is no left-over)
(defn left-by-class [s]
  (loop [i 0 acc []]
    (if (< i 16)
      (recur (inc i) (let [a (vs.core/rt-kstat-at s i) f (vs.core/rt-kstat-at s (+ 16 i))] (if (> a f) (conj acc [i (- a f)]) acc)))
      acc)))
;; the allocation counters (allocs, frees) over f's run
(defn tracked [f]
  (vs.core/rt-alloc-track-start)
  (f)
  (let [s (vs.core/rt-alloc-track-stop) r (sums s)]
    (vs.core/rt-kstat-free s)
    r))
;; the same window's left-over by class — the harness's own blocks (the counters block, the let that reads them opening
;; its scope inside the window) are the baseline `(tracked-left (fn [] 1))` every row compares against
(defn tracked-left [f]
  (vs.core/rt-alloc-track-start)
  (f)
  (let [s (vs.core/rt-alloc-track-stop) r (left-by-class s)]
    (vs.core/rt-kstat-free s)
    r))

;; ── R1 ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
(deftest r1a-pages-flat-across-100-allocating-calls-in-one-form
  (testing "100 calls, each a let building a 2,000-entry map and answering its count, inside ONE form: pages flat from the third call (a toss's frees reach the free lists once below the minimum pinned epoch - 2, memory-model.md: the first two calls after one each grow by its working set, MEASURED +32 pages on the cut #4 pair; from then on every call reuses)"
    (let [c1 (count (build 2000))
          p1 (vs.core/rt-memory-pages)
          ps (loop [i 0 v []] (if (< i 100) (recur (inc i) (let [c (count (build 2000))] (if (= c 2000) (conj v (vs.core/rt-memory-pages)) v))) v))
          p3 (nth ps 2)
          pn (nth ps 99)]
      (is (= 2000 c1))
      (is (= 100 (count ps)))
      (is (= p3 pn) (str "pages after call 1 " p1 ", 2 " (nth ps 0) ", 3 " (nth ps 1) ", 4 " p3 ", 101 " pn))
      (is (<= (- p3 p1) 64) (str "the two-call lag grew " (- p3 p1) " pages (one working set a call)")))))

(deftest r1b-i1-per-form-inside-a-running-form
  (testing "I-1 inside a nested let of a form that keeps running: the intermediates of a 2,000-entry build are freed before the form ends — the window's left-over by class equals the empty fn's (the harness's own blocks), 0 of the build's"
    (let [warm (tracked (fn [] (count (build-versions 2000))))
          base (tracked-left (fn [] 1))
          r (tracked (fn [] (count (build-versions 2000))))
          l (tracked-left (fn [] (count (build-versions 2000))))]
      ;; four blocks a write (4.6 measured). The bound was 30,000 over `build`, fifteen a write
      (is (> (nth r 0) 8000) (str "allocated " (nth r 0)))
      (is (= base l) (str "left by class " l " vs the empty fn's " base)))))

(deftest r1c-loop-of-10000-fresh-vectors-flat
  (testing "a loop of 10,000 iterations each binding a fresh vector: pages flat"
    (let [p0 (vs.core/rt-memory-pages)
          s (loop [i 0 acc 0] (if (< i 10000) (recur (inc i) (let [v [i (inc i) (+ i 2)]] (+ acc (count v)))) acc))
          p1 (vs.core/rt-memory-pages)]
      (is (= 30000 s))
      (is (<= (- p1 p0) 1) (str "pages before " p0 " after " p1)))))

(deftest r1d-elided-form-allocates-nothing
  (testing "a let of scalars over pure arithmetic around the recur, 1,000 times in a loop of scalars (a let AS a recur feed types host — w5-loop-mts reads a let feed by w5-value-mt — and so opens a scope; the ledger names it): no scope opens (a scope is blocks: its atom, its keep block, its log), no allocation at all beyond the harness's own — the window's allocation count equals the empty fn's"
    (let [base (tracked (fn [] 1))
          r (tracked (fn [] (loop [i 0 s 0] (if (< i 1000) (let [a (* i 2) b (+ a 1)] (recur (inc i) (+ s (- b a)))) s))))]
      (is (= 1000 (loop [i 0 s 0] (if (< i 1000) (let [a (* i 2) b (+ a 1)] (recur (inc i) (+ s (- b a)))) s))))
      (is (= (nth base 0) (nth r 0)) (str "allocated " (nth r 0) " (the empty fn's window: " (nth base 0) ") freed " (nth r 1))))))

;; ── R2 ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn mk-nested [] (let [inner (let [m (build 300)] (assoc m :k (build 50)))] inner))
(defn mk-closure [] (let [x (build 100) y "str"] (fn [k] [(get x k) y])))
(defn mk-str [] (let [a "hello" b (str a " " "world")] b))
(defn mk-box [] (let [a 40 b (+ a 2)] (* b 1000000)))
(defn mk-vec-of-maps [] (loop [i 0 acc []] (if (< i 5) (recur (inc i) (let [m (build (+ 20 i))] (conj acc m))) acc)))

(deftest r2-the-return-survives-the-toss
  (testing "values returned out of nested scopes, then churn: each equals its expected value"
    (let [v (mk-nested) f (mk-closure) s (mk-str) b (mk-box) vm (mk-vec-of-maps)
          c (churn)]
      (is (= 2990 (get v 299)))
      (is (= 490 (get (get v :k) 49)))
      (is (= [50 "str"] (f 5)))
      (is (= "hello world" s))
      (is (= 42000000 b))
      (is (= [20 21 22 23 24] (mapv count vm)))
      (is (= 230 (get (nth vm 4) 23)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v))) "the returned map's root is a live block")
      (is (= 10000 c)))))

;; ── R3 ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
(def a3 (atom nil))
(let [m (build 70)] (def d3 m))
(deftest r3-a-holder-keeps-across-the-nested-toss
  (testing "stored from a nested let into an enclosing loop local, a def, an atom, with-meta: whole after the toss and churn"
    (let [acc (loop [i 0 acc []] (if (< i 10) (recur (inc i) (let [m (build 100)] (conj acc m))) acc))
          _ (let [m (build 200)] (reset! a3 m))
          mm (let [m (build 60)] (with-meta [1 2] {:m m}))
          c (churn)]
      (is (= 10 (count acc)))
      (is (every? (fn [m] (= 990 (get m 99))) acc))
      (is (= 1990 (get @a3 199)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr @a3))))
      (is (= 690 (get d3 69)))
      (is (= 590 (get (:m (meta mm)) 59)))
      (is (= 10000 c)))))

;; ── R4 ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn deep [d k]
  (let [m (build 50)]
    (if (= d 0)
      (throw (ex-info "x" {:m m}))
      (let [r (try (deep (dec d) k)
                   (catch Exception e
                     (if (= d k) (get (:m (ex-data e)) 49) (throw e))))]
        (if (= d k) (+ r (count m)) r)))))

(deftest r4-a-throw-through-nested-scopes
  (testing "a throw from depth 0 caught at depth 1..8, the thrown value read whole in the catch; 50 repetitions: pages flat, no trap"
    (let [one (fn [] (loop [k 1 acc []] (if (<= k 8) (recur (inc k) (conj acc (deep 8 k))) acc)))
          rs (one)
          p0 (vs.core/rt-memory-pages)
          n (loop [i 0 n 0] (if (< i 50) (recur (inc i) (+ n (count (one)))) n))
          p1 (vs.core/rt-memory-pages)]
      (is (= [540 540 540 540 540 540 540 540] rs))
      (is (= 400 n))
      (is (<= (- p1 p0) 2) (str "pages before " p0 " after " p1)))))

;; ── D7-32 — the lazy keep (a scope's first value kept INLINE in the frame) ─────────────────────────────────────
;; The scope's first distinct keep stores the value in the frame itself (no class-5 keep block); a SECOND distinct
;; value promotes to one block. D9-3 (2026-11-02): the first version of these rows counted EVERY class-5 allocation
;; in the window — 31-33 per throw with no keep at all (the throw path's own maps and vectors, MEASURED on both
;; pairs) — and its n "distinct keeps" were made inside a loop's carry scope, which takes a keep block on every
;; kernel (tally.vs tally_keep_set → tl_scope_keepblk). So the rows below read what .vs can isolate:
;;   - d7a: an atom DEREF keeps the value it hands out in its own scope (program_runtime.vs kderef: "kept by the
;;     scope it is handed out in"), one keep per scope. The marginal class-5 cost of one more deref of a distinct
;;     atom is then the deref's own staging block (allocated and freed) and NO keep block. MEASURED over 1,000
;;     iterations, k = 1 and 3 derefs: the lazy-keep pair 8154893525939fc0 reads 1 per deref (with and without a
;;     throw); the pair before it (ee761ffad561d490, no inline keep) reads 2.
;;   - promotion at a second distinct value (one keep block for 2 and for 3 values) cannot be built from .vs — two
;;     derefs in one let keep in two scopes (MEASURED: deref of one atom twice costs what two atoms cost) — so it
;;     is pinned kernel-direct: vs/wasm-threads/tests/kernel_scope_spike.py KS11 (class-5 allocs 0 0 1 1 for one
;;     keep, the same value twice, two and three distinct; the pre-lazy kernel reads 1 1 1 1).
(def ^:private ka1 (atom [1 2]))
(def ^:private ka2 (atom [3 4]))
(def ^:private ka3 (atom [5 6]))
(defn- deref-1 [] (let [x @ka1] (count x)))
(defn- deref-3 [] (let [x @ka1 y @ka2 z @ka3] (+ (count x) (count y) (count z))))
(def ^:private kex (ex-info "kept" {}))
(defn- across-throw [f] (fn [] (try (f) (throw kex) (catch Exception e nil))))
;; class-5 allocations over 1,000 calls of f
(defn- c5-over-1000 [f]
  (let [s  (vs.core/rt-alloc-track-start)
        _  (dotimes [_ 1000] (f))
        s2 (vs.core/rt-alloc-track-stop)
        a  (vs.core/rt-kstat-at s2 5)]
    (vs.core/rt-kstat-free s2)
    a))

;; a 1,000-iteration difference as a per-iteration count, rounded
(defn- per-iteration [d] (quot (+ d 500) 1000))

(deftest d7a-one-inline-keep-per-scope-allocates-no-keep-block
  (testing "each deref keeps ONE value in its own scope: the marginal class-5 cost of two more derefs of distinct atoms
            is the derefs' own staging blocks — 2 per iteration, 2,000 over 1,000 — and no keep block (the pair before
            the lazy keep reads 4,000); the same across an exception, and the values read whole. Read per iteration,
            rounded: a one-time block in one window (MEASURED: 1,999 once across the throw) is not a per-iteration cost"
    (let [_  (dotimes [_ 2] (c5-over-1000 deref-3) (c5-over-1000 (across-throw deref-1)) (c5-over-1000 (across-throw deref-3)))
          n1 (c5-over-1000 deref-1)
          n3 (c5-over-1000 deref-3)
          t1 (c5-over-1000 (across-throw deref-1))
          t3 (c5-over-1000 (across-throw deref-3))]
      ;; 2026-12-03 (coordinator): the deref's staging block is gone too — MEASURED 0 per iteration on the levers-3 pair
      ;; 63aa10fb255a6be2, with and without the throw. The claim is NO KEEP BLOCK (the pre-lazy pair reads 4): at most the
      ;; two staging blocks, never the keep block.
      (is (= 6 (deref-3)))
      (is (<= (per-iteration (- n3 n1)) 2) (str "two more derefs, no throw: class-5 " n1 " -> " n3))
      (is (<= (per-iteration (- t3 t1)) 2) (str "two more derefs, across a throw: class-5 " t1 " -> " t3)))))

;; D7-34 (the language's own test for the leak Act 6's KS10 kernel row covers): with the lazy keep the
;; scope frame is 20 B and its inline slot sits at +16; tl_scope_mat that advanced the frame-stack pointer
;; by 16 made the NEXT scope's frame start ON the outer scope's inline slot — the nested push overwrote the
;; kept value, the nested toss cleared the word, and the outer toss then dropped 0: the outer inline-kept
;; value leaked on every nesting. Fixed at ba8965ac54 (:1875 publishes f+20). This row: an outer scope
;; keeps v1, a nested scope keeps a DIFFERENT value v2, both close, over 1,000 repetitions. THE LEAK READ is
;; the window's left-over by class through ONE helper, 1,000 repetitions against 0: a leaked v1 is a class-5
;; map never freed, so the left-over would grow by 1,000; without a leak the two are equal. (D9-3: the first
;; version compared an inline let window with tracked-left's fn window — two harness shapes whose own keeps the
;; lazy keep changes differently: MEASURED [[5 1]] vs [[5 2]] on the lazy-keep pair, a left-over BELOW the
;; baseline, not a leak.)
(defn- nested-inline-keep-form []
  (let [v1 (build 100)
        v2 (let [x (build 200)] x)]   ;; the nested scope: opens, keeps x, closes
    [(count v1) (count v2)]))         ;; v2 read past the nested toss: it survives only if its keep held
(defn- reps [n] (dotimes [_ n] (nested-inline-keep-form)))
;; THE WINDOW SPANS TOP-LEVEL FORMS (coordinator 2026-12-03). Read inside one form, the window's left-over was the
;; batched flush's queue (boot's default since 2026-11-13: zeros wait for the unit's toss, the queue pressure at
;; TALLY_ZQ_CAP / 2, or T zeros — tally.vs tl_toss_flush_due), not a leak. MEASURED (pair 63aa10fb255a6be2, one session,
;; consecutive windows of this form in one form each, allocs - frees, all classes): 10,000 repetitions 6,580 · 30,000
;; 21,668 · 10,000 659 · 60,000 31,129 · 10,000 -1,792 · 10,000 554 · 30,000 1,677 — 5,376 allocations a repetition,
;; the running sum bounded at 60,475 under the queue's pressure mark (65,535 entries) over 160,000 repetitions, a 10,000
;; window anywhere from -1,792 to 6,580: a bounded backlog, no per-repetition block. A leaked outer keep (the f+20 bug)
;; is a class-5 map a repetition, which no flush frees. So each window opens in one top-level form, runs in the next and
;; closes in a third. A form before each window drains what came before it; both windows have the same shape.
;; THE DRAIN (2026-12-06, re-derived on kold and kland: the old window, closed right after the run, read [[4 12] [5 4]
;; [7 271] [8 154] [9 78] [10 28] [11 49] [12 69]] against the base's [[5 1]]). The windows' top-level forms are the
;; run's scope, not units, so no toss of theirs ran an advancing flush; the left-over was blocks parked under the
;; epoch, waiting for the minimum pinned epoch to move two past them. MEASURED (kland pair, one `vs run` of these
;; windows, left-by-class, window closed right after the run, then after the drain below):
;;   repetitions        closed at once                                                          after the drain
;;       0             [[5 1]]                                                                  [[3 12] [5 1]]
;;   1,000             [[4 12] [5 4] [7 271] [8 154] [9 78] [10 28] [11 49] [12 69]]             [[3 12] [5 1]]
;;   3,000             [[4 32] [5 9] [7 679] [8 371] [9 186] [10 88] [11 152] [12 174]]          [[3 12] [5 1]]
;;  10,000             [[3 5905] [4 12] [5 4] [7 274] [8 154] [9 78] [10 30] [11 57] [12 69]]   —
;;   1,000 again       [[4 12] [5 4] [7 271] [8 154] [9 78] [10 28] [11 49] [12 69]]             [[3 12] [5 1]]
;; flat in the repetitions (10,000 leaves what 1,000 leaves, its [3 5905] the dotimes counter's 4096..9999 boxed once
;; each into program_runtime.vs's permanent wide table $bc_wide), and gone after the drain: the flush backlog, no
;; per-repetition block. Eight empty units alone (advancing flushes, no epoch moved) left it exactly; four rounds of
;; the drain below left [[3 4] [4 6] [5 4] [7 98] [8 46] [9 20] [10 8]]; twelve left the base. So each window runs its repetitions, then
;; drains in a form of its own — twelve rounds of the existing entry points: the epoch moved (rt-epoch-inc), a unit's
;; toss (its advancing flush), the sweep (rt-sweep, the gated flush) — and closes after it. The drain's own allocations
;; are the same in both windows, so the claim stays the base's equality, unchanged. rt-epoch-inc's twelve answers are numbers
;; past 4,095, each boxed ONCE into the wide table (docs/maintenance.md): how many a window boxes first depended on which
;; numbers the program had met before (MEASURED 2026-12-25: 11 and 10 of the 12), so the table is filled before both
(def ^:private wide-sink (atom 0))
(dotimes [i 61440] (reset! wide-sink (+ 4096 i)))
(defn- drain! []
  (dotimes [_ 12]
    (vs.core/rt-epoch-inc)
    (let [u (vs.core/rt-unit-begin)] (vs.core/rt-unit-end u))
    (vs.core/rt-sweep))
  nil)
(defn- left-start [] (vs.core/rt-alloc-track-start) nil)
(defn- left-stop [] (let [s (vs.core/rt-alloc-track-stop) r (left-by-class s)] (vs.core/rt-kstat-free s) r))
(reps 10)
(drain!)
(def ^:private d7c-drain-0 nil)
(left-start)
(reps 0)
(drain!)
(def ^:private d7c-base (left-stop))
(def ^:private d7c-drain-1 nil)
(left-start)
(reps 1000)
(drain!)
(def ^:private d7c-l (left-stop))

(deftest d7c-nested-inline-keeps-leak-nothing
  (testing "an outer scope keeps v1, a nested scope keeps v2, both close: the values read whole after the tosses and
            1,000 repetitions leave what 0 leave, each window read after the flush backlog drained — before the f+20 fix
            the outer inline keep leaked on every nesting"
    (let [r (nested-inline-keep-form)]
      (is (= [100 200] r) (str "the values read whole after the tosses: " (pr-str r)))
      (is (= d7c-base d7c-l) (str "left by class after 1,000 " (pr-str d7c-l) " vs after 0 " (pr-str d7c-base))))))
