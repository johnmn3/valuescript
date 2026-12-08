;; gaps: EM4-IDENTITY · constraints: EM4 held half
;; ref_through_list_test.vs — EM4 held half (2026-10-20 ET): a value with an identity of its own keeps it through a list.
;; A kernel LIST node held its value INLINE (list.vs list_conj copies the block), so a value read back out of a list —
;; and so out of a rest arg, `cons`, `apply` over a list — was a copy. For a scalar (nil, a number, a string, a keyword,
;; a char, a boolean) that is invisible: identical? compares those by content. For anything else it is not:
;;   committed builder (post-Branch-A, 4fdc2474), MEASURED: (identical? x (first (list x))) false for a vector, map,
;;   set, list, uuid, deftype, record, atom, volatile, fn and regex; (swap! (first (list a)) inc) — and an atom
;;   swapped as a rest arg, and (doseq [x (list a)] (swap! x inc)) — TRAPS: `unaligned atomic` (the copy sits at the
;;   node's offset 517). This file dies at its first swap there; arg_identity_test.vs holds the identity rows.
;; The fix (program_runtime.vs $inline_val_p): a list node copies inline only identical?'s scalar domain; any other
;; value rides the list by reference (a LIST view, a builder seq), every reader's existing fallback.
;; JVM Clojure 1.12: every assertion passes.
(ns em4.ref-through-list-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn bump-all [& as] (doseq [x as] (swap! x inc)))
(deftype P [a])
(defrecord R [a])

(deftest an-atom-through-a-list-is-the-atom
  (let [a (atom 0)]
    (swap! (first (list a)) inc)
    (is (= 1 @a) "first of a list")
    (bump-all a a)
    (is (= 3 @a) "rest args")
    (doseq [x (list a)] (swap! x inc))
    (is (= 4 @a) "doseq over a list")
    (apply swap! (list a + 10))
    (is (= 14 @a) "apply over a list")
    (swap! (first (cons a nil)) inc)
    (is (= 15 @a) "cons onto nil")
    (swap! (first (conj (list 1 2) a)) inc)
    (is (= 16 @a) "conj onto a list"))
  (let [v (volatile! 0)]
    (vswap! (first (list v)) inc)
    (is (= 1 @v) "a volatile")))

(deftest every-kind-keeps-its-identity-through-a-list
  (doseq [[k x] [[:vector [1 2]] [:map {:a 1}] [:set #{1}] [:list '(1 2)] [:deftype (P. 1)] [:record (->R 1)]
                 [:atom (atom 1)] [:fn inc] [:closure (let [n 1] (fn [y] (+ y n)))]
                 [:keyword :k] [:string "s"] [:number 7] [:nil nil]]]
    (is (identical? x (first (list x))) (str k " — list"))
    (is (identical? x (first (cons x nil))) (str k " — cons"))
    (is (identical? x ((fn [& xs] (first xs)) x)) (str k " — a rest arg"))))

(deftest a-list-of-references-is-still-a-list
  (let [a (atom 0) l (list a {:b 2} [3])]
    (is (list? l))
    (is (list? (cons {:a 1} nil)))
    (is (list? (conj l {:c 3})))
    (is (= 4 (count (conj l {:c 3}))))
    (is (= {:c 3} (first (conj l {:c 3}))) "conj prepends")
    (is (= [{:b 2} [3]] (vec (rest l))))
    (is (= (list 1 {:b 2} [3]) (cons 1 (rest l))))
    (is (= '({:b 2} [3]) (rest l)))
    (is (= (hash '({:b 2} [3])) (hash (rest l))))
    (is (= "({:b 2} [3])" (pr-str (rest l))))
    (is (= 0 (first (conj (rest (list a {:b 2})) 0))) "conj onto a seq of references prepends")))
