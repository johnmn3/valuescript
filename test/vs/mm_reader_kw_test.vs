(ns mm-reader-kw-test
  "THE READER KEYWORD (P, 2026-12-08; program_runtime $mmc_reader / $mm_krdoor, core.vs prog-h-defmulti-kwr, macros.vs
   -mm-reader-kw): a multimethod whose dispatch FORM reads one keyword off its one argument — `(defmulti m :k)`,
   `(defmulti m (fn [x] (:k x)))`, `(defmulti m #(:k %))` — dispatches a one-argument call over a plain map by the
   keyword door's probe, without applying the dispatch fn. Every answer here is the one the dispatch fn gives, so this
   file reads the same on a pair without the door: the forms that take it, the calls that do not (two arguments, a
   record, a set, nil, a number), the forms that must not be read as one (a default, two parameters, a nested read, a
   read of another name), and the writes that move the state under a filled entry."
  (:require [clojure.test :refer [deftest testing is]]))

(defrecord RK [kind n])
(defrecord RQ [n])

;; ── the keyword itself ──────────────────────────────────────────────────────────────────────────────────────────────
(defmulti rk-a :kind)
(defmethod rk-a :a [x] [:a (:n x)])
(defmethod rk-a :b [x] [:b (:n x)])
(defmethod rk-a :default [x] [:default x])

(deftest the-keyword-itself-one-argument
  (is (= [:a 1] (rk-a {:kind :a :n 1})))
  (is (= [:b 2] (rk-a {:kind :b :n 2})))
  (is (= [:default {:n 3}] (rk-a {:n 3})))
  (is (= [:default {:kind :zz}] (rk-a {:kind :zz})))
  (is (= [:default {}] (rk-a {})))
  (is (= [:default nil] (rk-a nil)))
  (is (= [:default 5] (rk-a 5)))
  (is (= [:default "kind"] (rk-a "kind")))
  (is (= [:default [1 2]] (rk-a [1 2])))
  (is (= [:a 7] (rk-a (->RK :a 7))))
  (is (= [:default (->RQ 7)] (rk-a (->RQ 7))))
  (is (= [:a 8] (rk-a (assoc (->RQ 8) :kind :a))))
  (is (= [:a 9] (rk-a (sorted-map :kind :a :n 9))))
  (is (= [:b 10] (rk-a (array-map :n 10 :kind :b)))))

;; two arguments: (get x :kind nf) — the second argument is the not-found, and so may be the dispatch value
(defmulti rk-a2 :kind)
(defmethod rk-a2 :a [x y] [:a y])
(defmethod rk-a2 :b [x y] [:b y])
(defmethod rk-a2 :default [x y] [:default y])

(deftest the-keyword-itself-two-arguments
  (is (= [:a 1] (rk-a2 {:kind :a} 1)))
  (is (= [:b :b] (rk-a2 {} :b)))
  (is (= [:a :a] (rk-a2 {:n 1} :a)))
  (is (= [:default 9] (rk-a2 {} 9)))
  (is (= [:a :b] (rk-a2 {:kind :a} :b))))

;; ── the fn literal that reads it ────────────────────────────────────────────────────────────────────────────────────
(defmulti rk-f (fn [x] (:kind x)))
(defmethod rk-f :a [x] [:a (:n x)])
(defmethod rk-f :b [x] [:b (:n x)])
(defmethod rk-f nil [x] [:nil x])
(defmethod rk-f :kind [x] [:kind-itself x])
(defmethod rk-f :default [x] [:default x])

(deftest the-fn-literal
  (is (= [:a 1] (rk-f {:kind :a :n 1})))
  (is (= [:b 2] (rk-f {:kind :b :n 2})))
  (is (= [:nil {:n 3}] (rk-f {:n 3})))
  (is (= [:nil {:kind nil}] (rk-f {:kind nil})))
  (is (= [:nil nil] (rk-f nil)))
  (is (= [:nil 5] (rk-f 5)))
  (is (= [:default {:kind 12}] (rk-f {:kind 12})))
  (is (= [:default {:kind "a"}] (rk-f {:kind "a"})))
  (is (= [:a 7] (rk-f (->RK :a 7))))
  (is (= [:nil (->RQ 7)] (rk-f (->RQ 7))))
  (is (= [:a 8] (rk-f (assoc (->RQ 8) :kind :a))))
  (is (= [:a 9] (rk-f (sorted-map :kind :a :n 9))))
  (is (= (if (nil? (:kind #{:kind})) [:nil #{:kind}] [:kind-itself #{:kind}]) (rk-f #{:kind}))))

(deftest the-fn-literal-takes-one-argument
  (is (thrown? Exception (rk-f {:kind :a} 1)))
  (is (thrown? Exception (rk-f)))
  (is (thrown? Exception (rk-a))))

(deftest a-multimethod-as-a-value
  (let [m rk-f]
    (is (= [:a 1] (m {:kind :a :n 1})))
    (is (= [:nil nil] (m nil))))
  (is (= [:b 2] (apply rk-f [{:kind :b :n 2}])))
  (is (= [[:a 1] [:b 2] [:nil {}]] (mapv rk-f [{:kind :a :n 1} {:kind :b :n 2} {}])))
  (is (= [[:a 1] [:default {}]] (mapv rk-a [{:kind :a :n 1} {}]))))

;; ── the reader's fn literal, a qualified keyword, a hinted parameter ────────────────────────────────────────────────
(defmulti rk-h #(:kind %))
(defmethod rk-h :a [x] :ha)
(defmethod rk-h :default [x] :hd)

(defmulti rk-q (fn [x] (::tag x)))
(defmethod rk-q ::one [x] :q1)
(defmethod rk-q :default [x] :qd)

(defmulti rk-t (fn [^RK r] (:kind r)))
(defmethod rk-t :a [x] :ta)
(defmethod rk-t :default [x] :td)

(deftest other-spellings-of-the-same-form
  (is (= :ha (rk-h {:kind :a})))
  (is (= :hd (rk-h {:kind :b})))
  (is (= :hd (rk-h nil)))
  (is (= :q1 (rk-q {::tag ::one})))
  (is (= :qd (rk-q {:tag ::one})))
  (is (= :qd (rk-q {::tag :one})))
  (is (= :ta (rk-t (->RK :a 1))))
  (is (= :ta (rk-t {:kind :a})))
  (is (= :td (rk-t {:kind :b}))))

;; ── forms that are NOT one keyword read off the one argument ────────────────────────────────────────────────────────
(def rk-other {:kind :b})
(defmulti rk-n1 (fn [x] (:kind x :none)))          ;; a default
(defmethod rk-n1 :none [x] :n1-none)
(defmethod rk-n1 :a [x] :n1-a)
(defmulti rk-n2 (fn [x] (:kind rk-other)))         ;; a read of another name
(defmethod rk-n2 :a [x] :n2-a)
(defmethod rk-n2 :b [x] :n2-b)
(defmulti rk-n3 (fn [x] (:kind (:inner x))))       ;; a nested read
(defmethod rk-n3 :a [x] :n3-a)
(defmethod rk-n3 :default [x] :n3-d)
(defmulti rk-n4 (fn [x y] (:kind x)))              ;; two parameters
(defmethod rk-n4 :a [x y] [:n4-a y])
(defmulti rk-n5 (fn [x] (x :kind)))                ;; the map applied to the keyword
(defmethod rk-n5 :a [x] :n5-a)
(defmethod rk-n5 :default [x] :n5-d)
(defmulti rk-n6 (fn [{:keys [kind]}] kind))        ;; a destructured parameter
(defmethod rk-n6 :a [x] :n6-a)
(defmethod rk-n6 :default [x] :n6-d)
(defmulti rk-n7 (fn [x] (println-str x) (:kind x)))   ;; two body forms
(defmethod rk-n7 :a [x] :n7-a)
(defmulti rk-n8 (fn ([x] (:kind x)) ([x y] (:kind y))))   ;; two arities
(defmethod rk-n8 :a [& xs] [:n8-a (count xs)])
(defmethod rk-n8 :b [& xs] [:n8-b (count xs)])
(defn rk-kind-of [x] (:kind x))
(defmulti rk-n9 rk-kind-of)                        ;; a named fn
(defmethod rk-n9 :a [x] :n9-a)

(deftest forms-that-are-not-the-reader-keyword
  (is (= :n1-none (rk-n1 {})))
  (is (= :n1-a (rk-n1 {:kind :a})))
  (is (= :n2-b (rk-n2 {:kind :a})))
  (is (= :n3-a (rk-n3 {:kind :b :inner {:kind :a}})))
  (is (= :n3-d (rk-n3 {:kind :a})))
  (is (= [:n4-a 2] (rk-n4 {:kind :a} 2)))
  (is (thrown? Exception (rk-n4 {:kind :a})))
  (is (= :n5-a (rk-n5 {:kind :a})))
  (is (= :n5-d (rk-n5 {:kind :b})))
  (is (= :n6-a (rk-n6 {:kind :a})))
  (is (= :n6-d (rk-n6 {})))
  (is (= :n7-a (rk-n7 {:kind :a})))
  (is (= [:n8-a 1] (rk-n8 {:kind :a})))
  (is (= [:n8-b 2] (rk-n8 {:kind :a} {:kind :b})))
  (is (= :n9-a (rk-n9 {:kind :a}))))

;; ── a var that already holds a multimethod keeps it ─────────────────────────────────────────────────────────────────
(defmulti rk-once :kind)
(defmulti rk-once :other)
(defmethod rk-once :a [x] :once-a)
(defmethod rk-once :b [x] :once-b)

(defmulti rk-once2 (fn [x] (:other x)))
(defmulti rk-once2 (fn [x] (:kind x)))
(defmethod rk-once2 :a [x] :once2-a)
(defmethod rk-once2 :b [x] :once2-b)

(deftest a-second-defmulti-changes-nothing
  (is (= :once-a (rk-once {:kind :a :other :b})))
  (is (= :once-b (rk-once {:kind :b :other :a})))
  (is (= :once2-b (rk-once2 {:kind :a :other :b})))
  (is (= :once2-a (rk-once2 {:kind :b :other :a}))))

;; ── writes under a filled entry ─────────────────────────────────────────────────────────────────────────────────────
(defmulti rk-w (fn [x] (:kind x)))
(defmethod rk-w :a [x] :w-a)

(deftest a-write-moves-the-state
  (is (= :w-a (rk-w {:kind :a})))
  (is (= :w-a (rk-w {:kind :a})))
  (is (thrown? IllegalArgumentException (rk-w {:kind :b})))
  (defmethod rk-w :b [x] :w-b)
  (is (= :w-b (rk-w {:kind :b})))
  (is (= :w-a (rk-w {:kind :a})))
  (defmethod rk-w :a [x] :w-a2)
  (is (= :w-a2 (rk-w {:kind :a})))
  (remove-method rk-w :a)
  (is (thrown? IllegalArgumentException (rk-w {:kind :a})))
  (is (= :w-b (rk-w {:kind :b})))
  (defmethod rk-w :default [x] :w-d)
  (is (= :w-d (rk-w {:kind :a})))
  (is (= :w-d (rk-w nil)))
  (remove-all-methods rk-w)
  (is (thrown? IllegalArgumentException (rk-w {:kind :b})))
  (defmethod rk-w :b [x] :w-b3)
  (is (= :w-b3 (rk-w {:kind :b})))
  (is (= #{:b} (set (keys (methods rk-w))))))

(derive ::rk-sq ::rk-shape)
(derive ::rk-sq ::rk-thing)
(defmulti rk-p (fn [x] (:kind x)))
(defmethod rk-p ::rk-shape [x] :p-shape)

(deftest a-hierarchy-and-a-preference
  (is (= :p-shape (rk-p {:kind ::rk-sq})))
  (is (= :p-shape (rk-p {:kind ::rk-shape})))
  (defmethod rk-p ::rk-thing [x] :p-thing)
  (is (thrown? IllegalArgumentException (rk-p {:kind ::rk-sq})))
  (prefer-method rk-p ::rk-thing ::rk-shape)
  (is (= :p-thing (rk-p {:kind ::rk-sq})))
  (is (= :p-shape (rk-p {:kind ::rk-shape})))
  (defmethod rk-p ::rk-sq [x] :p-sq)
  (is (= :p-sq (rk-p {:kind ::rk-sq}))))

;; ── the filled path, many times ─────────────────────────────────────────────────────────────────────────────────────
(defmulti rk-s (fn [x] (:kind x)))
(defmethod rk-s :a [x] (:n x))
(defmethod rk-s :b [x] (* 2 (:n x)))
(defmethod rk-s :default [x] 0)

(defmulti rk-sk :kind)
(defmethod rk-sk :a [x] (:n x))
(defmethod rk-sk :b [x] (* 2 (:n x)))
(defmethod rk-sk :default [x] 0)

(deftest a-thousand-calls-of-each
  (let [xs [{:kind :a :n 1} {:kind :b :n 1} {:n 5} (->RK :a 1) (->RK :b 1) nil]]
    (is (= 6000 (loop [i 0 s 0] (if (< i 1000) (recur (inc i) (+ s (reduce + (map rk-s xs)))) s))))
    (is (= 6000 (loop [i 0 s 0] (if (< i 1000) (recur (inc i) (+ s (reduce + (map rk-sk xs)))) s))))
    (is (= 3000 (loop [i 0 s 0]
                  (if (< i 1000)
                    (recur (inc i) (+ s (rk-s {:kind :a :n 1}) (rk-sk {:kind :b :n 1})))
                    s))))))
