(ns pkt-a5-defmeta-test
  "UP1 A5 — Clojure's Vars and metadata (2026-10-04: docstrings and :arglists on (meta #'f) for defn
   and def). Slice 4, a var's metadata from its def: {:ns :name}; the name's metadata, evaluated (`^{:k (+ 1 2)}` is
   {:k 3}, `^{:f rest}` the fn); the docstring's :doc; a defn's :arglists, docstring, leading and trailing attr-maps,
   each winning over the one before (clojure.core/defn's conj order); defn- :private; declare :declared. A def inside
   an expression answers its var; binding refuses a var whose def was not ^:dynamic. Before slice 4 (meta #'f) was
   nil for every def, and a trailing attr-map stopped the compile (`vs-analyze: unported form fn`)."
  (:require [clojure.test :refer [deftest is testing]]))

(def ^:private pv 1)
(def ^{:doc "hi"} dv 1)
(def ddoc "d" 5)
(def ^{:af rest} mv 1)
(def ^{:k (+ 1 2)} mv2 1)
(defn dd1 "the docs" [x] x)
(defn aq4 [a b] a)
(defn ma ([x] x) ([x y] x))
(defn tam ([x] (inc x)) ([x y] (+ x y)) {:extra 7})
(defn tam1 ([x] x) {:m 1})
(defn tam3 [x] {:a 1})
(defn tam4 {:k "lead"} ([x] x) {:k "trail"})
(defn tam5 "docstring" {:doc "attr"} [x] x)
(defn ao {:arglists '([z])} [x] x)
(defn ^{:arglists '([z])} an [x] x)
(defn av {:k (+ 1 2)} [x] x)
(defn- priv [x] x)
(declare dq3)
(def plain 0)
(def ^:dynamic *dyn* 0)

(deftest def-metadata
  (is (= true (:private (meta #'pv))))
  (is (= "hi" (:doc (meta #'dv))))
  (is (= "d" (:doc (meta #'ddoc))))
  (is (= 5 ddoc))
  (testing "the name's metadata is evaluated"
    (is (fn? (:af (meta #'mv))))
    (is (= [2 3] ((:af (meta #'mv)) [1 2 3])))
    (is (= 3 (:k (meta #'mv2)))))
  (testing ":ns and :name"
    (is (= 'pv (:name (meta #'pv))))
    (is (= "pkt-a5-defmeta-test" (str (:ns (meta #'pv)))))
    (is (= 'plain (:name (meta #'plain))) "every var's, a def with no other metadata's too")
    (is (= "pkt-a5-defmeta-test" (str (:ns (meta #'plain)))))
    (is (= 'inc (:name (meta #'inc))) "a core var's, under clojure.core")
    (is (= "clojure.core" (str (:ns (meta #'inc)))))
    (is (= 7 (:k (alter-meta! #'plain assoc :k 7))) "alter-meta! starts from {:ns :name}")
    (is (= 'plain (:name (meta #'plain))))))

(deftest defn-metadata
  (is (= "the docs" (:doc (meta #'dd1))))
  (is (= "([a b])" (pr-str (:arglists (meta #'aq4)))))
  (is (seq? (:arglists (meta #'aq4))))
  (is (= "([x] [x y])" (pr-str (:arglists (meta #'ma)))))
  (is (= 'aq4 (:name (meta #'aq4))))
  (testing "a trailing attr-map after the arities lands on the var"
    (is (= [2 3 7] [(tam 1) (tam 1 2) (:extra (meta #'tam))]))
    (is (= [1 1] [(tam1 1) (:m (meta #'tam1))]))
    (is (= "([x] [x y])" (pr-str (:arglists (meta #'tam))))))
  (testing "a map body in a single-arity defn is a body"
    (is (= [{:a 1} nil] [(tam3 0) (:a (meta #'tam3))])))
  (testing "conj order: the trailing attr-map over the leading one, an attr-map's :doc over the docstring"
    (is (= "trail" (:k (meta #'tam4))))
    (is (= "attr" (:doc (meta #'tam5)))))
  (testing ":arglists — an attr-map's overrides the derived one, the name's does not"
    (is (= '([z]) (:arglists (meta #'ao))))
    (is (= '([x]) (:arglists (meta #'an)))))
  (is (= 3 (:k (meta #'av))) "attr-map values are evaluated")
  (is (= true (:private (meta #'priv))))
  (is (= 1 (priv 1))))

(deftest declare-and-def-answers
  (is (= true (:declared (meta #'dq3))))
  (is (var? (def one 1)) "a def answers its var")
  (is (= 1 one))
  (is (var? (def no-init))))

(deftest binding-needs-a-dynamic-var
  (is (= :threw (try (binding [plain 1] plain) (catch :default e :threw))) "Clojure's IllegalStateException")
  (is (= 0 plain))
  (is (= 2 (binding [*dyn* 2] *dyn*)))
  (is (= true (:dynamic (meta #'*dyn*)))))

;; the A5 residue (2026-10-06): an arglist as clojure.core's sigs gives it, and defmulti's docstring and attr-map.
;; MEASURED before: :arglists ([&form &env a]); (defmulti m "doc" f) dispatched through its docstring (not-callable)
(defn zz1 [&form &env a] a)
(defn zz2 ([&form &env a] a) ([&form &env a b] b))
(defmulti mm-doc "the dispatcher" identity)
(defmethod mm-doc :a [_] "A")
(defmethod mm-doc :default [_] "d")
(defmulti mm-attr "doc" {:added "1.0"} :kind)
(defmethod mm-attr :x [_] :x)
(defmulti mm-plain :kind)
(defmethod mm-plain :y [_] :y)
(defmulti mm-sym identity)
(defmethod mm-sym 1 [_] :one)
(defmethod mm-sym :default [_] :other)

(deftest arglists-elide-a-macros-implicit-params
  (is (= '([a]) (:arglists (meta #'zz1))) "clojure.core's sigs drops a leading &form &env")
  (is (= '([a] [a b]) (:arglists (meta #'zz2))))
  (is (= 3 (zz1 1 2 3)) "the fn keeps every param"))

(deftest defmulti-takes-a-docstring-and-an-attr-map
  (is (= "A" (mm-doc :a)) "the dispatch fn follows the docstring")
  (is (= "d" (mm-doc :anything)))
  (is (= "the dispatcher" (:doc (meta #'mm-doc))))
  (is (= :x (mm-attr {:kind :x})))
  (is (= "doc" (:doc (meta #'mm-attr))))
  (is (= "1.0" (:added (meta #'mm-attr))))
  (is (= :y (mm-plain {:kind :y})))
  (is (nil? (:doc (meta #'mm-plain))))
  (is (= :one (mm-sym 1)) "a symbol dispatch fn is no docstring (a symbol form is a tag-prefixed string)")
  (is (= :other (mm-sym 2)))
  (is (nil? (:doc (meta #'mm-sym)))))
