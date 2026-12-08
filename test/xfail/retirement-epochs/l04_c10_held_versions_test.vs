;; gaps: L04-C10 · constraints: L04/C10 (the 2026-10-12 ruling it quotes)
;; vs-test-timeout: 300
(ns l04-c10-held-versions-test
  "L04 C10 -- RESOLVED by the ruling (2026-10-12, ~4:55 PM ET), verbatim:

   \"Again, in VSv2, nothing is 'stored' in a 'second place' that is outside an atom.
   In VSv2, all 'places' are atoms. All the data in the runtime should be born into
   atoms, via initial startup swaps. That's how it works. So, a watch log is _another_
   atom or a lens/container inside an existing atom. All memory is managed by these
   atoms.\"

   The contract these tests state: a block lives while any atom root reaches it. A
   version a second atom, a var, a watch log or the atom's own new value holds stays
   whole while the holder holds it, however many times and however long after the
   atom it came from moves on; and when the last holder lets go, the blocks the
   writes of the atom it came from retired are freed -- exactly once, with no leak.
   The mechanism is the kernel's hold ledger (retire.vs, THE HOLD LEDGER): a holder's
   write registers the value before the CAS that publishes it and releases the value
   it replaced after it; retire_sweep frees a retired block only when no atom reaches
   it and the last release is two epochs behind the oldest pinned reader.

   Every second place here is reached by a NON-MARKING read (js/kr.atom_peek) or by a
   watch, so the single per-atom escape mark (reader-safety, not ownership) is not
   what protects it. The per-top-level-form shape this file used to carry (300
   separate forms, to tell the per-form answer from the value contract) is deleted
   with the rejected answer: a-watch-log-survives-its-form is carried by
   a-watch-log-holds-its-versions, a-defd-snapshot-survives by a-defd-snapshot-holds,
   a-version-logged-without-a-hand-out-survives-its-form by
   a-released-hold-lets-the-blocks-go.

   FAILS on the committed builder (the stale builder's atoms retire nothing and carry
   no ledger; the file is WALLED there, see vs/test-xfail/retirement-epochs/README.md)
   and PASSES on a gen-1 built from this tree. Counters hooks: js/kr.retire_counters
   (list-n retired freed-now swept stale overflow ring-slots sweeps freed-mode2 refused) and
   js/kr.retire_ledger_stats (used degraded holds releases purged refused slots segments grows waits
   spins sweep-misses hold-timeouts limit queued).

   Round 5 (the round-3 audit's B1, B2, M1): a block is queued at most once
   (two-atoms-from-one-base-free-once); every place a var publishes a value into holds it
   (a-version-alter-var-rootd-into-a-var-holds, a-binding-holds-its-value-and-lets-go); and the
   ledger grows rather than degrading (the-ledger-grows-past-one-region).

   Round 6 (the round-4 audit's N1: the deftests must DISCRIMINATE). `katom` stores an atom's INITIAL value as
   its escape mark (program_runtime.vs, `(i32-store a init :offset 284)`) and `$aretire` skips a write whose old
   value IS the mark, so (a) a snapshot of the initial version V0 stays whole on a kernel with NO ledger, and (b) the
   first write of a fresh atom retires nothing. The round-5 deftests held V0 and swapped each fresh atom once, so
   they could not tell the ledger from its absence (and `(pos? refused)` could not hold on any kernel). Every held
   version below is now V1 or later: the atom is moved off its initial version FIRST (one swap), the holder takes
   the snapshot, and the atom then writes at least 16 more times so the held version is far past the sweep margin.
   The two-atoms shape is the one that queues a block twice: two atoms that each MOVE OFF one shared non-initial
   version and overwrite the same key. Program-faithful kernel-direct models of each shape (kernel_direct.py `n1`:
   `A`'s default mark = the init value, as katom stores it; real `vr-set` with `--vars`) read, per deftest,
   NO-LEDGER kernel (2f42a30b9, sha 8395186b...) / ROUND-4 kernel (8e63b7863, de5005c5...) / ROUND-5 kernel (6c8a1d7e...):

     a-defd-snapshot-holds                         FAIL (V1 unreadable) / PASS / PASS
     a-version-alter-var-rootd-into-a-var-holds    FAIL (V1 unreadable; real vr-set + old vars.wasm FAILs on the round-4 pair too) / FAIL on old vars.wasm, PASS on new / PASS
     a-new-value-of-another-atom-holds-the-root    FAIL (V1 unreadable) / PASS / PASS
     a-released-hold-lets-the-blocks-go            FAIL (V1 unreadable; list-n 0 while held) / PASS / PASS
     a-block-held-twice-is-freed-once              FAIL (V1 unreadable; list-n 0 while held) / PASS / PASS
     a-binding-holds-its-value-and-lets-go         FAIL (V1 unreadable; list-n 0 while bound) / PASS / PASS
     two-atoms-from-one-base-free-once             FAIL (refused 0, stale 1) / FAIL (refused 0, retired 6 list-n 6, stale 2) / PASS (refused 2, retired 4, stale 0)

   (The round-4 kernel has the ledger but no QUEUED mark, so it passes the held-version shapes and fails only the
   two-atoms one; the registry shapes on the round-4 vars.wasm fail because its vr-set held nothing. The old
   one-swap-each shape of two-atoms retires 0 and refuses 0 on every kernel, so its paired assertion was false by
   construction.) The re-run on the kernel rebuilt for round 6 is in that commit's body.

   List-length assertions are RELATIVE (a count read before the shape starts): the forms above that hold a version for the
   whole file (c10-snap, c10b-v) keep blocks on the list, so an absolute `(pos? list-n)` or `(= 0 list-n)` would pass or fail
   for reasons that are not the shape's."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))
(defn- sweep3 []
  (js/kr.retire_epoch_inc)
  (js/kr.retire_epoch_inc)
  (js/kr.retire_epoch_inc)
  (js/kr.retire_sweep))
(defn- state0 [] {:x 0 :v (vec (range 300)) :w (vec (range 40))})
(defn- churn [] (dotimes [_ 30] (vec (range 600))))

;; ---- controls: what both a pin and the ledger give --------------------------------------------------------------------

(deftest a-held-snapshot-survives-inside-one-form
  (testing "a version held in a local stays whole across 300 later writes (VSv1 typed_array_sharing_test.vs:16-41; reader-safety)"
    (let [b (atom {:v (vec (range 300)) :x 0})
          snap @b]
      (dotimes [_ 300] (swap! b update :x inc))
      (is (= 300 (count (:v snap))) "the snapshot's vector is intact")
      (is (= 0 (:x snap)) "the snapshot is the version that was taken"))))

(deftest a-new-value-holding-the-old-root
  (testing "the version the new value holds through :prev reads whole after the margin (C12's shape: the atom holds its own old root)"
    (let [a (atom {:x 1})]
      (swap! a assoc :y 2)
      (swap! a assoc :prev (js/kr.atom_peek a))
      (dotimes [i 300] (swap! a assoc :z i))
      (sweep3)
      (is (= [1 2 2] [(get-in @a [:prev :x]) (get-in @a [:prev :y]) (count (:prev @a))])))))

;; ---- the contract ------------------------------------------------------------------------------------------------------

(deftest a-watch-log-holds-its-versions
  (testing "a watch log is an atom: what a watch stores in it is held, and the WATCHED atom retires (it used to retire nothing)"
    (let [a (atom (state0))
          log (atom [])
          c0 (cnt)]
      (add-watch a :w (fn [_ _ o _n] (swap! log conj o)))
      (dotimes [_ 12] (swap! a update :x inc))
      (sweep3)
      (sweep3)
      (churn)
      (is (pos? (- (cg (cnt) 1) (cg c0 1))) "the watched atom retired its dead nodes")
      (is (= 12 (count @log)) "the watch logged every write (paired: the log is the thing read below)")
      (is (every? (fn [k] (= k (:x (nth @log k)))) (range 12)) "each logged version reads the :x it had")
      (is (every? (fn [k] (= (vec (range 300)) (:v (nth @log k)))) (range 12)) "and every other key of it"))))

(def c10-a (atom (state0)))
;; the atom moves off its INITIAL version first (that version is its escape mark: kept whole with no ledger at all),
;; a var then holds the version it has now, read WITHOUT a hand-out (nothing marks it), then the atom moves on
(swap! c10-a update :x inc)
(def c10-snap (js/kr.atom_peek c10-a))
(dotimes [_ 20] (swap! c10-a update :x inc))

(deftest a-defd-snapshot-holds
  (testing "a var is a holder: the version it holds stays whole across 20 later writes, the margin and a sweep"
    (sweep3)
    (sweep3)
    (churn)
    (is (= 21 (:x @c10-a)) "the atom moved on 20 writes past the snapshot (paired: the snapshot is not the current value)")
    (is (= 1 (:x c10-snap)) "the snapshot is the version that was taken: V1, not the atom's initial version")
    (is (= (vec (range 300)) (:v c10-snap)) "its vector is intact")
    (is (= (vec (range 40)) (:w c10-snap)) "and its other vector")))

(deftest a-new-value-of-another-atom-holds-the-root
  (testing "atom B's new value holds atom A's old root: A's later retires leave every block it reaches"
    (let [a (atom (state0))
          b (atom {})]
      (swap! a update :x inc)
      (swap! b assoc :held (js/kr.atom_peek a))
      (dotimes [_ 20] (swap! a update :x inc))
      (sweep3)
      (sweep3)
      (churn)
      (is (= 21 (:x @a)) "A moved on 20 writes past the held version (paired)")
      (is (= 1 (:x (:held @b))) "B's held version is V1, the one A had when B took it (not A's initial version)")
      (is (= (vec (range 300)) (:v (:held @b))) "and it reads whole"))))

(deftest a-released-hold-lets-the-blocks-go
  (testing "B releases (its next write): the blocks A's retires queued while B held them are freed, and the list shrinks"
    (let [a (atom (state0))
          b (atom {})
          base (cg (cnt) 0)]
      (swap! a update :x inc)
      (swap! b assoc :held (js/kr.atom_peek a))
      (dotimes [_ 16] (swap! a update :x inc))
      (sweep3)
      (sweep3)
      (let [waiting (cg (cnt) 0)
            swept0 (cg (cnt) 3)]
        (is (> waiting base) "while B holds the version its dead blocks wait on the list (paired: held, not freed; relative to the list before, versions other forms hold already make it non-empty)")
        (swap! b dissoc :held)
        (sweep3)
        (sweep3)
        (let [c1 (cnt)]
          (is (< (cg c1 0) waiting) "the list shrank once B let go: the held blocks were freed (no leak)")
          (is (pos? (- (cg c1 3) swept0)) "the sweep freed them")
          (is (= 0 (cg c1 4)) "nothing was freed twice (stale 0)"))))))

(deftest a-block-held-twice-is-freed-once
  (testing "a version two atoms hold is freed only after both let go, and once"
    (let [a (atom (state0))
          b1 (atom {})
          b2 (atom {})
          base (cg (cnt) 0)]
      (swap! a update :x inc)
      (let [v (js/kr.atom_peek a)]
        (swap! b1 assoc :held v)
        (swap! b2 assoc :held v))
      (dotimes [_ 16] (swap! a update :x inc))
      (sweep3)
      (sweep3)
      (let [waiting (cg (cnt) 0)]
        (is (> waiting base) "held by both (paired: the version's dead blocks wait on the list, relative to the list before)")
        (swap! b1 dissoc :held)
        (sweep3)
        (sweep3)
        (is (>= (cg (cnt) 0) waiting) "one holder let go: nothing is freed, B2 still holds it")
        (is (= 1 (:x (:held @b2))) "and B2's version (V1) still reads whole")
        (is (= (vec (range 300)) (:v (:held @b2))) "every vector of it")
        (swap! b2 dissoc :held)
        (sweep3)
        (sweep3)
        (let [c (cnt)]
          (is (< (cg c 0) waiting) "both let go: freed")
          (is (= 0 (cg c 4)) "exactly once (stale 0)"))))))

;; ---- round 5 -----------------------------------------------------------------------------------------------------------

(defn- wide [] (into (state0) (map (fn [i] [(keyword (str "k" i)) i]) (range 40))))
(defn- live-batch [] (mapv (fn [n] (zipmap (range n) (map (fn [i] (* i 7)) (range n)))) (range 1 9)))

(deftest two-atoms-from-one-base-free-once
  (testing "two atoms that each MOVE OFF one shared version and overwrite the same key retire its root and path nodes twice: the second retire is refused, so nothing is queued or freed twice and a live value built into a freed slot is never freed by a stale second entry (round-3 audit B1; the shape corrected by the round-4 audit N1: an atom's first write retires nothing, its initial version being its mark)"
    (let [a (atom (wide))
          b (atom {})
          c0 (cnt)]
      (swap! a assoc :x 1)
      ;; b takes V1 as its value through the kernel's CAS row, which marks nothing: `(reset! b v)` would make V1 b's escape
      ;; mark, and a write whose old version IS the mark retires nothing (aretire), so b's overwrite below would never
      ;; reach V1's blocks and the shape (the same blocks retired twice) would not be the one the title names
      (js/kr.runtime_cas_BANG b (js/kr.atom_peek b) (js/kr.atom_peek a))
      (swap! a assoc :x 2)
      (swap! b assoc :x 3)
      (let [c-both (cnt)
            live (reduce (fn [acc _]
                           (js/kr.retire_epoch_inc)
                           (js/kr.retire_sweep)
                           (into acc (live-batch)))
                         []
                         (range 10))]
        (sweep3)
        (sweep3)
        (churn)
        (let [c1 (cnt)]
          (is (pos? (- (cg c-both 1) (cg c0 1))) "both atoms retired V1's blocks (paired: the shape retires something)")
          (is (pos? (- (cg c-both 9) (cg c0 9))) "the second retire of the same blocks was refused (paired: the two atoms did share V1)")
          (is (every? (fn [m] (every? (fn [[k v]] (= v (* k 7))) m)) live) "values built between the sweeps are intact: no stale second entry freed one")
          (is (= 0 (cg c1 4)) "nothing was freed twice (stale 0)")
          (is (<= (cg c1 0) (cg c0 0)) "every block this test queued was freed: the list is no longer than before it (queued once, freed once; versions other deftests hold stay on it, so the bound is relative)")
          (is (= [2 3] [(:x @a) (:x @b)]) "and both atoms read what they hold"))))))

(def c10b-a (atom (state0)))
(def c10b-v nil)
;; alter-var-root of a version read WITHOUT a hand-out: the var is a place, and holds it. The atom is moved off its initial
;; version (its escape mark) first, so the held version is V1, which only the ledger protects.
(swap! c10b-a update :x inc)
(alter-var-root #'c10b-v (fn [_] (js/kr.atom_peek c10b-a)))
(dotimes [_ 20] (swap! c10b-a update :x inc))

(deftest a-version-alter-var-rootd-into-a-var-holds
  (testing "alter-var-root publishes into a var; the var holds the version across the atom's next 20 writes, the margin and a sweep (round-3 audit B2)"
    (sweep3)
    (sweep3)
    (churn)
    (is (= 21 (:x @c10b-a)) "the atom moved on 20 writes past the held version (paired)")
    (is (= 1 (:x c10b-v)) "the var holds the version that was taken: V1, not the atom's initial version")
    (is (= (vec (range 300)) (:v c10b-v)) "and it reads whole")
    (is (= (vec (range 40)) (:w c10b-v)) "every vector of it")))

(def ^:dynamic *c10b-dyn* nil)

(deftest a-binding-holds-its-value-and-lets-go
  (testing "a binding publishes into a var for its body: the bound version stays whole while bound, and the pop lets it go (the blocks freed, none twice)"
    (let [a (atom (state0))]
      ;; a STATEMENT swap: it leaves the atom's escape mark at its initial version, so the writes below retire V1. (A swap in
      ;; a let binding takes its value, is marked, and the next write -- whose old version is then the mark -- retires nothing.)
      (swap! a update :x inc)
      (let [base (cg (cnt) 0)
            waiting (binding [*c10b-dyn* (js/kr.atom_peek a)]
                      (dotimes [_ 16] (swap! a update :x inc))
                      (sweep3)
                      (sweep3)
                      (churn)
                      (is (= 1 (:x *c10b-dyn*)) "the bound version is V1, the one the atom had when bound (not its initial version)")
                      (is (= (vec (range 300)) (:v *c10b-dyn*)) "and it reads whole while bound")
                      (cg (cnt) 0))]
        (is (nil? *c10b-dyn*) "the pop restored the root")
        (is (> waiting base) "while bound the version's dead blocks waited on the list (paired: held, not freed; relative to the list before the binding, which versions other forms hold already make non-empty)")
        (sweep3)
        (sweep3)
        (let [c1 (cnt)]
          (is (<= (cg c1 0) base) "after the pop the list is back to what it was before the binding: the blocks were freed (no leak)")
          (is (= 0 (cg c1 4)) "nothing was freed twice (stale 0)"))))))

(deftest the-ledger-grows-past-one-region
  (testing "70,000 atoms -- a holder entry each for the life of the process, 65,500 to a region -- claim another region: no DEGRADED, and later writes are still reclaimed (round-3 audit M1)"
    (let [atoms (vec (repeatedly 70000 (fn [] (atom 0))))
          s (js/kr.retire_ledger_stats)]
      (is (= 70000 (count atoms)) "the atoms exist (paired)")
      (is (= 0 (nth s 1)) "the ledger is not DEGRADED")
      (is (>= (nth s 7) 2) "a second segment was claimed")
      (is (pos? (nth s 8)) "the table grew")
      (is (= 0 (nth s 5)) "no hold was refused")
      (let [a (atom (state0))
            c0 (cnt)]
        (dotimes [_ 100] (swap! a update :x inc))
        (sweep3)
        (sweep3)
        (is (pos? (- (cg (cnt) 3) (cg c0 3))) "writes made after the growth are still reclaimed")))))

