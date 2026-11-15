;; gaps: HOT-2 · constraints: EM0/C8
;; A deftype instance held as ONE struct block (a fixed-layout type: every field layout-hinted, L11 C12 — and every native
;; deftype since L20 HOT-2) answers the readers the typed-map form answers: `str` its Object toString, `hash` its hashCode,
;; `nth` its clojure.lang.Indexed nth, and the refusals of a type with neither name the type. MEASURED on main's builder
;; (9e1619396, 2026-10-18 ET) over ^:ref types: (count (->T 1)) refused "count not supported on this type: object" and
;; (nth (->T 1 2) 0 :nf) answered :nf where the map form threw; on L20's half, where Java-block types became structs too,
;; `str` printed the instance map and `hash` the block's own hash (pkt_a6d_types_test, nth-indexed-deftype-test,
;; nth_deftype_refusal_test, fin_u13_exception_info_test). The JVM answers every assertion (Clojure 1.12.0).
(ns struct-deftype-readers-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftype SFoo [^:ref s] Object (toString [_] s))
(deftype SId [^:ref a] Object (hashCode [_] 42))
(deftype SIx [^:ref v] clojure.lang.Indexed (nth [_ i] (get v i)) (nth [_ i nf] (get v i nf)))
(deftype SPlain [^:ref a ^:ref b])

(defn- kind-of [f]
  (try (f) :returned (catch UnsupportedOperationException e :unsupported) (catch Throwable e (class e))))

(deftest struct-object-methods
  (testing "str reads a struct instance's own toString"
    (is (= "hi" (str (->SFoo "hi"))))
    (is (= "<hi>" (str "<" (->SFoo "hi") ">"))))
  (testing "hash reads a struct instance's own hashCode"
    (is (= 42 (hash (->SId 1))))
    (is (= (hash (->SId 1)) (hash (->SId 2))))))

(deftest struct-indexed-nth
  (is (= 8 (nth (->SIx [7 8]) 1)))
  (is (= :nf (nth (->SIx [7 8]) 5 :nf))))

(deftest struct-refusals-name-the-type
  (is (= :unsupported (kind-of (fn [] (nth (->SPlain 1 2) 0)))))
  (is (= :unsupported (kind-of (fn [] (nth (->SPlain 1 2) 0 :nf)))))
  (is (= "count not supported on this type: SPlain"
         (try (count (->SPlain 1 2)) (catch UnsupportedOperationException e (ex-message e))))))
