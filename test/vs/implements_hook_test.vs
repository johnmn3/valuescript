(ns implements-hook-test
  "THE HOOK MUST NOT ASK ITSELF. vs.core's collection predicates ask a typed value's class through vs.interop's
   \" vs-implements?\" hook, and the hook asks class-name-of. A class-name-of that asks one of those predicates of the same
   value never ends. It has happened twice: vector? of a fixed-layout deftype instance (2026-11-18), and sorted? of a
   record in its map form, one that carries a key beyond its fields (0da482c9965; 2026-12-25, pair 7e9b17a4afec7c58:
   fin_u5_records, pkt_d5_printer, reitit and reitit_frontend ended in it).

   Which values: prog-h-implements? asks the hook for a map root of a typed kind and for a struct block that is no tuple,
   nothing else. So the rule below: until class-name-of has decided those two, it asks the value nothing but raw rows
   (vs.core/rt-…) and predicates that ask no hook."
  (:require [clojure.string :as cs]
            [clojure.test :refer [deftest testing is]]))

(defrecord R [a b])
(deftype D [x])

;; every expected value is Clojure 1.12.0's
(deftest a-record-with-a-further-key-has-a-class
  (let [r (assoc (->R 1 2) :c 3)]
    (is (= [true true false] [(record? r) (map? r) (sorted? r)]))
    (is (= [false false false false] [(seq? r) (list? r) (vector? r) (sequential? r)]))
    (is (= [true true true true] [(coll? r) (associative? r) (counted? r) (seqable? r)]))
    ;; (ifn? r) and (instance? clojure.lang.IPersistentMap r) are wrong: docs/semantics.md, A record's class: open
    (is (= [false false] [(indexed? r) (reversible? r)]))
    (is (= [true true] [(instance? R r) (= (class r) (class (->R 1 2)))]))
    (is (false? (instance? Exception r)))
    (is (= 3 (count r)))))

;; a program that names a host class carries vs.interop, and with it the hook; so does the evaluator behind `vs -e`, where
;; every printed record ended in the endless question (2026-12-25)
(deftest a-record-beside-a-host-class
  (let [r (->R 1 2) x (assoc r :c 3)]
    (is (= 2.0 (Math/sqrt 4.0)))
    (testing "printed"
      (is (= ["#implements_hook_test.R{:a 1, :b 2}" "#implements_hook_test.R{:a 1, :b 2, :c 3}"] [(pr-str r) (pr-str x)]))
      (is (= "[#implements_hook_test.R{:a 1, :b 2, :c 3}]" (str [x])))
      (is (= "#implements_hook_test.R{:a 1, :b 2, :c 3}\n" (with-out-str (println x)))))
    (testing "compared"
      (is (= [true true] [(= r (->R 1 2)) (= x (assoc (->R 1 2) :c 3))]))
      (is (= [false false false false] [(= r x) (= x r) (= r {:a 1 :b 2}) (= {:a 1 :b 2 :c 3} x)]))
      (is (= [1 2] [(count (hash-set r (->R 1 2))) (count (hash-set r x))])))
    (testing "as a seq"
      (is (= [[:a 1] [:b 2]] (seq r)))
      (is (= [[:a 1] [:b 2] [:c 3]] (seq x)))
      (is (= [[:a :b] [:a :b :c]] [(keys r) (keys x)]))
      (is (= {:a 1 :b 2 :c 3} (into {} x))))
    (testing "a map, whatever its class declares"
      (is (= [true true] [(map? r) (map? x)]))
      (is (= [2 3] [(count r) (count x)])))))

(deftest a-deftype-instance-has-a-class

  (let [d (->D 1)]
    (is (= [false false false false false] [(seq? d) (list? d) (vector? d) (sorted? d) (coll? d)]))
    (is (= [true false] [(instance? D d) (instance? clojure.lang.IPersistentMap d)]))))

(deftest a-sorted-map-and-a-sorted-set-keep-their-class
  (is (= ["clojure.lang.PersistentTreeMap" "clojure.lang.PersistentTreeSet"]
         [(.getName (class (sorted-map 1 2))) (.getName (class (sorted-set 1)))]))
  (is (false? (instance? Exception (sorted-map-by > 1 :a 2 :b)))))

;; ── the rule, read from the sources ─────────────────────────────────────────────────────────────

(defn code-of [text]   ;; a source text without its comments and strings
  (cs/join "\n" (map (fn [l] (cs/replace l #"\"[^\"]*\"|;.*$" "")) (cs/split-lines text))))

(def core-code (code-of (slurp "src/vs/core.vs")))
(def interop-text (slurp "src/vs/interop.vs"))

(defn defn-code [nm]
  (let [t (code-of interop-text) i (cs/index-of t (str "(defn " nm "\n"))]
    (subs t i (cs/index-of t "\n(def" (inc i)))))

;; the predicates that ask the hook: each `(defn prog--<name>--1 [x]` of core.vs whose body opens with prog-h-implements?
(def asking
  (set (map second (re-seq #"\(defn prog--(\S+)--1 \[x\]\s+\(if \(prog-h-implements\? x " core-code))))

(defn asked [code] (set (filter asking (re-seq #"[^\s()\[\]{}']+" (cs/replace code #"(clojure|vs)\.core/" "")))))

(deftest the-hook-asks-raw-rows
  (testing "what the check reads"
    (is (= #{"seq?" "list?" "vector?" "sequential?" "coll?" "indexed?" "reversible?" "associative?" "counted?" "seqable?"
             "ifn?" "sorted?"}
           asking))
    (is (= #{"sorted?" "vector?"} (asked "(and (sorted? x) (vs.core/vector? x) (vs.core/rt-sorted? x))"))))
  (testing "the hooks give the value to class-name-of and to nothing else"
    (doseq [h ["\" vs-implements?\" (fn [x iface] (subclass? iface (class-name-of x)))"
               "\" vs-jmap?\" (fn [x] (or (vs.core/rt-rec-struct? x)"
               "(subclass? \"clojure.lang.IPersistentMap\" (class-name-of x))"]]
      (is (cs/includes? interop-text h))))
  (testing "class-name-of decides a struct block and a map before it asks one of them"
    (let [code (defn-code "class-name-of")
          struct (cs/index-of code "(vs.core/prog-h-struct? x)")
          after (cs/index-of code "(boolean? x)")]
      (is (and (number? struct) (number? after) (< struct (cs/index-of code "(map? x)") after)))
      (is (= #{} (asked (subs code 0 after))))))
  (testing "and what it calls on the way"
    (is (= #{} (asked (defn-code "-typed-host?"))))))
