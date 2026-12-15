(ns vs.wasm.guest
  "W10 — VS-as-guest. User-facing macros that wrap the existing
   `vs.wasm.transpile/vs-to-wat` pipeline so a user can author exported
   functions in idiomatic VS DSL form and get back a callable WAT
   module string.

   The macros themselves are purely structural — they emit runtime
   calls to `register-export!` / `register-module!` which build a
   `(wasm/module …)` DSL form and run it through `vs-to-wat`. No body-form
   interpretation, no parallel WAT generator. Anything `vs-to-wat`
   handles end-to-end (let/if/loop/recur/call/comparisons/SIMD/etc.)
   works here automatically.

   Two-way is preserved: the same `(wasm/module …)` form would round-
   trip through `vs.wasm.parse/wat->vs` since both directions agree
   on the DSL surface.

   Surface:

     (wasm/defexport square [[:i32 x]] :i32 (wasm/* x x))

     (wasm/defmodule math
       [add [[:i32 a] [:i32 b]] :i32 (wasm/+ a b)]
       [sub [[:i32 a] [:i32 b]] :i32 (wasm/- a b)])

   Access the compiled artifacts:

     (export-wat 'square)   → \"(module (func (export \\\"square\\\") …))\"
     (export-wit 'square)   → \"package vs:square@0.1.0 …\"
     (module-wat 'math)     → … (module wrapping all three exports …)" {:vs/lang true}
  (:require [vs.wasm.transpile :as tp]
            [clojure.string    :as str]))

;; ---- Type mapping (WIT ↔ WAT) ----------------------------------------------
;; The user writes WIT-flavored types (:s32, :u32, :s64, :u64, :bool)
;; or the WAT-flavored aliases (:i32, :i64). vs-to-wat only understands
;; :i32/:i64/:f32/:f64; the WIT emitter wants the signed/unsigned
;; distinction. Two maps keep the conversions one-way each.

(def ^:private wit-type-map
  {:i32  "s32"  :s32  "s32"  :u32  "u32"
   :i64  "s64"  :s64  "s64"  :u64  "u64"
   :f32  "f32"  :f64  "f64"  :bool "bool"})

(def ^:private wat-type-map
  {:i32  :i32   :s32  :i32   :u32  :i32
   :i64  :i64   :s64  :i64   :u64  :i64
   :f32  :f32   :f64  :f64   :bool :i32})

(defn- wit-type [k]
  (or (get wit-type-map k)
      (throw (ex-info (str "vs.wasm.guest: unsupported wit type " k)
                      {:type k}))))

(defn- wat-type [k]
  (or (get wat-type-map k)
      (throw (ex-info (str "vs.wasm.guest: unsupported wasm type " k)
                      {:type k}))))

;; ---- DSL form construction -------------------------------------------------
;; (wasm/defn NAME {:return :i32} [a :- :i32 b :- :i32] body…) is the
;; shape `vs.wasm.transpile/parse-fn` expects. We produce that as
;; data, then `tp/vs-to-wat` does the real compile. WIT-flavored types
;; in user input are normalized to WAT-flavored before reaching vs-to-wat.
(defn- expand-params [params]
  (vec (mapcat (fn [p] [(second p) :- (wat-type (first p))]) params)))

(defn- defn-form [name params ret-type body]
  (apply list 'wasm/defn name {:return (wat-type ret-type)}
         (expand-params params)
         (list body)))

(defn- module-form [defns]
  (apply list 'wasm/module defns))

(defn- wit-string [pkg-name iface-name specs]
  (let [sig (fn [s]
              (let [ps (str/join ", "
                         (map (fn [p] (str (name (second p)) ": "
                                           (wit-type (first p))))
                              (:params s)))]
                (str "  " (name (:name s)) ": func(" ps ") -> "
                     (wit-type (:ret s)))))]
    (str "package " pkg-name "@0.1.0\n\n"
         "interface " iface-name " {\n"
         (str/join "\n" (map sig specs))
         "\n}\n")))

;; ---- Registries ------------------------------------------------------------
;; Each (wasm/defexport …) and (wasm/defmodule …) at namespace-load time
;; registers its WAT + WIT here. The user reads them via export-wat,
;; export-wit, module-wat, module-wit.
(def export-registry (atom {}))
(def module-registry (atom {}))

(defn register-export!
  "Build the (wasm/module (wasm/defn …)) form, run it through vs-to-wat,
   and register the resulting wat/wit pair under `name`."
  [name params ret-type body]
  (let [m-form (module-form [(defn-form name params ret-type body)])
        wat   (tp/vs-to-wat m-form)
        wit   (wit-string (str "vs:" name)
                          (str name)
                          [{:name name :params params :ret ret-type}])]
    (swap! export-registry assoc name {:wat wat :wit wit})
    name))

(defn register-module!
  "Build a (wasm/module (wasm/defn …) …) form with multiple exports,
   compile it once, and register the wat/wit under `mod-name`.

   `raw-specs` is a list (or vector) of [fname params ret body]
   vectors — that's the literal shape the (wasm/defmodule) macro
   passes through, since our macro-expander is template-substitution
   only and can't construct maps at expansion time."
  [mod-name raw-specs]
  (let [specs  (mapv (fn [s]
                       {:name   (nth s 0)
                        :params (nth s 1)
                        :ret    (nth s 2)
                        :body   (nth s 3)})
                     raw-specs)
        defns  (mapv (fn [s]
                       (defn-form (:name s) (:params s) (:ret s) (:body s)))
                     specs)
        m-form (module-form defns)
        wat    (tp/vs-to-wat m-form)
        wit    (wit-string (str "vs:" mod-name)
                           (str mod-name)
                           specs)]
    (swap! module-registry assoc mod-name {:wat wat :wit wit})
    mod-name))

;; ---- Accessors -------------------------------------------------------------
(defn export-wat [name] (:wat (get @export-registry name)))
(defn export-wit [name] (:wit (get @export-registry name)))
(defn module-wat [mod-name] (:wat (get @module-registry mod-name)))
(defn module-wit [mod-name] (:wit (get @module-registry mod-name)))

;; ---- The user-facing macros ------------------------------------------------
;; These are intentionally trivial: they package the user's source up
;; as data and hand it to the runtime registration fns. All the real
;; work — DSL form construction, vs-to-wat compilation, WIT emission —
;; lives in plain functions above so any new feature lands by editing
;; *those*, not a parallel macro path.
(defmacro defexport [name params ret-type body]
  `(register-export! '~name '~params ~ret-type '~body))

(defmacro defmodule [mod-name & specs]
  ;; `'~specs` quotes the entire rest-args list, preserving each
  ;; spec vector verbatim (including the body forms as data, not
  ;; eval-now expressions). register-module! then walks the list at
  ;; runtime. Macro stays purely structural — no expansion-time
  ;; computation, which is the only thing our template-substitution
  ;; macro engine supports.
  `(register-module! '~mod-name '~specs))
