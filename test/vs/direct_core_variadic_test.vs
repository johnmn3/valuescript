(ns direct-core-variadic-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; F24 follow-up (defect sweep, 2026-10-04): DIRECT calls of a variadic core fn past its exact rows, and value calls
;; where they stop short. F24 gave `apply` a rule per variadic core name (apply_core_variadic_test.vs); a call by name
;; past the name's `prog--` rows still reached the pair's `vs-` host member or nothing, and a value call at a count
;; the rows lack still trapped. MEASURED before (main's corpus at 731fe806, landed by a chain with one unrelated
;; emitter change, 2026-10-04 1:42-2:00 PM ET): `(hash-set 1 2 3 4 5)` -> RUN-TRIP vs.core/eve-hash-set-raw;
;; `(array-map :a 1 :b 2 :c 3 :d 4 :e 5)` -> RUN-TRIP array-map &10; `(map vector [1] [2] [3] [4])` -> RUN-TRIP
;; vs.core/host-lazy-seq; `(update {:a 1} :a + 1 2 3)` -> RUN-TRIP apply; `(max-key count "a" "bb" "ccc" "dd" "e")` ->
;; RUN-TRIP; `((fn [g] (g 1 2 3)) <)`, `((fn [g] (g 1)) =)`, `(apply / [120 2])` -> a trap (rc 134). Each name now has
;; a SPREAD ROW `prog--<S>--&` (core.vs) that a program link takes for any count its exact rows miss and its declared
;; arity set holds (boot.wat $st_pspread); a count outside the set stays Clojure's arity error.

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))
(defn- msg
  "what thunk throws, cut after `… passed to` when it is the arity error, else its whole message"
  [thunk]
  (let [e (caught thunk)
        m (if (string? e) e (ex-message e))
        i (when (string? m) (str/index-of m " passed to"))]
    (cond i (subs m 0 (+ i 10)) (some? m) m :else e)))

;; a multi-arity fn's arity bodies run in the multi-arity frame, whose call-direct slots stop at six: a 7-arg call
;; there is a spread site ("S &7", F20)
(defn- multi7 ([] nil) ([a b c d e f g] (hash-set a b c d e f g)))
(defn- multi7m ([] nil) ([a b c d e f g] (map vector a b c d e f)))

(deftest hash-set-at-any-count
  (testing "by name, past its rows (0-4)"
    (is (= #{1 2 3 4 5} (hash-set 1 2 3 4 5)))
    (is (= #{1 2 3 4 5 6} (hash-set 1 2 3 4 5 6)))
    (is (= #{1 2 3 4 5 6 7} (hash-set 1 2 3 4 5 6 7)))
    (is (= (set (range 1 9)) (hash-set 1 2 3 4 5 6 7 8)))
    (is (= (set (range 1 10)) (hash-set 1 2 3 4 5 6 7 8 9)))
    (is (= (set (range 1 13)) (hash-set 1 2 3 4 5 6 7 8 9 10 11 12)))
    (is (= #{1 2 3} (hash-set 1 1 2 2 3)))
    (is (= true (set? (hash-set 1 2 3 4 5))))
    (is (= 7 (count (multi7 1 2 3 4 5 6 7)))))
  (testing "through a value and through apply"
    (is (= #{1 2 3 4 5} ((fn [g] (g 1 2 3 4 5)) hash-set)))
    (is (= (set (range 1 10)) (apply hash-set [1 2 3 4 5 6 7 8 9])))))

(deftest maps-at-any-count
  (testing "array-map / hash-map / sorted-map / sorted-set past their rows"
    (is (= {:a 1 :b 2 :c 3 :d 4 :e 5} (array-map :a 1 :b 2 :c 3 :d 4 :e 5)))
    (is (= {:a 1 :b 2 :c 3 :d 4 :e 5 :f 6} (array-map :a 1 :b 2 :c 3 :d 4 :e 5 :f 6)))
    (is (= 9 (count (array-map :a 1 :b 2 :c 3 :d 4 :e 5 :f 6 :g 7 :h 8 :i 9))))
    (is (= {:a 1 :b 2 :c 3 :d 4 :e 5} ((fn [g] (g :a 1 :b 2 :c 3 :d 4 :e 5)) array-map)))
    (is (= {:a 1 :b 2 :c 3 :d 4 :e 5} (hash-map :a 1 :b 2 :c 3 :d 4 :e 5)))
    (is (= [:a :b :c :d :e] (vec (keys (sorted-map :e 5 :d 4 :c 3 :b 2 :a 1)))))
    (is (= [0 1 2 3 4 5 6 7 8 9] (vec (sorted-set 9 8 7 6 5 4 3 2 1 0)))))
  (testing "an odd key/value count: Clojure's IllegalArgumentException, catchable"
    (is (= "No value supplied for key: :c" (msg (fn [] (array-map :a 1 :b 2 :c)))))
    (is (= "No value supplied for key: :a" (msg (fn [] (array-map :a)))))
    (is (= "No value supplied for key: :e" (msg (fn [] (array-map :a 1 :b 2 :c 3 :d 4 :e)))))
    (is (= "No value supplied for key: :b" (msg (fn [] ((fn [g] (g :a 1 :b)) array-map)))))
    (is (= "No value supplied for key: :c" (msg (fn [] (hash-map :a 1 :b 2 :c)))))
    (is (= "No value supplied for key: :b" (msg (fn [] ((fn [g] (g :a 1 :b)) hash-map)))))
    (is (= "No value supplied for key: :b" (msg (fn [] (apply array-map [:a 1 :b])))))
    (is (= "No value supplied for key: :b" (msg (fn [] (apply hash-map [:a 1 :b])))))
    (is (thrown? Exception (hash-map :a)))))

(deftest map-over-many-colls
  (testing "map / mapv / mapcat over three or more colls, up to the shortest"
    (is (= '([1 2 3 4]) (map vector [1] [2] [3] [4])))
    (is (= '(9 12) (map + [1 2] [3 4] [5 6])))
    (is (= '([1 3 5 7 9] [2 4 6 8 10]) (map vector [1 2] [3 4] [5 6] [7 8] [9 10])))
    (is (= '(111 222) (map + [1 2 3] [10 20] [100 200 300])))
    (is (= '() (map + [1 2] [3 4] nil)))
    (is (= [[1 2 3 4 5 6 7 8]] (vec (map vector [1] [2] [3] [4] [5] [6] [7] [8]))))
    (is (= '([1 2 3 4 5 6]) (multi7m [1] [2] [3] [4] [5] [6] nil)))
    (is (= [9 12] (mapv + [1 2] [3 4] [5 6])))
    (is (= [[1 2 3 4]] (mapv vector [1] [2] [3] [4])))
    (is (= '(1 2 3) (mapcat vector [1] [2] [3])))
    (is (= '(1 3 5 2 4 6) (mapcat list [1 2] [3 4] [5 6]))))
  (testing "a delayed coll among them: lazy, one round per element read"
    (is (= '(0 3 6) (take 3 (map + (range) (range) (range)))))
    (is (= '(110 122 134) (map + (range) [10 20 30] (range 100 103))))
    (is (= [1 4] (mapv + (range) (range) [1 2])))
    (is (= '(0 0 0 1 1) (take 5 (mapcat vector (range) (range) (range)))))
    (is (= '(0 3 6) (take 3 (apply map + [(range) (range) (range)])))))
  (testing "through a value"
    (is (= '(9 12) ((fn [g] (g + [1 2] [3 4] [5 6])) map)))))

(deftest update-with-more-args
  (testing "update / update-in / swap! / trampoline with any number of args after f"
    (is (= {:a 7} (update {:a 1} :a + 1 2 3)))
    (is (= {:a 11} (update {:a 1} :a + 1 2 3 4)))
    (is (= {:a 16} (update {:a 1} :a + 1 2 3 4 5)))
    (is (= {:a 37} (update {:a 1} :a + 1 2 3 4 5 6 7 8)))
    (is (= [7 2 3] (update [1 2 3] 0 + 1 2 3)))
    (is (= {:a [1 2 3 4]} (update {:a [1]} :a conj 2 3 4)))
    (is (= {:a {:b 4}} (update-in {:a {:b 1}} [:a :b] + 1 2)))
    (is (= {:a {:b 7}} (update-in {:a {:b 1}} [:a :b] + 1 2 3)))
    (is (= {:a {:b 22}} (update-in {:a {:b 1}} [:a :b] + 1 2 3 4 5 6)))
    (is (= {:a {:b 6}} (update-in {} [:a :b] (fnil + 0) 1 2 3)))
    (is (= 7 (swap! (atom 1) + 1 2 3)))
    (is (= 29 (swap! (atom 1) + 1 2 3 4 5 6 7)))
    (is (= [1 2 3 4] (swap! (atom [1]) conj 2 3 4)))
    (is (= {:a 7} (let [a (atom {:a 1})] (swap! a update :a + 1 2 3) @a)))
    (is (= 10 (trampoline + 1 2 3 4))))
  (testing "through a value"
    (is (= {:a 7} ((fn [g] (g {:a 1} :a + 1 2 3)) update)))))

(deftest max-key-min-key-past-their-rows
  (is (= "ccc" (max-key count "a" "bb" "ccc" "dd")))
  (is (= "ccc" (max-key count "a" "bb" "ccc" "dd" "e")))
  (is (= "ffff" (max-key count "a" "bb" "ccc" "dd" "e" "ffff")))
  (is (= "ffff" (max-key count "a" "bb" "ccc" "dd" "e" "ffff" "g" "hh")))
  (is (= "ffff" (max-key count "a" "bb" "ccc" "dd" "e" "ffff" "g" "hh" "iii")))
  (is (= "ee" (max-key count "aa" "bb" "cc" "dd" "ee")))
  (is (= "c" (min-key count "aaa" "bb" "c" "dd" "eee")))
  (is (= "e" (min-key count "a" "b" "c" "d" "e")))
  (is (= "i" (min-key count "aaa" "bb" "c" "dd" "eee" "f" "gg" "hhh" "i")))
  (is (= "ccc" ((fn [g] (g count "a" "bb" "ccc" "dd" "e")) max-key))))

(deftest comparisons-through-a-value
  (testing "= < > <= >= not= at one and three args (the rows stop at two)"
    (is (= true ((fn [g] (g 1 2 3)) <)))
    (is (= false ((fn [g] (g 3 1 2)) <)))
    (is (= true ((fn [g] (g 1)) <)))
    (is (= true ((fn [g] (g 1)) =)))
    (is (= true ((fn [g] (g 1 1 1)) =)))
    (is (= false ((fn [g] (g 1 1 2)) =)))
    (is (= true ((fn [g] (g 3 2 1)) >)))
    (is (= true ((fn [g] (g 1)) >)))
    (is (= true ((fn [g] (g 1 1 2)) <=)))
    (is (= true ((fn [g] (g 1)) <=)))
    (is (= true ((fn [g] (g 2 2 1)) >=)))
    (is (= true ((fn [g] (g 1)) >=)))
    (is (= false ((fn [g] (g 1)) not=)))
    (is (= true ((fn [g] (g 1 2)) not=)))
    (is (= false ((fn [g] (g 1 1)) not=)))
    (is (= true ((fn [g] (g 1 1 2)) not=)))
    (is (= false ((fn [g] (g 1 1 1)) not=)))
    (is (= '(true false) (map not= [1 2] [2 2])))))

(deftest folds-through-a-value
  (testing "max min - * and the bit ops where their rows stop at two (and max / min at one)"
    (is (= 3 ((fn [g] (g 1 2 3)) max)))
    (is (= 5 ((fn [g] (g 5)) max)))
    (is (= 5 (apply max [5])))
    (is (= 5 (max 5)))
    (is (= 1 ((fn [g] (g 3 1 2)) min)))
    (is (= 5 ((fn [g] (g 5)) min)))
    (is (= 7 ((fn [g] (g 10 1 2)) -)))
    (is (= 24 ((fn [g] (g 2 3 4)) *)))
    (is (= 1 ((fn [g] (g 7 3 1)) bit-and)))
    (is (= 7 ((fn [g] (g 1 2 4)) bit-or)))
    (is (= 7 ((fn [g] (g 1 2 4)) bit-xor)))
    (is (= 12 ((fn [g] (g 15 1 2)) bit-and-not))))
  (testing "the bit ops by name past two args"
    (is (= 1 (bit-and 7 3 1)))
    (is (= 15 (bit-or 1 2 4 8)))
    (is (= 15 (bit-xor 1 2 4 8)))
    (is (= 12 (bit-and-not 15 1 2)))))

(deftest division-as-a-value
  (is (= 60 (apply / [120 2])))
  (is (= 20 (apply / [120 2 3])))
  (is (= 10 (apply / [120 2 3 2])))
  (is (= 60 ((fn [g] (g 120 2)) /)))
  (is (= 20 ((fn [g] (g 120 2 3)) /)))
  (is (= 0.25 ((fn [g] (g 4.0)) /)))
  (is (= 20 (reduce / [120 2 3])))
  (is (= '(5 5) (map / [10 20] [2 4])))
  (testing "by name past two args, and at one"
    (is (= 20 (/ 120 2 3)))
    (is (= 5 (/ 120 2 3 4)))
    (is (= 0.25 (/ 4.0)))))

(deftest more-names-past-their-rows
  (testing "disj / dissoc at one arg and past two"
    (is (= #{4} (disj #{1 2 3 4} 1 2 3)))
    (is (= #{3} (disj #{1 2 3} 1 2)))
    (is (= #{1 2 3} (disj #{1 2 3})))
    (is (= #{9} (disj #{1 2 3 4 5 6 7 8 9} 1 2 3 4 5 6 7 8)))
    (is (= #{1 2} ((fn [g] (g #{1 2})) disj)))
    (is (= #{3} ((fn [g] (g #{1 2 3} 1 2)) disj)))
    (is (= {:a 1} (dissoc {:a 1})))
    (is (= {:a 1} ((fn [g] (g {:a 1})) dissoc)))
    (is (= {:c 3} ((fn [g] (g {:a 1 :b 2 :c 3} :a :b)) dissoc)))
    (is (= {:i 9} (dissoc {:a 1 :b 2 :c 3 :d 4 :e 5 :f 6 :g 7 :h 8 :i 9} :a :b :c :d :e :f :g :h))))
  (testing "juxt / list* / interleave / merge-with / apply past their rows"
    (is (= [2 0 2 0] ((juxt inc dec inc dec) 1)))
    (is (= [2 0 2 0 2 0 2 0 2] ((juxt inc dec inc dec inc dec inc dec inc) 1)))
    (is (= '(1 2 3 4 5 6) (list* 1 2 3 4 5 [6])))
    (is (= '(1 2 3 4 5 6 7 8 9) (list* 1 2 3 4 5 6 7 8 [9])))
    (is (= '(1 2 3 4 5 6 7) (interleave [1] [2] [3] [4] [5] [6] [7])))
    (is (= '(1 2 3 4 5 6 7 8 9) (interleave [1] [2] [3] [4] [5] [6] [7] [8] [9])))
    (is (= {:a 36} (merge-with + {:a 1} {:a 2} {:a 3} {:a 4} {:a 5} {:a 6} {:a 7} {:a 8})))
    (is (= 28 (apply + 1 2 3 4 5 6 [7])))
    (is (= 45 (apply + 1 2 3 4 5 6 7 [8 9])))))

(deftest outside-the-declared-set-stays-the-arity-error
  (testing "a spread row serves only the counts the name's declared arity set holds"
    (is (= "Wrong number of args (0) passed to" (msg (fn [] ((fn [g] (g)) max)))))
    (is (= "Wrong number of args (1) passed to" (msg (fn [] ((fn [g] (g 1)) bit-and)))))
    (is (= "Wrong number of args (1) passed to" (msg (fn [] ((fn [g] (g count)) max-key)))))
    (is (= "Wrong number of args (0) passed to" (msg (fn [] ((fn [g] (g)) <)))))
    (is (= "Wrong number of args (4) passed to" (msg (fn [] (apply inc [1 2 3 4])))))))
