(ns vs.vsm.node
  "vs.vsm.node — a definition's analyzer node, written as the form vs.vsm.translate reads (U6 §3 step 10a, §2.6 Input).

   The translator reads FORMS. Before this namespace it read only a definition's source text, through VS's reader, and
   took macros apart itself (macroexpand-1). Here the analyzer analyzes the form (vs.analyzer/vs-analyze, in a
   namespace scope holding the definition's aliases and its namespace's names), and the node it answers is written back
   as a form of special forms only: every macro expanded and every name resolved, as the compiler compiles it.

     node-form   an analyzer node → its form: (if …) (do …) (let* […] …) (loop* […] …) (recur …) (fn* …) (throw …)
                 (quote …) (def …), a call, a literal, a local's symbol, a var's qualified symbol. An op the model has
                 no form for is written (vs.vsm.node/refused <reason> <op>), and the translator refuses it by that
                 reason: try (:catch-class), letfn (:letfn), and every host op (:interop).
     analyze     source text, its namespace's name, {alias ns} and the names the namespace defines → the analyzer's
                 node of the text's first form
     form-of     the same arguments → that node's form

   A def's own fn is named after it (macros.vs defn-core: (def f (fn f [x] …))), so the analyzer reads a self-call as
   the fn's self local. node-form writes that fn without its name, and the self-call as the bare name, which the
   translator resolves to the definition's var: the reading the source path gives (translate.vs def-value). Any other
   named fn keeps its name, and the translator refuses one that calls itself (:letfn), as it does a source form.

   The analyzer writes three literals of a user namespace as calls (analyzer.vs num-literal-node, long-string-node): a
   long past i32 as (vs.core/rt-lng-bits hi lo), a double as (vs.core/rt-dbl-bits hi lo), each value's bits as two int
   literals, and a long string as a tree of (vs.core/rt-scat a b). Each stands for its literal, and node-form writes
   the literal."
  (:require [clojure.string :as str]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]))

(declare node-form)

(defn- forms [arr] (an/cost-list arr (fn [x] (node-form x))))

(defn- binding-vec [arr]
  (vec (mapcat identity (an/cost-list arr (fn [b] [(symbol (.-name b)) (node-form (.-init b))])))))

(defn- literal-call
  "the literal a call of rt-lng-bits, rt-dbl-bits or rt-scat stands for, or nil"
  [f args]
  (cond (and (= f "vs.core/rt-lng-bits") (= 2 (count args)) (every? integer? args))
        (vs.core/rt-lng-bits (first args) (second args))
        (and (= f "vs.core/rt-dbl-bits") (= 2 (count args)) (every? integer? args))
        (vs.core/rt-dbl-bits (first args) (second args))
        (and (= f "vs.core/rt-scat") (= 2 (count args)) (every? string? args))
        (str (first args) (second args))
        :else nil))

(defn- refused [reason op] (list 'vs.vsm.node/refused reason op))

(defn- arity-form [a]
  (let [ps (an/cost-list (.-params a) (fn [b] (symbol (.-name b))))
        ps (if (.-variadic a) (vec (concat (butlast ps) ['& (last ps)])) (vec ps))]
    (list ps (node-form (.-body a)))))

(defn- fn-form
  "a fn node's form; its name is written unless it is drop"
  [n drop]
  (let [nm (.-name n)
        head (if (and (some? nm) (not= nm drop)) ['fn* (symbol nm)] ['fn*])
        arities (if (.-multi n) (an/cost-list (.-arities n) (fn [a] (arity-form a))) [(arity-form n)])]
    (apply list (concat head arities))))

(defn- bare-name [q] (let [i (str/last-index-of q "/")] (if (nil? i) q (subs q (inc i)))))

(defn node-form [n0]
  (let [n (an/cost-anode n0)]
    (if (nil? n)
      nil
      (let [op (.-op n)]
        (cond
          (= op "local") (symbol (.-name n))
          (= op "literal") (.-value n)
          (= op "var") (symbol (.-name n))
          (= op "if") (list 'if (node-form (.-test n)) (node-form (.-then n)) (node-form (.-else n)))
          (= op "do") (cons 'do (forms (.-forms n)))
          (= op "let") (list 'let* (binding-vec (.-bindings n)) (node-form (.-body n)))
          (= op "loop") (list 'loop* (binding-vec (.-bindings n)) (node-form (.-body n)))
          (= op "recur") (cons 'recur (forms (.-args n)))
          (= op "call") (let [f (node-form (.-fn n))
                              args (forms (.-args n))
                              l (when (symbol? f) (literal-call (str f) args))]
                          (if (some? l) l (cons f args)))
          (= op "vector") (vec (forms (.-items n)))
          (= op "set") (cons 'hash-set (forms (.-items n)))
          (= op "map") (cons 'hash-map (interleave (forms (.-keys n)) (forms (.-vals n))))
          (= op "throw") (list 'throw (node-form (.-expr n)))
          (= op "quote") (list 'quote (.-form n))
          (= op "fn") (fn-form n nil)
          (= op "def") (let [q (.-name n)
                             init (an/cost-anode (.-init n))]
                         (list 'def (symbol q)
                               (if (and (some? init) (= (.-op init) "fn")) (fn-form init (bare-name q)) (node-form init))))
          (= op "try") (refused :catch-class op)
          (= op "letfn") (refused :letfn op)
          :else (refused :interop op))))))

(defn analyze
  "the analyzer's node of the first form of src, analyzed in a namespace scope named nsname with the aliases
   {alias ns} and the names defs defined in it"
  [src nsname aliases defs]
  (let [nsc (sc/nsc-new nsname)]
    (doseq [[a t] aliases] (sc/nsc-add-alias! nsc a t))
    (doseq [d defs] (sc/nsc-add-def! nsc d))
    (an/vs-analyze (jw/ir-nth (an/form-vec (rd/read-string-all src nil)) 0) (sc/sc-new) nsc nil)))

(defn form-of
  "the form vs.vsm.translate reads for the first form of src (analyze's arguments)"
  [src nsname aliases defs]
  (node-form (analyze src nsname aliases defs)))
