(ns vs.wasm.module-macro
  "The `wasm/module` macro bridges parse.vs's terse output (bare
   symbols inside the module body) with vs-to-wat's canonical input
   (`wasm/`-prefixed symbols throughout).

   parse.vs (via strip-w-in-module, Level-4) emits forms like:

     (wasm/module
       (defn- f [x]
         (cond (zero? x) :continue
               :else (do (set! x (+ x 1)) ...))
         x))

   vs-to-wat expects:

     (wasm/module
       (wasm/defn- f [x]
         (wasm/cond (wasm/zero? x) :continue
                 :else (wasm/do (wasm/set! x (wasm/+ x 1)) ...))
         x))

   The `wasm/module` macro walks its body and prepends `wasm/` to every
   bare symbol whose name matches a known WAT op / DSL head. Symbols
   that already have a namespace (whether `wasm/`, `clojure.core/`, or
   any user ns) are left alone.

   After expansion, the vs-to-wat downstream path is unchanged — it
   still pattern-matches on `wasm/foo` symbols as before.

   Usage — read a wat->vs output, expand, transpile:

     (require '[vs.wasm.parse :as p]
              '[vs.wasm.transpile :as t]
              '[vs.wasm.module-macro :as m])
     (-> (p/wat->vs wat-source)
         m/expand-module           ; (wasm/module (defn- f …) …)
                                   ;   → (wasm/module (wasm/defn- f …) …)
         t/vs-to-wat)
   " {:vs/lang true})

;; ---------------------------------------------------------------------------
;; Known-head table
;; ---------------------------------------------------------------------------
;; Each bare symbol whose NAME appears here gets `wasm/` prepended at
;; expansion time. The list mirrors the DSL surface vs-to-wat consumes —
;; extend as new ops land in the surface.

(def ^:private w-op-names
  (set (map name
            '[module defn defn- defmacro param result local global
              memory data table elem export import type func

              ;; Control flow / sequencing
              do block loop if when cond case let recur return br br-if
              br-table set! local-tee clang-runtime nop

              ;; i32/i64/f32/f64 arithmetic & comparison
              + - * / mod rem
              = not= < <= > >=
              <u <=u >u >=u
              and or not bit-and bit-or bit-xor bit-not
              shl shr-s shr-u rotl rotr
              clz ctz popcnt
              zero? abs neg? pos?
              min max sqrt ceil floor trunc nearest copysign

              ;; Memory
              i32-load i32-load8-u i32-load8-s i32-load16-u i32-load16-s
              i64-load i64-load8-u i64-load8-s i64-load16-u i64-load16-s
                       i64-load32-u i64-load32-s
              f32-load f64-load
              i32-store i32-store8 i32-store16
              i64-store i64-store8 i64-store16 i64-store32
              f32-store f64-store
              memory.size memory.grow memory.copy memory.fill

              ;; Conversion
              i32-wrap-i64 i64-extend-i32-s i64-extend-i32-u
              f32-convert-i32-s f32-convert-i32-u
              f64-convert-i32-s f64-convert-i32-u
              i32-trunc-f32-s i32-trunc-f32-u i32-trunc-f64-s i32-trunc-f64-u
              i32-reinterpret-f32 f32-reinterpret-i32
              i64-reinterpret-f64 f64-reinterpret-i64])))

;; ---------------------------------------------------------------------------
;; Bare → prefixed walk
;; ---------------------------------------------------------------------------

(defn- walk-form
  "Generic seq/vector walker. Apply `f` to each scalar; recurse into
   sequentials."
  [f form]
  (cond
    (seq? form)    (apply list (map (fn [x] (walk-form f x)) form))
    (vector? form) (mapv (fn [x] (walk-form f x)) form)
    (map? form)    (into {} (map (fn [[k v]] [(walk-form f k) (walk-form f v)]) form))
    (set? form)    (set (map (fn [x] (walk-form f x)) form))
    :else          (f form)))

(defn- add-w-prefix [node]
  (if (and (symbol? node)
           (nil? (namespace node))
           (contains? w-op-names (name node)))
    (symbol "wasm" (name node))
    node))

(defn expand-module
  "Given a (wasm/module body…) form where `body` may use bare symbols for
   WAT ops, return an equivalent form with `wasm/` prefixes restored.
   The outer `wasm/module` head is preserved. Forms without that head are
   returned unchanged."
  [form]
  (if (and (seq? form)
           (= 'wasm/module (first form)))
    (apply list 'wasm/module
           (map (fn [x] (walk-form add-w-prefix x)) (rest form)))
    form))

;; ---------------------------------------------------------------------------
;; Authoring shortcut
;; ---------------------------------------------------------------------------
;; `(defmacro module ...)` lives here so users who `:require [vs.wasm.module-macro
;; :as w]` get a real `wasm/module` they can *author* with — bare symbols
;; inside expand to w-prefixed at read time. For programmatic use on a
;; data form (e.g., round-tripping a wat->vs result), call `expand-module`
;; directly — no eval path needed.

(defmacro module [& body]
  (let [expanded (map (fn [x] (walk-form add-w-prefix x)) body)]
    ;; Just return a plain (wasm/module expanded…) list — it is data
    ;; that vs-to-wat pattern-matches on, not an evaluable form.
    `(quote ~(apply list 'wasm/module expanded))))
