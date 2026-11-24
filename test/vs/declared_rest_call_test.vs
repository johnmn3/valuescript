(ns declared-rest-call-test
  (:require [clojure.test :refer [deftest is]]))

;; A call compiled BEFORE its defn — the name `declare`d — of a defn that the def transforms reframe: nine or more fixed
;; params ($wide_def: six-plus-rest) or a rest param ($va_mark). The def-index ($defindex) now sets the rest marks from
;; the reader shape before the unit's first form emits, so $va_call packs the early call as it packs a later one.
;; MEASURED before (2026-11-24, `vs run` and the native host alike; the native lane's arity9_repro.vs):
;; `(f9 1 … 9)` threw "Wrong number of args (9) passed to a fn" (12 args: (12)); `(v2 1 2 3)` answered [1 2 3] for
;; Clojure's [1 2 (3)]; `(v2 1 … 10)` threw (10); a wide variadic `(v9 1 … 8)` threw (8). Answers are Clojure 1.12's.

(declare f7 f8 f9 f12 v2 v9)

(defn call-f7 [] (f7 1 2 3 4 5 6 7))
(defn call-f8 [] (f8 1 2 3 4 5 6 7 8))
(defn call-f9 [] (f9 1 2 3 4 5 6 7 8 9))
(defn call-f12 [] (f12 1 2 3 4 5 6 7 8 9 10 11 12))
(defn call-v2-3 [] (v2 1 2 3))
(defn call-v2-2 [] (v2 1 2))
(defn call-v2-10 [] (v2 1 2 3 4 5 6 7 8 9 10))
(defn call-v9-8 [] (v9 1 2 3 4 5 6 7 8))
(defn call-v9-11 [] (v9 1 2 3 4 5 6 7 8 9 10 11))

;; each caller is reached as a fn VALUE (run's param), so its compiled body runs: a direct call of a caller this small
;; in a later form is inlined there, where the def's marks are already set, and passes either way
(defn run [f] (try (f) (catch Exception e (ex-message e))))

(defn f7 [a b c d e f g] (+ a b c d e f g))
(defn f8 [a b c d e f g h] (+ a b c d e f g h))
(defn f9 [a b c d e f g h i] (+ a b c d e f g h i))
(defn f12 [a b c d e f g h i j k l] [a i l (+ a b c d e f g h i j k l)])
(defn v2 [a b & xs] [a b xs])
(defn v9 [a b c d e f g h & xs] [a h xs])

(deftest declared-fixed-calls
  (is (= 28 (run call-f7)))
  (is (= 36 (run call-f8)))
  (is (= 45 (run call-f9)))
  (is (= [1 9 12 78] (run call-f12))))

(deftest declared-rest-calls
  (is (= [1 2 '(3)] (run call-v2-3)))
  (is (= [1 2 nil] (run call-v2-2)))
  (is (= [1 2 '(3 4 5 6 7 8 9 10)] (run call-v2-10)))
  (is (= [1 8 nil] (run call-v9-8)))
  (is (= [1 8 '(9 10 11)] (run call-v9-11))))

(deftest declared-wide-values
  (is (= 28 (apply f8 (range 8))))
  (is (= 36 (apply f9 (range 9))))
  (is (= 8 (let [g (fn [a b c d e f g h] (* a h))] (g 1 2 3 4 5 6 7 8)))))
