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
   the literal.

   What the analyzer routes or wraps is written back as the core form it stands for: a core name's row (vs.core/num-add
   → +, the routes table), a last use's drops and its lu__ret wrapper (left out: the model drops at its own frame
   points), a defn's var-meta init (its def), the str door (str a b), and a map or set literal's row (hash-map /
   hash-set over its items)."
  (:require [clojure.string :as str]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.vsm.translate :as tr]))

(declare node-form)

(def ^:private routes
  "the analyzer's row of a core name the translator reads → that core name (clojure.core/<name>): the inverse of the
   analyzer's own routing in a user namespace (analyzer.vs num-name, text-full-name), so `+`, which the node calls as
   vs.core/num-add, reads as `+` again. Only the names the translator reads are inverted (tr/core-names), each from
   the analyzer's function, never from a table copied here. A row no such name routes to keeps its own name, and the
   translator refuses it by name (:unmodelled-fn)"
  (let [nsc (sc/nsc-new "vs.vsm.node.routes")]
    (into {} (keep (fn [nm]
                     (let [full (str "clojure.core/" nm)
                           r (or (an/num-name nm) (an/text-full-name nsc full))]
                       (when (and (string? r) (not= r nm) (not= r full)) [r (symbol "clojure.core" nm)])))
                   (tr/core-names)))))

(defn- var-call? [x nm] (and (seq? x) (= (symbol nm) (first x))))

(defn- literal-value
  "a literal node's value as the translator reads it: a keyword literal's value is the READER's keyword (analyzer.vs
   gd-lit?: reader-keyword? or nil), written as the keyword it reads as"
  [v]
  (if (and (some? v) (an/gd-lit? v)) (keyword (rd/keyword-ns v) (an/vs-kw-text v)) v))

(defn- drop-form?
  "a last-use drop the analyzer places (analyzer.vs lu-drops-onto: (vs.core/rt-drop-own x)). The model drops what a
   scope lets go where its own frame does (vs.vsm.model VsM.closeScopeL, VsM.freeCell), so the node's placement of the
   same drops is left out: no value and no allocation depends on it, and the check judges allocations"
  [x]
  (var-call? x "vs.core/rt-drop-own"))

(defn- do-form
  "a do node's forms, the analyzer's last-use drops left out (drop-form?): one form left is that form"
  [fs]
  (let [fs (remove drop-form? fs)]
    (if (= 1 (count fs)) (first fs) (cons 'do fs))))

(defn- named? [x prefix] (and (symbol? x) (str/starts-with? (str x) prefix)))

(defn- str-door
  "(str a b) as a program namespace's analyzer writes it (analyzer.vs sd-str-form, THE STR DOOR AT THE CALL): (let*
   [r__sdK (vs.core/rt-str2-door a b)] (if (vs.core/rt-same? r__sdK a) (vs.core/prog--str--2 a b) r__sdK)), with a and
   b first bound to a__sdK and b__sdK unless both are symbols. Both of the door's answers are str's answer, so the let
   is (str a b) — the outer let once its body is that; nil for any other let"
  [bv body]
  (cond
    (and (= 2 (count bv)) (named? (nth bv 0) "r__sd") (var-call? (nth bv 1) "vs.core/rt-str2-door")
         (= 3 (count (nth bv 1))))
    (cons 'clojure.core/str (rest (nth bv 1)))
    (and (= 4 (count bv)) (named? (nth bv 0) "a__sd") (named? (nth bv 2) "b__sd")
         (var-call? body "clojure.core/str") (= (vec (rest body)) [(nth bv 0) (nth bv 2)]))
    (list 'clojure.core/str (nth bv 1) (nth bv 3))
    :else nil))

(defn- let-form
  "a let node's form. The analyzer's last-use result, (let* [lu__retK v] … lu__retK) once its drops are left out
   (analyzer.vs lu-after), is v; its str door is (str a b) (str-door)"
  [bv body]
  (let [s (str-door bv body)]
    (cond (some? s) s
          (and (= 2 (count bv)) (named? (first bv) "lu__ret") (= body (first bv))) (second bv)
          :else (list 'let* bv body))))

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

(defn- row-form
  "the collection a literal's row call builds (analyzer.vs lu-literal-form: a map or set literal is (vs.core/rt-kvmap-own
   [k0 v0 …]) or (vs.core/rt-setof-own [e0 …]), whose row owns the items), written as the call the translator reads, or
   nil"
  [f args]
  (when (and (= 1 (count args)) (vector? (first args)))
    (cond (= f "vs.core/rt-kvmap-own") (cons 'hash-map (first args))
          (= f "vs.core/rt-setof-own") (cons 'hash-set (first args))
          :else nil)))

(defn- refused [reason op] (list 'vs.vsm.node/refused reason op))

(defn- arity-form [a]
  (let [ps (an/cost-list (.-params a) (fn [b] (symbol (.-name b))))
        ps (if (.-variadic a) (vec (concat (butlast ps) ['& (last ps)])) (vec ps))]
    (list ps (node-form (.-body a)))))

(defn- fn-form
  "a fn node's form; its name is written unless own? (a def's own fn: its self-calls read as the def's var, and its
   name field reads `col`, not the def's name — MEASURED 2026-12-14 on pair 998eb162ad9b1897, `(defn fact …)`)"
  [n own?]
  (let [nm (.-name n)
        head (if (and (some? nm) (not own?)) ['fn* (symbol nm)] ['fn*])
        arities (if (.-multi n) (an/cost-list (.-arities n) (fn [a] (arity-form a))) [(arity-form n)])]
    (apply list (concat head arities))))

(defn- def-or-do
  "a do node's form. A def in a user namespace is (do (def …) (vs.core/prog-h-def-meta! …)): the def and its var's
   metadata (analyzer.vs user-def-meta?), which no answer of the def's value reads — that do is its def"
  [fs]
  (if (and (seq? (first fs)) (= 'def (first (first fs))) (seq (rest fs))
           (every? (fn [x] (var-call? x "vs.core/prog-h-def-meta!")) (rest fs)))
    (first fs)
    (do-form fs)))

(defn node-form [n0]
  (let [n (an/cost-anode n0)]
    (if (nil? n)
      nil
      (let [op (.-op n)]
        (cond
          (= op "local") (symbol (.-name n))
          (= op "literal") (literal-value (.-value n))
          (= op "var") (let [q (.-name n)] (or (get routes q) (symbol q)))
          (= op "if") (list 'if (node-form (.-test n)) (node-form (.-then n)) (node-form (.-else n)))
          (= op "do") (def-or-do (forms (.-forms n)))
          (= op "let") (let-form (binding-vec (.-bindings n)) (node-form (.-body n)))
          (= op "loop") (list 'loop* (binding-vec (.-bindings n)) (node-form (.-body n)))
          (= op "recur") (cons 'recur (forms (.-args n)))
          (= op "call") (let [f (node-form (.-fn n))
                              args (forms (.-args n))
                              l (when (symbol? f) (or (literal-call (str f) args) (row-form (str f) args)))]
                          (if (some? l) l (cons f args)))
          (= op "vector") (vec (forms (.-items n)))
          (= op "set") (cons 'hash-set (forms (.-items n)))
          (= op "map") (cons 'hash-map (interleave (forms (.-keys n)) (forms (.-vals n))))
          (= op "throw") (list 'throw (node-form (.-expr n)))
          (= op "quote") (list 'quote (.-form n))
          (= op "fn") (fn-form n false)
          (= op "def") (let [q (.-name n)
                             init (an/cost-anode (.-init n))]
                         (list 'def (symbol q)
                               (if (and (some? init) (= (.-op init) "fn")) (fn-form init true) (node-form init))))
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
