(ns retire-oracle-seeds-watch-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE RECLAMATION ORACLE — SEEDED SCRIPTS WITH WATCHES (vs/docs/reclaim/README.md, slice 2; oracle.md holds the
;; coverage table and the BASE verdicts). Scripts drawn from a weighted table of every op the oracle's interpreter knows
;; but the validators' and the one-shot watches' (retire_oracle_test.vs has its header; those are
;; retire_oracle_pins_test.vs), with the watches that keep old / new, write the atom again and deref it inside — from
;; fixed seeds of a xorshift32: each is a deterministic data row, and a failing one is replayed by its seed. Each
;; script is checked as every oracle script is: every held value read back element by element after churn, the atoms'
;; values against the models', every outcome the model's. A watched write retires like any other since L04 round 4 (C10)
;; -- under the mark it found, round 6: a mark moved to the new version before the retire freed what every version the
;; program held shared with the replaced one (vs/test-xfail/retirement-epochs/l04_watch_write_keeps_held_versions_test.vs)
;; -- and what a watch keeps goes into an atom (`log!`); the watches' hand-outs still make each script claim more than its
;; unwatched twin (retire_oracle_seeds_test.vs): one process each.

;; ══ THE INTERPRETER (one copy in each retire_oracle file that plays scripts; the copies are identical) ════════════════
;;
;; The ops (k a key or index, v a value, fk / gk a fn by name from `fns`, i an index into the held log, mod its size):
;;   [:stmt fk] [:stmt fk x] [:stmt fk x y]   swap! of a known fn in STATEMENT position (its value nothing takes)
;;   [:stmt-g fk x gk]                        swap! of update / update-in applying the known fn gk, statement position
;;   [:val …] [:val-g …]                      the same in VALUE position; the value it answers is held
;;   [:val-drop …]                            value position, the value dropped (the version is marked, not held)
;;   [:blob k n] [:val-blob k n]              (swap! a assoc k (blob n)), the big string made in the swap's write
;;                                            window — statement / value position (the value held)
;;   [:blob-kept k n]                         the same, the big string also kept by a store made inside the window
;;   [:fn kind …] [:fnv kind …]               swap! of a fn the protocol does not know (statement / value, held):
;;        :id · :assoc k v · :conj x · :wrap ([v]) · :embed k ((assoc m k m), an undo history) · :embed-strip k (a
;;        version derived from the argument) · :embed-vec ((conj v v)) · :keep k v / :keep-vec x (hold the argument)
;;        · :throw-keep (hold it, throw) · :throw-it (throw it in ex-data; the catch holds it) · :held i (answer held
;;        version i: RE-ENTRY) · :fresh (answer a value the program holds) · :merge-defaults · :move-blob k j n (move
;;        the big string at k to j, a fresh one at k) · :nested (write the atom from inside, then answer a write
;;        derived from the version it was handed: swap!'s CAS-retry protocol, see nested-model!) · :deref-inside k v (deref the atom inside, hold
;;        it, then assoc)
;;   [:deref]                                 @a, held (and compared with the model at hand-out)
;;   [:stmt-deref k v]                        statement (swap! a assoc k v) whose operand derefs the atom (held)
;;   [:b-reset-held i] [:b-churn n] [:b-deref]   a SECOND atom: reset! to held version i (a version of the first
;;                                            enters another atom's line), n of its own statement swaps, @b held
;;   [:reset-held i] [:reset-fresh] [:reset-val v]   reset! to held version i (RE-ENTRY) / a fresh value / v
;;   [:cas-won fk …] [:cas-fresh]             compare-and-set! from @a to (fk @a …) / to a fresh value: wins
;;   [:cas-reentry i]                         compare-and-set! from @a to held version i: wins (a RE-ENTRY)
;;   [:cas-stale i]                           compare-and-set! from a value the atom never held: loses, writes nothing
;;   [:cas-race fk …]                         @a, a write lands, then compare-and-set! from the @a read: loses
;;   [:watch kind] [:unwatch kind]            :keep (holds old and new) · :write (writes the atom again while its
;;                                            domain test holds) · :keep-throw (holds new, throws) · :once-keep (a
;;                                            ONE-SHOT watch: removes itself, then holds old and new) · :undo-once
;;                                            (one-shot, writes old back: a RE-ENTRY from inside a watch) ·
;;                                            :deref-keep (derefs the atom inside the notification, holds it)
;;   [:vset kind pk] [:vset :none]            set-validator! — kind :core (the core predicate pk itself: map? vector?),
;;                                            :pred (a closure over pk), :keep (a closure that holds every candidate
;;                                            once installed), :keep-all (holds set-validator!'s own check too),
;;                                            :throw (throws where pk is false) · :deref (derefs the atom
;;                                            inside the validation, holds it); pk names a predicate of `preds`
;;   [:churn n] [:alloc]                      n statement swaps of the domain's churn / a churn of fresh allocations
;; A script ends (finish!) with the watches and the validator removed, a churn of 2,000 statement swaps (opts :churn)
;; and a churn of fresh allocations; then every held value is read against its expectation (clean?).

;; ── values ───────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
;; maps are built with transients: a persistent `assoc` per entry is a path copy (~10-15 KB at 24 entries), and a
;; map's seq allocates ~19 KB an entry (MEASURED here: `(into {} m)` of a 24-entry map 1 MB, `(keys m)` 455 KB, `=` of
;; two 312 KB) — a compiled program frees nothing but an atom's replaced versions, so the oracle never seqs a map
(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [n] (tmap n (fn [i] i)))
;; a big string: a class-15 STRING_LEAF (past 10,216 B), the one value kind the retire releases (the owned-blob rule);
;; never `pr-str`ed (printing one allocates ~77 MB, MEASURED here) — the base is built by doubling for the same reason
(def blob-size 10400)
(def blob-base (loop [s "b"] (if (< (count s) blob-size) (recur (str s s)) (subs s 0 blob-size))))
(defn blob [i] (str blob-base i))
(defn big? [v] (if (string? v) (> (count v) 10216) false))
(def held-blob (blob 424242))                          ;; a big string the program holds, made before any swap
(def held-blob-model (blob 424242))

;; THE MAP DOMAIN — keys 0..7 counters (ints: assoc'd ints, updated with inc, never removed), 8..11 nested maps
;; {:x n :y n} (assoc-in / update-in), 12..23 free (any value, may be absent; REJ = 23 is the key the predicate
;; validators read), and `bulk` int keys from 100 (a bigger tree: path copies three levels deep)
(def REJ 23)
(def FREE [12 13 14 15 16 17 18 19 20 21 22 23])
(defn map-init [bulk]
  (persistent!
    (reduce (fn [t i] (assoc! t i (if (< i 8) i (if (< i 12) {:x i :y 0} (if (< i 24) i (- i 100))))))
            (transient {})
            (into (vec (range 24)) (range 100 (+ 100 bulk))))))
(defn strip [m] (persistent! (reduce (fn [t k] (dissoc! t k)) (transient m) FREE)))
;; THE KEY UNIVERSE — every key a map of the domains may hold (the keyword keys first: a small map's check ends early)
(defn universe [bulk] (into (into [:x :y :p :d] (range 24)) (range 100 (+ 100 bulk))))
(def defaults {12 :d12 13 :d13 14 [:d 14] 15 {:d 15}})   ;; a map the program holds, merged under the atom's value
(def defaults-model {12 :d12 13 :d13 14 [:d 14] 15 {:d 15}})

(def fns {:assoc assoc :dissoc dissoc :conj conj :disj disj :pop pop :assoc-in assoc-in :update update
          :update-in update-in :inc inc :dec dec :+ + :merge merge :into into
          :inc-closure (fn [x] (inc x))})                 ;; update over a fn the protocol does not know
(defn fnv [k] (get fns k))

;; the swap! entries: a non-final form of a fn body is a STATEMENT (vs.analyzer vs-stmt-form: the statement entry, which
;; leaves a known fn's version unmarked), a final one the fn's value (prog--swap!--N: marked)
(defn- st2 [a f] (swap! a f) nil)
(defn- st3 [a f x] (swap! a f x) nil)
(defn- st4 [a f x y] (swap! a f x y) nil)
(defn- sv2 [a f] (swap! a f))
(defn- sv3 [a f x] (swap! a f x))
(defn- sv4 [a f x y] (swap! a f x y))
(defn- stb [a k n] (swap! a assoc k (blob n)) nil)    ;; the big string is made inside the swap's WRITE WINDOW
(defn- svb [a k n] (swap! a assoc k (blob n)))

;; ── the held log; expectations and snapshots ─────────────────────────────────────────────────────────────────────────
(defn note! [ctx msg] (vswap! (:notes ctx) conj (str "step " @(:step ctx) ": " msg)) 0)
;; a SNAPSHOT of a value only the protocol saw: fresh nodes — a map encoded as [:snap/map count [k1 x1 k2 x2 …]], its
;; keys in universe order, each value snapshotted — a fresh copy of a big string, the scalars themselves (the retire
;; never releases a box, a keyword or a small string). One lookup a key: a lookup is not free here (~150-260 B a
;; `get`, MEASURED here — a non-atom temporary), so neither the snapshot nor the check asks a map anything twice.
(defn absent? [x] (if (keyword? x) (= x :snap/absent) false))
(defn snap [U v]
  (cond (map? v) (let [n (count v)]
                   (loop [i 0 found 0 out (transient [])]
                     (if (if (< found n) (< i (count U)) false)
                       (let [k (nth U i)
                             x (get v k :snap/absent)]
                         (if (absent? x) (recur (inc i) found out) (recur (inc i) (inc found) (conj! (conj! out k) (snap U x)))))
                       [:snap/map n (persistent! out)])))
        (vector? v) (mapv (fn [x] (snap U x)) v)
        (set? v) (let [n (count v)]                          ;; a set's members are scalars of the universe
                   (loop [i 0 found 0 out (transient [])]
                     (if (if (< found n) (< i (count U)) false)
                       (let [x (nth U i)]
                         (if (contains? v x) (recur (inc i) (inc found) (conj! out x)) (recur (inc i) found out)))
                       [:snap/set n (persistent! out)])))
        (big? v) (str blob-base (subs v blob-size))
        :else v))
(defn msnap? [f] (if (vector? f) (if (= 3 (count f)) (= :snap/map (nth f 0)) false) false))
(defn ssnap? [f] (if (vector? f) (if (= 3 (count f)) (= :snap/set (nth f 0)) false) false))
;; an expectation as a value the model can take (a snapshot rebuilt; a model value as it is)
(defn unsnap [U f]
  (cond (msnap? f) (let [kv (nth f 2)]
                     (persistent! (reduce (fn [t i] (assoc! t (nth kv (* 2 i)) (unsnap U (nth kv (inc (* 2 i))))))
                                          (transient {}) (range (quot (count kv) 2)))))
        (ssnap? f) (set (nth f 2))
        (vector? f) (mapv (fn [x] (unsnap U x)) f)
        :else f))

;; v read element by element against its expectation f (a model value or a snapshot): every key of f through v's
;; own nodes (a model map: the universe walked until all of its keys are found), every index, every member, every
;; string's bytes
(defn same? [U v f]
  (cond
    (msnap? f) (if (map? v)
                 (let [n (nth f 1)
                       kv (nth f 2)]
                   (if (= n (count v))
                     (loop [i 0]
                       (if (< i (count kv))
                         (let [y (get v (nth kv i) :snap/absent)]
                           (if (absent? y) false (if (same? U y (nth kv (inc i))) (recur (+ i 2)) false)))
                         (= (count kv) (* 2 n))))
                     false))
                 false)
    (ssnap? f) (if (set? v)
                 (let [n (nth f 1)
                       xs (nth f 2)]
                   (if (= n (count v))
                     (loop [i 0] (if (< i (count xs)) (if (contains? v (nth xs i)) (recur (inc i)) false) (= n (count xs))))
                     false))
                 false)
    (map? f) (if (map? v)
               (let [n (count f)]
                 (if (= n (count v))
                   (loop [i 0 found 0]
                     (if (= found n)
                       true
                       (if (< i (count U))
                         (let [k (nth U i)
                               x (get f k :snap/absent)]
                           (if (absent? x)
                             (recur (inc i) found)
                             (let [y (get v k :snap/absent)]
                               (if (absent? y) false (if (same? U y x) (recur (inc i) (inc found)) false)))))
                         false)))
                   false))
               false)
    (vector? f) (if (vector? v)
                  (let [n (count f)]
                    (if (= n (count v))
                      (loop [i 0] (if (< i n) (if (same? U (nth v i) (nth f i)) (recur (inc i)) false) true))
                      false))
                  false)
    (set? f) (if (set? v)                                    ;; a model set: its members walked over the universe
               (let [n (count f)]
                 (if (= n (count v))
                   (loop [i 0 found 0]
                     (if (= found n)
                       true
                       (if (< i (count U))
                         (let [x (nth U i)]
                           (if (contains? f x) (if (contains? v x) (recur (inc i) (inc found)) false) (recur (inc i) found)))
                         false)))
                   false))
               false)
    :else (= v f)))
(defn safe-same? [U v f] (try (same? U v f) (catch Exception e false)))

;; a short printable form for a report: a big string named by its suffix, never printed
(defn shown [v]
  (cond (msnap? v) [:snapshot-of-a-map-of (nth v 1)]
        (ssnap? v) (set (nth v 2))
        (map? v) (into {} (map (fn [e] [(shown (nth e 0)) (shown (nth e 1))]) v))
        (vector? v) (mapv shown v)
        (set? v) (into #{} (map shown v))
        (big? v) (keyword (str "blob" (subs v blob-size)))
        :else v))
(defn show [v]
  (let [s (pr-str (shown v))]
    (if (> (count s) 100) (str (subs s 0 100) "…") s)))

;; the held log is a transient vector (a growable array: an append copies nothing; MEASURED here 3.7 KB an entry against
;; 12.6 KB for a persistent conj); each entry [route step value expectation]. hold-as! takes the model's value for v as
;; its expectation; hold! a snapshot.
(defn hold-as! [ctx route v expect]
  (vswap! (:held ctx) conj! [route @(:step ctx) v expect])
  v)
(defn hold! [ctx route v]
  (let [f (snap (:U ctx) v)]
    (if (msnap? f) (if (< (count (nth f 2)) (* 2 (nth f 1))) (note! ctx (str (name route) ": a key outside the universe")) 0) 0)
    (if (ssnap? f) (if (< (count (nth f 2)) (nth f 1)) (note! ctx (str (name route) ": a member outside the universe")) 0) 0)
    (hold-as! ctx route v f)))
(defn held-at [ctx i] (let [h @(:held ctx)] (nth h (mod i (count h)))))
;; a statement swap! whose operand derefs the atom (inside the swap's write window) and holds what it read
(defn- std [ctx a k v] (swap! a assoc k (let [d @a] (hold! ctx :operand-deref d) v)) nil)
;; held entry i, or the nearest earlier one that is a version of the domain (entry 0, the initial value, always is):
;; what a re-entry writes back — a held big string is a value, not a version
(defn held-version [ctx i]
  (let [h @(:held ctx)
        dv? (:version? (:domain ctx))]
    (loop [j (mod i (count h))]
      (let [e (nth h j)]
        (if (dv? (nth e 2)) e (recur (dec j)))))))
(defn held-model [ctx e] (unsnap (:U ctx) (nth e 3)))

;; ── the model ────────────────────────────────────────────────────────────────────────────────────────────────────────
(def preds {:no-reject (fn [v] (not= :reject (get v REJ)))
            :count<=40 (fn [v] (<= (count v) 40))
            :any (fn [v] true)
            :map? map?
            :vector? vector?})
(defn pred [k] (get preds k))
(defn verdict [p v] (try (if (p v) true false) (catch Exception e false)))
(defn model-ok? [ctx c]
  (let [vk @(:vkind ctx)] (if (nil? vk) true (verdict (pred (nth vk 1)) c))))

;; one write of the protocol as the model sees it: the candidate (xf of base), the validator, the commit, the watches
;; (a one-shot watch removes itself at its first commit; an :undo-once watch then writes the value before the commit
;; back; a :write watch writes again while its domain test holds; a :keep-throw watch throws after the commit) —
;; [outcome candidate], outcome :ok or :threw
(defn model-write! [ctx base xf]
  (let [r (try [(xf base)] (catch Exception e nil))]
    (if (nil? r)
      [:threw nil]
      (let [c (nth r 0)
            d (:domain ctx)]
        (loop [v c
               prev base]
          (if (model-ok? ctx v)
            (let [w0 @(:watches ctx)
                  undo? (contains? w0 :undo-once)]
              (vreset! (:model ctx) v)
              (if (contains? w0 :once-keep) (vswap! (:watches ctx) disj :once-keep) 0)
              (if undo? (vswap! (:watches ctx) disj :undo-once) 0)
              (let [w @(:watches ctx)]
                (cond (contains? w :keep-throw) [:threw c]
                      undo? (recur prev v)
                      (if (contains? w :write) (verdict (:wodd? d) v) false) (recur ((:wstep d) v) v)
                      :else [:ok c])))
            [:threw c]))))))

(defn attempt [thunk] (try [(thunk)] (catch Exception e nil)))
(defn outcome [r] (if (nil? r) :threw :ok))
(defn expect! [ctx what want r]
  (if (= want (outcome r)) 0 (note! ctx (str what ": the atom " (name (outcome r)) ", the model " (name want)))))
(defn check-now! [ctx v expect what]
  (if (safe-same? (:U ctx) v expect) 0 (note! ctx (str what " differs from the model"))))

;; one write: the model's, then the atom's — [want candidate r]
(defn write! [ctx what xf thunk]
  (let [mw (model-write! ctx @(:model ctx) xf)
        r (attempt thunk)]
    (expect! ctx what (nth mw 0) r)
    [(nth mw 0) (nth mw 1) r]))

;; ── the domains ──────────────────────────────────────────────────────────────────────────────────────────────────────
(defn churn-key [bulk i] (if (if (> bulk 0) (odd? i) false) (+ 100 (mod (quot i 2) bulk)) (mod i 8)))
(def map-domain
  {:kind :map
   :version? map?
   :init (fn [opts] (map-init (get opts :bulk 0)))
   :fresh (fn [opts] (map-init (get opts :fresh-bulk 0)))
   :universe (fn [opts] (universe (get opts :bulk 0)))
   :wodd? (fn [v] (odd? (get v 0)))
   :wstep (fn [v] (update v 0 inc))
   :watch-write (fn [_ r _ n] (when (odd? (get n 0)) (swap! r update 0 inc)) nil)
   :inner (fn [a] (st4 a update 0 inc))
   :inner-xf (fn [v] (update v 0 inc))
   :inner-xf-n (fn [v n] (update v 0 + n))
   :inner-fixed? false
   :outer-xf (fn [v] (assoc v 1 -1))
   :churn! (fn [a bulk n] (dotimes [i n] (swap! a assoc (churn-key bulk i) (mod i 1000))) 0)
   :churn-into (fn [m bulk n] (persistent! (reduce (fn [t i] (assoc! t (churn-key bulk i) (mod i 1000))) (transient m) (range n))))
   :churn-1 (fn [a bulk i] (st4 a assoc (churn-key bulk i) (mod i 1000)))
   :churn-xf (fn [bulk i] (fn [m] (assoc m (churn-key bulk i) (mod i 1000))))})
(def vec-domain
  {:kind :vec
   :version? vector?
   :init (fn [opts] (vecof (get opts :n 40)))
   :fresh (fn [opts] (vecof (get opts :n 40)))
   :universe (fn [opts] (universe 0))
   :wodd? (fn [v] (odd? (count v)))
   :wstep (fn [v] (conj v 0))
   :watch-write (fn [_ r _ n] (when (odd? (count n)) (swap! r conj 0)) nil)
   :inner (fn [a] (st3 a conj 9))
   :inner-xf (fn [v] (conj v 9))
   :inner-xf-n (fn [v n] (persistent! (reduce (fn [t i] (conj! t 9)) (transient v) (range n))))
   :inner-fixed? false
   :outer-xf (fn [v] (conj v -1))
   :churn! (fn [a bulk n] (dotimes [i n] (swap! a conj (mod i 1000))) 0)
   :churn-into (fn [v bulk n] (persistent! (reduce (fn [t i] (conj! t (mod i 1000))) (transient v) (range n))))
   :churn-1 (fn [a bulk i] (st3 a conj (mod i 1000)))
   :churn-xf (fn [bulk i] (fn [v] (conj v (mod i 1000))))})

;; THE SET DOMAIN — members -1..63 (a HAMT set: its members inline in its nodes); the watch that writes toggles -1
(defn oset-init [n] (persistent! (reduce (fn [t i] (conj! t i)) (transient #{}) (range n))))
(defn oset-toggle [v] (if (contains? v -1) (disj v -1) (conj v -1)))
(defn oset-churn-1 [a i] (if (even? i) (st3 a disj (mod (quot i 2) 64)) (st3 a conj (mod (quot i 2) 64))))
(def set-domain
  {:kind :set
   :version? set?
   :init (fn [opts] (oset-init (get opts :n 32)))
   :fresh (fn [opts] (oset-init (get opts :n 32)))
   :universe (fn [opts] (vec (range -1 64)))
   :wodd? (fn [v] (odd? (count v)))
   :wstep oset-toggle
   :watch-write (fn [_ r _ n] (when (odd? (count n)) (if (contains? n -1) (swap! r disj -1) (swap! r conj -1))) nil)
   :inner (fn [a] (st3 a conj 63))
   :inner-xf (fn [v] (conj v 63))
   :inner-fixed? true
   :outer-xf (fn [v] (conj v 62))
   :churn! (fn [a bulk n]
             (dotimes [i n] (if (even? i) (swap! a disj (mod (quot i 2) 64)) (swap! a conj (mod (quot i 2) 64))))
             0)
   :churn-into (fn [v bulk n]
                 (persistent! (reduce (fn [t i] (if (even? i) (disj! t (mod (quot i 2) 64)) (conj! t (mod (quot i 2) 64))))
                                      (transient v) (range n))))
   :churn-1 (fn [a bulk i] (oset-churn-1 a i))
   :churn-xf (fn [bulk i] (fn [v] (if (even? i) (disj v (mod (quot i 2) 64)) (conj v (mod (quot i 2) 64)))))})

;; fresh blocks of every size class a released node, leaf, tail or blob belongs to: vector roots, tails of every exact
;; size, leaves; map roots and bitmap nodes of 1..32 entries (built, and path-copied); class-15 strings; small strings
(defn alloc-churn! []
  (dotimes [i 40] (vecof (inc i)))
  (dotimes [i 32] (assoc (tmap (inc i) (fn [j] (- j))) 0 :y))
  (dotimes [i 4] (blob (+ 900000 i)))
  (dotimes [i 50] (str "churn-" i "-" (* i 7919)))
  0)

;; ── the interpreter ──────────────────────────────────────────────────────────────────────────────────────────────────
(defn swap-op! [ctx op mode]                            ;; mode :stmt · :val (held) · :drop
  (let [a (:a ctx)
        k (nth op 0)
        g? (if (= k :stmt-g) true (= k :val-g))
        f (fnv (nth op 1))
        n (count op)
        x (if (> n 2) (nth op 2) nil)
        y (if (> n 3) (if g? (fnv (nth op 3)) (nth op 3)) nil)
        xf (case n 2 (fn [m] (f m)) 3 (fn [m] (f m x)) (fn [m] (f m x y)))
        thunk (if (= mode :stmt)
                (case n 2 (fn [] (st2 a f)) 3 (fn [] (st3 a f x)) (fn [] (st4 a f x y)))
                (case n 2 (fn [] (sv2 a f)) 3 (fn [] (sv3 a f x)) (fn [] (sv4 a f x y))))
        w (write! ctx (name k) xf thunk)
        r (nth w 2)]
    (if (if r (= mode :val) false)
      (if (= (nth w 0) :ok)
        (let [v (hold-as! ctx :swap-val (nth r 0) (nth w 1))]
          (check-now! ctx v (nth w 1) "a swap!'s value"))
        (hold! ctx :swap-val (nth r 0)))
      0)))

;; [the swap fn the atom is handed, the model's xf] for a swap fn the protocol does not know; m0 the model's value
;; of the version it is handed
(defn swap-fn-pair [ctx kind op m0]
  (let [k (if (> (count op) 2) (nth op 2) nil)
        v (if (> (count op) 3) (nth op 3) nil)
        n (if (> (count op) 4) (nth op 4) nil)
        d (:domain ctx)]
    (case kind
      :id [(fn [m] m) (fn [m] m)]
      :assoc [(fn [m] (assoc m k v)) (fn [m] (assoc m k v))]
      :conj [(fn [m] (conj m k)) (fn [m] (conj m k))]
      :wrap [(fn [m] [m]) (fn [m] [m])]
      :embed [(fn [m] (assoc m k m)) (fn [m] (assoc m k m))]
      :embed-strip [(fn [m] (assoc m k (strip m))) (fn [m] (assoc m k (strip m)))]
      :embed-vec [(fn [m] (conj m m)) (fn [m] (conj m m))]
      :keep [(fn [m] (hold-as! ctx :swap-arg m m0) (assoc m k v)) (fn [m] (assoc m k v))]
      :keep-vec [(fn [m] (hold-as! ctx :swap-arg m m0) (conj m k)) (fn [m] (conj m k))]
      :throw-keep [(fn [m] (hold-as! ctx :swap-arg m m0) (throw (ex-info "kept" {}))) (fn [m] (throw (ex-info "kept" {})))]
      :held (let [e (held-version ctx k)
                  h (nth e 2)
                  hm (held-model ctx e)]
              [(fn [_] h) (fn [_] hm)])
      :fresh (let [hm ((:fresh d) (:opts ctx))
                   h (hold-as! ctx :program-val ((:fresh d) (:opts ctx)) hm)]
               [(fn [_] h) (fn [_] hm)])
      :merge-defaults [(fn [m] (merge defaults m)) (fn [m] (merge defaults-model m))]
      :deref-inside [(fn [m] (hold! ctx :fn-deref @(:a ctx)) (assoc m k v)) (fn [m] (assoc m k v))]
      :move-blob [(fn [m] (assoc m v (get m k) k (blob n))) (fn [m] (assoc m v (get m k) k (blob n)))])))

;; THE NESTED WRITE, as the model plays swap!'s CAS-retry protocol (the L07 plan C1, C2: Clojure's
;; Atom.swap, VSv1's swap_BANG_): each attempt reads the atom, calls the swap fn -- whose inner write lands (the inner
;; swap!'s own commit, validators and watches) -- validates the candidate it answered, and installs it only if the atom
;; still holds what the attempt read; a lost attempt loses no inner write, and the swap fn runs again over the value the
;; inner write left. An inner write that throws, or a candidate the validator refuses, throws out of swap! at once. An
;; inner write that leaves the value as it was (a set's conj of a member it holds) lets the next attempt win; one that
;; changes it (a counter's inc, a vector's conj) loses every attempt, and after the first attempt and the cap's 1000
;; retries swap! throws ISE "swap!: CAS retry cap (1000) exhausted", every inner write kept (C2: "applies `f` exactly 1001
;; times ... loses no inner write"). Before (MEASURED on the design builder): one attempt, the inner write lost.
;; With no validator and no watch the 1001 attempts are one closed form (a program frees only what an atom's write
;; replaces, and the model's own 1001 path copies would cost the page budget these files are calibrated to); otherwise
;; each attempt is played through model-write!.
(defn nested-model! [ctx d]
  (let [inner-xf (:inner-xf d)
        outer-xf (:outer-xf d)]
    (if (if (nil? @(:vkind ctx)) (empty? @(:watches ctx)) false)
      (let [cur @(:model ctx)
            nxt (inner-xf cur)]
        (if (= nxt cur)
          (do (vreset! (:model ctx) (outer-xf cur)) :ok)
          (if (:inner-fixed? d)
            (do (vreset! (:model ctx) (outer-xf nxt)) :ok)
            (do (vreset! (:model ctx) ((:inner-xf-n d) cur 1001)) :threw))))
      (loop [k 0 cur @(:model ctx)]
        (if (> k 1000)
          :threw
          (if (= (nth (model-write! ctx cur inner-xf) 0) :ok)
            (let [now @(:model ctx)
                  cand (try [(outer-xf cur)] (catch Exception e nil))]
              (if (if (nil? cand) true (not (model-ok? ctx (nth cand 0))))
                :threw
                (if (= now cur)
                  (nth (model-write! ctx cur outer-xf) 0)
                  (recur (+ k 1) now))))
            :threw))))))

(defn fn-op! [ctx op val?]
  (let [a (:a ctx)
        d (:domain ctx)
        kind (nth op 1)
        m0 @(:model ctx)]
    (case kind
      :throw-it
      (let [mw (model-write! ctx m0 (fn [m] (throw (ex-info "it" {}))))
            r (try [(st2 a (fn [m] (throw (ex-info "it" {:m m}))))]
                   (catch Exception e (hold-as! ctx :thrown (get (ex-data e) :m) m0) nil))]
        (expect! ctx "fn throw-it" (nth mw 0) r))
      :nested
      ;; under a watch the op is not played: swap!'s CAS-retry protocol (L07 C1/C2) re-applies the fn up to 1,001 times, and each
      ;; attempt's nested write calls the watches (a snapshot, a log entry, a deref) and the model's own write -- MEASURED 144 MB to
      ;; 1 GB of the slab an op, so four of them end a seeded script in `out of memory`. Unwatched it is the closed form above.
      (if (empty? @(:watches ctx))
        (let [want (nested-model! ctx d)
              inner (:inner d)
              outer (:outer-xf d)
              r (attempt (fn [] (st2 a (fn [m] (inner a) (outer m)))))]
          (expect! ctx "fn nested" want r))
        0)
      (let [p (swap-fn-pair ctx kind op m0)
            f (nth p 0)
            w (write! ctx (str "fn " (name kind)) (nth p 1) (if val? (fn [] (sv2 a f)) (fn [] (st2 a f))))
            r (nth w 2)]
        (if (if r val? false)
          (if (= (nth w 0) :ok) (hold-as! ctx :swap-val (nth r 0) (nth w 1)) (hold! ctx :swap-val (nth r 0)))
          0)))))

(defn mk-validator [ctx kind pk]
  (let [p (pred pk)]
    (case kind
      :core p
      :pred (fn [v] (p v))
      :keep (fn [v] (if @(:armed ctx) (hold! ctx :validator v) 0) (p v))
      :keep-all (fn [v] (hold! ctx :validator v) (p v))
      :throw (fn [v] (if (p v) true (throw (ex-info "invalid state" {}))))
      :deref (fn [v] (hold! ctx :validator-deref @(:a ctx)) (p v)))))

;; set-validator!: the new fn is first called on the atom's value; where it rejects it, set-validator! throws and installs
;; nothing (Clojure's ARef.setValidator: validate(vf, state) before the install; L07 C13) — core.vs prog--set-validator!--2
(defn vset-op! [ctx op]
  (let [a (:a ctx)
        kind (nth op 1)]
    (if (= kind :none)
      (do (set-validator! a nil) (vreset! (:vkind ctx) nil) 0)
      (let [pk (nth op 2)
            cur @(:model ctx)
            want (if (verdict (pred pk) cur) :ok :threw)
            f (mk-validator ctx kind pk)]
        (vreset! (:armed ctx) false)
        (let [r (attempt (fn [] (set-validator! a f)))]
          (vreset! (:armed ctx) true)
          (expect! ctx "set-validator!" want r)
          (if r (vreset! (:vkind ctx) [kind pk]) 0))))))

;; WHAT A WATCH KEEPS goes into an ATOM (2026-10-12, L04 C10: "all places are atoms ... a watch log is
;; _another_ atom"): the watch's log is `(:wlog ctx)`, so the old / new it keeps are held by the hold ledger the moment its write
;; publishes them. The held log (a volatile over a transient vector: an in-place append the ledger never sees) holds a version for
;; the checks, it does not protect it. The earlier text kept old / new there alone, which only held because a watched write retired
;; nothing; a watched write retires since L04 round 4 (C10), and a version kept outside an atom is protected by the writer's pin alone.
(defn log! [ctx v] (swap! (:wlog ctx) conj v) v)
(defn watch-fn [ctx kind]
  (case kind
    :keep (fn [_ _ o n] (hold! ctx :watch-old (log! ctx o)) (hold! ctx :watch-new (log! ctx n)) nil)
    :write (:watch-write (:domain ctx))
    :keep-throw (fn [_ _ _ n] (hold! ctx :watch-new (log! ctx n)) (throw (ex-info "watch" {})))
    :once-keep (fn [k r o n] (remove-watch r k) (hold! ctx :watch-old (log! ctx o)) (hold! ctx :watch-new (log! ctx n)) nil)
    :undo-once (fn [k r o n] (remove-watch r k) (reset! r o) nil)
    :deref-keep (fn [_ r _ _] (hold! ctx :watch-deref @r) nil)))

(defn op-xf [op i]                                      ;; the known fn named at i, over the operands after it
  (let [f (fnv (nth op i))
        args (vec (drop (inc i) op))]
    (fn [m] (apply f m args))))

(defn cas-op! [ctx op]
  (let [a (:a ctx)
        d (:domain ctx)
        k (nth op 0)
        m-cur @(:model ctx)]
    (case k
      :cas-stale
      (let [h (nth (held-at ctx (nth op 1)) 2)
            r (attempt (fn [] (compare-and-set! a [:stale h] h)))]
        (if (if r (false? (nth r 0)) false) 0 (note! ctx "a compare-and-set! from a value never held did not lose")))
      :cas-reentry
      (let [cur (hold-as! ctx :cas-cur @a m-cur)
            _ (check-now! ctx cur m-cur "a CAS's @a")
            e (held-version ctx (nth op 1))
            h (nth e 2)
            hm (held-model ctx e)
            want (nth (model-write! ctx m-cur (fn [_] hm)) 0)
            r (attempt (fn [] (compare-and-set! a cur h)))]
        (expect! ctx "cas-reentry" want r))
      :cas-fresh
      (let [cur (hold-as! ctx :cas-cur @a m-cur)
            _ (check-now! ctx cur m-cur "a CAS's @a")
            vm ((:fresh d) (:opts ctx))
            v (hold-as! ctx :cas-new ((:fresh d) (:opts ctx)) vm)
            want (nth (model-write! ctx m-cur (fn [_] vm)) 0)
            r (attempt (fn [] (compare-and-set! a cur v)))]
        (expect! ctx "cas-fresh" want r))
      ;; :cas-won · :cas-race — @a, (for a race: a write lands), the new value (fk @a …), compare-and-set!
      (let [cur (hold-as! ctx :cas-cur @a m-cur)
            _ (check-now! ctx cur m-cur "a CAS's @a")
            race? (= k :cas-race)
            w1 (if race? (nth (model-write! ctx m-cur (:inner-xf d)) 0) :ok)
            r1 (if race? (attempt (fn [] ((:inner d) a))) [0])]
        (expect! ctx "the race's write" w1 r1)
        (if (if r1 (= w1 :ok) false)
          (let [xf (op-xf op 1)
                nvr (attempt (fn [] (xf cur)))]
            (if nvr
              (let [won (same? (:U ctx) @(:model ctx) m-cur)
                    mw (if won (model-write! ctx m-cur xf) [:lost (xf m-cur)])
                    nv (hold-as! ctx :cas-new (nth nvr 0) (nth mw 1))
                    want (nth mw 0)
                    r (attempt (fn [] (compare-and-set! a cur nv)))
                    got (if (nil? r) :threw (if (true? (nth r 0)) :ok :lost))]
                (if (= want got) 0 (note! ctx (str (name k) ": the atom " (name got) ", the model " (name want)))))
              0))
          0)))))

(defn exec! [ctx op]
  (let [a (:a ctx)
        d (:domain ctx)
        k (nth op 0)]
    (case k
      (:stmt :stmt-g) (swap-op! ctx op :stmt)
      (:val :val-g) (swap-op! ctx op :val)
      :val-drop (swap-op! ctx op :drop)
      :blob (let [bk (nth op 1) n (nth op 2)]
              (nth (write! ctx "blob" (fn [m] (assoc m bk (blob n))) (fn [] (stb a bk n))) 0))
      :val-blob (let [bk (nth op 1) n (nth op 2)
                      w (write! ctx "val-blob" (fn [m] (assoc m bk (blob n))) (fn [] (svb a bk n)))
                      r (nth w 2)]
                  (if r (if (= (nth w 0) :ok) (hold-as! ctx :swap-val (nth r 0) (nth w 1)) (hold! ctx :swap-val (nth r 0))) 0))
      :blob-kept (let [bk (nth op 1) n (nth op 2)]
                   (nth (write! ctx "blob-kept" (fn [m] (assoc m bk (blob n)))
                                (fn [] (swap! a assoc bk (let [s (blob n)] (hold-as! ctx :kept-blob s (blob n)) s)) 0))
                        0))
      :fn (fn-op! ctx op false)
      :fnv (fn-op! ctx op true)
      :deref (let [m @(:model ctx)
                   v (hold-as! ctx :deref @a m)]
               (check-now! ctx v m "@a"))
      :reset-held (let [e (held-version ctx (nth op 1))
                        h (nth e 2)
                        hm (held-model ctx e)]
                    (nth (write! ctx "reset-held" (fn [_] hm) (fn [] (reset! a h))) 0))
      :reset-fresh (let [vm ((:fresh d) (:opts ctx))
                         v (hold-as! ctx :reset-val ((:fresh d) (:opts ctx)) vm)]
                     (nth (write! ctx "reset-fresh" (fn [_] vm) (fn [] (reset! a v))) 0))
      :reset-val (let [v (nth op 1)]
                   (nth (write! ctx "reset-val" (fn [_] v) (fn [] (reset! a v))) 0))
      (:cas-won :cas-race :cas-stale :cas-fresh :cas-reentry) (cas-op! ctx op)
      :stmt-deref (let [sk (nth op 1) sv (nth op 2)]
                    (nth (write! ctx "stmt-deref" (fn [m] (assoc m sk sv)) (fn [] (std ctx a sk sv))) 0))
      :b-reset-held (let [e (held-version ctx (nth op 1))
                          h (nth e 2)]
                      (reset! (:b ctx) h)
                      (vreset! (:bmodel ctx) (held-model ctx e))
                      0)
      :b-churn (let [n (nth op 1)
                     bulk (get (:opts ctx) :bulk 0)
                     r (attempt (fn [] ((:churn! d) (:b ctx) bulk n)))]
                 (vswap! (:bmodel ctx) (:churn-into d) bulk n)
                 (expect! ctx "the second atom's churn" :ok r))
      :b-deref (hold-as! ctx :b-deref @(:b ctx) @(:bmodel ctx))
      :watch (do (add-watch a (nth op 1) (watch-fn ctx (nth op 1)))
                 (vswap! (:watches ctx) conj (nth op 1))
                 0)
      :unwatch (do (remove-watch a (nth op 1))
                   (vswap! (:watches ctx) disj (nth op 1))
                   0)
      :vset (vset-op! ctx op)
      :churn (let [n (nth op 1)
                   bulk (get (:opts ctx) :bulk 0)]
               (if (if (nil? @(:vkind ctx)) (empty? @(:watches ctx)) false)
                 ;; no validator, no watch: plain writes — the atom's in one loop, the model's in one transient pass
                 (let [r (attempt (fn [] ((:churn! d) a bulk n)))]
                   (vswap! (:model ctx) (:churn-into d) bulk n)
                   (expect! ctx "churn" :ok r))
                 (let [c1 (:churn-1 d)
                       cx (:churn-xf d)]
                   (dotimes [i n] (write! ctx "churn" (cx bulk i) (fn [] (c1 a bulk i))))
                   0)))
      :alloc (alloc-churn!))))

(defn new-ctx [domain opts]
  (let [init ((:init domain) opts)
        model ((:init domain) opts)
        ctx {:domain domain :opts opts
             :U ((:universe domain) opts)
             :a (atom init)
             :b (atom ((:fresh domain) opts))
             :bmodel (volatile! ((:fresh domain) opts))
             :held (volatile! (transient []))
             :model (volatile! model)
             :vkind (volatile! nil)
             :armed (volatile! true)
             :wlog (atom [])
             :watches (volatile! #{})
             :step (volatile! 0)
             :notes (volatile! [])}]
    (hold-as! ctx :init init model)
    ctx))

;; after the script: the watches and the validator off (so the writes after it retire), a churn of statement swaps, a
;; churn of fresh allocations
(defn finish! [ctx]
  (vreset! (:step ctx) -1)
  (exec! ctx [:unwatch :keep])
  (exec! ctx [:unwatch :write])
  (exec! ctx [:unwatch :keep-throw])
  (exec! ctx [:unwatch :once-keep])
  (exec! ctx [:unwatch :undo-once])
  (exec! ctx [:unwatch :deref-keep])
  (exec! ctx [:vset :none])
  (exec! ctx [:churn (get (:opts ctx) :churn 2000)])
  (alloc-churn!)
  ctx)
(defn play! [domain opts script]
  (let [ctx (new-ctx domain opts)
        n (count script)]
    (loop [i 0]
      (if (< i n)
        (do (vreset! (:step ctx) i)
            (if (get opts :trace) (println "  op" i (js/kr.memory_pages) (show (nth script i))) 0)
            (exec! ctx (nth script i))
            (recur (inc i)))
        0))
    (finish! ctx)))

;; the verdict of a played script: every held value intact, the atom's value the model's, every outcome the model's,
;; the program's own held values (`defaults`, `held-blob`) intact — else a report of what is not, and false
(defn clean? [label ctx]
  (let [held @(:held ctx)
        n (count held)
        U (:U ctx)
        bad (loop [i 0 out []]
              (if (< i n)
                (let [e (nth held i)]
                  (recur (inc i) (if (safe-same? U (nth e 2) (nth e 3)) out (conj out e))))
                out))
        now (if (safe-same? U @(:a ctx) @(:model ctx)) (safe-same? U @(:b ctx) @(:bmodel ctx)) false)
        notes @(:notes ctx)
        GU (universe 0)                                  ;; the program's own values are map-domain values
        globals (if (safe-same? GU defaults defaults-model) (safe-same? GU held-blob held-blob-model) false)
        ok (if (empty? bad) (if now (if (empty? notes) globals false) false) false)]
    (if ok
      true
      (do (println "  ORACLE" label "—" n "held," (count bad) "not intact; the atoms = the models:" now
                   "; the program's own held values intact:" globals)
          (doseq [m (take 6 notes)] (println "    " m))
          (doseq [e (take 6 bad)] (println "     held" (nth e 0) "at step" (nth e 1) "expected" (show (nth e 3))))
          false))))
(defn oracle [label domain opts script] (clean? label (play! domain opts script)))

;; ══ SEEDED SCRIPTS: xorshift32 from a fixed seed, n draws from a weighted table of op builders ═════════════════════
(defn xs32 [x]
  (let [x (bit-xor x (bit-shift-left x 13))
        x (bit-xor x (unsigned-bit-shift-right x 17))]
    (bit-xor x (bit-shift-left x 5))))
(defn rng [seed]
  (let [s (volatile! seed)]
    (fn [n] (vswap! s xs32) (mod (unsigned-bit-shift-right @s 1) n))))
;; each table row [weight (fn [r] op)], r the generator
(defn gen [seed n table]
  (let [r (rng seed)
        total (reduce + (map first table))]
    (loop [i 0 out []]
      (if (< i n)
        (let [x (r total)
              b (loop [j 0 acc 0]
                  (let [row (nth table j)
                        acc2 (+ acc (nth row 0))]
                    (if (< x acc2) (nth row 1) (recur (inc j) acc2))))]
          (recur (inc i) (conj out (b r))))
        out))))

;; a value for a free key: a cached int, a boxed one, a negative, a keyword, a literal, small collections the program
;; holds (the op carries them)
(defn rval [r]
  (case (r 9)
    0 (r 1000) 1 (+ 5000 (r 90000)) 2 (- 0 (r 500)) 3 :kw 4 "lit"
    5 [1 2 (r 9)] 6 {:p (r 9)} 7 #{(r 5)} (keyword (str "k" (r 4)))))
(defn rfree [r] (nth FREE (r 12)))

;; THE MAP TABLE — every op kind of the map domain but the validators'
(def map-ops
  [[14 (fn [r] [:stmt :assoc (rfree r) (rval r)])]
   [6 (fn [r] [:stmt :assoc (r 8) (r 1000)])]
   [5 (fn [r] [:stmt :dissoc (rfree r)])]
   [6 (fn [r] [:stmt-g :update (r 8) :inc])]
   [2 (fn [r] [:stmt-g :update (r 8) :inc-closure])]
   [3 (fn [r] [:stmt :assoc-in [(+ 8 (r 4)) :x] (r 1000)])]
   [3 (fn [r] [:stmt-g :update-in [(+ 8 (r 4)) :y] :inc])]
   [3 (fn [r] [:stmt :conj [(rfree r) (rval r)]])]
   [6 (fn [r] [:val :assoc (rfree r) (rval r)])]
   [2 (fn [r] [:val-g :update (r 8) :inc])]
   [2 (fn [r] [:val-drop :assoc (r 8) (r 1000)])]
   [10 (fn [r] [:deref])]
   [2 (fn [r] [:fn :id])]
   [2 (fn [r] [:fn :assoc (rfree r) (rval r)])]
   [2 (fn [r] [:fn :embed-strip (rfree r)])]
   [2 (fn [r] [:fn :keep (rfree r) (rval r)])]
   [1 (fn [r] [:fn :throw-keep])]
   [1 (fn [r] [:fn :throw-it])]
   [3 (fn [r] [:fn :held (r 1000)])]
   [1 (fn [r] [:fn :fresh])]
   [1 (fn [r] [:fn :merge-defaults])]
   [1 (fn [r] [:fn :nested])]
   [1 (fn [r] [:fn :deref-inside (rfree r) (rval r)])]
   [1 (fn [r] [:stmt-deref (rfree r) (rval r)])]
   [1 (fn [r] [:cas-reentry (r 1000)])]
   [1 (fn [r] [:b-reset-held (r 1000)])]
   [1 (fn [r] [:b-churn (+ 1 (r 20))])]
   [1 (fn [r] [:b-deref])]
   [1 (fn [r] [:fnv :assoc (rfree r) (rval r)])]
   [2 (fn [r] [:reset-held (r 1000)])]
   [1 (fn [r] [:reset-fresh])]
   [2 (fn [r] [:cas-won :assoc (rfree r) (rval r)])]
   [1 (fn [r] [:cas-stale (r 1000)])]
   [1 (fn [r] [:cas-race :assoc (rfree r) (rval r)])]
   [1 (fn [r] [:cas-fresh])]
   [1 (fn [r] [:blob (rfree r) (r 100)])]
   [1 (fn [r] [:val-blob (rfree r) (r 100)])]
   [1 (fn [r] [:blob-kept (rfree r) (r 100)])]
   [1 (fn [r] [:stmt :assoc (rfree r) held-blob])]])
;; for a 324-entry map: no merge (a `merge` over it allocates ~35 MB, MEASURED here) and no embedded copies of it
(def bulk-ops
  [[14 (fn [r] [:stmt :assoc (rfree r) (rval r)])]
   [6 (fn [r] [:stmt :assoc (r 8) (r 1000)])]
   [5 (fn [r] [:stmt :dissoc (rfree r)])]
   [6 (fn [r] [:stmt-g :update (r 8) :inc])]
   [3 (fn [r] [:stmt :assoc-in [(+ 8 (r 4)) :x] (r 1000)])]
   [6 (fn [r] [:val :assoc (rfree r) (rval r)])]
   [2 (fn [r] [:val-drop :assoc (r 8) (r 1000)])]
   [10 (fn [r] [:deref])]
   [2 (fn [r] [:fn :assoc (rfree r) (rval r)])]
   [2 (fn [r] [:fn :keep (rfree r) (rval r)])]
   [1 (fn [r] [:fn :throw-it])]
   [3 (fn [r] [:fn :held (r 1000)])]
   [1 (fn [r] [:fn :nested])]
   [2 (fn [r] [:reset-held (r 1000)])]
   [2 (fn [r] [:cas-won :assoc (rfree r) (rval r)])]
   [1 (fn [r] [:cas-race :assoc (rfree r) (rval r)])]
   [1 (fn [r] [:blob (rfree r) (r 100)])]
   [1 (fn [r] [:val-blob (rfree r) (r 100)])]])
(def watch-ops
  [[1 (fn [r] [:watch :keep])] [1 (fn [r] [:unwatch :keep])]
   [1 (fn [r] [:watch :write])] [1 (fn [r] [:unwatch :write])]
   [1 (fn [r] [:watch :deref-keep])] [1 (fn [r] [:unwatch :deref-keep])]])
;; THE SET TABLE — conj / disj of members 0..63 (the second atom and re-entries as in the others)
(def set-ops
  [[16 (fn [r] [:stmt :conj (r 64)])]
   [12 (fn [r] [:stmt :disj (r 64)])]
   [5 (fn [r] [:val :conj (r 64)])]
   [3 (fn [r] [:val :disj (r 64)])]
   [10 (fn [r] [:deref])]
   [2 (fn [r] [:fn :keep-vec (r 64)])]
   [1 (fn [r] [:fn :throw-keep])]
   [1 (fn [r] [:fn :throw-it])]
   [3 (fn [r] [:fn :held (r 1000)])]
   [1 (fn [r] [:fn :fresh])]
   [1 (fn [r] [:fn :nested])]
   [2 (fn [r] [:reset-held (r 1000)])]
   [1 (fn [r] [:cas-reentry (r 1000)])]
   [2 (fn [r] [:cas-won :conj (r 64)])]
   [1 (fn [r] [:cas-stale (r 1000)])]
   [1 (fn [r] [:cas-race :disj (r 64)])]
   [1 (fn [r] [:b-reset-held (r 1000)])]
   [1 (fn [r] [:b-churn (+ 1 (r 20))])]
   [1 (fn [r] [:b-deref])]])
;; THE VECTOR TABLE — conj / pop / assoc / update (an index past the end throws, in the model too)
(def vec-ops
  [[20 (fn [r] [:stmt :conj (r 1000)])]
   [8 (fn [r] [:stmt :pop])]
   [6 (fn [r] [:stmt :assoc (r 70) (rval r)])]
   [4 (fn [r] [:stmt-g :update (r 70) :inc])]
   [5 (fn [r] [:val :conj (r 1000)])]
   [2 (fn [r] [:val :pop])]
   [10 (fn [r] [:deref])]
   [2 (fn [r] [:fn :keep-vec (r 1000)])]
   [1 (fn [r] [:fn :throw-keep])]
   [1 (fn [r] [:fn :throw-it])]
   [3 (fn [r] [:fn :held (r 1000)])]
   [1 (fn [r] [:fn :fresh])]
   [1 (fn [r] [:fn :nested])]
   [2 (fn [r] [:reset-held (r 1000)])]
   [1 (fn [r] [:cas-reentry (r 1000)])]
   [1 (fn [r] [:b-reset-held (r 1000)])]
   [1 (fn [r] [:b-churn (+ 1 (r 20))])]
   [1 (fn [r] [:b-deref])]
   [1 (fn [r] [:reset-val []])]
   [2 (fn [r] [:cas-won :conj (r 1000)])]
   [1 (fn [r] [:cas-stale (r 1000)])]
   [1 (fn [r] [:cas-race :conj (r 1000)])]])

;; ══ THE SEEDED RUNS WITH WATCHES ════════════════════════════════════════════════════════════════════════════════════
(deftest seeded-map-scripts-with-watches
  (dotimes [s 5]
    (is (oracle (str "map with watches, seed " (+ 200 s)) map-domain {} (gen (+ 200 s) 400 (into map-ops watch-ops))))))
(deftest seeded-vector-scripts-with-watches
  (dotimes [s 4]
    (is (oracle (str "vector with watches, seed " (+ 300 s)) vec-domain {:n 40 :churn 300}
                (gen (+ 300 s) 400 (into vec-ops watch-ops))))))
(deftest seeded-set-scripts-with-watches
  (dotimes [s 2]
    (is (oracle (str "set with watches, seed " (+ 650 s)) set-domain {:churn 600} (gen (+ 650 s) 400 (into set-ops watch-ops))))))
(deftest seeded-long-scripts-with-watches
  (is (oracle "map with watches, 800 ops, seed 950" map-domain {} (gen 950 800 (into map-ops watch-ops))))
  (println "  memory after the seeded runs:" (js/kr.memory_pages) "pages"))
