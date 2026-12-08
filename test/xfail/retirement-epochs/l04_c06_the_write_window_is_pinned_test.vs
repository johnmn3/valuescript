;; gaps: RE-3 · constraints: L04/C6
;; vs-test-timeout: 180
(ns l04-c06-the-write-window-is-pinned-test
  "L04 C6 -- FAILS TODAY (R6: [0 0] -- no reader pinned inside the swap fn).

   Gap: RE-3. VSv1 core.js:3704-3714 (reset!: beginRead before atomDeref, endRead
   after the collect), :3885-3917 (swap!: the same window), :159-167 (deref:
   beginRead before the read, endRead in finally); epoch-gc/README.md:89 invariant 8
   (end-read AFTER retire-diff). The mesh-leg deref test is
   vs/wasm-threads/tests/progs/l04_c06_deref_pin_mesh.vs (runs under L05's harness)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- readers-at [e] (js/kr.retire_readers e))
(defn- caught [thunk] (try (thunk) :returned (catch :default e :threw)))
;; every epoch from c0 to now has no pinned reader: the write window's pin was released on every way out
(defn- no-pins-since? [c0] (every? zero? (map readers-at (range c0 (inc (js/kr.retire_epoch_current))))))
;; nothing pins an epoch behind the current one: the sweep's gate is open again (a leaked pin at e keeps
;; retire_min_safe_epoch <= e for the rest of the run, so nothing stamped after e - 2 is ever freed)
(defn- gate-open? [] (= (js/kr.retire_epoch_current) (js/kr.retire_min_safe_epoch)))

(deftest a-swap-fn-runs-under-the-writers-pin
  (testing "the writer holds a reader pin while the swap fn runs"
    (let [a (atom {:x 1})
          seen (volatile! -1)
          c0 (js/kr.retire_epoch_current)]
      (swap! a (fn [old]
                 (vreset! seen (readers-at (js/kr.retire_epoch_current)))
                 (assoc old :k 1)))
      (is (>= @seen 1) "a reader is pinned at the current epoch inside the swap fn")
      (is (= 0 (readers-at (js/kr.retire_epoch_current)))
          "the pin is released when the swap returns")
      (is (every? zero? (map readers-at (range c0 (inc (js/kr.retire_epoch_current)))))
          "no pin leaks on any epoch the write touched"))))

(deftest a-validator-runs-under-the-writers-pin
  (testing "the writer holds a reader pin while the validator runs"
    (let [a (atom {:x 1})
          seen (volatile! -1)
          c0 (js/kr.retire_epoch_current)]
      (set-validator! a (fn [v]
                          (vreset! seen (readers-at (js/kr.retire_epoch_current)))
                          true))
      (reset! a {:y 2})
      (is (>= @seen 1) "a reader is pinned at the current epoch inside the validator")
      (is (every? zero? (map readers-at (range c0 (inc (js/kr.retire_epoch_current)))))
          "no pin leaks on any epoch the write touched"))))

(deftest a-retried-swap-leaves-no-pin-behind
  (testing "a swap that loses and retries releases its pin before the retry"
    (let [a (atom {:x 1})
          c0 (js/kr.retire_epoch_current)]
      (swap! a (fn [old]
                 (swap! a assoc :inner 1)
                 (assoc old :k 2)))
      (is (= 2 (:k @a)) "the outer swap eventually won")
      (is (every? zero? (map readers-at (range c0 (inc (js/kr.retire_epoch_current)))))
          "no pin leaks on any epoch the retried write touched"))))

;; B3 (audit of 4cea6776c): the pin is released on a throw too. VSv1 core.js:3885-3917 holds beginRead..endRead
;; with the endRead in a finally; prog-h-state-aset and compare-and-set!--3 do, and so must the swap! drivers
;; prog-h-state-swap-pair! (a swap fn the protocol does not know) and prog-h-state-commit-loop! (one it knows).
;; Each deftest pairs the "no pin left" assertion with a positive one (a pin WAS taken inside the window,
;; or the throw reached the caller), so it cannot pass vacuously on a build that never pins.

(deftest a-throwing-unknown-swap-fn-releases-the-writers-pin
  (testing "swap-pair!: apply-fn throws after the writer pinned"
    (let [a (atom {:x 1})
          seen (volatile! -1)
          c0 (js/kr.retire_epoch_current)
          r (caught (fn []
                      (swap! a (fn [old]
                                 (vreset! seen (readers-at (js/kr.retire_epoch_current)))
                                 (throw (ex-info "boom" {:old old}))))))]
      (is (= :threw r) "the swap fn's throw reaches the caller")
      (is (>= @seen 1) "a reader was pinned while the swap fn ran")
      (is (= 0 (readers-at (js/kr.retire_epoch_current))) "no reader is left at the current epoch")
      (is (no-pins-since? c0) "no pin leaks on any epoch the write touched")
      (is (= {:x 1} @a) "a throwing swap fn writes nothing"))))

(deftest a-throwing-known-swap-fn-releases-the-writers-pin
  (testing "commit-loop!: a known fn (inc) throws on a non-number after the writer pinned"
    (let [a (atom nil)
          c0 (js/kr.retire_epoch_current)
          r (caught (fn [] (swap! a inc)))]
      (is (= :threw r) "(inc nil) throws through the swap!")
      (is (= 0 (readers-at (js/kr.retire_epoch_current))) "no reader is left at the current epoch")
      (is (no-pins-since? c0) "no pin leaks on any epoch the write touched")
      (is (nil? @a) "a throwing swap fn writes nothing"))))

(deftest a-rejecting-validator-releases-the-writers-pin
  (testing "commit-loop!: the validator rejects the value a known fn built"
    (let [a (atom {:x 1})
          seen (volatile! -1)
          _ (set-validator! a (fn [m] (vreset! seen (readers-at (js/kr.retire_epoch_current))) (< (count m) 2)))
          c0 (js/kr.retire_epoch_current)
          r (caught (fn [] (swap! a assoc :y 2)))]
      (is (= :threw r) "the rejection reaches the caller")
      (is (>= @seen 1) "a reader was pinned while the validator ran")
      (is (= 0 (readers-at (js/kr.retire_epoch_current))) "no reader is left at the current epoch")
      (is (no-pins-since? c0) "no pin leaks on any epoch the write touched")
      (is (= {:x 1} @a) "a rejected write writes nothing")))
  (testing "swap-pair!: the validator rejects the value an unknown fn built"
    (let [a (atom {:x 1})
          seen (volatile! -1)
          _ (set-validator! a (fn [m] (vreset! seen (readers-at (js/kr.retire_epoch_current))) (< (count m) 2)))
          c0 (js/kr.retire_epoch_current)
          r (caught (fn [] (swap! a (fn [m] (assoc m :y 2)))))]
      (is (= :threw r) "the rejection reaches the caller")
      (is (>= @seen 1) "a reader was pinned while the validator ran")
      (is (= 0 (readers-at (js/kr.retire_epoch_current))) "no reader is left at the current epoch")
      (is (no-pins-since? c0) "no pin leaks on any epoch the write touched")
      (is (= {:x 1} @a) "a rejected write writes nothing")))
  (testing "reset! and compare-and-set! (the shapes that already released in a finally)"
    (let [a (atom {:x 1})
          _ (set-validator! a (fn [m] (< (count m) 2)))
          c0 (js/kr.retire_epoch_current)
          r1 (caught (fn [] (reset! a {:x 1 :y 2})))
          r2 (caught (fn [] (compare-and-set! a @a {:x 1 :z 3})))]
      (is (= [:threw :threw] [r1 r2]) "both rejections reach the caller")
      (is (no-pins-since? c0) "no pin leaks on any epoch the writes touched"))))

(deftest reclamation-continues-after-a-throwing-write
  (testing "a write that threw does not hold the sweep's gate shut for the rest of the run"
    (let [a (atom {:x 1})
          seen (volatile! -1)
          _ (set-validator! a (fn [m] (vreset! seen (readers-at (js/kr.retire_epoch_current))) (not (contains? m :bad))))
          _ (caught (fn [] (swap! a (fn [old] (throw (ex-info "boom" {}))))))
          _ (caught (fn [] (swap! a assoc :bad 1)))]
      (is (>= @seen 1) "the second throw was a validator rejection under the writer's pin")
      (dotimes [i 4] (swap! a assoc :w i))
      (is (gate-open?) "after four committed writes nothing pins an epoch behind the current one"))))
