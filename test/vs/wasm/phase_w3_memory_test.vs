(ns phase-w3-memory-test
  "W3.a gate tests — linear memory + globals + loads/stores.

   Covers the slice of W3 landing first:
     wasm/memory / wasm/import :memory / wasm/global / wasm/global-get / wasm/global-set /
     wasm/iN-load(.width)(sign) / wasm/iN-store(.width) / wasm/fN-load / wasm/fN-store /
     wasm/memory-size / wasm/memory-grow / wasm/memory-copy / wasm/memory-fill.

   SIMD, atomics, and GC types land in follow-up commits."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.transpile :as tp]))

(defn wat [form] (tp/vs-to-wat form))

(defn contains-all? [s parts]
  (every? (fn [p] (clojure.string/includes? s p)) parts))

(defn- msg-of-thrown [f]
  (try (f) nil (catch :default e (ex-message e))))

;; ===========================================================================
;; Memory declarations + imports
;; ===========================================================================

(deftest g1-memory-decl-shared
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1 16 :shared)
                  (wasm/defn f {:return :i32} [] 0)))]
    (is (contains-all? w ["(memory $main 1 16 shared)"]))))

(deftest g1b-memory-decl-private
  (let [w (wat '(wasm/module m
                  (wasm/memory priv 4)
                  (wasm/defn f {:return :i32} [] 0)))]
    (is (contains-all? w ["(memory $priv 4)"]))
    (is (not (clojure.string/includes? w "shared")))))

(deftest g1c-import-memory
  ;; An imported memory is emitted without a synthesized alias: the DSL assumes a single default
  ;; memory, as the kernel `.wat` files do, so no `$env_memory` name appears. An alias is opt-in
  ;; (`:as <alias>`). The shared flag and the min / max page counts carry through unchanged.
  ;;
  ;; Measured on the compiled path: `(import "env" "memory" (memory 1 16 shared))`.
  (let [w (wat '(wasm/module m
                  (wasm/import env memory :memory 1 16 :shared)
                  (wasm/defn f {:return :i32} [] 0)))]
    (is (contains-all? w
          ["(import \"env\" \"memory\" (memory 1 16 shared))"]))))

;; ===========================================================================
;; Globals
;; ===========================================================================

(deftest g-globals-immutable
  (let [w (wat '(wasm/module m
                  (wasm/global magic :- :i32 42)
                  (wasm/defn f {:return :i32} [] (wasm/global-get magic))))]
    (is (contains-all? w
          ["(global $magic i32 (i32.const 42))"
           "(global.get $magic)"]))))

(deftest g-globals-mutable
  (let [w (wat '(wasm/module m
                  (wasm/memory m 1)
                  (wasm/global counter {:mut true} :- :i32 0)
                  (wasm/defn bump {:export true :return :i32} []
                    (wasm/do
                      (wasm/global-set counter (wasm/+ (wasm/global-get counter) 1))
                      (wasm/global-get counter)))))]
    (is (contains-all? w
          ["(global $counter (mut i32) (i32.const 0))"
           "(global.set $counter"
           "(global.get $counter)"]))))

(deftest g-global-set-immutable-rejects
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/global g :- :i32 1)
                      (wasm/defn f {:return :i32} []
                        (wasm/do (wasm/global-set g 2) 0))))))]
    (is (and m (clojure.string/includes? m "immutable"))
        (str "expected `immutable`, got " (pr-str m)))))

;; ===========================================================================
;; Loads and stores
;; ===========================================================================

(deftest g3-i32-load-store
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn store {:export true :return :i32}
                    [addr :- :i32 v :- :i32]
                    (wasm/do (wasm/i32-store addr v) v))
                  (wasm/defn load {:export true :return :i32}
                    [addr :- :i32]
                    (wasm/i32-load addr))))]
    (is (contains-all? w
          ["(i32.store (local.get $addr) (local.get $v))"
           "(i32.load (local.get $addr))"]))))

(deftest g3b-i32-load-offset-align
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :i32} [p :- :i32]
                    (wasm/i32-load p :offset 8 :align 4))))]
    (is (contains-all? w
          ["(i32.load offset=8 align=4 (local.get $p))"]))))

(deftest g4-i32-load8-signed
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :i32} [p :- :i32]
                    (wasm/i32-load8-s p))))]
    (is (contains-all? w ["(i32.load8_s (local.get $p))"]))))

(deftest g4b-i32-load8-unsigned
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :i32} [p :- :i32]
                    (wasm/i32-load8-u p))))]
    (is (contains-all? w ["(i32.load8_u (local.get $p))"]))))

(deftest g5-i64-f64-round-trip
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :i64} [p :- :i32 x :- :i64]
                    (wasm/do (wasm/i64-store p x) (wasm/i64-load p)))
                  (wasm/defn g {:return :f64} [p :- :i32 x :- :f64]
                    (wasm/do (wasm/f64-store p x) (wasm/f64-load p)))))]
    (is (contains-all? w
          ["(i64.store (local.get $p) (local.get $x))"
           "(i64.load (local.get $p))"
           "(f64.store (local.get $p) (local.get $x))"
           "(f64.load (local.get $p))"]))))

;; ===========================================================================
;; Bulk memory
;; ===========================================================================

(deftest g6-memory-copy-fill
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn cp {:return :i32} [d :- :i32 s :- :i32 n :- :i32]
                    (wasm/do (wasm/memory-copy d s n) 0))
                  (wasm/defn fl {:return :i32} [d :- :i32 b :- :i32 n :- :i32]
                    (wasm/do (wasm/memory-fill d b n) 0))))]
    (is (contains-all? w
          ["(memory.copy (local.get $d) (local.get $s) (local.get $n))"
           "(memory.fill (local.get $d) (local.get $b) (local.get $n))"]))))

(deftest g7-memory-size-grow
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn sz {:export true :return :i32} [] (wasm/memory-size))
                  (wasm/defn gr {:export true :return :i32} [d :- :i32] (wasm/memory-grow d))))]
    (is (contains-all? w
          ["(memory.size)"
           "(memory.grow (local.get $d))"]))))

;; ===========================================================================
;; W3.b — Atomics
;; ===========================================================================

(deftest g13-atomic-load-store
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1 1 :shared)
                  (wasm/defn ld {:return :i32} [p :- :i32]
                    (wasm/atomic-load :i32 p))
                  (wasm/defn st {:return :i32} [p :- :i32 v :- :i32]
                    (wasm/do (wasm/atomic-store :i32 p v) v))))]
    (is (contains-all? w
          ["(i32.atomic.load (local.get $p))"
           "(i32.atomic.store (local.get $p) (local.get $v))"]))))

(deftest g14-atomic-rmw-cas
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1 1 :shared)
                  (wasm/defn cas {:return :i32} [p :- :i32 e :- :i32 d :- :i32]
                    (wasm/atomic-rmw-cas :i32 p e d))))]
    (is (contains-all? w
          ["(i32.atomic.rmw.cmpxchg (local.get $p) (local.get $e) (local.get $d))"]))))

(deftest g14b-atomic-rmw-add-sub
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1 1 :shared)
                  (wasm/defn a {:return :i32} [p :- :i32] (wasm/atomic-rmw-add :i32 p 1))
                  (wasm/defn s {:return :i32} [p :- :i32] (wasm/atomic-rmw-sub :i32 p 1))))]
    (is (contains-all? w
          ["(i32.atomic.rmw.add (local.get $p) (i32.const 1))"
           "(i32.atomic.rmw.sub (local.get $p) (i32.const 1))"]))))

(deftest g15-atomic-wait-notify
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1 1 :shared)
                  (wasm/defn wt {:return :i32} [p :- :i32 e :- :i32 t :- :i64]
                    (wasm/atomic-wait :i32 p e t))
                  (wasm/defn nf {:return :i32} [p :- :i32 c :- :i32]
                    (wasm/atomic-notify p c))))]
    (is (contains-all? w
          ["(memory.atomic.wait32 (local.get $p) (local.get $e) (local.get $t))"
           "(memory.atomic.notify (local.get $p) (local.get $c))"]))))

(deftest g16-atomic-fence
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1 1 :shared)
                  (wasm/defn fence {:return :i32} []
                    (wasm/do (wasm/atomic-fence) 0))))]
    (is (contains-all? w ["(atomic.fence)"]))))

(deftest g-atomic-type-validation
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/memory main 1 1 :shared)
                      (wasm/defn f {:return :i32} [p :- :i32]
                        (wasm/atomic-load :f32 p))))) )]
    (is (and m (clojure.string/includes? m ":i32 or :i64"))
        (str "expected `:i32 or :i64`, got " (pr-str m)))))

(let [r (deref *test-results*)]
  (println (str "phase-w3-memory-test: "
                (aget r ":pass") " passed, "
                (aget r ":fail") " failed")))
