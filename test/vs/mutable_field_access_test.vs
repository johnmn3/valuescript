(ns mutable-field-access-test
  "RAM-03, C7 + C9 + C10 — `(.-f inst)` on a cell-held field answers the
   field's current VALUE (never the cell); `(set! (.-f inst) v)` from outside a method writes a cell-held field and answers v,
   and `set!` of a field that is not mutable throws IllegalArgumentException naming the field; keyword lookup and printing never
   expose a field cell.

   Contract: VSv1 `runtime.js:6570-6578@1b37d45e` (per-field getter and setter), `deftype_test.js:124-137` (\"mutable int32 field
   can be set\" from outside) and `:139-143` (\"immutable field throws on set\", /immutable/); the probe `[(.bump t) (.bump t)
   (.-a t)]` is `[2 3 3]`. In Clojure a mutable field is private; ClojureScript's and VSv1's is public, readable and settable
   from anywhere — adopted here (vs/docs/semantics.md \"Deftype fields: mutability and visibility\"). The message is VSv1's
   /immutable/ shape with Clojure's exception class.

   Not a test of it: test/vs/mutable_deftype_test.vs reads fields only through methods, so it cannot see the cell escape."
  (:require [clojure.test :refer [deftest is]]))

(deftype T22 [^:mutable a] Object (bump [this] (set! a (inc a)) a))
(deftype T22V [^:volatile-mutable a] Object (bump [this] (set! a (inc a)) a))
(deftype T26 [^:mutable a b])
(deftype T25 [^:mutable a b] Object (bump [this] (set! a (inc a)) a))
(deftype TV [v])

(deftest dot-field-read-answers-the-value
  (let [t (T22. 1)] (is (= [2 3 3] [(.bump t) (.bump t) (.-a t)])))
  (let [t (T22V. 1)] (is (= [2 3 3] [(.bump t) (.bump t) (.-a t)]))))

(deftest set-bang-through-dot-field-writes-the-cell
  (let [t (T22. 1)]
    (is (= 5 (set! (.-a t) 5)))
    (is (= 5 (.-a t)))
    (is (= 6 (.bump t)))))

(deftest set-bang-of-an-immutable-field-throws
  (is (thrown-with-msg? IllegalArgumentException #"immutable field b" (set! (.-b (T26. 1 2)) 9))))

(deftest keyword-lookup-and-print-never-expose-the-cell
  (let [t (T25. 1 2)]
    (.bump t)
    (is (not (volatile? (:a t))))
    (is (= 2 (:a t)))
    (is (not (re-find #"olatile" (pr-str t))))
    (is (re-find #"T25" (pr-str t)))))

(deftest a-volatile-stored-in-an-immutable-field-is-the-volatile
  (let [v (volatile! 7) t (TV. v)]
    (is (volatile? (.-v t)))
    (is (= 7 @(.-v t)))))
