(ns pkt-d4-compiler-traps-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet D4 (test/up1-conformance/WORK-ITEMS.md): forms the compiler refused or trapped on. Each was a compile
;; stop on builder f87257fc: `loop` with a destructuring target (`vs-analyze: unported form loop`), a multi-arity defn
;; with Clojure's trailing attr-map (`… unported form fn`), and `#^` metadata, whose reader arm swallowed the meta's
;; first character.

(defn- id [x] x)

(deftest loop-destructures
  (is (= 3 (loop [[a b] (id [1 2])] (+ a b))))
  (testing "a recur hands the targets new values, destructured afresh"
    (is (= [4 2] (loop [[a b] (id [1 2]) n 0] (if (< n 3) (recur [(inc a) b] (inc n)) [a b]))))
    (is (= 4 (loop [{:keys [v]} (id {:v 1}) n 0] (if (< n 2) (recur {:v (* v 2)} (inc n)) v)))))
  (testing "a later init sees an earlier target"
    (is (= [1 2 3] (loop [[a b] (id [1 2]) c (+ a b)] [a b c]))))
  (testing "& rest and :as"
    (is (= [1 [2 3] [1 2 3]] (loop [[x & more :as all] (id [1 2 3])] [x (vec more) all])))
    (is (= 6 (loop [[x & more] (id [1 2 3]) acc 0] (if x (recur more (+ acc x)) acc))))))

(defn d4-trailing ([x] (inc x)) ([x y] (+ x y)) {:extra 7})
(defn d4-trailing1 ([x] x) {:m 1})

(deftest defn-trailing-attr-map
  (is (= 2 (d4-trailing 1)))
  (is (= 3 (d4-trailing 1 2)))
  (is (= 5 (d4-trailing1 5))))

(deftest deprecated-meta-dispatch
  (testing "#^ reads as ^: its metadata attaches and the form reads whole"
    (is (= 3 (let [#^long n 3] n)))
    (is (= "ab" (let [#^String s "ab"] s)))
    (is (= [1 2] (let [#^"[B" v [1 2]] v)))
    (is (= (quote x) (quote #^String x)))))
;; (meta (quote #^String x)) is nil here as (meta (quote ^String x)) is: reader metadata does not reach a runtime value
;; (packet A5), whichever sigil read it.
