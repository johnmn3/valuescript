;; vs-test-timeout: 120
;; gaps: TS-U1.4 TS-U1.5 TS-U1.6 TS-U1.7 TS-U1.8
(ns u1-infer-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.3, §2.4, §2.7; step 4): HM inference with
   classes, rows, occurrence typing and small unions, one summary per definition. The fixture is a user namespace, so a
   call to + reaches vs.core/num-add (analyzer.vs:20339 num-core-name), whose prelude scheme is an Arith predicate.
   The types have one number model, Clojure's (PLAN §9 point 8). The fixture is a plain user namespace, and no test
   carries the language-namespace marker. The rules each test pins:
   - a wide integer literal is a long (a user namespace compiles it as a call to vs.core/rt-lng-bits,
     analyzer.vs:357-367), and a long product stays a long;
   - value-dependent results are unions, from P3 §5.1's table: (/ long long) is Long or Ratio, max of long and double is
     Long or Double;
   - a keyword map is a row: a missing key reads :nil, as Clojure reads it;
   - a nil test narrows a local;
   - the arities of one defn are separate call-graph nodes, so the 1-arity instantiates the 2-arity's scheme;
   - a mutual recursion across a declare is one SCC.
   Red today: vs.analyzer/ty-infer-src does not exist (grep -c '(defn ty-' src/vs/analyzer.vs is 0)."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]))

(def src
  (str "(ns t)\n"
       ;; arithmetic
       "(defn three [] (+ 1 2))\n"
       "(defn mixed [] (+ 1 2.5))\n"
       "(defn add [a b] (+ a b))\n"
       "(defn use-add [] [(add 1 2) (add 1 2.5)])\n"
       "(defn wide [] (* 4294967296 2))\n"
       ;; value-dependent results
       "(defn dv [] (/ 6 4))\n"
       "(defn dvd [] (/ 6 4.0))\n"
       "(defn mx2 [a b] (max a b))\n"
       "(defn use-mx [] (mx2 1 2.5))\n"
       ;; collections
       "(defn pt [] [1 2.5])\n"
       "(defn grow [] (conj [1 2] 3))\n"
       "(defn cnt [c] (count c))\n"
       "(defn use-cnt [] (cnt [1 2 3]))\n"
       ;; keyword maps as rows
       "(defn px [p] (:x p))\n"
       "(defn use-px [] (px {:x 1 :y 2.5}))\n"
       "(defn use-pz [] (px {:y 2.5}))\n"
       "(defn movex [p] (assoc p :x 1.5))\n"
       "(defn use-move [] (movex {:x 1 :y 2}))\n"
       "(defn drop-y [] (dissoc {:x 1 :y 2} :y))\n"
       ;; nil-check narrowing
       "(defn lookup-inc [m] (if-let [v (get m :n)] (inc v) 0))\n"
       "(defn use-lookup [] (lookup-inc {:n 41}))\n"
       "(defn wl [] (when-let [v (get {:a 1} :b)] (inc v)))\n"
       "(defn safe-inc [x] (if (nil? x) 0 (inc x)))\n"
       "(defn use-safe [] [(safe-inc 1) (safe-inc nil) (safe-inc 2.5)])\n"
       ;; a multi-arity and a variadic defn
       "(defn ma ([a] (ma a 1)) ([a b] (+ a b)))\n"
       "(defn use-ma [] [(ma 1) (ma 1.5 2)])\n"
       "(defn va [a & more] (count more))\n"
       "(defn use-va [] (va 1 2 3))\n"
       ;; recursion: a mutual SCC across a declare, and self-recursion
       "(declare ev?)\n"
       "(defn od? [n] (if (= n 0) false (ev? (dec n))))\n"
       "(defn ev? [n] (if (= n 0) true (od? (dec n))))\n"
       "(defn use-ev [] (ev? 10))\n"
       "(defn fact [n] (if (< n 2) 1 (* n (fact (dec n)))))\n"
       "(defn use-fact [] (fact 10))\n"))

(def types (delay (into {} (an/ty-infer-src src))))
(defn- ty [nm] (get @types (str "t/" nm)))
(defn- result [nm]   ;; the arity's result read out of the name's scheme (ty-of-src answers the scheme, §2.3; C's ruling 10:50 PM ET 2026-12-11)
  (let [t (an/ty-read (an/ty-of-src src (str "t/" nm)))
        body (if (= ":all" (nth t 0)) (nth t 3) t)]
    (an/ty-text (nth (nth body 1) 2))))

;; ── arithmetic (TS-U1.4)
(deftest arithmetic
  (is (= "[:fn [[] :long]]" (ty "three")))
  (is (= "[:fn [[] :double]]" (ty "mixed")))
  (is (= "[:all [t0 t1 t2] [[:Arith :add t0 t1 t2]] [:fn [[t0 t1] t2]]]" (ty "add")))  ;; a Num-class scheme
  (is (= "[:fn [[] [:tuple :long :double]]]" (ty "use-add")))                          ;; two instantiations
  (is (= "[:fn [[] :long]]" (ty "wide"))))                                             ;; 64-bit, not a JS double

(deftest value-dependent-results-are-unions
  (is (= "[:fn [[] [:or :long :ratio]]]" (ty "dv")))     ;; (/ 6 4) is 3/2, (/ 6 3) is 2
  (is (= "[:fn [[] :double]]" (ty "dvd")))
  (is (= "[:all [t0 t1 t2] [[:Arith :max t0 t1 t2]] [:fn [[t0 t1] t2]]]" (ty "mx2")))
  (is (= "[:fn [[] [:or :double :long]]]" (ty "use-mx"))))

;; ── collections and rows (TS-U1.5)
(deftest collections
  (is (= "[:fn [[] [:tuple :long :double]]]" (ty "pt")))
  (is (= "[:fn [[] [:vec :long]]]" (ty "grow")))                  ;; conj onto a tuple widens to a vector
  (is (= "[:all [t0] [[:Counted t0]] [:fn [[t0] :long]]]" (ty "cnt")))
  (is (= "[:fn [[] :long]]" (ty "use-cnt"))))

(deftest keyword-maps-are-rows
  (is (= "[:all [t0 t1] [[:Get t0 [:key :x] t1]] [:fn [[t0] t1]]]" (ty "px")))
  (is (= "[:fn [[] :long]]" (ty "use-px")))                       ;; the row has :x
  (is (= "[:fn [[] :nil]]" (ty "use-pz")))                        ;; NEGATIVE: the row lacks :x, which reads nil
  (is (= "[:fn [[] [:named {:x :double :y :long}]]]" (ty "use-move")))
  (is (= "[:fn [[] [:named {:x :long}]]]" (ty "drop-y"))))

;; ── occurrence typing (TS-U1.6)
(deftest nil-checks-narrow
  (is (= "[:fn [[] :long]]" (ty "use-lookup")))                   ;; inc sees :long, not [:or :long :nil]
  (is (= "[:fn [[] :nil]]" (ty "wl")))                            ;; the absent key: the then branch is dead
  (is (= "[:fn [[] [:tuple :long :long [:or :double :long]]]]" (ty "use-safe"))))

;; ── a protocol-shaped class call (TS-U1.7): count is the Counted class, at a tuple and at a parameter
(deftest class-predicates-resolve-at-ground-types
  (is (= ":long" (result "use-cnt")))
  (is (some? (re-find #"\[:Counted t0\]" (ty "cnt")))))

;; ── arities and recursion (TS-U1.8)
(deftest a-multi-arity-defn
  (is (= "[:fn [[] [:tuple :long :double]]]" (ty "use-ma")))     ;; the 1-arity did not pin the 2-arity to :long
  (is (some? (re-find #"^\[:all .*\[:fn \[\[t\d+\] t\d+\] \[\[t\d+ t\d+\] t\d+\]\]\]$" (ty "ma")))))

(deftest a-variadic-defn
  (is (= "[:all [t0 t1] [] [:fn [[t0 & t1] :long]]]" (ty "va")))
  (is (= "[:fn [[] :long]]" (ty "use-va"))))

(deftest recursion-in-an-scc
  (is (some? (re-find #" :boolean\]\]\]$" (ty "od?"))))
  (is (some? (re-find #" :boolean\]\]\]$" (ty "ev?"))))
  (is (= "[:fn [[] :boolean]]" (ty "use-ev")))
  (is (= "[:fn [[] :long]]" (ty "use-fact"))))

(deftest every-definition-has-a-summary
  (is (= 33 (count @types)))      ;; the declare names ev?, which its defn then defines
  (is (every? (fn [[_ s]] (= s (an/ty-canon s))) @types)))

;; ── the analyzer's own inserts (§2.4 prelude): a recur argument that conj's onto the loop local it rebinds is
;; wrapped in (vs.core/rt-supersede v (conj v …)), and that answers its second argument, so the loop's vector stays
;; typed (red at 78c25c5393: [:any [:no-summary "vs.core/rt-supersede"]], found by unit 7's no-alloc check)
(deftest the-analyzers-inserts-are-typed
  (let [ts (into {} (an/ty-infer-src (str "(ns t)\n"
                                          "(defn cl [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v 1)) v)))\n"
                                          "(defn dl [] (let [v [1 2]] (count v)))\n")))]
    (is (= "[:all [t0] [] [:fn [[t0] [:vec :long]]]]" (get ts "t/cl")))
    (is (= "[:fn [[] :long]]" (get ts "t/dl")))))

;; ── the call graph's components (§2.7 "SCC"): callees first, a component's members in the order Tarjan's stack gives
;; them up. ty-sccs orders ty-close!'s groups, a defn's arities and the cycle rule's components, so a change to its
;; walk that reorders a component moves texts. Pinned on both node kinds it is given: names and positions.
(deftest sccs-come-callees-first
  (is (= [["c"] ["b" "a"]] (an/ty-sccs ["a" "b" "c"] {"a" ["b"] "b" ["a" "c"]})))
  (is (= [[2 1 0] [3]] (an/ty-sccs [0 1 2 3] {0 [1] 1 [2] 2 [0] 3 [0]})))
  (is (= [[1] [0] [7] [2]] (an/ty-sccs [0 1 2] {0 [1 1] 2 [0 7]})))  ;; an edge twice; a node only an edge names is visited too
  (is (= [[0] [7] [2]] (an/ty-sccs [0 2] {0 [0] 2 [7 0]})))          ;; a self edge is one component of one
  (is (= [] (an/ty-sccs [] {}))))
