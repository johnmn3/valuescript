(ns phase-w3-gc-test
  "W3.d gate tests — GC proposal types (ref, struct, array, ref ops).

   Each W3.d slice adds tests here:
     slice 1 — ref types in signatures
     slice 2 — struct-type declarations
     slice 3 — struct body ops (new, get, set)
     slice 4 — array type + body ops
     slice 5 — ref ops (null/is-null/test/cast/eq)"
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.transpile :as tp]))

(defn wat [form] (tp/vs-to-wat form))

(defn contains-all? [s parts]
  (every? (fn [p] (clojure.string/includes? s p)) parts))

(defn- msg-of-thrown [f]
  (try (f) nil (catch :default e (ex-message e))))

;; ===========================================================================
;; Slice 1 — ref types in fn signatures
;; ===========================================================================

(deftest g-ref-param-and-return
  (testing "(ref $T) and (ref null $T) in params / returns"
    (let [w (wat '(wasm/module m
                    (wasm/defn id {:return (ref Point)} [p :- (ref Point)] p)
                    (wasm/defn may {:return (ref null Point)} [q :- (ref null Point)] q)))]
      (is (contains-all? w
            ["(param $p (ref $Point))"
             "(result (ref $Point))"
             "(param $q (ref null $Point))"
             "(result (ref null $Point))"])))))

(deftest g-ref-bad-syntax-rejected
  (testing "malformed (ref …) surfaces a clear parse error"
    (let [m1 (msg-of-thrown
               (fn [] (wat '(wasm/module m
                              (wasm/defn f {:return (ref)} [] 0)))) )
          m2 (msg-of-thrown
               (fn [] (wat '(wasm/module m
                              (wasm/defn g {:return (ref 42)} [] 0)))) )]
      (is (and m1 (clojure.string/includes? m1 "bad ref type")))
      (is (and m2 (clojure.string/includes? m2 "bad ref type"))))))

;; ===========================================================================
;; Slice 2 — struct-type declarations
;; ===========================================================================

(deftest g-struct-type-decl
  (testing "wasm/struct-type emits a WAT (type $T (struct (field …) ...))"
    (let [w (wat '(wasm/module m
                    (wasm/struct-type Point
                      [x :- :i32]
                      [y :- :i32 :mut]
                      [z :- :f64])
                    (wasm/defn f {:return (ref Point)} [p :- (ref Point)] p)))]
      (is (contains-all? w
            ["(type $Point (struct "
             "(field $x i32)"
             "(field $y (mut i32))"
             "(field $z f64)"])))))

(deftest g-struct-type-empty
  (testing "struct with no fields is valid"
    (let [w (wat '(wasm/module m
                    (wasm/struct-type Empty)
                    (wasm/defn f {:return :i32} [] 0)))]
      (is (contains-all? w ["(type $Empty (struct "])))))

(deftest g-struct-field-ref-type
  (testing "struct fields can themselves be ref types"
    (let [w (wat '(wasm/module m
                    (wasm/struct-type Node
                      [val :- :i32]
                      [next :- (ref null Node) :mut])
                    (wasm/defn f {:return (ref Node)} [n :- (ref Node)] n)))]
      (is (contains-all? w
            ["(type $Node (struct "
             "(field $val i32)"
             "(field $next (mut (ref null $Node)))"])))))

(deftest g-struct-bad-field-rejected
  (let [m (msg-of-thrown
            (fn [] (wat '(wasm/module m
                           (wasm/struct-type Bad x)
                           (wasm/defn f {:return :i32} [] 0)))) )]
    (is (and m (clojure.string/includes? m "must be a vector"))
        (str "expected `must be a vector`, got " (pr-str m)))))

;; ===========================================================================
;; Slice 3 — struct body ops (new / get / set)
;; ===========================================================================

(deftest g17-struct-new-get
  (testing "Point{x: a, y: b} construct + read-back"
    (let [w (wat '(wasm/module m
                    (wasm/struct-type Point [x :- :i32] [y :- :i32])
                    (wasm/defn make {:return (ref Point)} [a :- :i32 b :- :i32]
                      (wasm/struct-new Point a b))
                    (wasm/defn read-x {:return :i32} [p :- (ref Point)]
                      (wasm/struct-get Point x p))))]
      (is (contains-all? w
            ["(struct.new $Point (local.get $a) (local.get $b))"
             "(struct.get $Point $x (local.get $p))"])))))

(deftest g-struct-set-mut-field
  (testing "struct-set on a :mut field"
    (let [w (wat '(wasm/module m
                    (wasm/struct-type Counter [n :- :i32 :mut])
                    (wasm/defn bump {:return :i32} [c :- (ref Counter)]
                      (wasm/do
                        (wasm/struct-set Counter n c (wasm/+ (wasm/struct-get Counter n c) 1))
                        0))))]
      (is (contains-all? w
            ["(struct.set $Counter $n (local.get $c)"])))))

(deftest g-struct-set-immutable-rejected
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/struct-type Immut [n :- :i32])
                      (wasm/defn f {:return :i32} [x :- (ref Immut)]
                        (wasm/do (wasm/struct-set Immut n x 42) 0))))) )]
    (is (and m (clojure.string/includes? m "not :mut"))
        (str "expected `not :mut`, got " (pr-str m)))))

(deftest g-struct-new-arity-mismatch
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/struct-type P [x :- :i32] [y :- :i32])
                      (wasm/defn f {:return (ref P)} [] (wasm/struct-new P 1)))))) ]
    (is (and m (clojure.string/includes? m "expected 2"))
        (str "expected `expected 2`, got " (pr-str m)))))

(deftest g-struct-unknown-field-rejected
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/struct-type P [x :- :i32])
                      (wasm/defn f {:return :i32} [p :- (ref P)]
                        (wasm/struct-get P nope p))))) )]
    (is (and m (clojure.string/includes? m "no field"))
        (str "expected `no field`, got " (pr-str m)))))

(deftest g-struct-new-default
  (let [w (wat '(wasm/module m
                  (wasm/struct-type P [x :- :i32])
                  (wasm/defn f {:return (ref P)} [] (wasm/struct-new-default P))))]
    (is (contains-all? w ["(struct.new_default $P)"]))))

;; ===========================================================================
;; Slice 4 — array type + body ops
;; ===========================================================================

(deftest g18-array-type-and-ops
  (testing "array-type + new/get/set/len"
    (let [w (wat '(wasm/module m
                    (wasm/array-type Vec :- :i32 :mut)
                    (wasm/defn mk  {:return (ref Vec)} [n :- :i32] (wasm/array-new Vec 0 n))
                    (wasm/defn g   {:return :i32}      [a :- (ref Vec) i :- :i32]
                      (wasm/array-get Vec a i))
                    (wasm/defn s   {:return :i32}      [a :- (ref Vec) i :- :i32 v :- :i32]
                      (wasm/do (wasm/array-set Vec a i v) 0))
                    (wasm/defn ln  {:return :i32}      [a :- (ref Vec)] (wasm/array-len a))))]
      (is (contains-all? w
            ["(type $Vec (array (mut i32)))"
             "(array.new $Vec (i32.const 0) (local.get $n))"
             "(array.get $Vec (local.get $a) (local.get $i))"
             "(array.set $Vec (local.get $a) (local.get $i) (local.get $v))"
             "(array.len (local.get $a))"])))))

(deftest g-array-new-default
  (let [w (wat '(wasm/module m
                  (wasm/array-type V :- :i64 :mut)
                  (wasm/defn mk {:return (ref V)} [n :- :i32]
                    (wasm/array-new-default V n))))]
    (is (contains-all? w ["(array.new_default $V (local.get $n))"]))))

(deftest g-array-new-fixed
  (let [w (wat '(wasm/module m
                  (wasm/array-type V :- :i32)
                  (wasm/defn mk {:return (ref V)} []
                    (wasm/array-new-fixed V 10 20 30))))]
    (is (contains-all? w
          ["(array.new_fixed $V 3 (i32.const 10) (i32.const 20) (i32.const 30))"]))))

(deftest g-array-set-immutable-rejected
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/array-type V :- :i32)
                      (wasm/defn f {:return :i32} [a :- (ref V)]
                        (wasm/do (wasm/array-set V a 0 42) 0))))) )]
    (is (and m (clojure.string/includes? m "not :mut"))
        (str "expected `not :mut`, got " (pr-str m)))))

(deftest g-array-of-refs
  (testing "arrays of ref types round-trip in the declaration"
    (let [w (wat '(wasm/module m
                    (wasm/struct-type P [x :- :i32])
                    (wasm/array-type PVec :- (ref P) :mut)
                    (wasm/defn f {:return (ref PVec)} [n :- :i32]
                      (wasm/array-new-default PVec n))))]
      (is (contains-all? w
            ["(type $PVec (array (mut (ref $P))))"
             "(array.new_default $PVec (local.get $n))"])))))

;; ===========================================================================
;; Slice 5 — ref ops (null / is-null / test / cast / eq / as-non-null)
;; ===========================================================================

(deftest g20-ref-null-and-is-null
  (let [w (wat '(wasm/module m
                  (wasm/struct-type P [x :- :i32])
                  (wasm/defn mk-nil {:return (ref null P)} []
                    (wasm/ref-null P))
                  (wasm/defn test-nil {:return :i32} [r :- (ref null P)]
                    (wasm/ref-is-null r))))]
    (is (contains-all? w
          ["(ref.null $P)"
           "(ref.is_null (local.get $r))"]))))

(deftest g19-ref-test-cast
  (let [w (wat '(wasm/module m
                  (wasm/struct-type P [x :- :i32])
                  (wasm/defn is-p {:return :i32} [r :- (ref null P)]
                    (wasm/ref-test P r))
                  (wasm/defn to-p {:return (ref P)} [r :- (ref null P)]
                    (wasm/ref-cast P r))))]
    (is (contains-all? w
          ["(ref.test (ref $P) (local.get $r))"
           "(ref.cast (ref $P) (local.get $r))"]))))

(deftest g-ref-eq
  (let [w (wat '(wasm/module m
                  (wasm/struct-type P [x :- :i32])
                  (wasm/defn same? {:return :i32}
                    [a :- (ref null P) b :- (ref null P)]
                    (wasm/ref-eq a b))))]
    (is (contains-all? w
          ["(ref.eq (local.get $a) (local.get $b))"]))))

(deftest g-ref-as-non-null
  (let [w (wat '(wasm/module m
                  (wasm/struct-type P [x :- :i32])
                  (wasm/defn unwrap {:return :i32} [r :- (ref null P)]
                    (wasm/struct-get P x (wasm/ref-as-non-null r)))))]
    (is (contains-all? w
          ["(ref.as_non_null (local.get $r))"]))))

(deftest g-ref-unknown-type-rejected
  (let [m (msg-of-thrown
            (fn [] (wat '(wasm/module m
                           (wasm/defn f {:return (ref null Nope)} []
                             (wasm/ref-null Nope))))) )]
    (is (and m (clojure.string/includes? m "unknown GC type"))
        (str "expected `unknown GC type`, got " (pr-str m)))))

(deftest g-ref-on-array-type
  (testing "ref ops work against array-type names too"
    (let [w (wat '(wasm/module m
                    (wasm/array-type V :- :i32)
                    (wasm/defn null-v {:return (ref null V)} []
                      (wasm/ref-null V))))]
      (is (contains-all? w ["(ref.null $V)"])))))

(let [r (deref *test-results*)]
  (println (str "phase-w3-gc-test: "
                (aget r ":pass") " passed, "
                (aget r ":fail") " failed")))
