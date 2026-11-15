(ns pkt-d2-defmacro-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as cstr]))

;; UP1 packet D2 (test/up1-conformance/WORK-ITEMS.md): a user `defmacro` is expanded at compile time. The macro's body
;; runs in the compiler over the call's forms (analyzer.vs, USER MACROS and THE MACRO EVALUATOR) with `&form` the call
;; and `&env` its enclosing locals; the analyzer compiles what it returns in place of the call. Before (builder f87257fc)
;; a defmacro compiled to a call of a function `defmacro`, and every use of the macro was refused at compile time,
;; `Unable to resolve symbol: <name> in this context`.

(defmacro d2-add [a b] `(+ ~a ~b))
(defmacro d2-unless [c body] `(if ~c nil ~body))
(defmacro d2-sum [& xs] `(+ ~@xs))
(defmacro d2-gensym [] `(let [x# 1] x#))
(defmacro d2-anon [] `(mapv #(* % 2) [1 2 3]))

(deftest templates
  (is (= 3 (d2-add 1 2)))
  (is (= 1 (d2-unless false 1)))
  (is (nil? (d2-unless true 1)))
  (is (= 6 (d2-sum 1 2 3)))
  (is (= 0 (d2-sum)))
  (is (= 1 (d2-gensym)))
  (is (= [2 4 6] (d2-anon))))

;; a body that builds its expansion with the core fns, not a template
(defmacro d2-twice ([x] (list (quote *) x 2)))
(defmacro d2-cons [] (cons (quote +) (quote (1 2))))
(defmacro d2-concat [] (concat (list (quote +)) (list 1 2 3)))
(defmacro d2-mapped [& xs] (cons (quote vector) (map (fn [x] (list (quote inc) x)) xs)))
(defmacro d2-loop [n] (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc i)) acc)))
(defmacro d2-letfn [n] (letfn [(sq [x] (* x x))] (sq n)))
(defmacro d2-for [n] (vec (for [i (range n) :when (odd? i)] i)))

(deftest bodies-that-compute
  (is (= 10 (d2-twice 5)))
  (is (= 3 (d2-cons)))
  (is (= 6 (d2-concat)))
  (is (= [2 3 4] (d2-mapped 1 2 3)))
  (is (= [0 1 2 3] (d2-loop 4)))
  (is (= 49 (d2-letfn 7)))
  (is (= [1 3 5] (d2-for 7))))

;; arities, a docstring, an attr-map, name metadata
(defmacro d2-arity ([a] :one) ([a b] :two) ([a b c] :three) ([a b c d] :four))
(defmacro d2-doc "the doc" {:arglists (quote ([x]))} [x] (list (quote inc) x))
(defmacro ^{:private true} d2-private [] 7)
(defmacro d2-variadic-first ([a b k & more] :var) ([a b c] :fixed3))
(defmacro d2-delegate ([m] `(d2-delegate :d nil ~m)) ([l t m] (list (quote vector) l t m)))

(deftest arities-and-attributes
  (is (= [:one :two :three :four] [(d2-arity 1) (d2-arity 1 2) (d2-arity 1 2 3) (d2-arity 1 2 3 4)]))
  (is (= 10 (d2-doc 9)))
  (is (= 7 (d2-private)))
  (testing "the exact fixed arity wins over a variadic one declared first"
    (is (= :fixed3 (d2-variadic-first 1 2 3)))
    (is (= :var (d2-variadic-first 1 2 3 4))))
  (is (= [:d nil 9] (d2-delegate 9))))

;; destructuring in the params
(defmacro d2-rest [& [a & more :as all]] (list (quote quote) [a (vec more) (vec all)]))
(defmacro d2-fixed [[a b]] (list (quote quote) [b a]))
(defmacro d2-kw [& {:keys [x] :or {x 0}}] (list (quote quote) x))

(deftest destructuring
  (is (= [1 [2 3] [1 2 3]] (d2-rest 1 2 3)))
  (is (= [2 1] (d2-fixed [1 2])))
  (is (= 5 (d2-kw :x 5)))
  (is (= 0 (d2-kw))))

;; &form and &env
(defmacro d2-form [x] (list (quote quote) [(name (first &form)) (count &form)]))
(defmacro d2-env [] (list (quote quote) (vec (sort (map name (keys &env))))))
(defmacro d2-closure [] (let [f (fn [] (name (first &form)))] (list (quote quote) (f))))

;; &env is read where the call stands: outside `is`, whose expansion binds its own locals around the actual value
(def d2-env-names (let [zz 1 yy 2] (d2-env)))
(def d2-env-nested (let [zz 1] ((fn [aa] (let [yy 2] (d2-env))) 0)))

(deftest form-and-env
  (is (= ["d2-form" 2] (d2-form :x)))
  (is (= ["yy" "zz"] d2-env-names))
  (is (= ["aa" "yy" "zz"] d2-env-nested))
  (is (= "d2-closure" (d2-closure))))

;; an argument reaches the macro as Clojure's reader gives it: a syntax-quote expanded, a set literal a set
(defmacro d2-arg-shape [f] (list (quote quote) [(seq? f) (= (quote quote) (first f)) (name (second f))]))
(defmacro d2-set-arg [f] (list (quote quote) [(set? (second f)) (map? (second f))]))

(deftest arguments-arrive-read
  (is (= [true true "some-name"] (d2-arg-shape `some-name)))
  (is (= [true false] (d2-set-arg (x #{1 2})))))

;; a macro that defines a macro, the inner template's auto-gensyms the outer's
(defmacro d2-outer [n] `(defmacro ~(symbol (str "d2-gen-" n)) [x# y#] `(vector ~y# ~x# ~x#)))
(d2-outer one)

(deftest macro-defining-macros
  (is (= [:b :a :a] (d2-gen-one :a :b))))

;; a macro used inside a fn, shadowed by a local, and expanded by macroexpand-1
(defmacro d2-inc [a] (list (quote inc) a))

(deftest use-sites
  (is (= 6 ((fn [x] (d2-inc x)) 5)))
  (is (= :local (let [d2-inc (fn [_] :local)] (d2-inc 1))))
  (is (= "(inc 5)" (pr-str (macroexpand-1 (quote (d2-inc 5))))))
  (is (= (quote (inc 5)) (macroexpand (quote (d2-inc 5))))))

;; macroexpand of a defmacro answers the JVM's expansion: the arities with &form and &env leading, a docstring and
;; attr-maps where defn takes them, then the var marked a macro
(deftest defmacro-expands-as-the-jvm-does
  (is (= "(do (clojure.core/defn mm ([&form &env a] a)) (. (var mm) (setMacro)) (var mm))"
         (pr-str (macroexpand-1 (quote (defmacro mm [a] a))))))
  (is (= "(do (clojure.core/defn mm \"d\" {:k 1} ([&form &env a & r] a)) (. (var mm) (setMacro)) (var mm))"
         (pr-str (macroexpand-1 (quote (defmacro mm "d" {:k 1} [a & r] a))))))
  (is (= "(do (clojure.core/defn mm ([&form &env a] a) ([&form &env a b] b) {:k 1}) (. (var mm) (setMacro)) (var mm))"
         (pr-str (macroexpand (quote (defmacro mm ([a] a) ([a b] b) {:k 1}))))))
  (is (= "(do (clojure.core/defn mm) (. (var mm) (setMacro)) (var mm))" (pr-str (macroexpand-1 (quote (defmacro mm)))))))

;; cond-> and cond->> expand as the reference does: one let, a step per pair threading through -> / ->>, the last
;; step the body
(defn- gnorm [f] (cstr/replace (pr-str f) #"G__[0-9]+" "g"))

(deftest cond-threading-expands-as-the-reference
  (is (= "(clojure.core/let [g 1 g (if true (clojure.core/-> g inc) g)] (if false (clojure.core/-> g (+ 2)) g))"
         (gnorm (macroexpand-1 (quote (cond-> 1 true inc false (+ 2)))))))
  (is (= "(clojure.core/let [g 1] g)" (gnorm (macroexpand-1 (quote (cond-> 1))))))
  (is (= "(clojure.core/let [g [1]] (if true (clojure.core/->> g (map inc)) g))"
         (gnorm (macroexpand-1 (quote (cond->> [1] true (map inc)))))))
  (testing "and the expansions run"
    (is (= 4 (cond-> 1 true inc (odd? 1) (* 2))))
    (is (= 1 (cond-> 1)))
    (is (= [2 3] (cond->> [1 2] true (map inc) false (map dec) true vec)))))

;; definline defines a fn whose body is its template instantiated over the params
(definline d2-sq [x] `(* ~x ~x))

(deftest definline-defines-the-expansion
  (is (= 9 (d2-sq 3)))
  (is (= [1 4 9] (mapv d2-sq [1 2 3]))))
