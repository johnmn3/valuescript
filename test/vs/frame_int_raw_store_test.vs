(ns frame-int-raw-store-test
  "The scoped frame-store arm (wasm/backend.vs, jit_wasm.vs's twin; U1.1): `frame-set-slot-int` of a value the emitter
   KNOWS is a raw number (static machine type i32: bit ops, compares, frame-slot-int reads, i32 locals) is a plain
   i32.store with no custody leg; every other -int value may be a block and still rides r.ss (the leg holds it).
   No .vs surface reads a block's tally count (tally_count is a kernel export with no prog: row), so the stranger pin
   is the strongest census observable: stranger rounds (a raw number equal to a live block's offset, stored through
   the int setter) against control rounds (a small number) must not grow the census by a block per round more.
   WHAT IT DOES NOT PROVE: on the shipped pair (every -int on r.ss) it also passes — MEASURED there, 2,000 rounds
   each: control +8,092 blocks, stranger +6,108 — because each round's own blocks stay live inside this test either
   way, so a held stranger is not separable. The plain store itself is proven by the bytes: a record whose -int
   values are i32-typed (vs.jit.wasm-builder/-wasm-buffer-slab-byte) has no `call r.ss` feeding that store. The other two pins are the shapes the
   arm's custody exists for: `(let [a 1] a)` (MEASURED before the int custody: it trapped in w5-demote-slots-of, a
   sub-vector appended inside a scope with no hold) and a block stored through the int setter that must survive."
  (:require [clojure.test :refer [deftest is testing]]))

(def TK 0x52415753)   ;; 'RAWS' — a typekey nothing dispatches on

(defn- used-blocks [] (reduce + 0 (map :usedBlocks (vs.core/get-slab-census))))

;; one round: a live block b, its offset read back as a raw i32 (frame-slot-int), stored into another frame through
;; the int setter with an i32-typed value (bit-or) — the plain store when the value is statically a number. The control
;; round is the same round storing a small number (no block has that offset), so what the round itself leaves in the
;; census cancels and the difference is the stranger's hold alone
(defn- round [stranger?]
  (let [b (frame-create TK 4)
        h (frame-create TK 1)]
    (frame-set-slot-offset h 0 b)
    (let [off (frame-slot-int h 0)
          w (if stranger? (bit-or off 0) (bit-or 7 0))
          s (frame-create TK 1)]
      (frame-set-slot-int s 0 w)
      (= (frame-slot-int s 0) w))))

(defn- growth [stranger? n]
  (let [before (used-blocks)
        ok (loop [i 0 ok true] (if (< i n) (recur (inc i) (and ok (round stranger?))) ok))]
    [ok (- (used-blocks) before)]))

(deftest a-raw-word-equal-to-a-block-offset-holds-nothing
  (round true) (round false)
  (let [n 2000
        [ok0 g0] (growth false n)
        [ok1 g1] (growth true n)]
    (is (and ok0 ok1) "the word reads back as stored")
    (is (< (- g1 g0) (quot n 2)) (str "stranger rounds grew the census by " g1 " blocks, control rounds by " g0
                                       ", over " n " rounds each"))))

(defn- put-int [f x] (frame-set-slot-int f 0 x) f)

(deftest the-int-setter-still-holds-a-block
  (testing "the measured UAF shape"
    (is (= 1 (let [a 1] a)))
    (is (= [[1 2] [3]] (conj [[1 2]] [3]))))
  (testing "a block stored through the int setter (an unknown-typed value: r.ss) survives its scope"
    (let [f (put-int (frame-create TK 1) (vec (range 3)))]
      (dotimes [_ 200] (vec (range 50)))
      (is (= [0 1 2] (frame-slot-offset f 0))))))
