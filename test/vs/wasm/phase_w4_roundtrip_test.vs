(ns phase-w4-roundtrip-test
  "W4 slice 1 — wat2vs round-trip over W1 surface.

   The round-trip contract:
     (vs-to-wat (wat->vs wat)) ≡ wat
   for canonical-formatted WAT. Later slices extend to W2 / W3 / the
   kernel's own .wat corpus."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.parse :as p]
            [vs.wasm.transpile :as tp]
            [vs.file :as file]))

(defn- roundtrip
  "Forward-emit `vs-form` to WAT, reverse-parse to a new VS form,
   forward-emit again, and compare the two WAT strings."
  [vs-form]
  (let [wat1 (tp/vs-to-wat vs-form)
        parsed (p/wat->vs wat1)
        wat2 (tp/vs-to-wat parsed)]
    {:wat1 wat1 :wat2 wat2 :parsed parsed :match (= wat1 wat2)}))

(defn- contains-all? [s parts]
  (every? (fn [p] (clojure.string/includes? s p)) parts))

;; ===========================================================================
;; G1 — Tokenize + parse primitives
;; ===========================================================================

(deftest g1-tokenize-bare
  (let [toks (p/tokenize "(module (func $id))")]
    (is (= [[:lparen] [:atom "module"]
            [:lparen] [:atom "func"] [:atom "$id"]
            [:rparen] [:rparen]]
           toks))))

(deftest g1-tokenize-comments
  (testing "line and block comments are stripped"
    (is (= [[:lparen] [:atom "x"] [:rparen]]
           (p/tokenize "(x) ;; trailing comment")))
    (is (= [[:lparen] [:atom "x"] [:rparen]]
           (p/tokenize "(; block (; nested ;) outer ;) (x)")))))

(deftest g2-parse-nested
  (let [[forms _] (p/parse-sexpr (p/tokenize "(a (b c) d)"))
        top (first forms)]
    ;; top = [[:atom "a"] [[:atom "b"] [:atom "c"]] [:atom "d"]]
    (is (= 3 (count top)))
    (is (= "a" (second (first top))))
    (is (vector? (second top)))
    (is (= "b" (second (first (second top)))))))

;; ===========================================================================
;; G3 — Round-trip W1 forms
;; ===========================================================================

(deftest g3-identity-fn
  (let [{:keys [match]} (roundtrip '(wasm/module m
                                      (wasm/defn id {:export true :return :i32}
                                        [x :- :i32] x)))]
    (is match)))

(deftest g3-arith-i32
  (let [{:keys [match]} (roundtrip '(wasm/module m
                                      (wasm/defn add {:return :i32}
                                        [a :- :i32 b :- :i32]
                                        (wasm/+ a b))))]
    (is match)))

(deftest g3-arith-i64-sub
  (let [{:keys [match]} (roundtrip '(wasm/module m
                                      (wasm/defn f {:return :i64}
                                        [a :- :i64 b :- :i64]
                                        (wasm/- a b))))]
    (is match)))

(deftest g3-arith-f64-mul
  (let [{:keys [match]} (roundtrip '(wasm/module m
                                      (wasm/defn f {:return :f64}
                                        [a :- :f64 b :- :f64]
                                        (wasm/* a b))))]
    (is match)))

(deftest g3-comparisons
  (let [{:keys [match]} (roundtrip '(wasm/module m
                                      (wasm/defn lt {:return :i32}
                                        [a :- :i32 b :- :i32]
                                        (wasm/< a b))))]
    (is match)))

(deftest g3-bitwise
  (let [{:keys [match]} (roundtrip '(wasm/module m
                                      (wasm/defn xor {:return :i32}
                                        [a :- :i32 b :- :i32]
                                        (wasm/bit-xor a b))))]
    (is match)))

(deftest g3-shifts
  (let [{:keys [match]} (roundtrip '(wasm/module m
                                      (wasm/defn sh {:return :i32}
                                        [a :- :i32 n :- :i32]
                                        (wasm/shl a n))))]
    (is match)))

(deftest g3-call-between-fns
  (let [{:keys [match]} (roundtrip '(wasm/module m
                                      (wasm/defn a {:return :i32} [x :- :i32] x)
                                      (wasm/defn b {:export true :return :i32} []
                                        (a 42))))]
    (is match)))

;; ===========================================================================
;; G25 — Fixpoint: reverse-parsing once and twice produces the same form
;; ===========================================================================

(deftest g25-fixpoint
  (let [{:keys [wat1 wat2]} (roundtrip '(wasm/module m
                                          (wasm/defn f {:export true :return :i32}
                                            [a :- :i32 b :- :i32]
                                            (wasm/+ a b))))
        parsed2 (p/wat->vs wat2)
        wat3 (tp/vs-to-wat parsed2)]
    (is (= wat1 wat2))
    (is (= wat2 wat3))))

;; ===========================================================================
;; G34 — Malformed WAT raises a structured error
;; ===========================================================================

(deftest g34-unterminated-paren
  (is (thrown? Exception (p/parse-sexpr (p/tokenize "(module"))) ))

(deftest g34-unexpected-close
  (is (thrown? Exception (p/parse-sexpr (p/tokenize ")")))))

;; ===========================================================================
;; Slice 2 — W2 control flow
;; ===========================================================================

(deftest g-rt-loop-br
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn f {:return :i32} [n :- :i32]
                        (wasm/loop L
                          (wasm/if (wasm/= n 0) 0 (wasm/br L))))))]
    (is match)))

(deftest g-rt-loop-with-let-set
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn sum-to {:export true :return :i32} [n :- :i32]
                        (wasm/let [acc :- :i32 0
                                i   :- :i32 0]
                          (wasm/loop L
                            (wasm/if (wasm/= i n)
                              acc
                              (wasm/do
                                (wasm/set! acc (wasm/+ acc i))
                                (wasm/set! i   (wasm/+ i 1))
                                (wasm/br L))))))))]
    (is match)))

(deftest g-rt-return-unreachable
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn u {:return :i32} []
                        (wasm/if (wasm/= 0 0) (wasm/return 42) (wasm/unreachable)))))]
    (is match)))

(deftest g-rt-nop
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn f {:return :i32} []
                        (wasm/do (wasm/nop) 7))))]
    (is match)))

(deftest g-rt-block-br
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn f {:return :i32} [n :- :i32]
                        (wasm/block OUT :- :i32
                          (wasm/do
                            (wasm/br-if OUT (wasm/= n 0))
                            42)))))]
    (is match)))

(deftest g-rt-br-table
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn f {:return :i32} [n :- :i32]
                        (wasm/block A
                          (wasm/block B
                            (wasm/block C
                              (wasm/br-table [A B C] A n))))
                        42)))]
    (is match)))

(deftest g-rt-nested-call
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn inc1 {:return :i32} [x :- :i32] (wasm/+ x 1))
                      (wasm/defn run  {:export true :return :i32} [x :- :i32]
                        (inc1 (inc1 (inc1 x))))))]
    (is match)))

;; ===========================================================================
;; Slice 3 — W2 module-level: imports, types, tables, call-indirect
;; ===========================================================================

(deftest g-rt-import-func
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/import env  log  [:i32 :i32] :- :none)
                      (wasm/import math sqrt [:f64]      :- :f64)
                      (wasm/defn run {:export true :return :i32} [x :- :i32] x)))]
    (is match)))

(deftest g-rt-import-call-site
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/import env log [:i32] :- :none)
                      (wasm/defn run {:export true :return :i32} [x :- :i32]
                        (wasm/do (env/log x) x))))]
    (is match)))

(deftest g-rt-table-call-indirect
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/type TBinOp [:i32 :i32] :- :i32)
                      (wasm/defn add-fn {:return :i32} [a :- :i32 b :- :i32] (wasm/+ a b))
                      (wasm/defn sub-fn {:return :i32} [a :- :i32 b :- :i32] (wasm/- a b))
                      (wasm/table fns 2 :funcref)
                      (wasm/elem fns [add-fn sub-fn])
                      (wasm/defn dispatch {:export true :return :i32}
                        [idx :- :i32 a :- :i32 b :- :i32]
                        (wasm/call-indirect fns TBinOp idx a b))))]
    (is match)))

(deftest g-rt-explicit-export
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn internal-add {:return :i32} [a :- :i32 b :- :i32]
                        (wasm/+ a b))
                      (wasm/export "public-add" internal-add)))]
    (is match)))

;; ===========================================================================
;; Slice 4 — W3 memory + globals + atomics
;; ===========================================================================

(deftest g-rt-memory-decl
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/memory main 1 16 :shared)
                      (wasm/defn f {:return :i32} [] 0)))]
    (is match)))

(deftest g-rt-memory-load-store
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/memory main 1)
                      (wasm/defn st {:export true :return :i32} [a :- :i32 v :- :i32]
                        (wasm/do (wasm/i32-store a v) v))
                      (wasm/defn ld {:export true :return :i32} [a :- :i32]
                        (wasm/i32-load a))))]
    (is match)))

(deftest g-rt-load-offset-align
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/memory main 1)
                      (wasm/defn f {:return :i32} [p :- :i32]
                        (wasm/i32-load p :offset 8 :align 4))))]
    (is match)))

(deftest g-rt-bulk-memory
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/memory main 1)
                      (wasm/defn cp {:return :i32} [d :- :i32 s :- :i32 n :- :i32]
                        (wasm/do (wasm/memory-copy d s n) 0))
                      (wasm/defn sz {:export true :return :i32} [] (wasm/memory-size))))]
    (is match)))

(deftest g-rt-globals
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/memory main 1)
                      (wasm/global counter {:mut true} :- :i32 0)
                      (wasm/global magic :- :i32 42)
                      (wasm/defn bump {:export true :return :i32} []
                        (wasm/do
                          (wasm/global-set counter (wasm/+ (wasm/global-get counter) 1))
                          (wasm/global-get counter)))))]
    (is match)))

(deftest g-rt-atomics
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/memory main 1 1 :shared)
                      (wasm/defn cas {:export true :return :i32}
                        [p :- :i32 e :- :i32 d :- :i32]
                        (wasm/atomic-rmw-cas :i32 p e d))
                      (wasm/defn bump {:export true :return :i32} [p :- :i32]
                        (wasm/atomic-rmw-add :i32 p 1))))]
    (is match)))

(deftest g-rt-atomic-wait-notify
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/memory main 1 1 :shared)
                      (wasm/defn wt {:return :i32} [p :- :i32 e :- :i32 t :- :i64]
                        (wasm/atomic-wait :i32 p e t))
                      (wasm/defn nf {:return :i32} [p :- :i32 c :- :i32]
                        (wasm/atomic-notify p c))
                      (wasm/defn fence {:return :i32} []
                        (wasm/do (wasm/atomic-fence) 0))))]
    (is match)))

(deftest g-rt-import-memory
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/import env memory :memory 1 16 :shared)
                      (wasm/defn f {:return :i32} [] 0)))]
    (is match)))

;; ===========================================================================
;; Slice 5 — W3 SIMD (v128 + 6 lane shapes)
;; ===========================================================================

(deftest g-rt-simd-bin
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} [a :- :v128 b :- :v128]
                        (wasm/i32x4-add a b))))]
    (is match)))

(deftest g-rt-simd-unary
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} [a :- :v128]
                        (wasm/f32x4-sqrt a))))]
    (is match)))

(deftest g-rt-simd-shift
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} [a :- :v128 n :- :i32]
                        (wasm/i32x4-shl a n))))]
    (is match)))

(deftest g-rt-simd-splat
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} [s :- :i32]
                        (wasm/i32x4-splat s))))]
    (is match)))

(deftest g-rt-simd-extract-lane
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :i32} [v :- :v128]
                        (wasm/i32x4-extract-lane 2 v))))]
    (is match)))

(deftest g-rt-simd-extract-lane-s
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :i32} [v :- :v128]
                        (wasm/i8x16-extract-lane-s 3 v))))]
    (is match)))

(deftest g-rt-simd-replace-lane
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} [v :- :v128 s :- :i32]
                        (wasm/i32x4-replace-lane 0 v s))))]
    (is match)))

(deftest g-rt-simd-shuffle
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} [a :- :v128 b :- :v128]
                        (wasm/i8x16-shuffle [0 1 2 3 4 5 6 7
                                          8 9 10 11 12 13 14 15]
                                         a b))))]
    (is match)))

(deftest g-rt-simd-bitselect
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128}
                        [a :- :v128 b :- :v128 c :- :v128]
                        (wasm/v128-bitselect a b c))))]
    (is match)))

(deftest g-rt-v128-const-i32x4
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} []
                        (wasm/v128-const :i32x4 [1 2 3 4]))))]
    (is match)))

(deftest g-rt-v128-const-f32x4
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} []
                        (wasm/v128-const :f32x4 [1.0 2.0 3.0 4.0]))))]
    (is match)))

(deftest g-rt-v128-load
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} [p :- :i32]
                        (wasm/v128-load p))))]
    (is match)))

(deftest g-rt-v128-load-offset-align
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :v128} [p :- :i32]
                        (wasm/v128-load p :offset 8 :align 16))))]
    (is match)))

(deftest g-rt-v128-store
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :i32} [p :- :i32 v :- :v128]
                        (wasm/do (wasm/v128-store p v) 0))))]
    (is match)))

(deftest g-rt-v128-any-true
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :i32} [v :- :v128]
                        (wasm/v128-any-true v))))]
    (is match)))

(deftest g-rt-simd-all-true
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :i32} [v :- :v128]
                        (wasm/i32x4-all-true v))))]
    (is match)))

(deftest g-rt-simd-bitmask
  (let [{:keys [match]}
        (roundtrip '(wasm/module m (wasm/memory main 1)
                      (wasm/defn f {:return :i32} [v :- :v128]
                        (wasm/i32x4-bitmask v))))]
    (is match)))

;; ===========================================================================
;; Slice 6 — W3 GC types: struct, array, ref types & ops
;; ===========================================================================

(deftest g-rt-ref-type-signatures
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/struct-type Point [x :- :i32] [y :- :i32 :mut])
                      (wasm/defn id {:return (ref Point)} [p :- (ref Point)] p)
                      (wasm/defn may {:return (ref null Point)}
                        [q :- (ref null Point)] q)))]
    (is match)))

(deftest g-rt-struct-new
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/struct-type P [x :- :i32] [y :- :i32])
                      (wasm/defn mk {:return (ref P)} [a :- :i32 b :- :i32]
                        (wasm/struct-new P a b))))]
    (is match)))

(deftest g-rt-struct-new-default
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/struct-type P [x :- :i32] [y :- :i32])
                      (wasm/defn mk {:return (ref P)} []
                        (wasm/struct-new-default P))))]
    (is match)))

(deftest g-rt-struct-get-set
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/struct-type P [x :- :i32] [y :- :i32 :mut])
                      (wasm/defn gx {:return :i32} [p :- (ref P)]
                        (wasm/struct-get P x p))
                      (wasm/defn sy {:return :i32} [p :- (ref P) v :- :i32]
                        (wasm/do (wasm/struct-set P y p v) v))))]
    (is match)))

(deftest g-rt-array-type
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/array-type IA :- :i32 :mut)
                      (wasm/defn id {:return (ref IA)} [a :- (ref IA)] a)))]
    (is match)))

(deftest g-rt-array-ops
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/array-type IA :- :i32 :mut)
                      (wasm/defn mk {:return (ref IA)} [v :- :i32 n :- :i32]
                        (wasm/array-new IA v n))
                      (wasm/defn d  {:return (ref IA)} [n :- :i32]
                        (wasm/array-new-default IA n))
                      (wasm/defn fx {:return (ref IA)} []
                        (wasm/array-new-fixed IA 1 2 3))
                      (wasm/defn g  {:return :i32} [a :- (ref IA) i :- :i32]
                        (wasm/array-get IA a i))
                      (wasm/defn s  {:return :i32}
                        [a :- (ref IA) i :- :i32 v :- :i32]
                        (wasm/do (wasm/array-set IA a i v) v))
                      (wasm/defn l  {:return :i32} [a :- (ref IA)]
                        (wasm/array-len a))))]
    (is match)))

(deftest g-rt-ref-ops
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/struct-type P [x :- :i32])
                      (wasm/defn rn  {:return (ref null P)} [] (wasm/ref-null P))
                      (wasm/defn isn {:return :i32} [r :- (ref null P)]
                        (wasm/ref-is-null r))
                      (wasm/defn rt  {:return :i32} [r :- (ref null P)]
                        (wasm/ref-test P r))
                      (wasm/defn rc  {:return (ref P)} [r :- (ref null P)]
                        (wasm/ref-cast P r))
                      (wasm/defn re  {:return :i32}
                        [a :- (ref null P) b :- (ref null P)]
                        (wasm/ref-eq a b))
                      (wasm/defn rnn {:return (ref P)} [r :- (ref null P)]
                        (wasm/ref-as-non-null r))))]
    (is match)))

;; ===========================================================================
;; Slice 7a — Scalar ops needed by kernel WAT
;;   eqz / ne / unsigned cmps / div_u / rem_u / i64.extend_i32_u
;; ===========================================================================

(deftest g-rt-zero?-i32
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn f {:return :i32} [x :- :i32]
                        (wasm/zero? x))))]
    (is match)))

(deftest g-rt-zero?-i64
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn f {:return :i32} [x :- :i64]
                        (wasm/zero? x))))]
    (is match)))

(deftest g-rt-not=
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn f {:return :i32} [a :- :i32 b :- :i32]
                        (wasm/not= a b))))]
    (is match)))

(deftest g-rt-unsigned-cmp
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn lt {:return :i32} [a :- :i32 b :- :i32]
                        (wasm/<u a b))
                      (wasm/defn le {:return :i32} [a :- :i32 b :- :i32]
                        (wasm/<=u a b))
                      (wasm/defn gt {:return :i32} [a :- :i32 b :- :i32]
                        (wasm/>u a b))
                      (wasm/defn ge {:return :i32} [a :- :i32 b :- :i32]
                        (wasm/>=u a b))))]
    (is match)))

(deftest g-rt-div-rem-u
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn d {:return :i32} [a :- :i32 b :- :i32]
                        (wasm/div-u a b))
                      (wasm/defn r {:return :i32} [a :- :i32 b :- :i32]
                        (wasm/rem-u a b))))]
    (is match)))

(deftest g-rt-i64-extend-i32-u
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn f {:return :i64} [x :- :i32]
                        (wasm/i64-extend-i32-u x))))]
    (is match)))

;; ===========================================================================
;; Slice 7b — Fixpoint round-trip over the kernel .wat corpus
;;
;; For each kernel WAT (hand-written — whitespace and decl ordering may not
;; match canonical emission), verify the contract:
;;   wat2 = vs-to-wat(wat->vs(vs-to-wat(wat->vs(orig))))
;;   wat1 = vs-to-wat(wat->vs(orig))
;;   wat1 == wat2
;;
;; The first emit canonicalizes (strips comments, collapses whitespace,
;; reorders top-level decls); subsequent parse/emit cycles are stable.
;; ===========================================================================

(defn- kernel-wat
  "The kernel WAT `filename`, read through the program's file capability
   (vs/docs/abi.md) relative to the working directory: the suite runs from
   the repository root, and from vs/ too."
  [filename]
  (try (file/read-file (str "vs/src/vs/kernel/wasm/" filename))
       (catch Exception e (file/read-file (str "src/vs/kernel/wasm/" filename)))))

(defn- kernel-fixpoint? [filename]
  (let [src (kernel-wat filename)
        wat1 (tp/vs-to-wat (p/wat->vs src))
        wat2 (tp/vs-to-wat (p/wat->vs wat1))]
    (= wat1 wat2)))

(deftest g-rt-kernel-corpus
  (testing "every kernel .wat file reaches a parse/emit fixpoint"
    ;; The kernel was originally written across many `.wat` files (atom,
    ;; extcid, eval, list, serial, vec, alloc, sha256, rb, hamt); those
    ;; have since migrated to `.vs`, and of that list only `vs_kernel.wat`
    ;; survives. The list is fixed, not probed: a program reads files but
    ;; has no existence test (vs/docs/abi.md), and a listed file that goes
    ;; missing ends the run on its path instead of dropping out unseen.
    (doseq [f ["vs_kernel.wat"]]
      (is (kernel-fixpoint? f) (str f " fixpoint")))))

;; ===========================================================================
;; Slice 8a — wasm/defn auto-exports, wasm/defn- is private, option-map elision
;; ===========================================================================

(deftest g-rt-defn-no-opts-exports
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn id [x :- :i32] x)))]
    (is match)))

(deftest g-rt-defn-dash-no-opts-private
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn- priv [x :- :i32] x)
                      (wasm/defn pub [x :- :i32] (priv x))))]
    (is match)))

(deftest g-rt-defn-none-return
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/memory main 1)
                      (wasm/defn- nuke {:return :none} [p :- :i32 v :- :i32]
                        (wasm/i32-store p v))
                      (wasm/defn writer {:return :none} [p :- :i32]
                        (nuke p 0))))]
    (is match)))

(deftest g-rt-defn-explicit-redundant-export
  (let [{:keys [match]}
        (roundtrip '(wasm/module m
                      (wasm/defn foo {:export true :return :i32} [] 42)))]
    (is match)))

;; ===========================================================================
;; Slice 8b — implicit :- :i32 sugar (params + globals)
;; ===========================================================================

(deftest g-rt-bare-param-vector
  (testing "[a b c] without :- annotations defaults every param to :i32"
    (let [{:keys [match]}
          (roundtrip '(wasm/module m
                        (wasm/defn add3 [a b c] (wasm/+ (wasm/+ a b) c))))]
      (is match))))

(deftest g-rt-annotated-params-preserved
  (testing "any non-i32 param keeps all annotations"
    (let [{:keys [match]}
          (roundtrip '(wasm/module m
                        (wasm/defn f {:return :i64} [a :- :i32 b :- :i64]
                          (wasm/i64-extend-i32-u a))))]
      (is match))))

(deftest g-rt-global-sugar-i32
  (testing "(wasm/global NAME 42) — bare init, :- :i32 implied"
    (let [{:keys [match]}
          (roundtrip '(wasm/module m
                        (wasm/global ANSWER 42)
                        (wasm/global SIZE 128)
                        (wasm/defn get-answer [] (wasm/global-get ANSWER))))]
      (is match))))

(deftest g-rt-global-sugar-mut
  (testing "mutable i32 global: (wasm/global N {:mut true} 0)"
    (let [{:keys [match]}
          (roundtrip '(wasm/module m
                        (wasm/global counter {:mut true} 0)
                        (wasm/defn tick []
                          (wasm/global-set counter
                                        (wasm/+ (wasm/global-get counter) 1)))))]
      (is match))))

(deftest g-rt-global-non-i32-explicit
  (testing "non-i32 globals keep :- annotation"
    (let [{:keys [match]}
          (roundtrip '(wasm/module m
                        (wasm/global pi :- :f64 3.14)
                        (wasm/defn get-pi {:return :f64} [] (wasm/global-get pi))))]
      (is match))))

;; ===========================================================================
;; Slice 8c — import sugar (qualified syms) + optional module name
;; ===========================================================================

(deftest g-rt-import-qualified
  (testing "(wasm/import mod/name [types]) — single qualified sym"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/import atomics/load32  [:i32])
                        (wasm/import atomics/store32 [:i32 :i32] :- :none)
                        (wasm/defn run [x]
                          (wasm/do (atomics/store32 x 0)
                                (atomics/load32 x)))))]
      (is match))))

(deftest g-rt-import-memory-qualified
  (testing "memory import with qualified sym"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/import env/memory :memory 1 16 :shared)
                        (wasm/defn f [] 0)))]
      (is match))))

(deftest g-rt-import-legacy-form
  (testing "old 2-sym form still accepted"
    (let [{:keys [match]}
          (roundtrip '(wasm/module m
                        (wasm/import env log [:i32] :- :none)
                        (wasm/defn run {:export true :return :i32} [x :- :i32]
                          (wasm/do (env/log x) x))))]
      (is match))))

(deftest g-rt-module-nameless
  (testing "(wasm/module body…) with no placeholder name"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn answer [] 42)))]
      (is match))))

;; ===========================================================================
;; Slice 8d — wasm/when, nil else, implicit wasm/do, implicit final return
;; ===========================================================================

(deftest g-rt-when-void
  (testing "(wasm/when cond body…) — void single-branch if"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/import atomics/store32 [:i32 :i32] :- :none)
                        (wasm/defn clear [ptr]
                          (wasm/when (wasm/not= ptr 0)
                            (atomics/store32 ptr 0)))))]
      (is match))))

(deftest g-rt-if-nil-else
  (testing "(wasm/if cond then nil) — canonicalizes to wasm/when"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/import atomics/store32 [:i32 :i32] :- :none)
                        (wasm/defn clear [ptr]
                          (wasm/if (wasm/not= ptr 0)
                            (atomics/store32 ptr 0)
                            nil))))]
      (is match))))

(deftest g-rt-implicit-do-defn-body
  (testing "multi-expr defn body has no explicit wasm/do"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/global counter {:mut true} 0)
                        (wasm/defn bump []
                          (wasm/global-set counter (wasm/+ (wasm/global-get counter) 1))
                          (wasm/global-get counter))))]
      (is match))))

(deftest g-rt-implicit-do-let-body
  (testing "multi-expr wasm/let body has no explicit wasm/do"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/global counter {:mut true} 0)
                        (wasm/defn f []
                          (wasm/let [x :- :i32 5]
                            (wasm/global-set counter x)
                            (wasm/global-get counter)))))]
      (is match))))

(deftest g-rt-implicit-final-return
  (testing "(wasm/return x) as last body form → just x"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn f [x] x)))]
      (is match))))

;; ===========================================================================
;; Slice 8e — wasm/cond (n-way if chain)
;; ===========================================================================

(deftest g-rt-cond-3-way
  (testing "3-clause wasm/cond desugars to nested ifs and collapses back"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn classify [n]
                          (wasm/cond
                            (wasm/zero? n) 0
                            (wasm/< n 10)  1
                            (wasm/< n 100) 2
                            :else       3))))]
      (is match))))

(deftest g-rt-cond-2-way-stays-if
  (testing "single if chain (only :else) stays as wasm/if"
    ;; 2-way ifs are still readable; reverse doesn't synthesize wasm/cond
    ;; until there are 2+ nested ifs to flatten.
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn f [n]
                          (wasm/if (wasm/zero? n) 0 99))))]
      (is match))))

(deftest g-rt-cond-nested-if-in-branch
  (testing "cond branch that contains an if doesn't over-collapse"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn f [a b]
                          (wasm/cond
                            (wasm/zero? a) (wasm/if (wasm/zero? b) 0 1)
                            (wasm/< a b)   2
                            :else       3))))]
      (is match))))

;; ===========================================================================
;; Slice 8f — wasm/loop [bindings] + wasm/recur
;; ===========================================================================

(deftest g-rt-loop-recur-single-binding
  (testing "(wasm/loop [i :- :i32 0] …) + (wasm/recur …) round-trips"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn count-down [n]
                          (wasm/loop [i :- :i32 n]
                            (wasm/if (wasm/zero? i)
                              0
                              (wasm/recur (wasm/- i 1)))))))]
      (is match))))

(deftest g-rt-loop-recur-multi-binding
  (testing "multiple loop bindings — recur supplies all new values"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn sum-to [n]
                          (wasm/loop [i :- :i32 0 acc :- :i32 0]
                            (wasm/if (wasm/= i n)
                              acc
                              (wasm/recur (wasm/+ i 1) (wasm/+ acc i)))))))]
      (is match))))

(deftest g-rt-loop-legacy-label
  (testing "old (wasm/loop <label> body…) form still works"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn f [n]
                          (wasm/let [i :- :i32 0]
                            (wasm/loop L
                              (wasm/if (wasm/= i n)
                                n
                                (wasm/do
                                  (wasm/set! i (wasm/+ i 1))
                                  (wasm/br L))))))))]
      (is match))))

;; ===========================================================================
;; Slice 8h — reverse parser collapses let+block+loop+set!+br into
;; (wasm/loop [bindings] …) + (wasm/recur …). Round-trip contract unchanged:
;; both the original idiom and the collapsed form emit the same WAT.
;; ===========================================================================

(deftest g-rt-collapse-let-block-loop
  (testing "let+block+loop+set!+br → parses as wasm/loop sugar; subsequent
            emit/parse/emit cycles reach a fixpoint"
    (let [dsl '(wasm/module
                 (wasm/defn count-to [n]
                   (wasm/let [i :- :i32 0]
                     (wasm/block done
                       (wasm/loop L
                         (wasm/br-if done (wasm/= i n))
                         (wasm/set! i (wasm/+ i 1))
                         (wasm/br L)))
                     i)))
          wat1 (tp/vs-to-wat dsl)
          parsed (p/wat->vs wat1)
          ;; The parsed form uses wasm/loop sugar — its WAT emission
          ;; differs from wat1, but subsequent rounds are stable.
          wat2 (tp/vs-to-wat parsed)
          parsed2 (p/wat->vs wat2)
          wat3 (tp/vs-to-wat parsed2)]
      (is (= wat2 wat3) "fixpoint reached after canonicalization")
      ;; Confirm sugar fired — defn body should contain a loop at top. wat->vs
      ;; strips the `wasm/` prefix inside the module body (its Level 4,
      ;; strip-w-in-module; only the outer wasm/module keeps it), so the head
      ;; reads `loop`.
      (let [defn-form (nth parsed 1)                          ;; (defn name params body…)
            body-start (nth defn-form 3)]                    ;; first body form
        (is (= 'loop (first body-start))
            (str "inner body should be loop; got " (pr-str body-start)))))))

(deftest g-rt-collapse-declines-mid-body-br
  (testing "if the loop body has a mid-body (wasm/br break-label), the
            collapse is skipped and the original form round-trips"
    ;; vec.wat's vec_relaxed_slot_for uses (br $found) inside a (then …)
    ;; — can't be expressed as recur, so sugar must bail out cleanly.
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn- slot_for [x n]
                          (wasm/let [i :- :i32 0]
                            (wasm/block found
                              (wasm/loop scan
                                (wasm/br-if found (wasm/>= i n))
                                (wasm/when (wasm/zero? x)
                                  (wasm/br found))
                                (wasm/set! i (wasm/+ i 1))
                                (wasm/br scan)))
                            i))))]
      (is match))))

;; ===========================================================================
;; Slice 8i — hoist (wasm/when c (wasm/return v)) out of tail-position cond
;;           :else bodies → new cond clauses
;; ===========================================================================

;; ===========================================================================
;; Slice 8j — elide :- :i32 in wasm/let / wasm/loop bindings when init is a
;;           numeric literal (integer → i32, float → f64)
;; ===========================================================================

(deftest g-rt-let-binding-sugar-i32
  (testing "[i 0] binding without :- annotation infers :i32"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn f [n]
                          (wasm/let [acc 0]
                            (wasm/+ acc n)))))]
      (is match))))

(deftest g-rt-let-binding-sugar-mixed
  (testing "mixed bindings: some annotated (non-i32) some sugared"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn f [n]
                          (wasm/let [i 0
                                  big :- :i64 99
                                  j 1]
                            (wasm/+ i j)))))]
      (is match))))

(deftest g-rt-loop-binding-sugar
  (testing "(wasm/loop [i 0 acc 0] …) without annotations"
    (let [{:keys [match]}
          (roundtrip '(wasm/module
                        (wasm/defn sum-to [n]
                          (wasm/loop [i 0 acc 0]
                            (wasm/if (wasm/= i n)
                              acc
                              (wasm/recur (wasm/+ i 1) (wasm/+ acc i)))))))]
      (is match))))

(deftest g-rt-hoist-when-return-fixpoint
  (testing "(wasm/cond … :else (wasm/do (wasm/when c (wasm/return v)) rest…)) →
            (wasm/cond … c v :else rest). Reaches fixpoint."
    (let [dsl '(wasm/module
                 (wasm/defn- extcid_match [a b]
                   (wasm/let [i :- :i32 0]
                     (wasm/block ne
                       (wasm/loop cmp
                         (wasm/br-if ne (wasm/>=u i 128))
                         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ a i))
                                         (wasm/i32-load8-u (wasm/+ b i)))
                           (wasm/return 0))
                         (wasm/set! i (wasm/+ i 1))
                         (wasm/br cmp)))
                     1)))
          wat1 (tp/vs-to-wat dsl)
          parsed (p/wat->vs wat1)
          wat2 (tp/vs-to-wat parsed)
          parsed2 (p/wat->vs wat2)
          wat3 (tp/vs-to-wat parsed2)]
      (is (= wat2 wat3) "fixpoint after canonicalization")
      ;; The canonical cond should have 3 clauses (2 conditions + :else).
      ;; Heads read bare: wat->vs strips `wasm/` inside the module body (Level 4).
      (let [defn-form (nth parsed 1)
            body (nth defn-form 3)       ;; (loop [bindings] <cond>)
            cond-form (nth body 2)]
        (is (= 'cond (first cond-form)))
        (is (= 7 (count cond-form))
            (str "expected (wasm/cond t1 v1 t2 v2 :else r) — 7 tokens, got "
                 (pr-str cond-form)))))))

;; ===========================================================================
;; DSL growth, phase 1 — wasm/drop · wasm/select · the exceptions proposal
;; (wasm/tag, wasm/throw, wasm/try-table), and the forms the six bake-cut WATs
;; need beside them: the numeric op table (vs.wasm.types), typed float / i64
;; consts, a mod/name imported twice (`:as`), `{:export "wire-name"}`.
;;
;; Each fixture X is vs-to-wat's own text for the DSL form beside it, and both
;; directions are pinned:
;;   (vs-to-wat dsl) == X            the emit of the form
;;   (wat->vs-raw X) == dsl       the reverse parse names the same form —
;;                                drop is not stripped, select is no if
;;   (vs-to-wat (wat->vs-raw X)) == X  and  (vs-to-wat (wat->vs X)) == X
;; Every X assembles with `wat2wasm --enable-threads --enable-exceptions`.
;; The six live WATs themselves round-trip through vs/toolchain/wat-roundtrip
;; (bytes identical, text at its fixpoint).
;; ===========================================================================

(defn- both-ways
  "The four checks of a phase-1 fixture, by name."
  [dsl x]
  {:emit   (= x (tp/vs-to-wat dsl))
   :ingest (= dsl (p/wat->vs-raw x))
   :raw    (= x (tp/vs-to-wat (p/wat->vs-raw x)))
   :lifted (= x (tp/vs-to-wat (p/wat->vs x)))})

(defn- check-both-ways [dsl x]
  (let [r (both-ways dsl x)]
    (is (:emit r)   "vs-to-wat of the form is the fixture")
    (is (:ingest r) "wat->vs-raw of the fixture is the form")
    (is (:raw r)    "(vs-to-wat (wat->vs-raw X)) == X")
    (is (:lifted r) "(vs-to-wat (wat->vs X)) == X")))

(deftest g-p1-drop-void-tail
  (testing "(wasm/drop x) as a void fn's last statement — no wasm/do re-adds that drop"
    (check-both-ways
      '(wasm/module
         (wasm/defn- seven [] 7)
         (wasm/defn discard {:return :none} [] (wasm/drop (seven))))
      "(module (func $seven (result i32) (i32.const 7)) (func $discard  (drop (call $seven))) (export \"discard\" (func $discard)))")))

(deftest g-p1-drop-arm-block
  (testing "(wasm/drop x) in a then arm and in a block body"
    (check-both-ways
      '(wasm/module
         (wasm/defn- seven [] 7)
         (wasm/defn spin {:return :none} [x]
           (wasm/when x (wasm/drop (seven)))
           (wasm/block out (wasm/drop (seven)) (wasm/br out))))
      "(module (func $seven (result i32) (i32.const 7)) (func $spin (param $x i32) (if (local.get $x) (then (drop (call $seven)))) (block $out (drop (call $seven)) (br $out))) (export \"spin\" (func $spin)))")))

(deftest g-p1-select
  (testing "(wasm/select a b c) — the untyped instruction, its type the operands'"
    (check-both-ways
      '(wasm/module
         (wasm/defn min-u [a b] (wasm/select a b (wasm/<u a b))))
      "(module (func $min_DASH_u (param $a i32) (param $b i32) (result i32) (select (local.get $a) (local.get $b) (i32.lt_u (local.get $a) (local.get $b)))) (export \"min-u\" (func $min_DASH_u)))")))

(deftest g-p1-select-typed
  (testing "(wasm/select :- T a b c) — the typed instruction, (select (result T) …)"
    (check-both-ways
      '(wasm/module
         (wasm/defn pick {:return :i64} [a :- :i64 b :- :i64 c :- :i32] (wasm/select :- :i64 a b c)))
      "(module (func $pick (param $a i64) (param $b i64) (param $c i32) (result i64) (select (result i64) (local.get $a) (local.get $b) (local.get $c))) (export \"pick\" (func $pick)))")))

(deftest g-p1-select-eager
  (testing "select evaluates both operands — it stays a select, never an if"
    (let [x "(module (func $one (result i32) (i32.const 1)) (func $two (result i32) (i32.const 2)) (func $both (param $c i32) (result i32) (select (call $one) (call $two) (local.get $c))) (export \"both\" (func $both)))"]
      (check-both-ways
        '(wasm/module
           (wasm/defn- one [] 1)
           (wasm/defn- two [] 2)
           (wasm/defn both [c] (wasm/select (one) (two) c)))
        x)
      (is (not (clojure.string/includes? (tp/vs-to-wat (p/wat->vs x)) "(if "))))))

(deftest g-p1-tag-throw-catch
  (testing "(wasm/tag t [T…]) · (wasm/throw t v) · (wasm/try-table :- T [[:catch t L]] …)"
    (check-both-ways
      '(wasm/module
         (wasm/tag gap [:i32])
         (wasm/defn- trip {:return :none} [code] (wasm/throw gap code))
         (wasm/defn guarded [code]
           (wasm/block caught :- :i32
             (wasm/try-table :- :i32 [[:catch gap caught]]
               (trip code)
               -1))))
      "(module (tag $gap (param i32)) (func $trip (param $code i32) (throw $gap (local.get $code))) (func $guarded (param $code i32) (result i32) (block $caught (result i32) (try_table (result i32) (catch $gap $caught) (call $trip (local.get $code)) (i32.const -1)))) (export \"guarded\" (func $guarded)))")))

(deftest g-p1-tag-catch-all
  (testing "a payload-free tag · [:catch-all L] · a try-table's own label as a br target"
    (check-both-ways
      '(wasm/module
         (wasm/tag halt [])
         (wasm/defn- stop {:return :none} [] (wasm/throw halt))
         (wasm/defn run {:return :none} []
           (wasm/block done
             (wasm/try-table T [[:catch-all done]]
               (stop)
               (wasm/br T)))))
      "(module (tag $halt) (func $stop  (throw $halt)) (func $run  (block $done (try_table $T (catch_all $done) (call $stop) (br $T)))) (export \"run\" (func $run)))")))

(deftest g-p1-numeric-ops-typed-consts
  (testing "the numeric op table · (wasm/f64-const \"inf\") · an i64 past 2^53 as (wasm/i64-const \"…\")"
    (check-both-ways
      '(wasm/module
         (wasm/defn mag {:return :f64} [x :- :f64] (wasm/f64-max (wasm/f64-abs x) (wasm/f64-const "inf")))
         (wasm/defn trunc [x :- :f64] (wasm/i32-trunc-sat-f64-s x))
         (wasm/defn big {:return :i64} [] (wasm/i64-const "3978425819141910832")))
      "(module (func $mag (param $x f64) (result f64) (f64.max (f64.abs (local.get $x)) (f64.const inf))) (export \"mag\" (func $mag)) (func $trunc (param $x f64) (result i32) (i32.trunc_sat_f64_s (local.get $x))) (export \"trunc\" (func $trunc)) (func $big (result i64) (i64.const 3978425819141910832)) (export \"big\" (func $big)))")))

(deftest g-p1-import-alias-export-name
  (testing "one mod/name imported twice (:as) · {:export \"wire-name\"} on a defn"
    (check-both-ways
      '(wasm/module
         (wasm/import kernel/nth_off [:i32 :i32] :as vnth)
         (wasm/import kernel/nth_off [:i32 :i32] :as kk-vnth)
         (wasm/defn get-a {:export "get-a!"} [v i] (vnth v i))
         (wasm/defn get-b [v i] (kk-vnth v i)))
      "(module (import \"kernel\" \"nth_off\" (func $vnth (param i32) (param i32) (result i32))) (import \"kernel\" \"nth_off\" (func $kk_DASH_vnth (param i32) (param i32) (result i32))) (func $get_DASH_a (param $v i32) (param $i i32) (result i32) (call $vnth (local.get $v) (local.get $i))) (export \"get-a!\" (func $get_DASH_a)) (func $get_DASH_b (param $v i32) (param $i i32) (result i32) (call $kk_DASH_vnth (local.get $v) (local.get $i))) (export \"get-b\" (func $get_DASH_b)))")))

(deftest g-p1-hand-written-ingest
  (testing "hand-written WAT as the kernel's six are written: an anonymous func exported inline, bare
            instructions in folded arms, comments, a zero local.set, a tag between funcs, f64.const nan"
    (let [x0 "(module
  (import \"env\" \"memory\" (memory 1 32768 shared))
  (import \"kernel\" \"eve_is_nil\" (func $isnil (param i32) (result i32)))
  ;; an anonymous func, exported inline; bare instructions in its arms
  (func (export \"tr\") (param $off i32) (result i32)
    (if (i32.eqz (local.get $off)) (then (return (i32.const 0))))
    (if (i32.lt_s (local.get $off) (i32.const 0)) (then unreachable))
    (select (i32.const 1) (call $isnil (local.get $off)) (local.get $off)))
  (func $core_main (export \"core-main\") (param $n i32) (result i32) (local $i i32)
    (local.set $i (i32.const 0))   ;; a zero set, kept
    (block $done
      (loop $next
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (if (i32.lt_s (local.get $i) (local.get $n)) (then br $next))))
    (local.get $i))
  (tag $gap (param i32))   (; a tag between funcs ;)
  (func $nan (result f64) (f64.const nan))
  (func $guard (export \"guard\") (param $x i32) (result i32)
    (block $caught (result i32)
      (try_table (result i32) (catch $gap $caught)
        (if (local.get $x) (then (throw $gap (local.get $x))))
        (i32.const -1)))))"
          w1  (tp/vs-to-wat (p/wat->vs-raw x0))
          wl1 (tp/vs-to-wat (p/wat->vs x0))]
      ;; the faithful ingest: its emit re-ingests to itself (and, checked by
      ;; wat2wasm outside the suite, assembles to x0's bytes)
      (is (= w1 (tp/vs-to-wat (p/wat->vs-raw w1))) "wat->vs-raw: fixpoint")
      (is (contains-all? w1 ["(tag $gap (param i32))"
                             "(func $tr (param $off i32) (result i32)"
                             "(export \"tr\" (func $tr))"
                             "(then (unreachable))"
                             "(select (i32.const 1) (call $kernel_eve_is_nil (local.get $off)) (local.get $off))"
                             "(local.set $i (i32.const 0))"
                             "(then (br $next))"
                             "(export \"core-main\" (func $core_main))"
                             "(f64.const nan)"
                             "(try_table (result i32) (catch $gap $caught)"]))
      ;; the lifted ingest: a fixpoint after its first canonicalization
      ;; (the kernel corpus's contract, g-rt-kernel-corpus)
      (is (= wl1 (tp/vs-to-wat (p/wat->vs wl1))) "wat->vs: fixpoint"))))

;; ===========================================================================
;; P5 — the surface the IR → DSL backend (vs.wasm.backend, VS-DSL phase 4)
;; needs past the six WATs, pinned like P1's (the four checks of both-ways):
;;   (wasm/loop L :- T body…)       a loop's result written out — the emitter
;;                                  writes `loop (result T)` for every loop,
;;                                  and a body that never falls through has no
;;                                  value form to read T off
;;   (wasm/set-all! [x…] e…)        every value pushed, then the locals set
;;                                  last first: the stacked sets of a
;;                                  multi-arg recur (w5-emit-recur)
;; ===========================================================================

(deftest g-p5-loop-declared-result
  (testing "(wasm/loop L :- T body…) over a body that leaves only by return / br"
    (check-both-ways
      '(wasm/module
         (wasm/defn countdown [n]
           (wasm/loop next :- :i32
             (wasm/when (wasm/zero? n) (wasm/return 7))
             (wasm/set! n (wasm/- n 1))
             (wasm/br next))))
      "(module (func $countdown (param $n i32) (result i32) (loop $next (result i32) (if (i32.eqz (local.get $n)) (then (return (i32.const 7)))) (local.set $n (i32.sub (local.get $n) (i32.const 1))) (br $next))) (export \"countdown\" (func $countdown)))")))

(deftest g-p5-set-all
  (testing "(wasm/set-all! [a b] b a) — a swap: both values pushed before either local is set"
    (check-both-ways
      '(wasm/module
         (wasm/defn swap-sub [a b]
           (wasm/set-all! [a b] b a)
           (wasm/- a b)))
      "(module (func $swap_DASH_sub (param $a i32) (param $b i32) (result i32) (local.get $b) (local.get $a) (local.set $b) (local.set $a) (i32.sub (local.get $a) (local.get $b))) (export \"swap-sub\" (func $swap_DASH_sub)))")))

;; ===========================================================================
;; L3b — the reader over the backend's twins. The parity driver's L3b leg
;; (toolchain/dsl-backend-parity, DSL_PARITY_L3B=1) lifts each PARITY root's
;; twin as `wasm2wat --generate-names --fold-exprs` writes it, and the lift
;; re-emitted by vs-to-wat must be the backend's program: VS-authored WAT passes
;; through wat->vs unchanged. wasm2wat writes what vs-to-wat never does, and each
;; spelling reads as vs-to-wat's own text for the module reads:
;;   (import "u" "d1" (func $u.d1 (type $t0)))   a function import's signature
;;                                               by type use alone
;;   (if $I0 (result i32) …)  (if $I1 c …)      every if labeled — wasm/if has
;;                                               no label, and a branch naming
;;                                               one is refused
;;   (call $k.vc) (local.set …) … (call $k.vj)  an instruction it could not
;;                                               fold: its operands left on
;;                                               the stack by earlier statements
;; and the backend's own shape re-emits as written: a valued fn's leading sets
;; stay statements (read as let inits they re-emit inside a block), a set
;; before a valued arm's tail stays one, a first-use tee stays a tee.
;; ===========================================================================

(deftest g-l3b-wasm2wat-spelling
  (testing "an import by type use and labeled ifs read as vs-to-wat's own spelling of the module"
    (let [dsl '(wasm/module
                 (wasm/import u/d1 [:i32 :i32])
                 (wasm/defn f [x]
                   (wasm/when x (wasm/drop (u/d1 x 1)))
                   (wasm/if (wasm/zero? x) 1 (u/d1 x 7))))
          x "(module (import \"u\" \"d1\" (func $u_d1 (param i32) (param i32) (result i32))) (func $f (param $x i32) (result i32) (if (local.get $x) (then (drop (call $u_d1 (local.get $x) (i32.const 1))))) (if (result i32) (i32.eqz (local.get $x)) (then (i32.const 1)) (else (call $u_d1 (local.get $x) (i32.const 7))))) (export \"f\" (func $f)))"
          y "(module (type $t0 (func (param i32 i32) (result i32))) (type $t1 (func (param i32) (result i32))) (import \"u\" \"d1\" (func $u.d1 (type $t0))) (func $f (type $t1) (param $x i32) (result i32) (if $I0 (local.get $x) (then (drop (call $u.d1 (local.get $x) (i32.const 1))))) (if $I1 (result i32) (i32.eqz (local.get $x)) (then (i32.const 1)) (else (call $u.d1 (local.get $x) (i32.const 7))))) (export \"f\" (func $f)))"]
      (is (= x (tp/vs-to-wat dsl)) "vs-to-wat of the form is x")
      (is (= dsl (p/wat->vs-raw x)) "wat->vs-raw of x is the form")
      (is (= (apply list (concat ['wasm/module '(wasm/type t0 [:i32 :i32] :- :i32) '(wasm/type t1 [:i32] :- :i32)]
                                 (rest dsl)))
             (p/wat->vs-raw y))
          "wat->vs-raw of wasm2wat's spelling is the form, beside its two func types")
      (is (= x (tp/vs-to-wat (p/wat->vs y))) "(vs-to-wat (wat->vs y)) == x")))
  (testing "a branch naming an if's label is refused: wasm/if has no label"
    (is (thrown? Exception
                 (p/wat->vs "(module (func $g (param $x i32) (if $I0 (local.get $x) (then (br $I0)))))")))))

(deftest g-l3b-stack-style
  (testing "an instruction wasm2wat could not fold — a statement between it and its operands — reads on a stack"
    ;; y is wasm2wat's spelling of x (names renamed): `(call $k.vc)` and the
    ;; inner call are statements, the outer `(call $k.vj)` takes both values,
    ;; the set between them riding with the second; y assembles to x's bytes
    (let [dsl '(wasm/module
                 (wasm/import k/vc [])
                 (wasm/import k/vj [:i32 :i32])
                 (wasm/defn f [x]
                   (wasm/let [a 0]
                     (k/vj (k/vc) (wasm/do (wasm/set! a x) (k/vj a 7))))))
          x "(module (import \"k\" \"vc\" (func $k_vc (result i32))) (import \"k\" \"vj\" (func $k_vj (param i32) (param i32) (result i32))) (func $f (param $x i32) (result i32) (local $a i32) (call $k_vj (call $k_vc) (local.set $a (local.get $x)) (call $k_vj (local.get $a) (i32.const 7)))) (export \"f\" (func $f)))"
          y "(module (type $t0 (func (result i32))) (type $t1 (func (param i32 i32) (result i32))) (type $t2 (func (param i32) (result i32))) (import \"k\" \"vc\" (func $k.vc (type $t0))) (import \"k\" \"vj\" (func $k.vj (type $t1))) (func $f (type $t2) (param $x i32) (result i32) (local $a i32) (call $k.vc) (local.set $a (local.get $x)) (call $k.vj (local.get $a) (i32.const 7)) (call $k.vj)) (export \"f\" (func $f)))"]
      (is (= x (tp/vs-to-wat dsl)) "vs-to-wat of the form is x")
      (is (= x (tp/vs-to-wat (p/wat->vs y))) "(vs-to-wat (wat->vs y)) == x"))))

(deftest g-l3b-folded-set-all-statements
  (testing "a set-all! run whose values have a statement between them: the statement rides with the value after it"
    ;; wasm2wat --fold-exprs folds the run's LAST value into its first set and leaves the others pushed; a statement
    ;; between two pushed values stays in place (eve.net.codec/i64-bytes's 3-arg recur: a release temp zeroed before
    ;; the value that tees it, 2026-10-18). y: wasm2wat's spelling of x (names renamed), read back to x.
    (let [x "(module (func $mid (param $x i32) (result i32) (local $a i32) (local $b i32) (local $c i32) (local $t i32) (i32.add (local.get $x) (i32.const 1)) (local.set $t (local.get $x)) (i32.add (local.get $t) (i32.const 2)) (i32.add (local.get $x) (i32.const 3)) (local.set $c) (local.set $b) (local.set $a) (i32.add (local.get $a) (i32.add (local.get $b) (local.get $c)))) (export \"mid\" (func $mid)))"
          y "(module (type $t0 (func (param i32) (result i32))) (func $mid (type $t0) (param $x i32) (result i32) (local $a i32) (local $b i32) (local $c i32) (local $t i32) (i32.add (local.get $x) (i32.const 1)) (local.set $t (local.get $x)) (i32.add (local.get $t) (i32.const 2)) (local.set $c (i32.add (local.get $x) (i32.const 3))) (local.set $b) (local.set $a) (i32.add (local.get $a) (i32.add (local.get $b) (local.get $c)))) (export \"mid\" (func $mid)))"]
      (is (= x (tp/vs-to-wat '(wasm/module
                              (wasm/defn mid [x]
                                (wasm/let [a 0 b 0 c 0 t 0]
                                  (wasm/set-all! [a b c] (wasm/+ x 1) (wasm/do (wasm/set! t x) (wasm/+ t 2)) (wasm/+ x 3))
                                  (wasm/+ a (wasm/+ b c)))))))
          "vs-to-wat of the form is x")
      (is (= x (tp/vs-to-wat (p/wat->vs y))) "(vs-to-wat (wat->vs y)) == x")))
  (testing "a statement just before the folded value rides with it"
    (let [x "(module (func $tail (param $x i32) (result i32) (local $a i32) (local $b i32) (local $t i32) (i32.add (local.get $x) (i32.const 1)) (local.set $t (local.get $x)) (i32.add (local.get $t) (i32.const 2)) (local.set $b) (local.set $a) (i32.add (local.get $a) (local.get $b))) (export \"tail\" (func $tail)))"
          y "(module (type $t0 (func (param i32) (result i32))) (func $tail (type $t0) (param $x i32) (result i32) (local $a i32) (local $b i32) (local $t i32) (i32.add (local.get $x) (i32.const 1)) (local.set $t (local.get $x)) (local.set $b (i32.add (local.get $t) (i32.const 2))) (local.set $a) (i32.add (local.get $a) (local.get $b))) (export \"tail\" (func $tail)))"]
      (is (= x (tp/vs-to-wat '(wasm/module
                              (wasm/defn tail [x]
                                (wasm/let [a 0 b 0 t 0]
                                  (wasm/set-all! [a b] (wasm/+ x 1) (wasm/do (wasm/set! t x) (wasm/+ t 2)))
                                  (wasm/+ a b))))))
          "vs-to-wat of the form is x")
      (is (= x (tp/vs-to-wat (p/wat->vs y))) "(vs-to-wat (wat->vs y)) == x"))))

(deftest g-l3b-valued-fn-statements
  (testing "a valued fn's leading sets, a set before a valued arm's tail, a first-use tee: each re-emits as written"
    ;; the backend's shape: every local bound to its zero, the sets statements.
    ;; Read as let inits (a valued let with an init emits inside
    ;; `(block (result i32) …)`), or the tee hoisted into b's init, the lift
    ;; would be another program.
    (let [x "(module (import \"u\" \"d1\" (func $u_d1 (param i32) (param i32) (result i32))) (func $g (param $x i32) (result i32) (local $a i32) (local $b i32) (local.set $a (call $u_d1 (local.get $x) (i32.const 3))) (if (result i32) (i32.eqz (local.tee $b (local.get $a))) (then (i32.const 0)) (else (local.set $a (call $u_d1 (local.get $b) (i32.const 4))) (call $u_d1 (local.get $a) (local.get $b))))) (export \"g\" (func $g)))"]
      (is (= x (tp/vs-to-wat '(wasm/module
                             (wasm/import u/d1 [:i32 :i32])
                             (wasm/defn g [x]
                               (wasm/let [a 0 b 0]
                                 (wasm/set! a (u/d1 x 3))
                                 (wasm/if (wasm/zero? (wasm/local-tee b a))
                                   0
                                   (wasm/do (wasm/set! a (u/d1 b 4)) (u/d1 a b))))))))
          "vs-to-wat of the backend's form is x")
      (is (= x (tp/vs-to-wat (p/wat->vs x))) "(vs-to-wat (wat->vs x)) == x"))))

;; ===========================================================================
;; The hardened reader (vs/docs/sourcemap.md — `vs detranspile` of a module
;; that embeds no source, a foreign compiler's too): data segments and the
;; start function, and multi-value result types, pinned both ways as P1's
;; are; and the best-effort reading (wat->vs given {:best-effort? true},
;; `vs detranspile`'s) — what it does not lift stays as (unknown-op "<its
;; WAT>"), which vs-to-wat writes back as that text, while wat->vs and the
;; faithful ingest refuse it as before.
;; ===========================================================================

(deftest g-dt-data-start
  (testing "(wasm/start f) and (wasm/data …): active (an offset, a memory) and passive, the strings as written"
    (check-both-ways
      '(wasm/module
         (wasm/memory mem 1)
         (wasm/defn- init {:return :none} [] (wasm/nop))
         (wasm/start init)
         (wasm/data d0 {:offset 16} "hi\\00")
         (wasm/data {:memory mem :offset 32} "\\01\\02" "xy")
         (wasm/data passive "abc"))
      "(module (memory $mem 1) (func $init  (nop)) (start $init) (data $d0 (i32.const 16) \"hi\\00\") (data (memory $mem) (i32.const 32) \"\\01\\02\" \"xy\") (data $passive \"abc\"))")))

(deftest g-dt-multi-value
  (testing "a multi-value result: {:return [T…]} with its values as (wasm/values …), an import's `:- [T…]`"
    (check-both-ways
      '(wasm/module
         (wasm/import env/two [:i32] :- [:i32 :i64])
         (wasm/defn pair {:return [:i32 :i32]} [a] (wasm/values a 1)))
      "(module (import \"env\" \"two\" (func $env_two (param i32) (result i32 i64))) (func $pair (param $a i32) (result i32 i32) (local.get $a) (i32.const 1)) (export \"pair\" (func $pair)))"))
  (testing "a block's and a func type's results — the faithful ingest (the lifted reading unwraps an unreferenced
            block and drops a type no call_indirect names)"
    (let [dsl '(wasm/module
                 (wasm/type pt [:i32] :- [:i32 :i64])
                 (wasm/defn blk {:return [:i32 :i32]} [] (wasm/block b :- [:i32 :i32] (wasm/values 2 3))))
          x "(module (type $pt (func (param i32) (result i32 i64))) (func $blk (result i32 i32) (block $b (result i32 i32) (i32.const 2) (i32.const 3))) (export \"blk\" (func $blk)))"]
      (is (= x (tp/vs-to-wat dsl)))
      (is (= dsl (p/wat->vs-raw x)))
      (is (= x (tp/vs-to-wat (p/wat->vs-raw x)))))))

(deftest g-dt-unknown-op
  (testing "an instruction sequence the best-effort reading cannot follow (a multi-value operand) stays as its WAT"
    (let [x "(module (func $f (result i32) (i32.add (call $g (i32.const 1)))) (func $g (param $a i32) (result i32 i32) (local.get $a) (i32.const 1)))"
          lifted (p/wat->vs x {:best-effort? true})]
      (is (= '(wasm/module (defn- f [] (unknown-op "(i32.add (call $g (i32.const 1)))"))
                           (defn- g {:return [:i32 :i32]} [a] (values a 1)))
             lifted))
      (is (= x (tp/vs-to-wat lifted)))
      (is (thrown? Exception (p/wat->vs x)))
      (is (thrown? Exception (p/wat->vs-raw x)))))
  (testing "a module field it does not read (a table import) stays as its WAT, among the imports"
    (let [x "(module (import \"env\" \"t\" (table $t 1 funcref)) (func $f (result i32) (i32.const 7)))"
          lifted (p/wat->vs x {:best-effort? true})]
      (is (= '(wasm/module (unknown-op "(import \"env\" \"t\" (table $t 1 funcref))") (defn- f [] 7)) lifted))
      (is (= x (tp/vs-to-wat lifted)))
      (is (thrown? Exception (p/wat->vs x)))
      (is (thrown? Exception (p/wat->vs-raw x))))))

;; ===========================================================================
;; The kernel floor and the spec testsuite (wasm-interop resurrection, 2026-10-19): four reader / transpiler defects
;; toolchain/wat-roundtrip and toolchain/wat-roundtrip-corpus measured, each pinned here through both readings.
;; ===========================================================================

(defn- both-readings [x] [(tp/vs-to-wat (p/wat->vs x)) (tp/vs-to-wat (p/wat->vs-raw x))])

(deftest g-rt-export-order-kept
  (testing "exports written in one block before their funcs keep the block's order (vs_kernel.wat's shape): folded
            onto the defns they would follow their funcs, so they stay explicit"
    (doseq [w (both-readings "(module (export \"b\" (func $b)) (export \"a\" (func $a)) (func $a (result i32) (i32.const 1)) (func $b (result i32) (i32.const 2)))")]
      (is (< (clojure.string/index-of w "(export \"b\"") (clojure.string/index-of w "(export \"a\"")) w))
    (testing "exports in their funcs' order still fold onto the defns"
      (is (= '(wasm/module (defn a [] 1) (defn b [] 2))
             (p/wat->vs "(module (func $a (result i32) (i32.const 1)) (func $b (result i32) (i32.const 2)) (export \"a\" (func $a)) (export \"b\" (func $b)))"))))))

(deftest g-rt-i64-tail-literal
  (testing "a bare literal last in an i64 fn is an i64 (wat->vs writes (i64.const 7) as 7; it emitted (i32.const 7))"
    (doseq [w (both-readings "(module (func $f (param $x i32) (result i64) (drop (local.get $x)) (i64.const 7)) (func $g (result i64) (i64.const 9)))")]
      (is (contains-all? w ["(drop (local.get $x)) (i64.const 7))" "(func $g (result i64) (i64.const 9))"]) w)
      (is (not (clojure.string/includes? w "i32.const")) w))))

(deftest g-rt-empty-body
  (testing "an empty func stays empty — no (nop), which is one more instruction"
    (doseq [w (both-readings "(module (func $e) (func $p (param $a i32)))")]
      (is (not (clojure.string/includes? w "nop")) w))))

(deftest g-rt-export-by-index
  (testing "(export \"one\" (func 0)) names the func at index 0 of the function index space (it read back as $0)"
    (doseq [w (both-readings "(module (import \"m\" \"f\" (func (param i32))) (func $one (result i32) (i32.const 1)) (export \"one\" (func 1)))")]
      (is (clojure.string/includes? w "(func $one") w)
      (is (not (clojure.string/includes? w "$1")) w)
      (is (not (clojure.string/includes? w "$0")) w))))

(let [r (deref *test-results*)]
  (println (str "phase-w4-roundtrip-test: "
                (aget r ":pass") " passed, "
                (aget r ":fail") " failed")))
