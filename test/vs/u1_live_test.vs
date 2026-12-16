;; vs-test-timeout: 120
(ns u1-live-test
  "docs/type-system/U1-types-as-facts.md §2.7, the live predicates (VS_TYPES_LIVE=1). A summary keeps only the predicates
   that can change what an instantiation's body is, and equal copies of one loop are one loop. The rules each test pins:
   - a predicate whose output nothing reads is dropped (a check such as Counted has no output at all);
   - a predicate the body reads stays, and so does everything it reads;
   - two calls of one definition leave one copy of its loop, so a summary does not grow with the calls under it;
   - a loop whose answer the body holds is not merged with its copy: a caller can bind the two apart;
   - a predicate whose output is a ground type stays, though firing it binds nothing: a caller's predicate over the same
     inputs takes that output (the improvement rule), so dropping it would move the caller's body;
   - no body moves: every definition's type is the one the default rules give, callers included.
   The fixture is a user namespace: first, next, seq, conj and count reach the prelude's schemes."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]))

(def src
  (str "(ns t)\n"
       "(defn cnt? [c] (< 0 (count c)))\n"
       "(defn head [xs] (first xs))\n"
       "(defn any-neg? [xs] (loop [s (seq xs)] (if s (if (neg? (first s)) true (recur (next s))) false)))\n"
       "(defn use-any [] (any-neg? [1 2 3]))\n"
       "(defn walk? [xs] (loop [s (seq xs) acc []] (if s (recur (next s) (conj acc (first s))) (< 0 (count acc)))))\n"
       "(defn two? [xs] (if (walk? xs) (walk? xs) false))\n"
       "(defn four? [xs] (if (two? xs) (two? xs) false))\n"
       "(defn use-four [] (four? [1 2 3]))\n"
       "(defn gather [xs] (loop [s (seq xs) acc []] (if s (recur (next s) (conj acc (first s))) acc)))\n"
       "(defn both [xs] [(gather xs) (gather xs)])\n"
       "(defn use-both [] (both [1 2.5]))\n"
       "(defn low [a b] (bit-and (+ a b) 255))\n"
       "(defn low-and-sum [a b] [(low a b) (+ a b)])\n"
       "(defn clamp [a] (bit-and (if (< 0 a) a 0) 255))\n"
       "(defn clamp-and-pick [a] [(clamp a) (if (< 0 a) a 0)])\n"))

(def names ["cnt?" "head" "any-neg?" "use-any" "walk?" "two?" "four?" "use-four" "gather" "both" "use-both"
            "low" "low-and-sum" "clamp" "clamp-and-pick"])

(defn- infer [live]   ;; the source's summaries with the rule on or off; the switch is put back as it was
  (let [m (deref an/ty-live-mode)]
    (reset! an/ty-live-mode (if live 2 1))
    (let [r (into {} (an/ty-infer-src src))]
      (reset! an/ty-live-mode m)
      r)))
(def off (delay (infer false)))
(def on (delay (infer true)))
(defn- ty [m nm] (get @m (str "t/" nm)))
(defn- body [text] (let [t (an/ty-read text)] (an/ty-text (if (= ":all" (nth t 0)) (nth t 3) t))))
(defn- npreds [text] (let [t (an/ty-read text)] (if (= ":all" (nth t 0)) (count (nth t 2)) 0)))

(def walk-live
  "[:all [t0 t1 t2 t3] [[:Join [:or :nil [:seq t1]] [:or :nil [:seq t2]] [:or :nil t3]] [:Seqable t0 t1] [:Seqable t3 t2]] [:fn [[t0] :boolean]]]")

(deftest a-predicate-nothing-reads-is-dropped
  (is (= "[:all [t0] [[:Counted t0]] [:fn [[t0] :boolean]]]" (ty off "cnt?")))
  (is (= "[:all [t0] [] [:fn [[t0] :boolean]]]" (ty on "cnt?")))
  ;; walk?'s accumulator is conj'd and counted, and the answer is a boolean: its three predicates go
  (is (= 6 (npreds (ty off "walk?"))))
  (is (= walk-live (ty on "walk?"))))

(deftest a-predicate-the-body-reads-stays
  (is (= "[:all [t0 t1] [[:Seqable t0 t1]] [:fn [[t0] [:or :nil t1]]]]" (ty on "head")))
  (is (= (ty off "head") (ty on "head")))
  (is (= 5 (npreds (ty on "gather"))))                 ;; the accumulator is the answer: its loop stays whole
  (is (= (ty off "gather") (ty on "gather"))))

(deftest copies-of-one-loop-are-one
  (is (= 11 (npreds (ty off "two?"))))                 ;; two calls of walk?: its six twice, less the shared Seqable
  (is (= 21 (npreds (ty off "four?"))))                ;; and twice again
  (is (= walk-live (ty on "two?")))
  (is (= walk-live (ty on "four?"))))

(deftest a-loop-the-body-holds-is-not-merged
  (is (= "[:fn [[t0] [:tuple t1 t2]]]" (body (ty on "both"))))
  (is (= 7 (npreds (ty on "both"))))                   ;; two accumulators (Conj, Join each), one walk of the seq
  (is (= 9 (npreds (ty off "both")))))

(deftest a-ground-output-stays
  ;; bit-and takes longs, so the sum's and the branch's answer is :long before a or b is known
  (is (= "[:all [t0 t1] [[:Arith :add t0 t1 :long]] [:fn [[t0 t1] :long]]]" (ty on "low")))
  (is (= "[:all [t0] [[:Join t0 :long :long]] [:fn [[t0] :long]]]" (ty on "clamp")))
  ;; the caller's own sum and branch read the same inputs: they are that :long, in both rules
  (is (= "[:fn [[t0 t1] [:tuple :long :long]]]" (body (ty on "low-and-sum"))))
  (is (= "[:fn [[t0] [:tuple :long :long]]]" (body (ty on "clamp-and-pick"))))
  (is (= (ty off "low-and-sum") (ty on "low-and-sum")))
  (is (= (ty off "clamp-and-pick") (ty on "clamp-and-pick"))))

(deftest no-body-moves
  (doseq [nm names]
    (is (= [nm (body (ty off nm))] [nm (body (ty on nm))])))
  (is (= "[:fn [[] :boolean]]" (ty on "use-any")))
  (is (= "[:fn [[] :boolean]]" (ty on "use-four")))
  (is (= (ty off "use-both") (ty on "use-both"))))
