(ns pkt-b3-bodies-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet B3 — clojure.core names that had no body, the arities they lacked, and bodies whose answer was not
;; Clojure's (core.vs: the "bodies work" section, and the bodies corrected in place). Every expectation is JVM Clojure
;; 1.12's, the corpus's oracle. Before (MEASURED on the committed builder at 5afa68c92): each call pinned here tripped
;; (`RUN-TRIP … ?` or `RUN-TRIP … <name>`), trapped, or answered otherwise than Clojure.

(deftest primed-arithmetic
  (is (= 3 (+' 1 2)))
  (is (= 0 (+')))
  (is (= 10 (+' 1 2 3 4)))
  (is (= 3 (-' 5 2)))
  (is (= -5 (-' 5)))
  (is (= 12 (*' 3 4)))
  (is (= 1 (*')))
  (is (= 24 (*' 1 2 3 4)))
  (is (= 6 (inc' 5)))
  (is (= 2.5 (inc' 1.5)))
  (is (= 4 (dec' 5)))
  (is (= 1.5 (dec' 2.5)))
  (is (nil? (+' nil)))
  ;; the 1-arg + * +' *' are Clojure's (cast Number x): nil passes, called or through a value
  (is (= [nil nil nil nil '(nil 1)] [(+ nil) (* nil) (*' nil) (apply * [nil]) (map + [nil 1])]))
  (is (= :cce (try (+' "a") (catch ClassCastException _ :cce)))))

(deftest num-casts
  (is (= 5 (num 5)))
  (is (= 5.5 (num 5.5)))
  (is (nil? (num nil)))
  (is (= :cce (try (num "x") (catch ClassCastException _ :cce)))))

(deftest unary-plus-times-cast
  (is (= [nil nil] [(+ nil) (* nil)]))
  (is (= 5 (+ 5)))
  (is (= :cce (try (+ "a") (catch ClassCastException _ :cce))))
  (is (= :cce (try (* "a") (catch ClassCastException _ :cce)))))

(deftest bounded-count-reads-at-most-n
  (is (= 5 (bounded-count 3 [1 2 3 4 5])))
  (is (= 3 (bounded-count 3 (filter odd? (range 100)))))
  (is (= 2 (bounded-count 5 (list 1 2))))
  (is (= 3 (bounded-count 3 (range))))
  (is (= 0 (bounded-count 3 nil))))

(deftest special-symbols
  (is (true? (special-symbol? 'if)))
  (is (false? (special-symbol? 'foo)))
  (is (= [true true true true] [(special-symbol? 'case*) (special-symbol? 'deftype*) (special-symbol? '&) (special-symbol? 'clojure.core/import*)]))
  (is (false? (special-symbol? "if")))
  (is (false? (special-symbol? 'clojure.core/if))))

(deftest ident-predicates
  (is (= [true false true] [(qualified-ident? :a/b) (qualified-ident? :a) (qualified-ident? 'a/b)]))
  (is (= [true false false] [(simple-ident? :a) (simple-ident? :a/b) (simple-ident? 1)]))
  (is (false? (qualified-ident? "a/b"))))

(deftest reductions-lazy
  (is (= [1 3 6] (reductions + [1 2 3])))
  (is (= [10 11 13 16] (reductions + 10 [1 2 3])))
  (is (= [0] (reductions + [])))
  (is (= [5] (reductions + 5 [])))
  (is (= [0 1 3 6] (take 4 (reductions + (range)))))
  (is (= 0 (let [a (atom 0)] (reductions + (map (fn [x] (swap! a inc) x) (range 5))) @a)))
  (is (= [1 3 6] (reductions (fn [a b] (if (> (+ a b) 5) (reduced (+ a b)) (+ a b))) [1 2 3 4]))))

(deftest tree-seq-walks-pre-order
  (is (= [[1 [2] 3] 1 [2] 2 3] (tree-seq sequential? seq [1 [2] 3])))
  (is (= [1 2 3] (filter (complement coll?) (tree-seq coll? seq [1 [2 [3]]]))))
  (is (= 10 (reduce + 0 (filter (complement coll?) (tree-seq coll? seq [1 [2 [3 4]]])))))
  (is (= 0 (let [a (atom 0)] (tree-seq (fn [x] (swap! a inc) false) identity [1 [2]]) @a))))

(deftest replace-by-smap
  (is (= [:a 2 :c 2] (replace {1 :a 3 :c} [1 2 3 2])))
  (is (= [1 nil 3] (replace {2 nil} [1 2 3])))
  (is (vector? (replace {1 :a} [1 2 1])))
  (is (seq? (replace {1 :a} (list 1 2 1))))
  (is (= [0 :a 2] (take 3 (replace {1 :a} (range)))))
  (is (= [:a 2] (into [] (replace {1 :a}) [1 2])))
  (is (= 0 (let [a (atom 0)] (replace {} (map (fn [x] (swap! a inc) x) (range 5))) @a))))

(deftest vary-meta-applies-f
  (is (= {:a 1 :b 2} (meta (vary-meta (with-meta [1] {:a 1}) assoc :b 2))))
  (is (= {:b 2} (meta (vary-meta [1] assoc :b 2))))
  (is (= {:k 1} (meta (vary-meta [1] (fn [m] (assoc m :k 1)))))))

(deftest newline-answers-nil
  (is (nil? (newline))))

(deftest conj-arities
  (is (= [] (conj)))
  (is (= [1] (conj [1])))
  (is (= [1 2 3 4 5 6] (conj [1] 2 3 4 5 6)))
  (is (= [] ((fn [f] (f)) conj)))
  (is (= [1] ((fn [f x] (f x)) conj [1]))))

(deftest rand-in-range
  (is (every? (fn [_] (let [r (rand)] (and (>= r 0) (< r 1)))) (range 200)))
  (is (every? (fn [_] (let [r (rand 10)] (and (>= r 0) (< r 10)))) (range 200)))
  (is (> (count (set (repeatedly 50 rand))) 45)))

(deftest rand-int-in-range
  (is (every? (fn [_] (let [r (rand-int 10)] (and (integer? r) (>= r 0) (< r 10)))) (range 200)))
  (is (= 10 (count (set (repeatedly 300 (fn [] (rand-int 10))))))))

(deftest rand-nth-picks-an-element
  (is (contains? #{:a :b :c} (rand-nth [:a :b :c])))
  (is (contains? #{\x \y} (rand-nth "xy")))
  (is (contains? #{1 2} (rand-nth (list 1 2))))
  (is (= :ioobe (try (rand-nth []) (catch IndexOutOfBoundsException _ :ioobe)))))

(deftest shuffle-permutes
  (is (= (range 1 11) (sort (shuffle (range 1 11)))))
  (is (vector? (shuffle [1 2 3])))
  (is (not= (vec (range 30)) (shuffle (range 30))))
  (is (= [] (shuffle []))))

(deftest random-sample-filters
  (is (= [1 2 3] (random-sample 1.0 [1 2 3])))
  (is (empty? (random-sample 0 [1 2 3])))
  (is (= [1 2 3] (into [] (random-sample 1.0) [1 2 3]))))

(deftest get-in-present-nil
  (is (nil? (get-in {:a nil} [:a] :x)))
  (is (nil? (get-in {:a {:b nil}} [:a :b] :nf)))
  (is (= :x (get-in {:a 1} [:b] :x)))
  (is (= :x (get-in {:a nil} [:a :b] :x)))
  (is (nil? (get-in nil [] :x)))
  (is (= {:a 1} (get-in {:a 1} [] :x)))
  (is (= 2 (get-in {:a [1 2]} [:a 1]))))

(deftest dissoc-assoc-refuse-sets
  (is (= :cce (try (dissoc #{:a} :a) (catch ClassCastException _ :cce))))
  (is (= :cce (try (assoc #{} :a 1) (catch ClassCastException _ :cce))))
  (is (nil? (dissoc nil :a)))
  (is (= {:b 2} (dissoc {:a 1 :b 2} :a)))
  (is (= {:a 1} (assoc nil :a 1)))
  (is (= [1 2] (assoc [1] 1 2)))
  (is (= {:a 1 :b 2} (assoc {} :a 1 :b 2))))

(deftest subvec-int-casts
  (is (= [0] (subvec [0 1 2] 0.5 1.33)))
  (is (= [0 1 2] (subvec [0 1 2] ##NaN 3)))
  (is (= [] (subvec [0 1 2] 0 ##NaN)))
  (is (= [1 2] (subvec [0 1 2] 1)))
  (is (= :ioobe (try (subvec [0 1 2] 2 5) (catch IndexOutOfBoundsException _ :ioobe))))
  ;; an index cast as Clojure 1.12 casts an int parameter: longCast, then the exact narrowing to int
  (is (= ["integer overflow" "integer overflow" "Value out of range for long: Infinity"]
         [(try (subvec [0 1 2] 0 1e10) (catch ArithmeticException e (ex-message e)) (catch Throwable _ :other))
          (try (subvec [0 1 2] -1e10 1) (catch ArithmeticException e (ex-message e)) (catch Throwable _ :other))
          (try (subvec [0 1 2] 0 ##Inf) (catch IllegalArgumentException e (ex-message e)) (catch Throwable _ :other))])))

(deftest odd-even-demand-integers
  (is (= [true false true false] [(odd? 1) (odd? 2) (even? 0) (even? -1)]))
  (is (= :iae (try (odd? 1.5) (catch IllegalArgumentException _ :iae))))
  (is (= :iae (try (even? ##Inf) (catch IllegalArgumentException _ :iae))))
  (is (= :iae (try (even? ##NaN) (catch IllegalArgumentException _ :iae))))
  (is (= :iae (try (even? nil) (catch IllegalArgumentException _ :iae))))
  (is (= "Argument must be an integer: 1.5" (try (odd? 1.5) (catch IllegalArgumentException e (ex-message e))))))

(deftest quot-rem-mod-non-finite
  (is (= :nfe (try (quot ##Inf 1) (catch NumberFormatException _ :nfe))))
  (is (= :nfe (try (quot ##NaN 1) (catch NumberFormatException _ :nfe))))
  (is (= :nfe (try (rem ##-Inf 2) (catch NumberFormatException _ :nfe))))
  (is (= :nfe (try (mod ##Inf 3) (catch NumberFormatException _ :nfe))))
  (is (= [3 1 2 -1 2] [(quot 7 2) (rem 7 2) (mod -1 3) (rem -1 3) (mod 5 3)]))
  (is (= :ae (try (quot 1 0) (catch ArithmeticException _ :ae)))))

(deftest max-min-nan-wins
  (is (= [true true true true] [(NaN? (min 1.0 ##NaN)) (NaN? (max ##NaN 1.0)) (NaN? (max 1 ##NaN)) (NaN? (min ##NaN 2))]))
  (is (= [2 1 3 1] [(max 1 2) (min 1 2) (max 1 2 3) (min 3 2 1)])))

(deftest symbol-argument-checks
  (is (= :iae (try (symbol nil) (catch IllegalArgumentException _ :iae))))
  (is (= :cce (try (symbol :a "b") (catch ClassCastException _ :cce))))
  (is (= :iae (try (symbol 5) (catch IllegalArgumentException _ :iae))))
  (is (= ['a/b 'b 'x 'k/v] [(symbol "a" "b") (symbol nil "b") (symbol "x") (symbol :k/v)])))

(deftest reduce-lazy-walk
  (is (= 105 (reduce (fn [a x] (if (> a 100) (reduced a) (+ a x))) 0 (range))))
  (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) (range))))
  (is (= 10 (reduce + (take 5 (range)))))
  (is (= 0 (reduce + [])))
  (is (= 5 (reduce + 5 nil)))
  (is (= 6 (reduce + (map inc [0 1 2])))))

(deftest associative-reversible
  (is (= [true true false false] [(associative? {}) (associative? [1]) (associative? #{1}) (associative? (list 1))]))
  (is (= [true true true false false] [(reversible? [1]) (reversible? (sorted-map :a 1)) (reversible? (sorted-set 1)) (reversible? {:a 1}) (reversible? #{1})])))

(deftest with-meta-needs-an-iobj
  (is (= :cce (try (with-meta 5 {}) (catch ClassCastException _ :cce))))
  (is (= :cce (try (with-meta true {}) (catch ClassCastException _ :cce))))
  (is (= :cce (try (with-meta \a {}) (catch ClassCastException _ :cce))))
  (is (= :npe (try (with-meta nil {}) (catch NullPointerException _ :npe))))
  (is (= {:a 1} (meta (with-meta [1] {:a 1})))))

(deftest pop!-refusals
  (is (= [1] (persistent! (pop! (transient [1 2])))))
  (is (= :ise (try (pop! (transient [])) (catch IllegalStateException _ :ise))))
  (is (= :cce (try (pop! [1 2]) (catch ClassCastException _ :cce))))
  (is (= :cce (try (pop! (transient {:a 1})) (catch ClassCastException _ :cce)))))

(deftest persistent!-refusals
  (is (= :cce (try (persistent! [1 2]) (catch ClassCastException _ :cce))))
  (is (= :npe (try (persistent! nil) (catch NullPointerException _ :npe))))
  (is (= :cce (try (persistent! 5) (catch ClassCastException _ :cce))))
  (is (= [1 2] (persistent! (transient [1 2]))))
  (is (= {:a 1} (persistent! (transient {:a 1})))))

(deftest conj!-refusals
  (is (= :cce (try (conj! [1 2] 3) (catch ClassCastException _ :cce))))
  (is (= :cce (try (conj! (transient {}) #{:a 1}) (catch ClassCastException _ :cce))))
  (is (= :iae (try (conj! (transient {}) [1 2 3]) (catch IllegalArgumentException _ :iae))))
  (is (= {:a 1 :b 2} (persistent! (conj! (transient {}) (seq {:a 1 :b 2})))))
  (is (= {:a 1} (persistent! (conj! (transient {}) [:a 1]))))
  (is (= [1 2] (persistent! (conj! (transient [1]) 2)))))

(deftest assoc!-refusals
  (is (= :cce (try (assoc! {:a 1} :b 2) (catch ClassCastException _ :cce))))
  (is (= :npe (try (assoc! nil :b 2) (catch NullPointerException _ :npe))))
  (is (= {:a 1 :b 2} (persistent! (assoc! (transient {:a 1}) :b 2)))))

(deftest dissoc!-refuses-sets
  (is (= :cce (try (dissoc! (transient #{1}) 1) (catch ClassCastException _ :cce))))
  (is (= {:b 2} (persistent! (dissoc! (transient {:a 1 :b 2}) :a)))))

(deftest transient-demands-editable
  (is (= :cce (try (transient 1) (catch ClassCastException _ :cce))))
  (is (= :cce (try (transient (list 1)) (catch ClassCastException _ :cce))))
  (is (= :npe (try (transient nil) (catch NullPointerException _ :npe))))
  (is (= [1] (persistent! (transient [1])))))

(deftest assoc!-variadic
  (is (= {:a 1 :b nil} (persistent! (assoc! (transient {}) :a 1 :b))))
  (is (= [9 nil] (persistent! (apply assoc! (transient []) [0 9 1]))))
  (is (= {:a 1 :b 2 :c 3} (persistent! (assoc! (transient {}) :a 1 :b 2 :c 3)))))

(deftest first-of-a-non-seqable
  (is (= :iae (try (first 42) (catch IllegalArgumentException _ :iae))))
  (is (= :iae (try (first true) (catch IllegalArgumentException _ :iae))))
  (is (= "Don't know how to create ISeq from: java.lang.Long" (try (first 42) (catch IllegalArgumentException e (ex-message e)))))
  (is (= [1 nil \a [:a 1]] [(first [1]) (first nil) (first "ab") (first {:a 1})])))

(deftest range-zero-step
  (is (= [0 0 0] (vec (take 3 (range 0 5 0)))))
  (is (= [5 5] (vec (take 2 (range 5 0 0)))))
  (is (= [] (vec (range 3 3 0))))
  (is (= [0 2 4] (vec (range 0 5 2)))))

(deftest nth-unsupported-types
  (is (= [:uoe :uoe] [(try (nth #{1 2} 0) (catch UnsupportedOperationException _ :uoe)) (try (nth #{1 2} 0 :nf) (catch UnsupportedOperationException _ :uoe))]))
  (is (= [:uoe :uoe :uoe :uoe] (mapv (fn [x] (try (nth x 0 :nf) (catch UnsupportedOperationException _ :uoe))) [{:a 1} :k 42 inc])))
  (is (= :nf (nth #{1} -1 :nf)))
  (is (= [:d 2 :nf] [(nth nil 5 :d) (nth [1 2] 1 :nf) (nth [1 2] 5 :nf)])))

(deftest keys-vals-over-entries
  (is (= [[:a :c] [1 3]] (let [es (filter (fn [e] (odd? (second e))) {:a 1 :b 2 :c 3})] [(vec (keys es)) (vec (vals es))])))
  (is (= [:a :b] (vec (keys (seq {:a 1 :b 2})))))
  (is (= [nil nil nil] [(keys []) (vals #{}) (keys "")]))
  (is (= :cce (try (vec (keys ["ab"])) (catch ClassCastException _ :cce))))
  (is (= [[:a :b] [1 2]] [(vec (keys {:a 1 :b 2})) (vec (vals {:a 1 :b 2}))]))
  (is (nil? (keys {}))))

(deftest set-of-a-set-is-itself
  (is (let [s #{1 2 3}] (identical? s (set s))))
  (is (= [#{1 2} #{[:a 1]} #{\a \b} #{}] [(set [1 1 2]) (set {:a 1}) (set "ab") (set nil)]))
  ;; a set carrying metadata: the same set without it ((with-meta coll nil)), a sorted one still sorted
  (is (= [nil #{1} nil true] (let [s (set (with-meta #{1} {:k 1})) t (set (with-meta (sorted-set 2 1) {:k 1}))]
                               [(meta s) s (meta t) (sorted? t)]))))

(deftest read-string-opts
  (is (= 42 (read-string {:eof nil} "42")))
  (is (= :none (read-string {:eof :none} "")))
  (is (nil? (read-string {:eof nil} "")))
  (is (= :threw (try (read-string {} "") (catch RuntimeException _ :threw)))))

(defmulti b3-mm identity)
(defmethod b3-mm 1 [_] :one)
(defmethod b3-mm 2 [_] :two)
(deftest multimethod-tables
  (is (= 2 (count (methods b3-mm))))
  (is (= :one ((get (methods b3-mm) 1) 1)))
  (is (= :two ((get-method b3-mm 2) 2)))
  (is (nil? (get-method b3-mm 3)))
  (is (= :cce (try (methods 5) (catch ClassCastException _ :cce)))))
(defmulti b3-mm2 identity)
(defmethod b3-mm2 :x [_] 1)
(defmethod b3-mm2 :default [_] :d)
(deftest remove-method-drops
  (is (= :d ((get-method b3-mm2 :zzz) :zzz)))
  (is (= [1 :d] [(b3-mm2 :x) (do (remove-method b3-mm2 :x) (b3-mm2 :x))])))

(deftest contains?-of-a-string
  (is (= [true false false] [(contains? "abc" 1) (contains? "abc" 5) (contains? "abc" -1)]))
  (is (= :iae (try (contains? "abc" "a") (catch IllegalArgumentException _ :iae))))
  (is (= [true false true] [(contains? {:a 1} :a) (contains? [1] 3) (contains? #{2} 2)])))

(deftest atom-options
  (is (= [{:m 1} 1] (let [a (atom 1 :meta {:m 1} :validator pos?)] [(meta a) @a])))
  (is (= :ise (try (atom {} :validator (constantly false)) (catch IllegalStateException _ :ise))))
  (is (= [:cce :cce] [(try (atom nil :meta 5) (catch ClassCastException _ :cce)) (try (atom nil :meta #{}) (catch ClassCastException _ :cce))]))
  (is (= :ise (let [a (atom 1 :validator pos?)] (try (reset! a -1) (catch IllegalStateException _ :ise)))))
  (is (= 5 (let [a (atom 1 :validator pos?)] (reset! a 5) @a)))
  (is (= 1 @(atom 1 :meta nil :validator nil))))

(deftest promise-deliver
  (is (= 5 (let [p (promise)] (deliver p 5) @p)))
  (is (nil? (let [p (promise)] (deliver p 5) (deliver p 6))))
  (is (= 5 (let [p (promise)] (deliver p 5) (deliver p 6) @p)))
  (is (= :timeout (deref (promise) 10 :timeout)))
  (is (= 7 (let [p (promise)] (deliver p 7) (deref p 10 :timeout))))
  (is (= [false true] (let [p (promise)] [(realized? p) (do (deliver p 1) (realized? p))]))))

(deftest double-cast
  (is (= [3.0 1.5] [(double 3) (double 1.5)]))
  (is (= :cce (try (double \a) (catch ClassCastException _ :cce))))
  (is (= :npe (try (double nil) (catch NullPointerException _ :npe)))))

(deftest float-cast
  (is (= [3.0 1.5] [(float 3) (float 1.5)]))
  (is (= [:iae :iae] [(try (float 1e300) (catch IllegalArgumentException _ :iae)) (try (float ##Inf) (catch IllegalArgumentException _ :iae))]))
  (is (NaN? (float ##NaN)))
  (is (= :cce (try (float \a) (catch ClassCastException _ :cce)))))

(deftest short-cast
  (is (= [1 1 -1 97] [(short 1) (short 1.9) (short -1.9) (short \a)]))
  ;; a double is range-checked before it truncates (the call's shortCast(double)). (short ##NaN) is not pinned here:
  ;; since the A5+A2 collation a direct call is A2's num-short row (analyzer.vs num-arith-name), which answers 0 where
  ;; the JVM's direct call refuses — BODIES-REPORT.md names it
  (is (= [:iae :iae]
         [(try (short -32768.5) (catch IllegalArgumentException _ :iae) (catch Throwable _ :other))
          (try (short 32767.5) (catch IllegalArgumentException _ :iae) (catch Throwable _ :other))]))
  ;; the refused value as Double.toString spells it: a fraction of 10^7 or more in scientific notation
  (is (= "Value out of range for short: 1.50000005E7"
         (try (short 15000000.5) (catch IllegalArgumentException e (ex-message e)) (catch Throwable _ :other))))
  (is (= [:iae :iae] [(try (short 32768) (catch IllegalArgumentException _ :iae)) (try (short -32769) (catch IllegalArgumentException _ :iae))]))
  (is (= 32767 (short 32767)))
  ;; through a value the call is this work's body — RT.shortCast(Object): RT.longCast first (NaN 0, a fraction
  ;; truncated), then the range
  (is (= [0 :iae 7] [(first (map short [##NaN])) (try (first (map short [32768.0])) (catch IllegalArgumentException _ :iae) (catch Throwable _ :other))
                     (first (map short [7.9]))])))

(deftest tagged-literal-value
  (is (= (tagged-literal 'x [1 2]) (tagged-literal 'x [1 2])))
  (is (not= (tagged-literal 'x [1]) (tagged-literal 'y [1])))
  (is (= ['x [1 2]] (let [t (tagged-literal 'x [1 2])] [(:tag t) (:form t)])))
  (is (= 2 (count {(tagged-literal 'x [1]) :a (tagged-literal 'x [2]) :b}))))

(deftest vary-meta-variadic
  (is (= {:a 1 :b 2 :c 3} (meta (vary-meta (with-meta [1] {:a 1}) assoc :b 2 :c 3))))
  (is (= {:k [1 2 3 4]} (meta (vary-meta [1] (fn [m a b c d] {:k [a b c d]}) 1 2 3 4)))))

(deftest conj-entry-seq-onto-map
  (is (= {:z 1 :a 1 :b 2} (conj {:z 1} (seq (sorted-map :a 1 :b 2)))))
  (is (= {:a 1 :b 2} (conj {} (seq {:a 1 :b 2}))))
  (is (= :cce (try (conj {} (list 1 2)) (catch ClassCastException _ :cce))))
  (is (= :iae (try (conj {} 5) (catch IllegalArgumentException _ :iae))))
  (is (= {:a 1 :b 2} (conj {:a 1} {:b 2}))))

(deftest keys-vals-want-entries
  (is (= :cce (try (vec (keys [[:a 1 2]])) (catch ClassCastException _ :cce))))
  (is (= :cce (try (vec (vals [[:a]])) (catch ClassCastException _ :cce))))
  (is (= [[:a] [1]] [(vec (keys (seq {:a 1}))) (vec (vals (seq {:a 1})))])))

(deftest shuffle-wants-a-collection
  (is (= [:cce :cce :cce] [(try (shuffle "abc") (catch ClassCastException _ :cce)) (try (shuffle 5) (catch ClassCastException _ :cce)) (try (shuffle {:a 1}) (catch ClassCastException _ :cce))]))
  (is (= :npe (try (shuffle nil) (catch NullPointerException _ :npe))))
  (is (= [3 2 2 2] [(count (shuffle #{1 2 3})) (count (shuffle (list 1 2))) (count (shuffle (map inc [1 2]))) (count (shuffle (seq [1 2])))])))

(deftest set-of-a-set-sheds-metadata
  (is (nil? (meta (set (with-meta #{1 2} {:a 1})))))
  (is (= #{1 2} (set (with-meta #{1 2} {:a 1}))))
  (is (= {:a 1} (let [s (with-meta #{1 2} {:a 1})] (set s) (meta s))))
  (is (sorted? (set (with-meta (sorted-set 2 1) {:a 1})))))
