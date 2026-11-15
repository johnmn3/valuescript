(ns retire-reentry-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The escape mark's three conditions (vs/docs/reclaim/README.md §1; retire.vs WHAT ESCAPED): a version that enters
;; the atom's line is its own path copy or is marked (I1 — the re-entry rule), the mark only ever names a version the
;; atom held (I2), and every hand-out is marked or built from the marked version (I3). Each test below holds versions
;; across the protocol's paths — re-entry through each write row, and the validator's hand-outs that broke I2 / I3 —
;; then churns the atom so every released block is taken again, and reads what it holds back element by element.
;; Measured on 6bb84879a (README §2): §10.6's re-entry reads whole there (Phase 2 marks an unknown fn's result); the
;; validator cases P2, P3, P5 and their re-entry variant do not.

(defn- vecof [n] (vec (range n)))
(defn- table [n] (zipmap (range n) (range n)))
(defn- whole-vec? [v n] (and (= n (count v)) (every? (fn [i] (= i (nth v i :missing))) (range n))))
(defn- whole? [m n] (and (= n (count m)) (every? (fn [i] (= i (get m i :missing))) (range n))))
(defn- churn! [a n] (dotimes [i n] (swap! a assoc (mod i 300) (mod i 1000))))
(defn- churn-vec! [a n] (dotimes [i n] (swap! a conj i)))
;; ordinary allocations of the classes a released root, path node, tail or leaf sat in
(defn- reuse! []
  (let [b (atom [])]
    (dotimes [i 300] (reset! b (vecof 40)))
    (dotimes [i 300] (reset! b (table 40)))
    (count @b)))

;; FIXES-sf3-f22.md §10.6, verbatim in shape: the version re-enters through a swap fn the protocol does not know
(deftest reentry-through-an-unknown-swap-fn
  (let [a (atom (vecof 40))
        s @a]
    (swap! a conj 100)
    (swap! a conj 101)
    (let [m2 @a]
      (swap! a (fn [_] s))
      (swap! a conj 1)
      (churn-vec! a 50)
      (reuse!)
      (is (whole-vec? s 40))
      (is (= 39 (nth s 39 :missing)))
      (is (= [100 101] (subvec m2 40 42)))
      (is (whole-vec? (subvec m2 0 40) 40)))))

;; the same, with its value taken (swap! in a value position)
(deftest reentry-in-a-value-position
  (let [a (atom (table 300))
        s @a]
    (churn! a 500)
    (let [m2 @a
          r (swap! a (fn [_] s))]
      (churn! a 3000)
      (reuse!)
      (is (identical? r s))
      (is (whole? s 300))
      (is (= 300 (count m2))))))

;; README §2 P4: through reset!
(deftest reentry-through-reset!
  (let [a (atom (table 300))]
    (churn! a 10)
    (let [s @a
          snap (pr-str s)]
      (churn! a 10)
      (let [m2 @a]
        (churn! a 10)
        (reset! a s)
        (churn! a 3000)
        (reuse!)
        (is (whole? s 300))
        (is (= snap (pr-str s)))
        (is (= 300 (count m2)))))))

;; through a won compare-and-set!
(deftest reentry-through-compare-and-set!
  (let [a (atom (table 300))
        s @a]
    (churn! a 500)
    (is (true? (compare-and-set! a @a s)))
    (churn! a 3000)
    (reuse!)
    (is (whole? s 300))))

;; two versions re-entering in turn, each after the mark moved on
(deftest reentry-twice-while-the-mark-moves
  (let [a (atom (table 300))
        s1 @a]
    (churn! a 400)
    (let [s2 @a
          snap2 (pr-str s2)]
      (churn! a 400)
      (swap! a (fn [_] s1))
      (churn! a 400)
      (reset! a s2)
      (churn! a 400)
      (swap! a (fn [_] s1))
      (churn! a 3000)
      (reuse!)
      (is (whole? s1 300))
      (is (= snap2 (pr-str s2))))))

;; a version a watch was handed, re-entering after the watch is removed
(deftest reentry-of-a-version-a-watch-kept
  (let [a (atom (table 300))
        seen (atom [])]
    (add-watch a :log (fn [k r old new] (swap! seen conj old)))
    (dotimes [i 5] (swap! a assoc i :w))
    (remove-watch a :log)
    (let [olds @seen
          snaps (mapv pr-str olds)]
      (churn! a 200)
      (reset! a (first olds))
      (churn! a 3000)
      (reuse!)
      (is (= 5 (count olds)))
      (is (= snaps (mapv pr-str olds)))
      (is (whole? (first olds) 300)))))

;; a one-shot watch — it removes itself, then keeps the version it was handed as `old`: by the time the write's retire
;; runs the atom is no longer watched (README §2, found by reading)
(deftest a-one-shot-watch-keeps-old
  (let [a (atom (table 300))
        seen (atom nil)]
    (churn! a 10)
    (let [snap (pr-str @a)]
      (add-watch a :once (fn [k r old new] (remove-watch r k) (reset! seen old)))
      (swap! a assoc 0 :x)
      (churn! a 3000)
      (reuse!)
      (is (whole? @seen 300))
      (is (= snap (pr-str @seen))))))

;; README §2 P2: a version held across a write the validator accepts — the candidate was the mark, so the retire of
;; the held version kept only what the candidate reaches (not its root, not the path the write replaced)
(deftest a-held-deref-across-a-validated-write
  (let [a (atom (table 300))]
    (churn! a 10)
    (set-validator! a (fn [v] (map? v)))
    (let [s @a
          snap (pr-str s)]
      (swap! a assoc 0 :x)
      (set-validator! a nil)
      (churn! a 3000)
      (reuse!)
      (is (whole? s 300))
      (is (= snap (pr-str s))))))

(deftest a-held-vector-across-a-validated-conj
  (let [a (atom (vecof 40))]
    (set-validator! a (fn [v] (vector? v)))
    (let [s @a]
      (swap! a conj 40)
      (set-validator! a nil)
      (swap! a pop)
      (churn-vec! a 50)
      (reuse!)
      (is (whole-vec? s 40)))))

;; README §2 P3: set-validator! hands the validator the atom's value; one that keeps it holds a version nobody marked
(deftest set-validator!-hands-a-marked-version
  (let [a (atom (table 300))
        seen (atom nil)]
    (churn! a 10)
    (set-validator! a (fn [v] (when (nil? @seen) (reset! seen v)) true))
    (set-validator! a nil)
    (churn! a 3000)
    (reuse!)
    (is (whole? @seen 300))))

;; README §2 P5: the validator rejects a candidate — the candidate stayed the mark, a value the atom never held, and
;; the next write released the version the atom kept
(deftest a-held-version-across-a-rejected-candidate
  (let [a (atom (vecof 40))]
    (set-validator! a (fn [v] (< (count v) 41)))
    (let [s @a]
      (is (= :rejected (try (swap! a conj 7) (catch Exception e :rejected))))
      (set-validator! a nil)
      (swap! a pop)
      (churn-vec! a 50)
      (reuse!)
      (is (whole-vec? s 40)))))

;; re-entry meets the validator: the re-entered version was the mark until a rejected candidate displaced it
(deftest reentry-then-a-rejected-candidate
  (let [a (atom (vecof 40))
        s @a]
    (swap! a conj 100)
    (swap! a conj 101)
    (let [m2 @a]
      (swap! a (fn [_] s))
      (set-validator! a (fn [v] (< (count v) 41)))
      (is (= :rejected (try (swap! a conj 7 8) (catch Exception e :rejected))))
      (set-validator! a nil)
      (swap! a conj 1)
      (churn-vec! a 50)
      (reuse!)
      (is (whole-vec? s 40))
      (is (= 42 (count m2))))))

;; a validator that keeps every value it is handed: set-validator! hands it the atom's value once (its check), then
;; each write's candidate, which was the atom's value for one write — and the next write's retire took it as the
;; replaced version
(deftest every-candidate-a-validator-keeps
  (let [a (atom (table 300))
        kept (atom [])]
    (churn! a 10)
    (set-validator! a (fn [v] (swap! kept conj v) true))
    (dotimes [i 50] (swap! a assoc (mod i 300) (- i)))
    (set-validator! a nil)
    (churn! a 3000)
    (reuse!)
    (let [ks @kept]
      (is (= 51 (count ks)))
      (is (whole? (first ks) 300))
      (is (every? (fn [m] (= 300 (count m))) ks))
      (is (every? (fn [i] (= (- i) (get (nth ks (+ i 1)) (mod i 300)))) (range 50)))
      (is (every? (fn [m] (every? (fn [k] (contains? m k)) (range 300))) ks)))))

;; a validator the protocol knows (a core predicate) is handed its candidate unmarked: the atom it guards reclaims as
;; an unguarded one does, and a version held across its writes stays whole
(deftest a-core-predicate-validator-reclaims
  (let [a (atom (table 300))
        _ (churn! a 10)
        _ (set-validator! a map?)
        s @a
        p0 (js/kr.memory_pages)]
    (dotimes [i 20000] (swap! a assoc (mod i 300) (mod i 1000)))
    (is (< (- (js/kr.memory_pages) p0) 160))
    (is (whole? s 300))
    (is (= :rejected (try (reset! a [1]) (catch Exception e :rejected))))
    (is (map? @a))))

;; after a validator episode the PENDING bit resolves at the next write, and the atom reclaims again
(deftest reclaiming-resumes-after-a-validator
  (let [a (atom (table 300))
        kept (atom nil)]
    (churn! a 10)
    (set-validator! a (fn [v] (reset! kept v) true))
    (dotimes [i 10] (swap! a assoc i :v))
    (set-validator! a nil)
    (let [p0 (js/kr.memory_pages)]
      (dotimes [i 20000] (swap! a assoc (mod i 300) (mod i 1000)))
      (is (< (- (js/kr.memory_pages) p0) 160)))
    (is (= 300 (count @kept)))
    (is (= :v (get @kept 9)))))
