(ns phase-w1-types-test
  "W1.a — vs.wasm.types: universe, munge/unmunge, widen, infer, prefix."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.types :as t]))

;; ----------------------------------------------------------------------------
;; Universe
;; ----------------------------------------------------------------------------

(deftest universe-membership
  (testing "wasm-numeric? accepts the four MVP numeric types"
    (is (t/wasm-numeric? :i32))
    (is (t/wasm-numeric? :i64))
    (is (t/wasm-numeric? :f32))
    (is (t/wasm-numeric? :f64)))
  (testing "wasm-numeric? rejects everything else"
    (is (not (t/wasm-numeric? :bool)))
    (is (not (t/wasm-numeric? :v128)))
    (is (not (t/wasm-numeric? nil)))))

(deftest int-float-partition
  (testing "int-type? / float-type? partition the universe"
    (is (t/int-type? :i32))
    (is (t/int-type? :i64))
    (is (not (t/int-type? :f32)))
    (is (not (t/int-type? :f64)))
    (is (t/float-type? :f32))
    (is (t/float-type? :f64))
    (is (not (t/float-type? :i32)))
    (is (not (t/float-type? :i64)))))

;; ----------------------------------------------------------------------------
;; Munging
;; ----------------------------------------------------------------------------

(deftest munge-known
  (testing "munge-name emits the documented escapes"
    (is (= "foo"              (t/munge-name 'foo)))
    (is (= "foo_QMARK_"       (t/munge-name 'foo?)))
    (is (= "foo_BANG_"        (t/munge-name 'foo!)))
    (is (= "set_DASH_x_BANG_" (t/munge-name 'set-x!)))
    (is (= "a_LT_b"           (t/munge-name 'a<b)))
    (is (= "x_EQ_y"           (t/munge-name 'x=y)))
    (is (= "_PLUS_inc"        (t/munge-name '+inc)))
    (is (= "a_DASH__GT_b"     (t/munge-name 'a->b)))
    ;; `_` is not escaped — src/vs/wasm/types.vs:55 ("`_` is NOT escaped — WAT allows it
    ;; directly in identifiers") and :71 ("Since `_` no longer escapes"); this pin read
    ;; "x_USCORE_y" from before that change (a stale pin, rule 25)
    (is (= "x_y"              (t/munge-name 'x_y)))))

(deftest munge-round-trip
  (testing "unmunge inverts munge for every special class"
    (doseq [sym '[foo
                  foo?
                  foo!
                  set-x!
                  a-b-c
                  a<b
                  x=y
                  +inc
                  a->b
                  a*b
                  a/b
                  x_y
                  x_y-z?
                  _leading-underscore
                  mixed?!*<>=+-]]
      (let [m (t/munge-name sym)
            u (t/unmunge-name m)]
        (is (= (name sym) u)
            (str "round-trip failed for " sym " → " m " → " u))))))

;; ----------------------------------------------------------------------------
;; Type-of / infer-numeric / widen / prefix
;; ----------------------------------------------------------------------------

(deftest type-of-reads-tag
  (testing "type-of picks up ^i32 / ^f64 annotations"
    (is (= :i32 (t/type-of (with-meta 'x {:tag :i32}))))
    (is (= :f64 (t/type-of (with-meta 'x {:tag :f64}))))
    (is (nil?   (t/type-of (with-meta 'x {:tag :bool}))))
    (is (nil?   (t/type-of 'x-no-meta)))
    (is (nil?   (t/type-of 42)))))

(deftest widen-numeric-semantics
  (testing "widen-numeric unifies on equality, propagates nil, rejects mismatch"
    (is (= :i32 (t/widen-numeric :i32 :i32)))
    (is (= :i32 (t/widen-numeric nil :i32)))
    (is (= :i32 (t/widen-numeric :i32 nil)))
    (is (nil?   (t/widen-numeric :i32 :f64)))
    (is (nil?   (t/widen-numeric nil nil)))))

(deftest infer-numeric-rules
  (testing "tag > locals > literal default > hint propagation"
    ;; Use fresh, never-seen-before symbols for each assertion — VS's
    ;; with-meta writes into a persistent side table keyed by the
    ;; symbol's string identity, so reusing the same symbol would leak
    ;; meta between assertions. Clojure's per-form meta is not how
    ;; VS models symbols.
    (is (= :i32 (t/infer-numeric (with-meta 'p-tag {:tag :i32})
                                 {:locals {'p-tag :f64}})))
    (is (= :f64 (t/infer-numeric 'p-local {:locals {'p-local :f64}})))
    (is (= :i32 (t/infer-numeric 42 {})))
    (is (= :i64 (t/infer-numeric 42 {:hint :i64})))
    (is (= :f64 (t/infer-numeric 3.14 {})))
    (is (= :f32 (t/infer-numeric 3.14 {:hint :f32})))
    (is (nil?   (t/infer-numeric 'some-unbound-symbol {})))))

(deftest numeric-op-prefix-names
  (testing "numeric-op-prefix returns the WAT op prefix"
    (is (= "i32" (t/numeric-op-prefix :i32)))
    (is (= "i64" (t/numeric-op-prefix :i64)))
    (is (= "f32" (t/numeric-op-prefix :f32)))
    (is (= "f64" (t/numeric-op-prefix :f64)))
    (is (nil?    (t/numeric-op-prefix :bool)))
    (is (nil?    (t/numeric-op-prefix nil)))))

(let [r (deref *test-results*)]
  (println (str "phase-w1-types-test: "
                (aget r ":pass") " passed, "
                (aget r ":fail") " failed")))
