;; LEAVES A UNIT MAKES GO WITH ITS TOSS (tally.vs tl_freeable, tl_edges). A unit (rt-unit-begin / rt-unit-end: a server's
;; request) frees at its toss what it made and no holder took — every kind the tally reads. Two leaf kinds were not read:
;;   - THE BINARY VALUE (program_runtime.vs bin_new: a string leaf's layout under the type-CID 'byte'; TALLY_BIN_CID_LO).
;;     vs.base.wire's encode / decode make them. MEASURED before (2026-12-05, a 300-entry map's round trip a unit, the
;;     compiled program under wasmtime): +29,102 live blocks, ~2.5 regions and +98,924 B of class 15 a unit, never
;;     reused; with the arm patched into the same program: regions flat over 60 units.
;;   - THE EXACT NUMBERS (numtower.vs nt_lit: BIGINT 'bign', RATIO 'rato', BIGDEC 'bdec'; tl_exact_num). MEASURED before
;;     (2026-12-05, chat01's recorded Durable Object turns through aegis.broker.main/handle): the claim gate's signature
;;     arithmetic kept ~85,000 blocks a committed write; a second pass of the same turns claimed 43 more regions.
;; Live blocks are read BETWEEN top-level forms, as the retention probes read them; the unknown-kind count inside the form
;; that runs the units (a `def` makes a var, which the tally notes as a kind it does not read).
(ns leaf-unit-reclaim-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.wire :as w]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(defn- unknown-kinds [] (nth (:counters (m/tally)) 8))

(defn- wire-work []
  (let [v (into {} (map (fn [k] [(str "k" k) {:v (vec (range 20)) :s (apply str (repeat 50 "x"))}]) (range 300)))
        b (w/encode v)
        v2 (w/decode b)]
    (and (= v v2) (pos? (count b)))))

;; 256-bit arithmetic as a signature check does it: products and remainders of 77-digit numbers
(def p 57896044618658097711785492504343953926634992332820282019728792003956564819949N)   ;; 2^255 - 19
(defn- big-work []
  (loop [i 0 x 9N acc 0N]
    (if (< i 200)
      (recur (inc i) (mod (* x x) p) (mod (+ acc x) p))
      (and (< acc p) (pos? (compare p acc)) (= (mod (* 3N 4N) 5N) 2N) (= 1/3 (/ 2 6))))))

(defn- units [f n]
  (loop [i 0 ok true]
    (if (< i n)
      (let [u (vs.core/rt-unit-begin)
            r (f)]
        (vs.core/rt-unit-end u)
        (recur (inc i) (and ok r)))
      ok)))

(defn- unknown-during
  "the units run, and how many blocks of a kind the tally does not read were noted while they ran (read in this form:
   a `def` between forms makes a var, which is noted so)"
  [f n]
  (let [u0 (unknown-kinds) r (units f n) u1 (unknown-kinds)] [r (- u1 u0)]))

(def warm (and (units wire-work 3) (units big-work 3)))
(def b0 (live-blocks))
(def wire-run (unknown-during wire-work 20))
(def b1 (live-blocks))
(def big-run (unknown-during big-work 20))
(def b2 (live-blocks))

(deftest a-units-binaries-go-with-its-toss
  (testing "the round trip answers the value"
    (is (true? warm))
    (is (true? (first wire-run))))
  (testing "twenty units keep no binary: live blocks flat (+582,088 before)"
    (is (< (- b1 b0) 1000)))
  (testing "no binary is noted as a kind the tally does not read (582,040 before)"
    (is (= 0 (second wire-run)))))

(deftest a-units-exact-numbers-go-with-its-toss
  (testing "the arithmetic answers"
    (is (true? (first big-run))))
  (testing "twenty units of 256-bit products keep no BIGINT: live blocks flat (+16,463 before)"
    (is (< (- b2 b1) 1000)))
  (testing "no exact number is noted as a kind the tally does not read (8,140 before)"
    (is (= 0 (second big-run)))))
