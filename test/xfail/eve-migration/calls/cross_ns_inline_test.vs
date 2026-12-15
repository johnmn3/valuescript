;; gaps: EVM-8 · constraints: EM1/C2
;; EM1 C2 (EVM-8) — a small leaf defn of ANOTHER namespace inlines: its body is copied to the call with its names
;; resolved in its own namespace, and a parameter it uses in result position is read unboxed. The leaf namespace below is
;; eve.int32's adapter as written (eve's adapters/int32/vs/src/eve/int32.vs: i32 · imul · rotl · ushr), and the caller's
;; loop is eve's node hash, Murmur3_x86_32 (eve's src/eve/hamt_util.cljc portable-hash-bytes) over a byte array, read as
;; eve reads it (eve.host's aget / alength are clojure.core's).
;;
;; The bar (the brief's C2): a call of the leaf from another namespace compiles to no call — the loop costs the empty
;; loop plus the leaf's instructions, and keeps no slab — so the cross-namespace imul loop is within 2x the same loop
;; written inline in the caller's namespace, and the hash of a 10-byte key keeps 0 B. The disassembly the brief names is
;; the work's receipt; this file holds the costs and the answers.
;;
;; Expected values: babashka v1.13.226 (Clojure semantics) over the same definitions, but for one row: unchecked-multiply-int
;; of an operand past the int range multiplies its low 32 bits (i32.wrap_i64, then i32.mul) since type-system unit N
;; (docs/type-system/UN-one-number-system.md §2.1 D4; John's ruling, 2026-12-11). Before: the JVM's ArithmeticException
;; ("integer overflow", RT.intCast).
;;
;; RED by design on the committed builder (4fdc2474, 2026-10-19 ET): THE INLINER copies same-namespace templates only,
;; so each eve.int32 call is a call by name over boxes — p4's Murmur3 row 8,100 ns and 800 B kept (EM1 §1).

;; the leaf namespace names vs.memstat too: the launcher composes a file's prelude from its FIRST ns form's requires
;; (vs-wasm-leg requires_of), so the caller's own require below would leave vs.memstat out of the program — MEASURED on
;; gen-1 (EM1, 2026-10-19): `unresolved callee vs.memstat/lap!`, WALLED at form 25
(ns eve-migration.calls.int32-leaf
  (:require [vs.memstat]))

(defn i32 [x] (long (unchecked-int x)))
(defn imul [a b] (long (unchecked-multiply-int (unchecked-int a) (unchecked-int b))))
(defn rotl [x r]
  (let [x (bit-and x 0xFFFFFFFF)]
    (long (unchecked-int (bit-or (bit-shift-left x r) (unsigned-bit-shift-right x (- 32 r)))))))
(defn ushr [x n] (unsigned-bit-shift-right (bit-and x 0xFFFFFFFF) n))

(ns eve-migration.calls.cross-ns-inline-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn murmur3
  "eve's portable-hash-bytes over a byte array, its int32 ops eve-migration.calls.int32-leaf's"
  [bs]
  (let [len (alength bs)
        nblocks (eve-migration.calls.int32-leaf/ushr len 2)]
    (loop [i 0 h 0]
      (if (< i nblocks)
        (let [j (* i 4)
              k (bit-or (bit-or (bit-and (aget bs j) 0xFF) (bit-shift-left (bit-and (aget bs (+ j 1)) 0xFF) 8))
                        (bit-or (bit-shift-left (bit-and (aget bs (+ j 2)) 0xFF) 16)
                                (bit-shift-left (bit-and (aget bs (+ j 3)) 0xFF) 24)))
              k (eve-migration.calls.int32-leaf/imul k 0xcc9e2d51)
              k (eve-migration.calls.int32-leaf/rotl k 15)
              k (eve-migration.calls.int32-leaf/imul k 0x1b873593)
              h (bit-xor h k)
              h (eve-migration.calls.int32-leaf/rotl h 13)
              h (eve-migration.calls.int32-leaf/imul h 5)
              h (+ h 0xe6546b64)]
          (recur (inc i) (eve-migration.calls.int32-leaf/i32 h)))
        (let [t (* nblocks 4)
              r (bit-and len 3)
              k (cond (== r 3) (bit-or (bit-or (bit-and (aget bs t) 0xFF) (bit-shift-left (bit-and (aget bs (+ t 1)) 0xFF) 8))
                                       (bit-shift-left (bit-and (aget bs (+ t 2)) 0xFF) 16))
                      (== r 2) (bit-or (bit-and (aget bs t) 0xFF) (bit-shift-left (bit-and (aget bs (+ t 1)) 0xFF) 8))
                      (== r 1) (bit-and (aget bs t) 0xFF)
                      :else 0)
              h (if (pos? r)
                  (bit-xor h (eve-migration.calls.int32-leaf/imul
                               (eve-migration.calls.int32-leaf/rotl (eve-migration.calls.int32-leaf/imul k 0xcc9e2d51) 15)
                               0x1b873593))
                  h)
              h (bit-xor h len)
              h (bit-xor h (eve-migration.calls.int32-leaf/ushr h 16))
              h (eve-migration.calls.int32-leaf/imul h 0x85ebca6b)
              h (bit-xor h (eve-migration.calls.int32-leaf/ushr h 13))
              h (eve-migration.calls.int32-leaf/imul h 0xc2b2ae35)
              h (bit-xor h (eve-migration.calls.int32-leaf/ushr h 16))]
          (eve-migration.calls.int32-leaf/i32 h))))))

;; the same mixing step through the leaf namespace, and written in place
(defn mix-leaf [k] (loop [i 0 h 0] (if (< i k) (recur (inc i) (eve-migration.calls.int32-leaf/imul (eve-migration.calls.int32-leaf/rotl (bit-xor h i) 13) 5)) h)))
(defn mix-here [k]
  (loop [i 0 h 0]
    (if (< i k)
      (recur (inc i)
             (let [x (bit-and (bit-xor h i) 0xFFFFFFFF)
                   r (long (unchecked-int (bit-or (bit-shift-left x 13) (unsigned-bit-shift-right x 19))))]
               (long (unchecked-multiply-int (unchecked-int r) (unchecked-int 5)))))
      h)))
(defn hash-loop [k bs] (loop [i 0 s 0] (if (< i k) (recur (inc i) (murmur3 bs)) s)))

(def key10 (byte-array [2 107 49 50 51 0 1 2 3 4]))
(def n 200000)
(defn- now [] (System/nanoTime))
(defn- median3 [a b c] (nth (sort [a b c]) 1))
(defn- per-iter [f k] (let [t (fn [] (let [t0 (now)] (f) (quot (- (now) t0) k)))] (median3 (t) (t) (t))))

(deftest the-leaf-ops-answer-as-clojure
  (is (= -1739375305 (eve-migration.calls.int32-leaf/imul 7 0xcc9e2d51)))
  (is (= -1385537721 (eve-migration.calls.int32-leaf/imul -3 0x1b873593)))
  (is (= -67153019 (eve-migration.calls.int32-leaf/imul 123456789 987654321)))
  (is (= -2 (eve-migration.calls.int32-leaf/imul 0x7fffffff 2)))
  (is (= 32768 (eve-migration.calls.int32-leaf/rotl 1 15)))
  (is (= -1 (eve-migration.calls.int32-leaf/rotl -1 13)))
  (is (= 439041033 (eve-migration.calls.int32-leaf/rotl 0x12345678 7)))
  (is (= 3 (eve-migration.calls.int32-leaf/rotl 0x80000001 1)))
  (is (= -1 (eve-migration.calls.int32-leaf/i32 0x1ffffffff)))
  (is (= -430675100 (eve-migration.calls.int32-leaf/i32 0xe6546b64)))
  (is (= -2 (unchecked-multiply-int 0x1ffffffff 2)) "the operand's low 32 bits are -1"))

(deftest murmur3-answers-as-eve
  (is (= -1395680444 (murmur3 key10)))
  (is (= -1746826376 (murmur3 (byte-array [104 101 108 108 111 32 119 111 114]))))
  (is (= 0 (murmur3 (byte-array 0))))
  (is (= 92939802 (mix-leaf 1000)))
  (is (= 92939802 (mix-here 1000))))

(deftest a-leaf-of-another-namespace-costs-its-instructions
  (let [here (per-iter #(mix-here n) n)
        there (per-iter #(mix-leaf n) n)]
    (is (<= there (* 2 (max here 1))) (str "the leaf namespace's mix " there " ns an iteration, written in place " here " ns"))))

(deftest the-hash-keeps-nothing
  (m/lap!)
  (hash-loop 2000 key10)
  (let [[a f] (m/lap-bytes (m/lap!))]
    (is (= 0 (quot (- a f) 2000)) "Murmur3 of a 10-byte key keeps slab")))
