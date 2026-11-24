;; gaps: RE-14 · constraints: L04/C10 L04/C17
(ns retire-write-leak-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L17-retire (2026-10-15): what ONE WRITE leaves allocated, by size class -- the per-write blocks nothing frees. retire_size_class_test.vs
;; asserts the same census inside nine larger scenarios; this file is the minimal form, one write shape a deftest, so a regression
;; names its producer. Three producers were measured (program_runtime.vs, core.vs; the landing c26 builder 5d73e484 is RED on every row):
;;   - `leg:runtime.box-nil` minted a fresh 32-B NIL block (class 3) at every nil-valued `when` / `if` / literal: now ONE cached block;
;;   - the epoch pin token past 4,095 boxed through the direct-mapped memo, a new 32-B block (class 3) per epoch, and a won write
;;     advances the epoch: the protocol's pins now take the token in a cell of their own, freed with the pin (rt-epoch-pin / -unpin);
;;   - the protocol's guarded regions (`rt-try0 (fn [] ...)`) minted a closure block (64 B, class 4) a swap! attempt, two a reset!:
;;     now rt-try1/2/3 over the fn itself, no thunk.
;;   (js/kr.alloc_class_audit) — 32 entries: [0..14] live blocks of classes 0-14 (bitmap counts), [16..31] the regions each class owns

(defn audit [] (js/kr.alloc_class_audit))
(defn ldiff [x y] (mapv (fn [c] (- (nth y c) (nth x c))) (range 15)))
;; one audit's own blocks (its vector, the boxes of its numbers): the first audit is live in the second
(defn audit-cost [] (let [x (audit) y (audit)] (ldiff x y)))
;; warm twice (first-time fills: the small-int box cache fills each number the first time it is seen), then the live blocks a third
;; run gains, per class, less one audit's own
(defn growth [churn!]
  (churn!) (churn!)
  (let [cost (audit-cost)
        a0 (audit)]
    (churn!)
    (mapv - (ldiff a0 (audit)) cost)))
(def noise 64)   ;; 2,000 leaking writes would read in the thousands
(defn flat-3-4? [g] (and (<= (nth g 3) noise) (<= (nth g 4) 2)))

(def n 2000)
(def pool [:a :b :c 1 2 3])
(defn pv [i] (nth pool (mod i 6)))

(deftest a-nil-valued-when-leaves-nothing
  (let [g (growth (fn [] (dotimes [i n] (when (> 0 i) 1))))]
    (println "  nil-valued `when` x2000, live blocks gained by class 0-14:" g)
    (is (flat-3-4? g)))
  (let [g (growth (fn [] (dotimes [i n] (let [x (when (> 0 i) 1)] x))))]
    (is (flat-3-4? g)))
  (testing "nil is nil"
    (let [x (when (> 0 1) 1) y (if false 1)]
      (is (nil? x))
      (is (nil? y))
      (is (= x y))
      (is (= [nil nil] [x y])))))

(def kept (atom []))
(deftest a-closure-per-call-is-the-only-class-4-a-program-asks-for
  ;; the control: a closure a program makes and KEEPS is a value (class 4) -- the census sees it. Retargeted 2026-11-23
  ;; (stream 7): it was a capture-free (fn [a b] (+ a b)) made and dropped each iteration, and it relied on that block never
  ;; being released; MEASURED on CP17 (pair 9556c54e) the assertion failed (class 4 gained < 400 over 500 calls: the program
  ;; no longer keeps what it drops), so the control measured a leak, not the census. Now each closure captures i (a block a
  ;; call) and is kept: 34 passed, 0 failed on CP17.
  (let [g (growth (fn [] (dotimes [i 500] (let [f (fn [a] (+ a i))] (f 1) (swap! kept conj f)))))]
    (is (>= (nth g 4) 400))))

(deftest a-statement-swap-leaves-nothing
  (let [a (atom {0 0})
        g (growth (fn [] (dotimes [i n] (swap! a assoc 0 (pv i)))))]
    (println "  statement swap! assoc x2000:" g)
    (is (flat-3-4? g))
    (is (= {0 (pv 1999)} @a))))

;; (classes 3 and 4 only. The value form also leaves two class-7 blocks a write -- MEASURED 4,000 in 2,000 writes on the landed builder; by reading,
;; a swap! whose answer the program binds hands the new version out, so the version is marked (the escape mark, C10) and its retire keeps it. Not this
;; unit's: on the L17 open list.)
(deftest a-value-swap-leaves-nothing
  (let [a (atom {0 0})
        g (growth (fn [] (dotimes [i n] (let [x (swap! a assoc 0 (pv i))] x))))]
    (println "  value swap! assoc x2000:" g)
    (is (flat-3-4? g))
    (is (= {0 (pv 1999)} @a))))

(deftest a-swap-of-a-program-fn-leaves-nothing
  (let [a (atom {0 0})
        g (growth (fn [] (dotimes [i n] (swap! a (fn [m] (assoc m 0 (pv i)))))))]
    (println "  swap! of a closure x2000:" g)
    ;; the closure the PROGRAM wrote is its own value: one 64-B block an iteration, by design; the protocol adds none and no box
    (is (<= (nth g 3) noise))
    (is (<= (nth g 4) (+ n 2)))
    (is (= {0 (pv 1999)} @a))))

(deftest a-reset-leaves-nothing
  (let [a (atom [])
        g (growth (fn [] (dotimes [i n] (reset! a [(pv i)]))))]
    (println "  reset! x2000:" g)
    (is (flat-3-4? g))
    (is (= [(pv 1999)] @a))))

(deftest a-compare-and-set-leaves-nothing
  (let [a (atom 0)
        g (growth (fn [] (dotimes [i n] (let [v @a] (compare-and-set! a v 1)) (reset! a 0))))]
    (println "  compare-and-set! x2000:" g)
    (is (<= (nth g 3) noise))
    (is (<= (nth g 4) 2))))

(deftest a-conj-then-reset-refill-leaves-nothing
  (let [a (atom [])
        g (growth (fn [] (dotimes [r 50] (dotimes [j 40] (swap! a conj (pv j))) (reset! a []))))]
    (println "  50 refills of 40 conj + reset!:" g)
    (is (flat-3-4? g))
    (is (= [] @a))))

(deftest the-public-pin-pair-is-unchanged
  ;; js/kr.retire_begin_read / retire_end_read answer the epoch itself, comparable and readable after the end
  (let [e0 (js/kr.retire_epoch_current)
        p (js/kr.retire_begin_read)]
    (is (= e0 p))
    (is (= 1 (js/kr.retire_readers p)))
    (is (= 1 (js/kr.retire_end_read p)))
    (is (= 0 (js/kr.retire_readers p)))
    (is (= p e0))))

(deftest a-throwing-swap-fn-or-validator-releases-its-pin
  ;; the program-exception arm of the guarded regions (rt-try1/2/3 answer the marker, the pin is given back, the exception goes on): after a swap! fn that
  ;; throws, a validator that rejects, and the writes that follow, no reader is pinned -- the lowest pinned epoch is the current one -- and the atoms
  ;; are intact. One `let` of reads, no `is` between them (every `is` is itself a pinned write).
  (let [a (atom 0)
        r1 (try (swap! a (fn [_] (throw (ex-info "boom" {})))) (catch Exception e :caught))
        r2 (try (swap! a inc) (catch Exception e :bad))
        v (atom 0 :validator (fn [x] (if (> x 5) (throw (ex-info "no" {})) true)))
        r3 (try (reset! v 9) (catch Exception e :caught))
        r4 (try (swap! v inc) (catch Exception e :bad))
        r5 (try (swap! v (fn [x] (+ x 100))) (catch Exception e :caught))
        cur (js/kr.retire_epoch_current)
        lowest (js/kr.retire_min_safe_epoch)
        readers (js/kr.retire_readers cur)]
    (is (= :caught r1))
    (is (= 1 r2))
    (is (= :caught r3))
    (is (= 1 r4))
    (is (= :caught r5))
    (is (= 1 @v))
    (is (= 1 @a))
    (is (= cur lowest))
    (is (= 0 readers))))
