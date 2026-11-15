;; The wasm-interop phases W5 (:require-wasm), W7 (:require-wit) and W8 (deflayout), on the wasm leg, end to end,
;; against the hand-written fixtures in vs/test/vs/wasm/vectors/ (docs/vs-wasm-interop/phase-w5/w7/w8; the state of
;; each phase and its follow-ups: docs/vs-wasm-interop/revive-2026-10-04.md).
;;
;; This file's own ns form requires counter.wasm (:require-wasm, its three functions bound) and math.wasm through
;; math.wit (:require-wit). The compiler reads both modules at compile time, checks the :bind entries against
;; counter.wasm's types, and analyzes one binding per export into the module's namespace (`fixture.counter/wasm$inc`
;; …); THE LINK merges both modules into this program — their functions, globals, data and memories — so the calls
;; below are calls into the fixtures themselves:
;;   * W5: (ctr/inc 5), (.inc ctr 5), (w/call ctr/inc 5), (ctr/reset), (ctr/count), the exported global (ctr/state),
;;     counter.wasm's memory through its accessors, a binding taken as a value;
;;   * W7: (m/add 3 4), (m/scale 2.5 4.0), the option<s32> answer (nil for none), the result<s32, s32> answer (its
;;     err payload thrown as the ex-info {:tag :err :payload -1});
;;   * W8: (w/deflayout CounterState …) over counter.wasm's memory — the layout, its readers and writers — and the
;;     layout options;
;;   * the compile errors, raised by the compiler's own functions called from here (each a program exception that
;;     carries the message the compile verb prints in its X row): a clause without :from or :wit, a :bind entry naming
;;     no export, a wrong signature, a non-scalar type, a module that imports, an unbound name, a malformed .wit, a
;;     WIT function the module does not export, overlapping layout fields, a :size the fields do not fill.
;; `vs run`, `vs test` and `vs compile` each compile and link the program, so a foreign call runs under all three.
;; `wasm` here is vs.toolchain.wasm (the toolchain's module reader); the interop forms are spelled through vs.wasm's
;; alias `w`. Calls stay at seven arguments or fewer.
(ns wasm-interop-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.macros :as mc]
            [vs.toolchain.wasm :as wasm]
            [vs.wasm :as w])
  (:require-wasm [fixture.counter :as ctr
                  :from "wasm/vectors/counter.wasm"
                  :bind {ctr.inc [i32 -> i32] ctr.reset [-> none] ctr.count [-> i32]}])
  (:require-wit [fixture.math :as m
                 :from "wasm/vectors/math.wasm"
                 :wit "wasm/vectors/math.wit"]))

;; ---------------------------------------------------------------------------
;; helpers
;; ---------------------------------------------------------------------------

(defn- read1 [s]                        ;; the first reader form of s, as the compiler reads it
  (jw/ir-nth (an/form-vec (rd/read-string-all s nil)) 0))

(defn- text [x] (an/vs-form-to-string x))   ;; a reader form as source text (the compiler's own printer)

(defn- err-msg [f]                      ;; the message of the compile error f raises, or "no error"
  (try (f) "no error" (catch :default e (ex-message e))))

(defn- acc->vec [a]                     ;; a compiler accumulator as a vector
  (mapv (fn [i] (nth a i)) (range (an/accumulator-count a))))

;; The fixtures' directory as THIS RUNNING PROGRAM opens it: a program's relative path resolves against the working
;; directory alone (TEST CONTRACT: the run preopens it as `/`), and the suite runs from vs/ (its own tree) or from
;; the repository that nests it, so the directory is probed once. The ns form above names its two modules relative
;; to this file instead: a :require-wasm / :require-wit module is read at compile time, and merged by THE LINK, from
;; the requiring file's own directory before the working directory (vs-wasm-leg foreign_dirs; host_interop_g4_test
;; and host_interop_g11_test name theirs the same way), so the compile reads them from either directory.
(defn- probe-vectors-dir []
  (try (do (slurp "test/vs/wasm/vectors/counter.wasm") "test/vs/wasm/vectors/")
       (catch Exception e "vs/test/vs/wasm/vectors/")))
(def vectors-dir (probe-vectors-dir))

(defn- slurp-vector [f] (slurp (str vectors-dir f)))   ;; a fixture's bytes

(defn- signature                        ;; function f's type -> [[param valtype …] [result valtype …]] (0x7f i32, 0x7c f64)
  [m f]
  (let [s (:bytes m)
        t0 (first (wasm/type-range m (wasm/func-type m f)))   ;; the 0x60 byte
        np (wasm/uleb s (+ t0 1))
        r0 (+ t0 2 np)]
    [(mapv (fn [k] (.charCodeAt s (+ t0 2 k))) (range np))
     (mapv (fn [k] (.charCodeAt s (+ r0 1 k))) (range (wasm/uleb s r0)))]))

(defn- export-sigs                      ;; {name signature} over a module's function exports
  [m]
  (loop [i 0 out {}]
    (if (< i (:nexports m))
      (recur (+ i 1) (if (= 0 (wasm/export-kind m i))
                       (assoc out (wasm/export-name m i) (signature m (wasm/export-index m i)))
                       out))
      out)))

;; the form constructors the Node-era synthesizer arms take as arguments: the macro expander's own
(def mks [mc/-make-list mc/-make-vector mc/-sym])

;; the clauses parsed from strings below name the modules as the running program opens them (vectors-dir)
(def counter-wasm (str vectors-dir "counter.wasm"))
(def math-wasm (str vectors-dir "math.wasm"))
(def math-wit (str vectors-dir "math.wit"))
(def imports-wasm (str vectors-dir "imports.wasm"))
(def counter-ref (str "wasm:" counter-wasm))   ;; the foreign names' namespace part: the clause's :from
(def math-ref (str "wasm:" math-wasm))

;; phase-w5-require-wasm.md's G1 clause, with the three bindings the doc names
(def w5-ns-src
  (str "(ns user.app (:require-wasm [fixture.counter :as ctr :from \"" counter-wasm "\" :bind {ctr.inc [i32 -> i32] ctr.reset [-> none] ctr.count [-> i32]}]))"))

(def w7-ns-src
  (str "(ns user.app (:require-wit [fixture.math :as m :from \"" math-wasm "\" :wit \"" math-wit "\" :interface \"arith\"]))"))

(defn- wasm-mod                         ;; the :require-wasm module record of a counter clause with this :bind
  [bind]
  (sc/nsmod-at (sc/nsc-wasm-modules (sc/parse-ns-form (read1 (str "(ns u (:require-wasm [fixture.counter :as ctr :from \"" counter-wasm "\" :bind " bind "]))")))) 0))

;; ===========================================================================
;; W5 — :require-wasm
;; ===========================================================================

(deftest w5-require-wasm-clause-records-the-module
  (let [ctx (sc/parse-ns-form (read1 w5-ns-src))
        mods (sc/nsc-wasm-modules ctx)
        wm (sc/nsmod-at mods 0)]
    (testing "one wasm module, no wit module"
      (is (= 1 (sc/nsmod-count mods)))
      (is (= 1 (an/wasm-mod-count ctx)))
      (is (= 0 (an/wit-mod-count ctx))))
    (testing "the module's ns, alias and :from, its :bind kept and no :memory"
      (is (= "fixture.counter" (sc/nsmod-ns wm)))
      (is (= "ctr" (sc/nsmod-alias wm)))
      (is (= counter-wasm (sc/nsmod-from wm)))
      (is (some? (sc/nsmod-bind wm)))
      (is (nil? (sc/nsmod-memory wm))))
    (testing "the alias names the MODULE's namespace, where its bindings are defined"
      (is (= "user.app" (sc/nsc-name ctx)))
      (is (= "fixture.counter" (sc/nsc-resolve-alias ctx "ctr"))))))

(deftest w5-bind-signatures
  (testing "a signature's arity is the count before `->`"
    (is (= 1 (an/vs-bind-sig-arity (read1 "[i32 -> i32]"))))
    (is (= 0 (an/vs-bind-sig-arity (read1 "[-> none]"))))
    (is (= 2 (an/vs-bind-sig-arity (read1 "[i32 i32 -> i32]")))))
  (testing "the declared types: params before `->`, results after (none: no result)"
    (let [d (an/vs-bind-sig-types (read1 "[i32 f64 -> i64]"))]
      (is (= ["i32" "f64"] (acc->vec (nth d 0))))
      (is (= ["i64"] (acc->vec (nth d 1)))))
    (is (= 0 (an/accumulator-count (nth (an/vs-bind-sig-types (read1 "[-> none]")) 1)))))
  (testing "the :bind map reads back as one entry per binding, in source order"
    (let [ents (an/vs-bind-map-entries (read1 "{ctr.inc [i32 -> i32] ctr.reset [-> none] ctr.count [-> i32]}"))]
      (is (= 3 (an/accumulator-count ents)))
      (is (= "ctr.inc" (reader-symbol-name (an/bind-entry-key (nth ents 0)))))
      (is (= "ctr.reset" (reader-symbol-name (an/bind-entry-key (nth ents 1)))))
      (is (= "ctr.count" (reader-symbol-name (an/bind-entry-key (nth ents 2)))))
      (is (= "[i32 -> i32]" (text (an/bind-entry-sig (nth ents 0))))))))

;; the module's facts, read by the compiler's own reader of its bytes
(deftest w5-the-compiler-reads-the-module
  (let [s (slurp-vector "counter.wasm")
        types (an/wm-types s)
        ftypes (an/wm-ftypes s)
        exports (an/wm-exports s)
        sig (fn [nm] (let [x (an/wm-sig types ftypes exports nm)] (if (nil? x) nil [(acc->vec (nth x 0)) (acc->vec (nth x 1))])))]
    (testing "its exports: three functions, its memory, the struct's address (a global)"
      (is (= 5 (an/accumulator-count exports)))
      (is (= ["inc" "reset" "count"] (acc->vec (an/wm-export-names exports 0))))
      (is (= ["memory"] (acc->vec (an/wm-export-names exports 2))))
      (is (= ["state"] (acc->vec (an/wm-export-names exports 3)))))
    (testing "each function's type, as :bind declares it"
      (is (= [["i32"] ["i32"]] (sig "inc")))
      (is (= [[] []] (sig "reset")))
      (is (= [[] ["i32"]] (sig "count")))
      (is (nil? (sig "nope"))))
    (testing "the toolchain's reader agrees (vs.toolchain.wasm)"
      (let [sigs (export-sigs (wasm/parse s))]
        (is (= [[0x7f] [0x7f]] (get sigs "inc")))
        (is (= [[] [0x7f]] (get sigs "count")))))
    (testing "a module THE LINK can merge; one it cannot"
      (is (nil? (an/wm-refusal s)))
      (is (nil? (an/wm-refusal (slurp-vector "math.wasm"))))
      (is (= "it has imports (a module that expects host functions, globals or memory cannot be merged)"
             (an/wm-refusal (slurp-vector "imports.wasm"))))
      (is (= "not a wasm module (no \\0asm header)" (an/wm-refusal "not a module at all"))))))

(deftest w5-binding-synthesis
  (testing "one binding per :bind entry: wasm$<export>, calling the export by its foreign name"
    (let [fb (an/vs-wasm-module-forms (wasm-mod "{ctr.inc [i32 -> i32] ctr.reset [-> none] ctr.count [-> i32]}"))
          forms (nth fb 0)]
      (is (= 4 (an/accumulator-count forms)))  ;; the three bindings, then the exported global's getter
      (is (= (str "(defn wasm$inc [a0] (" counter-ref "/inc a0))") (text (nth forms 0))))
      (is (= (str "(defn wasm$reset [] (" counter-ref "/reset))") (text (nth forms 1))))
      (is (= (str "(defn wasm$count [] (" counter-ref "/count))") (text (nth forms 2))))
      (is (= (str "(defn wasm$state [] (" counter-ref "/state))") (text (nth forms 3))))
      (testing "the bound names, and the memory marker (the module exports its memory)"
        (is (= "|inc|reset|count|@mem|state|" (nth fb 1))))))
  (testing "without :bind, every function export"
    (let [wm (sc/nsmod-at (sc/nsc-wasm-modules (sc/parse-ns-form (read1 (str "(ns u (:require-wasm [fixture.counter :as ctr :from \"" counter-wasm "\"]))")))) 0)]
      (is (= "|inc|reset|count|@mem|state|" (nth (an/vs-wasm-module-forms wm) 1)))))
  (testing "the Node-era entry, driven directly, emits the same bindings and registers each as a def"
    (let [ctx (sc/parse-ns-form (read1 w5-ns-src))
          syns (an/vs-synthesize-wasm-bindings mc/-make-list mc/-make-vector mc/-sym ctx)]
      (is (= 3 (an/accumulator-count syns)))
      (is (= (str "(defn wasm$inc [a0] (" counter-ref "/inc a0))") (text (nth syns 0))))
      (is (sc/nsc-defs-has? ctx "wasm$inc"))
      (is (not (sc/nsc-defs-has? ctx "inc")))))   ;; no bare `inc` beside clojure.core's
  (testing "an entry of another alias, or with no alias at all, synthesizes nothing there"
    (let [ctx (sc/parse-ns-form (read1 "(ns u (:require-wasm [fixture.counter :as ctr :from \"c.wasm\" :bind {ctr.inc [i32 -> i32] other.inc [i32 -> i32] bare [-> i32]}]))"))]
      (is (= 1 (an/accumulator-count (an/vs-synthesize-wasm-bindings mc/-make-list mc/-make-vector mc/-sym ctx)))))))

(deftest w5-calls-into-the-module
  (testing "the bound functions, by their alias"
    (ctr/reset)
    (is (= 5 (ctr/inc 5)))
    (is (= 7 (ctr/inc 2)))
    (is (= 7 (ctr/count)))
    (is (nil? (ctr/reset)))
    (is (= 0 (ctr/count))))
  (testing "the dot form and w/call: the same call"
    (is (= 5 (.inc ctr 5)))
    (is (= 6 (w/call ctr/inc 1)))
    (is (= 6 (ctr/count))))
  (testing "a binding is a value"
    (ctr/reset)
    (is (= [1 2 3] (mapv ctr/inc [1 1 1]))))
  (testing "clojure.core's inc and count stay clojure.core's beside ctr/inc and ctr/count (follow-up 7)"
    (is (= 2 (inc 1)))
    (is (= 3 (count [1 2 3]))))
  (testing "the exported global, and the module's memory through its accessors"
    (is (= 16 (ctr/state)))
    (is (= 1381256771 (ctr/mem-read-i32 (ctr/state))))   ;; "CNTR"
    (is (= 67 (ctr/mem-read-u8 (ctr/state))))            ;; "C"
    (is (= 3 (ctr/mem-read-i32 (+ (ctr/state) 4))))      ;; count, as inc stored it
    (is (= 1.0 (ctr/mem-read-f64 (+ (ctr/state) 8))))    ;; the last n
    (is (= 1 (ctr/mem-size))))
  (testing "an accessor writes the module's memory"
    (ctr/mem-write-i32! 512 -5)
    (is (= -5 (ctr/mem-read-i32 512)))
    (is (= 251 (ctr/mem-read-u8 512)))))

(deftest w5-compile-errors
  (testing "a clause without :from"
    (is (= ":require-wasm fixture.counter — missing :from \"path.wasm\""
           (err-msg #(sc/parse-ns-form (read1 "(ns u (:require-wasm [fixture.counter :as ctr]))"))))))
  (testing ":bind checked against the module's bytes"
    (is (= (str ":require-wasm fixture.counter — :bind ctr.nope: " counter-wasm " has no function export \"nope\" (its functions: inc reset count)")
           (err-msg #(an/vs-wasm-module-forms (wasm-mod "{ctr.nope [i32 -> i32]}")))))
    (is (= ":require-wasm fixture.counter — :bind ctr.inc declares [i32 i32 -> i32]; the module's inc is [i32 -> i32]"
           (err-msg #(an/vs-wasm-module-forms (wasm-mod "{ctr.inc [i32 i32 -> i32]}")))))
    (is (= ":require-wasm fixture.counter — :bind ctr.count declares [-> f64]; the module's count is [-> i32]"
           (err-msg #(an/vs-wasm-module-forms (wasm-mod "{ctr.count [-> f64]}")))))
    (is (= ":require-wasm fixture.counter — :bind ctr.inc: type ptr is not a scalar (i32 i64 f32 f64); pointers, strings and byte arrays need W6's shared-memory marshaling"
           (err-msg #(an/vs-wasm-module-forms (wasm-mod "{ctr.inc [ptr -> i32]}")))))
    (is (= ":require-wasm fixture.counter — :bind other.inc: the key names alias other, this module's alias is ctr"
           (err-msg #(an/vs-wasm-module-forms (wasm-mod "{other.inc [i32 -> i32]}"))))))
  (testing "a module that cannot be merged, or read"
    (is (= (str ":require-wasm fixture.imports — " imports-wasm ": it has imports (a module that expects host functions, globals or memory cannot be merged)")
           (err-msg #(an/vs-wasm-module-forms (sc/nsmod-at (sc/nsc-wasm-modules (sc/parse-ns-form (read1 (str "(ns u (:require-wasm [fixture.imports :as im :from \"" imports-wasm "\"]))")))) 0)))))
    (is (= ":require-wasm fixture.counter — cannot read \"no/such/module.wasm\" (looked from the source's directory and the working directory)"
           (err-msg #(an/vs-wasm-module-forms (sc/nsmod-at (sc/nsc-wasm-modules (sc/parse-ns-form (read1 "(ns u (:require-wasm [fixture.counter :as ctr :from \"no/such/module.wasm\"]))"))) 0))))))
  (testing "a name the ns form binds nothing for"
    (let [wm (wasm-mod "{ctr.inc [i32 -> i32]}")]
      (sc/nsmod-set-bound! wm (nth (an/vs-wasm-module-forms wm) 1))
      (is (= (str "Unable to resolve symbol: fixture.counter/count — the ns form binds no count from " counter-wasm " (bound: inc @mem state)")
             (err-msg #(an/vs-foreign-ref wm "count")))))))

;; ===========================================================================
;; W7 — :require-wit
;; ===========================================================================

(deftest w7-require-wit-clause-records-the-module
  (let [ctx (sc/parse-ns-form (read1 w7-ns-src))
        wm (sc/nsmod-at (sc/nsc-wit-modules ctx) 0)]
    (testing "one wit module, no wasm module"
      (is (= 1 (an/wit-mod-count ctx)))
      (is (= 0 (an/wasm-mod-count ctx))))
    (testing "its ns, alias, :from, :wit and :interface; no :world"
      (is (= "fixture.math" (sc/nsmod-ns wm)))
      (is (= "m" (sc/nsmod-alias wm)))
      (is (= math-wasm (sc/nsmod-from wm)))
      (is (= math-wit (sc/nsmod-wit wm)))
      (is (= "arith" (sc/nsmod-interface wm)))
      (is (nil? (sc/nsmod-world wm))))
    (testing "the alias names the module's namespace"
      (is (= "fixture.math" (sc/nsc-resolve-alias ctx "m"))))))

(deftest w7-wit-parser-reads-the-fixture
  (let [ast (an/vs-wit-parse (slurp-vector "math.wit") "math.wit")
        ifaces (an/wit-interfaces ast)
        iface (nth ifaces 0)
        fns (an/wit-functions iface)]
    (testing "the package and its one interface"
      (is (= "ast" (an/wit-kind ast)))
      (is (= "vs:math@0.1.0" (an/wit-package ast)))
      (is (= 1 (an/accumulator-count ifaces)))
      (is (= "arith" (an/wit-name iface)))
      (is (= 0 (an/accumulator-count (an/wit-types iface)))))
    (testing "four functions, in source order"
      (is (= 4 (an/accumulator-count fns)))
      (is (= "add" (an/wit-name (nth fns 0))))
      (is (= "scale" (an/wit-name (nth fns 1))))
      (is (= "positive" (an/wit-name (nth fns 2))))
      (is (= "safe-div" (an/wit-name (nth fns 3)))))
    (testing "add: func(a: s32, b: s32) -> s32"
      (let [f (nth fns 0)
            ps (an/wit-params f)]
        (is (= 2 (an/accumulator-count ps)))
        (is (= "a" (an/wit-name (nth ps 0))))
        (is (= "prim" (an/wit-kind (an/wit-type (nth ps 0)))))
        (is (= "s32" (an/wit-name (an/wit-type (nth ps 1)))))
        (is (= "s32" (an/wit-name (an/wit-result f))))))
    (testing "scale: func(x: f64, k: f64) -> f64"
      (let [f (nth fns 1)]
        (is (= "f64" (an/wit-name (an/wit-type (nth (an/wit-params f) 0)))))
        (is (= "k" (an/wit-name (nth (an/wit-params f) 1))))
        (is (= "f64" (an/wit-name (an/wit-result f))))))
    (testing "positive: func(x: s32) -> option<s32>"
      (let [r (an/wit-result (nth fns 2))]
        (is (= "option" (an/wit-kind r)))
        (is (= "s32" (an/wit-name (an/wit-inner r))))))
    (testing "safe-div: func(a: s32, b: s32) -> result<s32, s32>"
      (let [r (an/wit-result (nth fns 3))]
        (is (= "result" (an/wit-kind r)))
        (is (= "s32" (an/wit-name (an/wit-ok r))))
        (is (= "s32" (an/wit-name (an/wit-error-node r))))))
    (testing ":interface picks the interface by name"
      (let [wm (sc/nsmod-at (sc/nsc-wit-modules (sc/parse-ns-form (read1 w7-ns-src))) 0)]
        (is (= "arith" (an/wit-name (an/vs-pick-interface ast wm))))))))

(deftest w7-signature-shapes
  (let [ast (an/vs-wit-parse (slurp-vector "math.wit") "math.wit")
        iface (nth (an/wit-interfaces ast) 0)
        fns (an/wit-functions iface)
        shape (fn [i] (an/vs-classify-wit-sig (nth fns i) iface))]
    (testing "scalars in, scalar out: primitive-only"
      (is (= "primitive-only" (an/wit-kind (shape 0))))
      (is (= "primitive-only" (an/wit-kind (shape 1)))))
    (testing "an option<s32> answer: option-prim, inner s32"
      (is (= "option-prim" (an/wit-kind (shape 2))))
      (is (= "s32" (an/wit-inner-type (shape 2)))))
    (testing "a result<s32, s32> answer: result-prim, ok s32, err s32"
      (is (= "result-prim" (an/wit-kind (shape 3))))
      (is (= "s32" (an/wit-ok-type (shape 3))))
      (is (= "s32" (an/wit-error-type (shape 3)))))))

;; The Node-era arms' own output (vs-synth-dispatch), which the wasm leg's driver path lowers (below).
(deftest w7-binding-synthesis
  (let [ast (an/vs-wit-parse (slurp-vector "math.wit") "math.wit")
        iface (nth (an/wit-interfaces ast) 0)
        fns (an/wit-functions iface)
        wm (sc/nsmod-at (sc/nsc-wit-modules (sc/parse-ns-form (read1 w7-ns-src))) 0)
        ig (mc/-make-list (an/accumulator-3 (mc/-sym "wasm-get-instance") (sc/nsmod-ns wm) (sc/nsmod-from wm)))
        synth (fn [i] (let [f (nth fns i)]
                        (an/vs-synth-dispatch mks nil f ig (an/vs-classify-wit-sig f iface) wm)))]
    (testing "primitive-only: a wasm-call of the export with the args unboxed"
      (is (= (str "(defn add [a0 a1] (wasm-call (wasm-get-instance \"fixture.math\" \"" math-wasm "\") \"add\" a0 a1))")
             (text (synth 0)))))
    (testing "option-prim: an out-pointer at 1024, the discriminant at +0 (0 -> nil), the s32 payload at +8"
      (is (= (str "(defn positive [a0] (let [_inst (wasm-get-instance \"fixture.math\" \"" math-wasm "\")"
                  " _mem (wasm-memory-of _inst) _outPtr 1024 _ (wasm-call _inst \"positive\" a0 _outPtr)"
                  " _disc (wasm-memory-read-s32 _mem _outPtr)] (if (= _disc 0) nil (wasm-memory-read-s32 _mem (+ _outPtr 8)))))")
             (text (synth 2)))))
    (testing "result-prim: the err payload in an ex-info map (reader-map)"
      (is (= (str "(defn safe-div [a0 a1] (let [_inst (wasm-get-instance \"fixture.math\" \"" math-wasm "\")"
                  " _mem (wasm-memory-of _inst) _outPtr 1024 _ (wasm-call _inst \"safe-div\" a0 a1 _outPtr)"
                  " _disc (wasm-memory-read-s32 _mem _outPtr)] (if (= _disc 1) (wasm-memory-read-s32 _mem (+ _outPtr 8))"
                  " (throw (ex-info \"wit error\" {:tag :err :payload (wasm-memory-read-s32 _mem (+ _outPtr 8))})))))")
             (text (synth 3)))))))

(deftest w7-the-bindings-on-the-wasm-leg
  (let [fb (an/vs-wit-module-forms (sc/nsmod-at (sc/nsc-wit-modules (sc/parse-ns-form (read1 w7-ns-src))) 0))
        forms (nth fb 0)
        has? (fn [x sub] (clojure.string/includes? (text x) sub))]
    (testing "the module's ops first: its memory through THE LINK's accessors, no allocator (math.wasm exports none)"
      (is (= 5 (an/accumulator-count forms)))
      (is (has? (nth forms 0) "(def wasm$$ops (vs.wasm.cabi/make-ops"))
      (is (has? (nth forms 0) (str "(fn [p] (" math-ref "/@2d p))")))
      (is (has? (nth forms 0) ":realloc nil")))
    (testing "every WIT function through the Canonical ABI: its type as data, the export at its core arity"
      (is (has? (nth forms 1) "(defn wasm$add [a0 a1] (vs.wasm.cabi/call-export wasm$$ops (quote {"))
      (is (has? (nth forms 1) ":params [:s32 :s32]"))
      (is (has? (nth forms 1) (str "(fn [x0 x1] (" math-ref "/add x0 x1)) nil [a0 a1])")))
      (is (has? (nth forms 3) ":result [:option :s32]"))
      (is (has? (nth forms 3) (str "(fn [x0] (" math-ref "/positive x0))")))
      (is (has? (nth forms 4) ":result [:result :s32 :s32]")))
    (testing "the bound names and the memory marker"
      (is (= "|add|scale|positive|safe-div|@mem|" (nth fb 1))))))

(deftest w7-calls-into-the-module
  (testing "scalars"
    (is (= 7 (m/add 3 4)))
    (is (= -1 (m/add 3 -4)))
    (is (= 10.0 (m/scale 2.5 4.0))))
  (testing "option<s32>: the payload, or nil"
    (is (= 9 (m/positive 9)))
    (is (nil? (m/positive -3))))
  (testing "result<s32, s32>: the ok payload, or the err thrown as ex-info"
    (is (= 3 (m/safe-div 7 2)))
    (is (= {:tag :err :payload -1} (try (m/safe-div 7 0) (catch :default e (ex-data e)))))
    (is (= "safe-div: err" (err-msg #(m/safe-div 7 0))))))

;; The core functions the bindings call, as math.wasm exports them.
(deftest w7-the-module-exports-match-the-bindings
  (let [sigs (export-sigs (wasm/parse (slurp-vector "math.wasm")))]
    (testing "one core export per WIT function, under its WIT name"
      (is (= #{"add" "scale" "positive" "safe-div"} (set (keys sigs)))))
    (testing "scalars: add (i32 i32) -> i32, scale (f64 f64) -> f64"
      (is (= [[0x7f 0x7f] [0x7f]] (get sigs "add")))
      (is (= [[0x7c 0x7c] [0x7c]] (get sigs "scale"))))
    (testing "option / result answer the Canonical ABI's way: one i32, the pointer to the return area"
      (is (= [[0x7f] [0x7f]] (get sigs "positive")))
      (is (= [[0x7f 0x7f] [0x7f]] (get sigs "safe-div"))))))

(deftest w7-compile-errors
  (testing "a clause without :wit"
    (is (= ":require-wit fixture.math — missing :wit \"path.wit\""
           (err-msg #(sc/parse-ns-form (read1 (str "(ns u (:require-wit [fixture.math :as m :from \"" math-wasm "\"]))")))))))
  (testing "a malformed .wit"
    (is (= "WIT parse error at bad.wit:1:14: expected punct \"}\", got eof \"\""
           (err-msg #(an/vs-wit-parse "interface x {" "bad.wit")))))
  (testing "a WIT function the module does not export"
    (let [iface (nth (an/wit-interfaces (an/vs-wit-parse "interface arith { add: func(a: s32, b: s32) -> s32; mul: func(a: s32, b: s32) -> s32; }" "arith.wit")) 0)]
      (is (= (str ":require-wit fixture.math — " math-wasm " has no function export \"mul\" for the WIT function mul (its functions: add scale positive safe-div)")
             (err-msg #(an/vs-wit-check-exports iface (an/wm-exports (slurp-vector "math.wasm")) "fixture.math" math-wasm)))))))

;; ===========================================================================
;; W8 — deflayout
;; ===========================================================================

;; counter.wat's `struct counter_state` at its exported address, in its own memory
(w/deflayout CounterState [[:magic :u32] [:count :s32] [:last :f64]] {:memory ctr})

(deftest w8-deflayout-over-the-counter
  (testing "the layout: natural alignment, 16 bytes"
    (is (= 16 CounterState-size))
    (is (= [:magic :count :last] (mapv :name CounterState-fields)))
    (is (= [0 4 8] (mapv :offset CounterState-fields)))
    (is (= [:u32 :s32 :f64] (mapv :type CounterState-fields))))
  (testing "the readers, over the live module's memory"
    (ctr/reset)
    (ctr/inc 5)
    (ctr/inc 2)
    (is (= {:magic 1381256771 :count 7 :last 2.0} (CounterState-read (ctr/state))))
    (is (= 7 (w/read-field (ctr/state) CounterState :count)))
    (is (= 2.0 (:last (w/read (ctr/state) CounterState)))))
  (testing "the writer: only the keys given"
    (w/write (ctr/state) CounterState {:count 40 :last 1.5})
    (is (= {:magic 1381256771 :count 40 :last 1.5} (CounterState-read (ctr/state))))
    (ctr/inc 1)                                     ;; inc stores the count it keeps (8), and n
    (is (= 8 (CounterState-read-field (ctr/state) :count)))
    (is (= 1.0 (CounterState-read-field (ctr/state) :last))))
  (testing "a field the layout does not have"
    (is (= "CounterState: no field :nope" (err-msg #(CounterState-read-field (ctr/state) :nope))))))

(deftest w8-layout-options
  (let [ctx (sc/nsc-new "u")
        size-of (fn [src] (text (nth (an/vs-deflayout-form (read1 src) ctx) 1)))]   ;; its (def <Name>-size n)
    (testing "C alignment: a u32 after a u8 lands at 4"
      (is (= "(def P-size 8)" (size-of "(w/deflayout P [[:a :u8] [:b :u32]])"))))
    (testing ":packed: no padding"
      (is (= "(def P-size 5)" (size-of "(w/deflayout P [[:a :u8] [:b :u32]] {:packed true})"))))
    (testing "a layout :align rounds the size up (and :size checks it); the flat field spelling"
      (is (= "(def P-size 16)" (size-of "(w/deflayout P [:a :u32 :b :u32] {:align 16 :size 16})"))))
    (testing "a field :offset is absolute"
      (is (= "(def P-size 12)" (size-of "(w/deflayout P [[:a :u32] [:b :u32 :offset 8]])")))))
  (testing "no :memory: the program's own memory, its accessors' path \"\" (wasm:/@<op>, THE LINK's memidx 0)"
    ;; revive-2026-10-04.md Still open 5. The expansion is pinned here; no program-side pointer exists to run it over
    ;; (a user namespace's values are not addresses, and a module that imports the program's memory is refused at
    ;; link time), so the run is W6's — MEASURED 2026-10-19 on builder 402e8d78: a write then a read through this path
    ;; answer the written value
    (let [form (an/vs-deflayout-form (read1 "(w/deflayout Q [[:a :u8] [:b :f64]])") (sc/nsc-new "u"))
          rd (text (nth form 3))   ;; (defn Q-read [p] …)
          wr (text (nth form 5))]  ;; (defn Q-write! [p m] …)
      ;; the accessors' get and assoc are written clojure.core-qualified (analyzer.vs vs-deflayout-form, 775404aa82's
      ;; records): main's register #37 hides an excluded core name from a bare reference, so a layout in a namespace
      ;; that excludes get or assoc must not read its own accessors through the bare name
      (is (= "(defn Q-read [p] (clojure.core/assoc (clojure.core/assoc {} :a (wasm:/@2d (+ p 0))) :b (wasm:/@2b (+ p 8))))" rd))
      (is (= "(defn Q-write! [p m] (do (when (contains? m :a) (wasm:/@3a (+ p 0) (clojure.core/get m :a))) (when (contains? m :b) (wasm:/@39 (+ p 8) (clojure.core/get m :b))) nil))" wr))))
  (testing "the layout errors (G13 / G14)"
    (let [ctx (sc/nsc-new "u")
          lay-err (fn [src] (err-msg #(an/vs-deflayout-form (read1 src) ctx)))]
      (is (= "deflayout P — :size 12 but the fields lay out in 8 bytes"
             (lay-err "(w/deflayout P [[:a :u32] [:b :u32]] {:size 12})")))
      (is (= "deflayout P — fields :a and :b overlap"
             (lay-err "(w/deflayout P [[:a :u32] [:b :u32 :offset 2]])")))
      (is (= "deflayout P — field :a has type :u64 (supported: :u8 :s8 :u16 :s16 :u32 :s32 :i32 :f32 :f64 :bool :ptr)"
             (lay-err "(w/deflayout P [[:a :u64]])")))
      (is (= "deflayout P — :memory nope names no :require-wasm / :require-wit module of this namespace that exports its memory"
             (lay-err "(w/deflayout P [[:a :u32]] {:memory nope})"))))))

;; ===========================================================================
;; the compiler's own form printer and map ctor (follow-ups 9 and 5)
;; ===========================================================================

(deftest the-form-printer-and-the-map-ctor
  (testing "vs-form-to-string renders every form kind"
    (is (= "(f a/b :k \"s\" 1 nil [x y] {:a 1} #{2})" (text (read1 "(f a/b :k \"s\" 1 nil [x y] {:a 1} #{2})")))))
  (testing "reader-map builds a map form of flat k v items"
    (is (= "{:a 1 :b x}" (text (an/reader-map (an/accumulator-4 (an/vs-kw ":a") 1 (an/vs-kw ":b") (mc/-sym "x"))))))))

;; The C-layout arithmetic the W7 record path owns (vs-record-layout): counter.wat's struct, as deflayout lays it out.
(deftest w8-struct-layout-arithmetic
  (let [ast (an/vs-wit-parse "interface layouts { record counter-state { magic: u32, count: s32, last: f64 } }" "layouts.wit")
        td (nth (an/wit-types (nth (an/wit-interfaces ast) 0)) 0)
        lay (an/vs-record-layout td)
        fields (an/wit-fields lay)
        field (fn [i] (let [lf (nth fields i)]
                        [(an/wit-name lf) (an/wit-type lf) (an/wit-offset lf) (an/wit-size lf)]))]
    (testing "struct counter_state {uint32_t magic; int32_t count; double last;}: 16 bytes"
      (is (= "record" (an/wit-kind td)))
      (is (= "counter-state" (an/wit-name td)))
      (is (= 16 (an/wit-total-size lay)))
      (is (= 3 (an/accumulator-count fields))))
    (testing "each field at its natural alignment — the offsets counter.wat writes"
      (is (= ["magic" "u32" 0 4] (field 0)))
      (is (= ["count" "s32" 4 4] (field 1)))
      (is (= ["last" "f64" 8 8] (field 2))))
    (testing "the reader each field's type selects (an f32 is read as 4 bytes)"
      (is (= "wasm-memory-read-u32" (an/vs-prim-read-fn "u32")))
      (is (= "wasm-memory-read-s32" (an/vs-prim-read-fn "s32")))
      (is (= "wasm-memory-read-f64" (an/vs-prim-read-fn "f64")))
      (is (= "wasm-memory-read-f32" (an/vs-prim-read-fn "f32"))))))
