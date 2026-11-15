;; wasm_numtype.vs — monomorphic numeric inference (jit_wasm.vs REGION numbers).
;;
;; LAYER: src/vs/jit/wasm_numtype.vs — compiler (lang-impl) module,
;; ns vs.jit.wasm-numtype. Sibling to src/vs/jit_wasm.vs (the
;; IR→wasm emitters) and src/vs/jit/wasm_builder.vs (the byte substrate).
;;
;; ROLE — a STANDALONE, PURE analysis pass. Given a normalized IR tree, it
;; proves a per-node numeric type in the lattice {:int32 :float64 :mixed
;; :unknown}. It generalizes the "this node yields a boolean" shape
;; reasoning to "this node yields an int32 / float64 / numeric-but-mixed /
;; un-typed value".
;;
;;── THE SOUNDNESS ANCHOR (read before trusting :int32) ──────────────
;; In THIS runtime every number is an IEEE-754 f64 (a JS double); there is
;; no value-level int type (no ratio type; JS `/` is f64 division).
;; Therefore:
;;   * :float64 is the ALWAYS-CORRECT unboxed numeric type. f64.add/sub/
;;     mul/div are bit-exact vs JS +,-,*,/ for every number pair incl.
;;     NaN, ±0, ±Inf, and "integer overflow into float" (the sum just
;;     stays an f64). This is the headline unboxed win.
;;   * :int32 is SOUND ONLY where JS itself is int32: bitwise ops (JS
;;     coerces operands via ToInt32 — exact match to i32.* ), comparison
;;     RESULTS (0/1), in-range int literals, and `+ - *` whose operands
;;     are literals that PROVABLY cannot overflow i32. An unproven
;;     `(+ a b)` is NOT given the i32 fast path — it widens to :float64,
;;     because i32.add would wrap 2^31-1 + 1 to -2^31 while JS yields
;;     2147483648.0. That divergence is GATED here, never papered over
;;     (float-semantics divergences are reported, never hidden).
;;
;; ── THE NORMALIZED TREE (the pure input; jit_wasm.vs's w13-project
;;builds it from IR nodes — see REGION numbers there) ─────────────────
;; A node is a VECTOR whose slot 0 is a keyword tag (the conservative
;; bootstrap-VS substrate wasm_builder.vs uses — vectors + nth + keyword
;; compares, no map/keyword-as-data, no `case`):
;;   [:literal   lit-type value]   lit-type ∈ {:int :float :bool :other}
;;   [:call      fn-key args]      fn-key a keyword (see fn-key table); args a vec of nodes
;;   [:if        test then else]
;;   [:let       bindings body]    bindings a vec of [sym-kw init-node]
;;   [:local-ref sym-kw]
;;   [:unknown]                    anything the projection couldn't classify
;; fn-key table (intrinsics this pass reasons about):
;;   :+ :- :* :divide  arithmetic        :inc :dec  unary arithmetic
;;   :lt :gt :le :ge   ordered compares  :eq :neq   value-equality (→ :unknown)
;;   :bit-and :bit-or :bit-xor :bit-shl :bit-shr :bit-ushr  bitwise (i32-exact)
;;   :unknown-fn       a non-intrinsic / non-numeric call
;;
;; jit_wasm.vs's w13-project maps a live IR node into this shape and
;;w13-expr-mt runs infer-type over it, mapping the result to a machine-type
;; byte (both at the end of that file).

(ns vs.jit.wasm-numtype {:vs/lang true})

;; ── i32 range ────────────────────────────────────────────────────────
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare infer-call infer-if infer-let emit-call-typed emit-if-typed emit-literal emit-node)

(defn i32-min [] -2147483648)
(defn i32-max [] 2147483647)
(defn in-i32-range? [n]
  (and (not (< n -2147483648)) (not (> n 2147483647))))

;; A literal int is "fold-safe" for a single binary +/-/* if its magnitude
;; is < 2^15: then a*b < 2^30, a+b < 2^16 — both well inside i32, so the
;; op provably cannot overflow. Conservative but SOUND (no fold engine).
(defn fold-safe-int? [n]
  (and (not (< n -32768)) (not (> n 32768))))

;; ── node accessors (pure; vectors + nth) ─────────────────────────────
(defn node-tag    [node] (nth node 0))
(defn lit-type    [node] (nth node 1))
;; lit-value — on the slab leg the projected node is one of the emitter's ACCB accumulator handles (jit_wasm.vs
;; w13-project: `(-v3 :literal :int v)`), whose data slots hold RAW words. Core's `nth` answers the raw word, and
;; for an INT slot a raw word is not a host value: `in-i32-range?`'s `<` takes it to the number unbox and traps
;; (measured: gen-2's reader / analyzer_scope / wasm_builder / runtime_abi all died at
;; `in-i32-range? < infer-literal < infer-type < w13-expr-mt`). An i32-typed frame read returns the word through
;; the by-name box (exactly jit_wasm.vs -acc-nth's shape): 'ACCB' @+0 · the data block @slot 0 · the element @slot 2.
;; Any other rep (a kernel vector) keeps `nth`.
(defn lit-value   [node]
  (if (= (frame-slot-int node -6) 0x42434341)
    (frame-slot-int (frame-slot-offset node 0) 2)
    (nth node 2)))
(defn call-fn     [node] (nth node 1))
(defn call-args   [node] (nth node 2))
(defn if-test     [node] (nth node 1))
(defn if-then     [node] (nth node 2))
(defn if-else     [node] (nth node 3))
(defn let-binds   [node] (nth node 1))
(defn let-body    [node] (nth node 2))
;; localref-sym — the slot through the twins' read, like lit-value, so it carries the SAME rep as the env's slot
;; words that env-get answers through -vnth (an INT32 box): f1's `=` does not equate an INT32 box with a raw small
;; int, and the mismatch makes every local-ref infer :unknown (measured: the loop mini's exit local typed i32
;; against its f64 loop var, the f64→i32 narrow gap in w5-coerce under def-module-for).
(defn localref-sym [node] (vs.jit-wasm/-vnth node 1))

;; ── the type-environment for let-binding propagation ─────────────────
;; An assoc-list (vector of [sym-kw ty] pairs). Later bindings shadow, so
;; env-get scans from the tail. Pure; keyword syms keep `=` reliable.
(defn env-empty [] [])
;; the env is FLAT — [sym ty sym ty …] — so an entry costs two conj's on the running vector and no per-entry vector
;; literal: on the slab leg a `[sym ty]` literal is vec_create + vec_conj_off, a kernel T_VEC whose first conj
;; allocates a 10 KB leaf ($vjl), and the inference would build one per binding per query (measured on a landed pair:
;; eq64 quadratic pages, 9.3× the previous cut's time). env-get scans pairs from the end at stride 2.
;; The env ops ride jit_wasm.vs's accumulator twins (-vconj / -vcount / -vnth), not core's conj / count / nth. On the
;; slab leg the env the emitter hands in is an ACCB accumulator handle — and, when it was read back out of another
;; accumulator, an INT32 box AROUND that handle (a -vnth of an offset element answers `r.bi(offset)`). The twins' frame
;; reads see through the box; core's `count` refuses it (measured: gen-2's analyzer_scope / analyzer / core all died at
;; `program/cnt < env-get < env-type`). A kernel vector env (`[]`) keeps the core ops through the twins' own fallbacks.
;;
(defn env-put [env sym ty] (vs.jit-wasm/-vconj (vs.jit-wasm/-vconj env sym) ty))
(defn env-get [env sym]
  (let [n (vs.jit-wasm/-vcount env)]
    (loop [i (- n 2)]
      (if (< i 0)
        :unknown
        (if (= (vs.jit-wasm/-vnth env i) sym)
          (vs.jit-wasm/-vnth env (+ i 1))
          (recur (- i 2)))))))
;; the emitter hands its OWN flat env to infer-type (jit_wasm.vs w13-expr-mt passes an accumulator env through without
;; rebuilding it per query). That env's values are MACHINE-TYPE BYTES — 0x7c f64 · 0x7f i32 · the host-offset sentinels
;; 0xF0 / 0xF1 · marker 1s — while the entries infer-let adds are lattice keywords. This read maps exactly as
;; w13-env-from-vec does: 0x7c → :float64, any other number → :int32; a lattice keyword (an infer-let entry, or the whole
;; env when the JS leg / a `[]` env still comes through the rebuild) passes through unchanged.
(defn env-type [env sym]
  (let [v (env-get env sym)]
    (if (= v 0x7c) :float64
      (if (= v :unknown) :unknown
        (if (= v :int32) :int32
          (if (= v :float64) :float64
            (if (= v :mixed) :mixed
              (if (= v :bool) :bool :int32))))))))

;; ── lattice predicates + join (the if-join widening core) ────────────
;; numeric? — int32, float64 or mixed (a value we can keep in a numeric
;; register), as opposed to :unknown (must box to the uniform-i32 slab).
(defn numeric-type? [t]
  (or (= t :int32) (or (= t :float64) (= t :mixed))))

;; join2 — the least upper bound for an if-join (design §4 "if-join
;; widening"):
;;   t ⊔ t            = t
;;   int32 ⊔ float64  = mixed   (numeric, but the two arms differ in
;;                               machine type → emit f64 result, convert
;;                               the int arm: f64.convert_i32_s)
;;   mixed ⊔ numeric  = mixed
;;   _ ⊔ unknown      = unknown (can't prove → boxed slab path)
(defn join2 [a b]
  (cond
    (= a b)                              a
    (or (= a :unknown) (= b :unknown))   :unknown
    ;; both numeric, not equal ⇒ at least one int/float split ⇒ mixed
    :else                                :mixed))

;; The "machine type" a numeric node lowers to: :mixed lowers to f64
;; (with conversions on int sub-results), so collapse it for emission.
(defn machine-type [t]
  (if (= t :mixed) :float64 t))

;; ── intrinsic classification (the shape facts, generalizing
;; _isBooleanExpr's comparison/predicate table) ───────────────────────
(defn ordered-compare? [fk]
  (or (= fk :lt) (or (= fk :gt) (or (= fk :le) (= fk :ge)))))
(defn bitwise-op? [fk]
  (or (= fk :bit-and)
      (or (= fk :bit-or)
          (or (= fk :bit-xor)
              (or (= fk :bit-shl)
                  (or (= fk :bit-shr) (= fk :bit-ushr)))))))
(defn arith-binop? [fk]
  (or (= fk :+) (or (= fk :-) (= fk :*))))   ;; :divide handled apart (always f64)
(defn unary-arith? [fk]
  (or (= fk :inc) (= fk :dec)))

;; ── literal inference ────────────────────────────────────────────────
;; int in i32 range → :int32 ; int out of range (but a JS-exact double) →
;; :float64 ; float → :float64 ; bool → :int32 (booleans are i32 0/1,
;; design §4) ; anything else → :unknown. A :float node's value is never
;; read: jit_wasm.vs w13-project stores 0 there (its slots are raw i32
;; words; a double >= 2^31 trapped the store — FIXES.md D1-pre).
(defn infer-literal [node]
  (let [lt (lit-type node)]
    (cond
      (= lt :int)   (if (in-i32-range? (lit-value node)) :int32 :float64)
      (= lt :float) :float64
      (= lt :bool)  :int32
      :else         :unknown)))

;; literal-int-node? + its value — for the fold-safe arithmetic proof.
(defn literal-int-node? [node]
  (and (= (node-tag node) :literal) (= (lit-type node) :int)))

;; ── the pass: infer-type (node, env) → lattice keyword ───────────────
;; Self-recursive over the tree (probe: does bootstrap-VS resolve a global
;; defn's self-reference? — validated by the smoke test before expansion).
(defn infer-type [node env]
  (let [tag (node-tag node)]
    (cond
      (= tag :literal)   (infer-literal node)
      (= tag :local-ref) (env-type env (localref-sym node))   ;; byte-or-keyword read
      (= tag :if)        (infer-if node env)
      (= tag :let)       (infer-let node env)
      (= tag :call)      (infer-call node env)
      :else              :unknown)))

;; if-join widening: result is the join of the two arms (the test only
;; gates control flow; its own type doesn't enter the value lattice).
(defn infer-if [node env]
  (join2 (infer-type (if-then node) env)
         (infer-type (if-else node) env)))

;; let-binding propagation: infer each init in the running env, extend,
;; then infer the body. Sequential (binding k sees bindings 0..k-1), like
;; Clojure `let`.
(defn infer-let [node env]
  (let [binds (let-binds node)
        n     (count binds)]
    (loop [i 0 e env]
      (if (< i n)
        (let [pair (nth binds i)
              sym  (vs.jit-wasm/-vnth pair 0)             ;; the slot in the env's rep (see localref-sym)
              init (nth pair 1)
              ty   (infer-type init e)]
          (recur (+ i 1) (env-put e sym ty)))
        (infer-type (let-body node) e)))))

;; ── arithmetic closure over a numeric-typed argument list ────────────
;; Returns the lattice type of the *list of args under op fk*. The fold:
;;   any arg :unknown               → :unknown (can't keep in a register)
;;   else, op is bitwise            → :int32 IF all args are themselves
;;                                    :int32 (JS ToInt32 over an already-
;;                                    i32 value is identity; a float arg
;;                                    would need ToInt32 reduction — out of
;;                                    the sound i32 domain → :unknown)
;;   else (arith +/-/*), all args
;;     fold-safe int LITERALS       → :int32 (provably no i32 overflow)
;;   else, all args numeric         → :float64 (the always-correct path;
;;                                    int operands convert to f64)
(defn args-all-pred? [args env pred]
  (let [n (count args)]
    (loop [i 0]
      (if (< i n)
        (if (pred (nth args i) env)
          (recur (+ i 1))
          false)
        true))))

(defn arg-int32? [node env] (= (infer-type node env) :int32))
(defn arg-numeric? [node env] (numeric-type? (infer-type node env)))
(defn arg-fold-safe-lit? [node env]
  (and (literal-int-node? node) (fold-safe-int? (lit-value node))))

(defn infer-call [node env]
  (let [fk   (call-fn node)
        args (call-args node)]
    (cond
      ;; ordered compares → i32 0/1 result, but ONLY when both operands
      ;; are numeric (else it isn't the numeric compare path → unknown).
      (ordered-compare? fk)
      (if (args-all-pred? args env arg-numeric?) :int32 :unknown)

      ;; bitwise → i32 result iff every operand is already i32 (sound).
      (bitwise-op? fk)
      (if (args-all-pred? args env arg-int32?) :int32 :unknown)

      ;; division → always f64 (no ratio type; JS `/` is f64 division),
      ;; provided operands are numeric.
      (= fk :divide)
      (if (args-all-pred? args env arg-numeric?) :float64 :unknown)

      ;; +,-,* : i32 only under the fold-safe-literal no-overflow proof;
      ;; otherwise widen numeric operands to f64 (overflow fidelity).
      (arith-binop? fk)
      (cond
        (not (args-all-pred? args env arg-numeric?)) :unknown
        (args-all-pred? args env arg-fold-safe-lit?) :int32
        :else                                        :float64)

      ;; inc/dec : unary +1/-1. Same fold-safe gate; else f64.
      (unary-arith? fk)
      (cond
        (not (args-all-pred? args env arg-numeric?)) :unknown
        (args-all-pred? args env arg-fold-safe-lit?) :int32
        :else                                        :float64)

      ;; :eq / :neq are Clojure value-equality ($._valEq), not numeric
      ;; i32.eq — they do NOT lower to a numeric op, so they infer
      ;; :unknown.
      :else :unknown)))

;; ════════════════════════════════════════════════════════════════════
;; TYPED EMISSION (charter part 2) — drive the wasm_builder.vs typed
;; primitives off the inference. emit-node writes the bytes for a node at
;; its OWN inferred machine type and RETURNS that type; emit-as wraps it
;; with the boundary coercion (the synthesize-then-coerce shape). Bytes
;; flow through qualified vs.jit.wasm-builder/* calls — NO host bridge
;; (the file stays a pure consumer of the builder + core).
;;
;; SOUNDNESS BY CONSTRUCTION: infer-call propagates :unknown upward (any
;; :unknown operand ⇒ the call is :unknown), so a node whose inferred type
;; is numeric has NO interior :unknown reachable through numeric operators.
;; module-for-typed guards on the root type; emit-node therefore only ever
;; meets numeric nodes on the happy path (no gap signal needed in-band).
;; ════════════════════════════════════════════════════════════════════

;; machine-type → wasm result-type byte (i32 0x7f / f64 0x7c).
(defn mt->result-byte [mt]
  (if (= mt :float64) (vs.jit.wasm-builder/ty-f64) (vs.jit.wasm-builder/ty-i32)))

;; coerce — the ONLY conversion the numeric value path needs: widen a
;; just-emitted i32 to f64 (if-join widening + mixed-operand f64 binop).
;; Equal types are a no-op; float→int never arises in a value position
;; (an f64 if-test's truthiness is f64.ne 0, not a truncation).
(defn coerce [mb produced target]
  (cond
    (= produced target) :ok
    (and (= produced :int32) (= target :float64))
    (vs.jit.wasm-builder/f64-convert-i32-s mb)
    :else :ok))

;; emit-as — emit node, then coerce its produced machine type to target.
(defn emit-as [mb node target env]
  (let [produced (emit-node mb node env)]
    (coerce mb produced target)
    target))

;; ── op-byte dispatch helpers ─────────────────────────────────────────
(defn emit-arith-op [mb rt fk]
  (if (= rt :int32)
    (cond (= fk :+) (vs.jit.wasm-builder/i32-add mb)
          (= fk :-) (vs.jit.wasm-builder/i32-sub mb)
          :else     (vs.jit.wasm-builder/i32-mul mb))
    (cond (= fk :+) (vs.jit.wasm-builder/f64-add mb)
          (= fk :-) (vs.jit.wasm-builder/f64-sub mb)
          :else     (vs.jit.wasm-builder/f64-mul mb))))

(defn emit-compare-op [mb opmt fk]
  (if (= opmt :int32)
    (cond (= fk :lt) (vs.jit.wasm-builder/i32-lt-s mb)
          (= fk :gt) (vs.jit.wasm-builder/i32-gt-s mb)
          (= fk :le) (vs.jit.wasm-builder/i32-le-s mb)
          :else      (vs.jit.wasm-builder/i32-ge-s mb))
    (cond (= fk :lt) (vs.jit.wasm-builder/f64-lt mb)
          (= fk :gt) (vs.jit.wasm-builder/f64-gt mb)
          (= fk :le) (vs.jit.wasm-builder/f64-le mb)
          :else      (vs.jit.wasm-builder/f64-ge mb))))

(defn emit-bitwise-op [mb fk]
  (cond (= fk :bit-and)  (vs.jit.wasm-builder/i32-and mb)
        (= fk :bit-or)   (vs.jit.wasm-builder/i32-or mb)
        (= fk :bit-xor)  (vs.jit.wasm-builder/i32-xor mb)
        (= fk :bit-shl)  (vs.jit.wasm-builder/i32-shl mb)
        (= fk :bit-shr)  (vs.jit.wasm-builder/i32-shr-s mb)
        :else            (vs.jit.wasm-builder/i32-shr-u mb)))

;; does any arg lower to f64 (so a compare must use the f64 op + coerce
;; the int operands)?
(defn args-any-float? [args env]
  (let [n (count args)]
    (loop [i 0]
      (if (< i n)
        (if (= (machine-type (infer-type (nth args i) env)) :float64)
          true
          (recur (+ i 1)))
        false))))

;; ── emit-node — the typed recursive walk ─────────────────────────────
(defn emit-node [mb node env]
  (let [tag (node-tag node)]
    (cond
      (= tag :literal) (emit-literal mb node)
      (= tag :call)    (emit-call-typed mb node env)
      (= tag :if)      (emit-if-typed mb node env)
      :else            :unknown)))

(defn emit-literal [mb node]
  (let [lt (lit-type node) v (lit-value node)]
    (cond
      (= lt :int)   (if (in-i32-range? v)
                      (do (vs.jit.wasm-builder/i32-const mb v) :int32)
                      (do (vs.jit.wasm-builder/f64-const mb v) :float64))
      (= lt :float) (do (vs.jit.wasm-builder/f64-const mb v) :float64)
      (= lt :bool)  (do (vs.jit.wasm-builder/i32-const mb (if v 1 0)) :int32)
      :else         :unknown)))

(defn emit-call-typed [mb node env]
  (let [fk   (call-fn node)
        args (call-args node)
        a0   (nth args 0)]
    (cond
      ;; ordered compare → i32 result; operands at their common numeric type
      (ordered-compare? fk)
      (let [opmt (if (args-any-float? args env) :float64 :int32)]
        (emit-as mb a0 opmt env)
        (emit-as mb (nth args 1) opmt env)
        (emit-compare-op mb opmt fk)
        :int32)

      ;; bitwise → i32 result; operands are i32 by inference
      (bitwise-op? fk)
      (do (emit-as mb a0 :int32 env)
          (emit-as mb (nth args 1) :int32 env)
          (emit-bitwise-op mb fk)
          :int32)

      ;; division → always f64
      (= fk :divide)
      (do (emit-as mb a0 :float64 env)
          (emit-as mb (nth args 1) :float64 env)
          (vs.jit.wasm-builder/f64-div mb)
          :float64)

      ;; +,-,* : result type from inference (:int32 only under the
      ;; no-overflow proof, else :float64); operands coerced to it
      (arith-binop? fk)
      (let [rt (machine-type (infer-call node env))]
        (emit-as mb a0 rt env)
        (emit-as mb (nth args 1) rt env)
        (emit-arith-op mb rt fk)
        rt)

      ;; inc/dec : unary; (inc x)=x+1, (dec x)=x-1
      (unary-arith? fk)
      (let [rt (machine-type (infer-call node env))]
        (emit-as mb a0 rt env)
        (if (= rt :int32)
          (do (vs.jit.wasm-builder/i32-const mb 1)
              (if (= fk :inc) (vs.jit.wasm-builder/i32-add mb)
                              (vs.jit.wasm-builder/i32-sub mb)))
          (do (vs.jit.wasm-builder/f64-const mb 1.0)
              (if (= fk :inc) (vs.jit.wasm-builder/f64-add mb)
                              (vs.jit.wasm-builder/f64-sub mb))))
        rt)

      :else :unknown)))

;; if-join widening: result type = join of the arms; the test lowers to an
;; i32 (nonzero ⇒ then); each arm is coerced UP to the join (an int arm
;; under a float join gets f64.convert_i32_s — the widening, in bytes).
(defn emit-if-typed [mb node env]
  (let [rt   (machine-type (infer-if node env))
        test (if-test node)
        tmt  (emit-node mb test env)]      ;; emit the test value
    ;; coerce the test to an i32 truthiness flag
    (cond
      (= tmt :int32)   :ok                  ;; already i32 (compare/bool/int)
      (= tmt :float64) (do (vs.jit.wasm-builder/f64-const mb 0.0)
                           (vs.jit.wasm-builder/f64-ne mb))  ;; x≠0 → i32
      :else            :ok)
    (if (= rt :float64)
      (vs.jit.wasm-builder/if-result-f64 mb)
      (vs.jit.wasm-builder/if-result-i32 mb))
    (emit-as mb (if-then node) rt env)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (emit-as mb (if-else node) rt env)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    rt))

;; ── module-for-typed — frame the complete ()→(i32|f64) module ────────
;; Infers the root type; frames the matching result signature (the §1d
;; per-type single-fn signature — type-section-void already takes a
;; result-type byte); emits the body coerced to the result machine type.
;; Returns :emitted, or :gap when the root isn't a register-numeric value
;; (→ the uniform-i32 slab path; the caller boxes — charter part 3).
(defn module-for-typed [mb node]
  (let [t (infer-type node (env-empty))]
    (if (numeric-type? t)
      (let [mt  (machine-type t)
            rty (mt->result-byte mt)]
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-void mb rty)
        (vs.jit.wasm-builder/func-section-one mb)
        (vs.jit.wasm-builder/export-section-entry mb)
        (let [positions (vs.jit.wasm-builder/code-begin mb 0)]
          (emit-as mb node mt (env-empty))
          (vs.jit.wasm-builder/code-end mb positions))
        :emitted)
      :gap)))

;; root-machine-type — what module-for-typed will frame (:int32 / :float64
;; / :gap). The harness reads this to pick the $entry result decoder and
;; to assert the typed path (i32 vs f64) actually fired.
(defn root-machine-type [node]
  (let [t (infer-type node (env-empty))]
    (if (numeric-type? t) (machine-type t) :gap)))
