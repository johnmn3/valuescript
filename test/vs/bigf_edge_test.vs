;; THE BIGF'S ONE EDGE (kernel tally.vs tl_edges). The compiler reads an integer token past a long, written without its N,
;; as a BIGF: a FLOAT64 box of the nearest double that names the token's BIGINT block @+24 (program_runtime.vs int_tok).
;; The tally held a FLOAT64 box as a leaf, so once a unit's exact numbers became freeable (2db3917f477, 2026-12-05) the
;; reading unit's toss freed the BIGINT under a BIGF that a holder kept, and the literal read whatever took the block.
;; MEASURED before (pair 7e9b17a4afec7c58, 2026-12-25): `vs -e '9223372036854775808'` printed a piece of the program's own
;; text; every file with such a literal failed to compile or read a wrong number.
;; This file makes the BIGF as the compiler's reader does (the read mark clear), so it compiles on a builder that has the
;; defect and names the kernel's part alone; the literals themselves are big_literal_positions_test.vs.
(ns bigf-edge-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- bigf
  "the compiler's reading of the integer token s: rt-int-token with the program's read mark clear"
  [s]
  (let [mark (vs.core/rt-read-mark 0)
        b (vs.core/rt-int-token s 1.0e19)]
    (vs.core/rt-read-mark mark)
    b))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(defn- unheld [] (nth (:counters (m/tally)) 6))

(defn- in-unit [f]
  (let [u (vs.core/rt-unit-begin) r (f)] (vs.core/rt-unit-end u) r))

(def kept (atom nil))

(defn- churn
  "units that make and let go blocks of a BIGINT's size class: a freed BIGINT is handed out again"
  [n]
  (loop [i 0 t 0]
    (if (< i n)
      (recur (inc i) (+ t (in-unit (fn [] (count (str "churn-" i "-0123456789"))))))
      t)))

(defn- keep-one!
  "a BIGF read in a unit that ends, kept by the atom"
  [s]
  (in-unit (fn [] (reset! kept [(bigf s)]) nil)))

(deftest the-token-is-a-bigf
  (testing "what this file holds is the compiler's box (kind 3) and its BIGINT the token's digits"
    (let [b (bigf "9223372036854775808")]
      (is (= 3 (vs.core/rt-litkind b)))
      (is (= "9223372036854775808N" (pr-str (vs.core/rt-bigf-bign b)))))))

(deftest a-kept-bigf-keeps-its-bigint
  (testing "the reading unit ended and its blocks were handed out again: the BIGINT is still the token's"
    (doseq [s ["9223372036854775808" "-9223372036854775809" "18446744073709551616"
               "1234567890123456789012345678901234567890"]]
      (keep-one! s)
      (is (pos? (churn 300)))
      (is (= (str s "N") (pr-str (vs.core/rt-bigf-bign (first @kept))))))))

(defn- keep-many!
  "n units, each replacing the kept BIGF"
  [n]
  (loop [i 0] (when (< i n) (keep-one! (str "9223372036854775808" i)) (recur (inc i)))))

(def u0 (unheld))
(def warm (do (keep-many! 50) (reset! kept nil) 1))
(def b0 (live-blocks))
(def many (do (keep-many! 2000) (reset! kept nil) 1))
(def b1 (live-blocks))
(def u1 (unheld))

(deftest a-dropped-bigf-gives-its-bigint-back
  (testing "two thousand kept and replaced BIGFs leave no block (one each when the edge is held and never dropped)"
    (is (= 1 warm many))
    (is (< (- b1 b0) 100)))
  (testing "no drop of a block no holder counts"
    (is (= 0 (- u1 u0)))))
