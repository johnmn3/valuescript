;; gaps: RAM-03 · constraints: C8
(ns mutable-fields-cljs-test
    "RAM-03, C8, the CLJS leg — a `^:mutable` field, and a set!-evidenced
   field, persist across method calls and `(.-f inst)` answers the value.

   Contract: ClojureScript's `deftype` (`^:mutable` fields are plain properties, `set!` anywhere); the re-check's two \"missed\"
   items: the CLJS leg's constructor stored
   `(vs.cljs/cell f)` under `:f` with no cell-aware `.-f` read. ClojureScript refuses `set!` of an unmarked field at compile
   time (\"Cannot set! immutable field\"); the VS CLJS leg accepts it by evidence (`cljs-mutable-fields`, analyzer.vs) — the
   second test pins the leg's own documented contract, not ClojureScript's refusal (vs/docs/semantics.md \"Deftype fields\")."
    (:require [clojure.test :refer [deftest is]]))

(deftype T22 [^:mutable a] Object (bump [_this] (set! a (inc a)) a))
(deftype S [n] Object (bump [_this] (set! n (inc n)) n))

(deftest cljs-mutable-field-persists-and-reads-through-dot
         (let [t (T22. 1)] (is (= [2 3 3] [(.bump t) (.bump t) (.-a t)]))))

(deftest cljs-set-evidenced-field-reads-through-dot
         (let [s (S. 1)] (is (= [2 3 3] [(.bump s) (.bump s) (.-n s)]))))
