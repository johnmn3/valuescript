(ns pkt-c5-misc-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet C5 — UUIDs (java.util.UUID values, A6c's model), hierarchies, eduction / transduce and the misc roster
;; (core.vs, the bodies work section). Every expectation is JVM Clojure 1.12's. Before (MEASURED on the committed builder
;; at 5afa68c92): every name here tripped `RUN-TRIP … ?` or `RUN-TRIP … <name>`.

(deftest uuid-predicate
  (is (false? (uuid? "b6883c0a-0342-4007-9966-bc2dfa6b109e")))
  (is (false? (uuid? nil)))
  (is (false? (uuid? {}))))

(deftest random-uuid-is-v4
  (is (uuid? (random-uuid)))
  (is (not= (random-uuid) (random-uuid)))
  (is (= 10 (count (set (repeatedly 10 random-uuid))))))

(deftest parse-uuid-as-fromString
  (is (uuid? (parse-uuid "b6883c0a-0342-4007-9966-bc2dfa6b109e")))
  (is (= (parse-uuid "b6883c0a-0342-4007-9966-bc2dfa6b109e") (parse-uuid "B6883C0A-0342-4007-9966-BC2DFA6B109E")))
  (is (= [nil nil nil nil nil nil nil] (mapv parse-uuid ["" "0" "df0993" "b6883c0a-0342-4007-9966-bc2dfa6b109eb" "ab6883c0a-0342-4007-9966-bc2dfa6b109e" "g6883c0a-0342-4007-9966-bc2dfa6b109e" "b6883c0a00342-4007-9966-bc2dfa6b109e"])))
  (is (= (parse-uuid "00000001-0001-0001-0001-000000000001") (parse-uuid "1-1-1-1-1")))
  (is (= :v (get {(parse-uuid "b6883c0a-0342-4007-9966-bc2dfa6b109e") :v} (parse-uuid "b6883c0a-0342-4007-9966-bc2dfa6b109e"))))
  (is (contains? #{(parse-uuid "b6883c0a-0342-4007-9966-bc2dfa6b109e")} (parse-uuid "B6883C0A-0342-4007-9966-BC2DFA6B109E")))
  (is (= [:t :t :t] (mapv (fn [x] (try (parse-uuid x) :none (catch Throwable _ :t))) [1000 :key {}]))))

(deftest uuid-str-is-canonical
  (is (= "b6883c0a-0342-4007-9966-bc2dfa6b109e" (str (parse-uuid "B6883C0A-0342-4007-9966-BC2DFA6B109E"))))
  (is (= 36 (count (str (random-uuid)))))
  (is (= [8 4 4 4 12] (mapv count (clojure.string/split (str (random-uuid)) #"-"))))
  (is (= \4 (nth (str (random-uuid)) 14)))
  (is (contains? #{\8 \9 \a \b} (nth (str (random-uuid)) 19)))
  (is (boolean (re-matches #"[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}" (str (random-uuid))))))

(deftest make-hierarchy-is-empty
  (is (= {:parents {} :descendants {} :ancestors {}} (make-hierarchy))))

(deftest isa-reflexive-and-vectors
  (is (isa? (make-hierarchy) :a :a))
  (is (false? (isa? (make-hierarchy) [:a] [:a :a])))
  (is (isa? :pkt-c5/x :pkt-c5/x)))

(deftest hierarchy-reads-empty
  (is (nil? (parents (make-hierarchy) :x)))
  (is (nil? (ancestors (make-hierarchy) :x)))
  (is (nil? (descendants (make-hierarchy) :x))))

(deftest derive-builds-the-hierarchy
  (let [h (derive (make-hierarchy) :rect :shape)]
    (is (and (map? h) (isa? h :rect :shape))))
  (is (false? (let [h0 (make-hierarchy) h1 (derive h0 :rect :shape)] (isa? h0 :rect :shape))))
  (is (isa? (-> (make-hierarchy) (derive :square :rect) (derive :rect :shape)) :square :shape))
  (is (= [true true] (let [h (-> (make-hierarchy) (derive :sq :rect) (derive :sq :rhombus))] [(isa? h :sq :rect) (isa? h :sq :rhombus)])))
  (is (= #{:rect :rhombus} (parents (-> (make-hierarchy) (derive :sq :rect) (derive :sq :rhombus)) :sq)))
  (is (= #{:rect :shape} (ancestors (-> (make-hierarchy) (derive :square :rect) (derive :rect :shape)) :square)))
  (is (= #{:rect :square} (descendants (-> (make-hierarchy) (derive :square :rect) (derive :rect :shape)) :shape)))
  (is (isa? (-> (make-hierarchy) (derive :rect :shape)) [:rect :rect] [:shape :shape]))
  (is (= :threw (try (-> (make-hierarchy) (derive :a :b) (derive :b :a)) :no (catch Exception _ :threw))))
  (is (isa? (-> (make-hierarchy) (derive :a :b) (derive :a :b)) :a :b))
  (is (= [:anc :cyc] (let [h (derive (derive (make-hierarchy) :user/b :user/a) :user/c :user/b)]
                       [(try (derive h :user/c :user/a) (catch Exception _ :anc)) (try (derive h :user/a :user/c) (catch Exception _ :cyc))]))))
;; the global hierarchy's keywords are spelled qualified: a `::kw` reads unqualified in a compiled program (the reader's
;; auto-resolve-current answers nil — reader.vs vs-read-keyword), and derive's 2-arity asserts a namespace, as Clojure's
(deftest derive-global
  (is (do (derive :pkt-c5/sq :pkt-c5/rect) (isa? :pkt-c5/sq :pkt-c5/rect)))
  (is (do (derive :pkt-c5/a :pkt-c5/b) (derive :pkt-c5/b :pkt-c5/c) (contains? (ancestors :pkt-c5/a) :pkt-c5/c)))
  (is (contains? (descendants :pkt-c5/c) :pkt-c5/a))
  (is (contains? (parents :pkt-c5/a) :pkt-c5/b))
  (is (false? (isa? :pkt-c5/a :pkt-c5/unrelated))))
(deftest derive-asserts
  (is (= [:ae :ae :ae :ae]
         [(try (derive :a :user/p) (catch AssertionError _ :ae))
          (try (derive :user/a :p) (catch AssertionError _ :ae))
          (try (derive (make-hierarchy) :user/a :user/a) (catch AssertionError _ :ae))
          (try (derive (make-hierarchy) :user/a "p") (catch AssertionError _ :ae))])))

(deftest underive-removes
  (is (false? (isa? (-> (make-hierarchy) (derive :a :b) (underive :a :b)) :a :b)))
  (is (= [nil false] (let [h (derive (make-hierarchy) :user/b :user/a) h2 (underive h :user/b :user/a)] [(parents h2 :user/b) (isa? h2 :user/b :user/a)])))
  (is (let [h2 (-> (make-hierarchy) (derive :a :b) (derive :a :c) (derive :c :d) (underive :a :b))] (and (isa? h2 :a :d) (not (isa? h2 :a :b)))))
  (is (= [:t :t :t] [(try (underive {} :user/a :user/b) (catch Throwable _ :t)) (try (underive 42 :user/a :user/b) (catch Throwable _ :t)) (try (underive nil :user/a :user/b) (catch Throwable _ :t))]))
  (is (false? (do (derive :pkt-c5/u :pkt-c5/v) (underive :pkt-c5/u :pkt-c5/v) (isa? :pkt-c5/u :pkt-c5/v)))))

(deftest transduce-descriptors
  (is (= 9 (transduce (map inc) + [1 2 3])))
  (is (= 19 (transduce (map inc) + 10 [1 2 3])))
  (is (= 6 (transduce (filter even?) + [1 2 3 4])))
  (is (= 3 (transduce (take 3) + 0 (range))))
  (is (= 5 (transduce (map inc) + [1 2])))
  (is (= 12 (transduce (comp (map inc) (filter even?)) + 0 [1 2 3 4 5])))
  (is (= [[1 2] [3]] (transduce (partition-all 2) conj [] [1 2 3]))))
(deftest transduce-fn-transducers
  (is (= [2 4 6] (transduce (fn [rf] (fn ([] (rf)) ([r] (rf r)) ([r x] (rf r (* 2 x))))) conj [] [1 2 3]))))

(deftest completing-wraps
  (is (= 3 ((completing +) 1 2)))
  (is (= 9 (transduce (map inc) (completing +) 0 [1 2 3])))
  (is (= 10 (transduce (map inc) (completing + (fn [x] (inc x))) 0 [1 2 3]))))

(deftest cat-transducer
  (is (= 10 (transduce cat + 0 [[1 2] [3 4]]))))

(deftest into-with-fn-transducers
  (is (= [1 2 3 4] (into [] cat [[1 2] [3 4]])))
  (is (= [1 2 3] (into [] cat [[1] [2 3]])))
  (is (= [2 3] (into [] (map inc) [1 2]))))

(deftest halt-when-stops
  (is (= 7 (transduce (halt-when (fn [x] (> x 5))) conj [1 2 7 3])))
  (is (= [1 2 3] (transduce (halt-when (fn [x] (> x 5))) conj [1 2 3])))
  (is (= [[1 2] 7] (transduce (halt-when (fn [x] (> x 5)) (fn [r i] [r i])) conj [1 2 7 3])))
  (is (= 4 (transduce (halt-when even?) conj [] [1 3 4 5])))
  (is (= 3 (into [] (halt-when odd?) [2 4 3 6]))))

(deftest eduction-composes-lazily
  (is (= 1 (first (eduction (map inc) (range)))))
  (is (= 9 (reduce + 0 (eduction (filter odd?) [1 2 3 4 5]))))
  (is (= [2 3 4] (into [] (eduction (map inc) [1 2 3]))))
  (is (= [2 4] (into [] (eduction (filter odd?) (map inc) [1 2 3 4]))))
  (is (= [4] (into [] (eduction (filter odd?) (map inc) [2 3 4])))))

(deftest uuid-of-a-string
  (is (uuid? (uuid "b6883c0a-0342-4007-9966-bc2dfa6b109e")))
  (is (= (parse-uuid "b6883c0a-0342-4007-9966-bc2dfa6b109e") (uuid "B6883C0A-0342-4007-9966-BC2DFA6B109E")))
  (is (= "b6883c0a-0342-4007-9966-bc2dfa6b109e" (str (uuid "B6883C0A-0342-4007-9966-BC2DFA6B109E"))))
  (is (= :ae (try (uuid 5) (catch AssertionError _ :ae)))))

(deftest flatten-is-lazy
  (is (= [1 2 3 4] (vec (flatten [1 [2 [3]] (list 4)]))))
  (is (= [[] [] [] []] [(vec (flatten nil)) (vec (flatten 5)) (vec (flatten {:a 1})) (vec (flatten "abc"))]))
  (is (= [{:a 1} #{2} "s"] (vec (flatten [{:a 1} [#{2}] [["s"]]]))))
  (is (= [0 1 2] (take 3 (flatten (range)))))
  (is (= [0 1 2] (take 3 (flatten [(range)]))))
  (is (seq? (flatten [1 [2]]))))

;; some-fn / every-pred ask in Clojure 1.12's order (core.clj's sp1 sp2 sp3 spn, ep1 ep2 ep3 epn): x y z predicate by
;; predicate, then the arguments past three one at a time with each predicate in turn (one to three predicates) or
;; predicate by predicate (four or more). some-fn's falsy answer is `or`'s last value for at most three predicates of at
;; most three arguments, else `some`'s nil; every-pred answers a boolean.
(defn c5-logp [log t f] (fn [x] (swap! log conj [t x]) (f t x)))

(deftest some-fn-asks-in-clojures-order
  (is (= [:b4 [[:a 1] [:a 2] [:a 3] [:b 1] [:b 2] [:b 3] [:a 4] [:b 4]]]
         (let [log (atom [])
               f (fn [t x] (and (= [t x] [:a 5]) :a5))
               g (fn [t x] (and (= [t x] [:b 4]) :b4))]
           [((some-fn (c5-logp log :a f) (c5-logp log :b g)) 1 2 3 4 5) @log])))
  (is (= [[:d 5] [[:a 1] [:a 2] [:a 3] [:b 1] [:b 2] [:b 3] [:c 1] [:c 2] [:c 3] [:d 1] [:d 2] [:d 3]
                  [:a 4] [:a 5] [:b 4] [:b 5] [:c 4] [:c 5] [:d 4] [:d 5]]]
         (let [log (atom []) f (fn [t x] (and (= [t x] [:d 5]) [t x]))]
           [((some-fn (c5-logp log :a f) (c5-logp log :b f) (c5-logp log :c f) (c5-logp log :d f)) 1 2 3 4 5) @log])))
  (is (= [nil [[:a 1] [:a 2] [:a 3] [:b 1] [:b 2] [:b 3] [:c 1] [:c 2] [:c 3] [:a 4] [:b 4] [:c 4] [:a 5] [:b 5] [:c 5]]]
         (let [log (atom []) f (fn [t x] false)]
           [((some-fn (c5-logp log :a f) (c5-logp log :b f) (c5-logp log :c f)) 1 2 3 4 5) @log])))
  (is (= [false [[:a 1] [:a 2] [:b 1] [:b 2] [:c 1] [:c 2]]]
         (let [log (atom []) f (fn [t x] false)]
           [((some-fn (c5-logp log :a f) (c5-logp log :b f) (c5-logp log :c f)) 1 2) @log]))))

(deftest some-fn-falsy-answers
  (is (= [false nil nil false nil nil nil false nil nil false 3 true]
         (let [f (fn [x] false) n (fn [x] nil)]
           [((some-fn f) 1 2 3) ((some-fn f) 1 2 3 4) ((some-fn f)) ((some-fn f f) 1) ((some-fn f f) 1 2 3 4)
            ((some-fn f f f f) 1) ((some-fn f f f f) 1 2 3) ((some-fn f f f) 1 2) ((some-fn f f f f) 1 2 3 4 5)
            ((some-fn f n) 1 2) ((some-fn n f) 1 2) ((some-fn identity) nil false 3) ((some-fn even? neg?) 3 4)]))))

(deftest every-pred-asks-in-clojures-order
  (is (= [true [[:a 1] [:a 2] [:a 3] [:b 1] [:b 2] [:b 3] [:a 4] [:b 4] [:a 5] [:b 5]]]
         (let [log (atom []) f (fn [t x] true)]
           [((every-pred (c5-logp log :a f) (c5-logp log :b f)) 1 2 3 4 5) @log])))
  (is (= [true [[:a 1] [:a 2] [:a 3] [:b 1] [:b 2] [:b 3] [:c 1] [:c 2] [:c 3] [:d 1] [:d 2] [:d 3]
                [:a 4] [:a 5] [:b 4] [:b 5] [:c 4] [:c 5] [:d 4] [:d 5]]]
         (let [log (atom []) f (fn [t x] true)]
           [((every-pred (c5-logp log :a f) (c5-logp log :b f) (c5-logp log :c f) (c5-logp log :d f)) 1 2 3 4 5) @log])))
  (is (= [false [[:a 1] [:a 2] [:a 3] [:b 1] [:b 2] [:b 3] [:a 4] [:b 4]]]
         (let [log (atom []) f (fn [t x] (not= [t x] [:b 4]))]
           [((every-pred (c5-logp log :a f) (c5-logp log :b f)) 1 2 3 4 5) @log])))
  (is (= [true [[:a 1] [:a 2] [:a 3] [:b 1] [:b 2] [:b 3] [:c 1] [:c 2] [:c 3]]]
         (let [log (atom []) f (fn [t x] true)]
           [((every-pred (c5-logp log :a f) (c5-logp log :b f) (c5-logp log :c f)) 1 2 3) @log]))))

(deftest every-pred-answers-a-boolean
  (is (= [true true false true true true false]
         [((every-pred odd?)) ((every-pred odd?) 1 3 5 7 9) ((every-pred odd? pos?) 1 3 5 7 -9) ((every-pred identity) 1 2)
          ((every-pred identity identity identity identity) 1 2) ((every-pred pos? even?) 4) ((every-pred pos? even?) 3)])))
