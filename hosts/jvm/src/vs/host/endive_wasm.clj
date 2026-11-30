(ns vs.host.endive-wasm
  "Track A (John, 2026-11-30 10:09 AM ET): a wasm-EMITTING backend for endive — the first working path.
   endive's frontend parses the module (run.endive.wasm.Parser: types, imports, the per-function instruction
   stream with operands and immediates, AnnotatedInstruction); this backend emits a wasm module from that
   model instead of JVM bytecode, and the host (wasmtime: `vs.host.jvm` in this JVM through FFM, or the
   wasmtime CLI) compiles and instantiates the emitted module.

     clojure -M:endive-wasm <in.wasm> -o <out.wasm> [-O | -O2] [--receipt <r.edn>]

   WHAT IS EMITTED. Every non-code section passes through byte for byte (the module's structure: types, imports,
   memory, globals, tables, tags, data, elements, exports). The CODE section is re-emitted function by function
   from endive's model: the locals vector from FunctionBody.localTypes (run-length encoded), then every
   instruction ENCODED FROM ITS OPCODE AND OPERANDS (OpCode.opcode incl. the 0xFC/0xFE prefixes; VARUINT,
   VARSINT32/64, FLOAT32/64 bits, MEMARG align/offset, BYTE, BLOCK_TYPE, VEC_VARUINT, VEC_CATCH). An
   instruction whose encoding this backend cannot derive from the model is NOT guessed: the run fails naming
   the opcode (exit 1). The receipt counts instructions encoded and whether the emitted code is byte-equal to
   the input's — the identity backend is the base the JIT passes (specialisation, global caching, bounds-check
   elision) are added to.

   Exit 0 emitted · 1 an instruction outside the encoder · 2 usage."
  (:require [clojure.string :as str])
  (:import [java.io ByteArrayOutputStream]
           [java.nio.file Files Path]
           [java.security MessageDigest]
           [run.endive.wasm Parser WasmModule]
           [run.endive.wasm.types AnnotatedInstruction FunctionBody Instruction OpCode ValType WasmEncoding]))

(set! *warn-on-reflection* true)

(def backend-version
  "bumped whenever the emitted bytes for a given input and level can change (vs.host.endive-wasm-run keys its cache by it)"
  "1")

;; ── LEB128 ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- uleb! [^ByteArrayOutputStream o ^long v]
  (loop [v v]
    (let [b (bit-and v 0x7f) r (unsigned-bit-shift-right v 7)]
      (if (zero? r) (.write o (int b)) (do (.write o (int (bit-or b 0x80))) (recur r))))))

(defn- sleb! [^ByteArrayOutputStream o ^long v]
  (loop [v v]
    (let [b (bit-and v 0x7f) r (bit-shift-right v 7)
          done (or (and (zero? r) (zero? (bit-and b 0x40))) (and (= r -1) (not (zero? (bit-and b 0x40)))))]
      (if done (.write o (int b)) (do (.write o (int (bit-or b 0x80))) (recur r))))))

(defn- le! [^ByteArrayOutputStream o ^long v n]
  (dotimes [k n] (.write o (int (bit-and (unsigned-bit-shift-right v (* 8 k)) 0xff)))))

(defn- rd-uleb
  "[value next-pos] of the LEB128 at p"
  [^bytes b p]
  (loop [p p shift 0 v 0]
    (let [x (bit-and (aget b p) 0xff) v (bit-or v (bit-shift-left (bit-and x 0x7f) shift))]
      (if (zero? (bit-and x 0x80)) [v (inc p)] (recur (inc p) (+ shift 7) v)))))

;; ── types ──────────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private valtype-byte
  {ValType/I32 0x7f ValType/I64 0x7e ValType/F32 0x7d ValType/F64 0x7c ValType/V128 0x7b
   ValType/FuncRef 0x70 ValType/ExternRef 0x6f ValType/ExnRef 0x69})

(defn- vt-byte [^ValType t]
  (or (get valtype-byte t)
      (throw (ex-info (str "endive-wasm: no encoding for value type " t) {:type :endive-wasm/unsupported}))))

;; endive packs a BLOCK_TYPE operand as a long: a type index (>= 0, < 2^32) or, for the value-type forms,
;; 2^62 | the value type's byte, or Long/MIN_VALUE for the empty type (0x40). Observed on fib: 2^62|0x7f (34,419),
;; MIN_VALUE (9,671), 2^62|0x7c (2,748), 2^62|0x7e (241).
(defn- block-type! [^ByteArrayOutputStream o ^long v]
  (cond (= v Long/MIN_VALUE) (.write o 0x40)
        (and (>= v 0) (< v 4294967296)) (sleb! o v)
        (= (bit-and v -4611686018427387904) 4611686018427387904) (.write o (int (bit-and v 0xff)))
        :else (throw (ex-info (str "endive-wasm: block type operand " v) {:type :endive-wasm/unsupported}))))

;; ── the output buffer: a growable byte array, unsynchronized (ByteArrayOutputStream locks on every write) ───────

(definterface IBuf
  (^void w [^long x])
  (^void wa [^bytes b ^long off ^long len])
  (^long size [])
  (^void reset [])
  (^bytes bytes [])
  (^bytes raw []))

(deftype Buf [^:unsynchronized-mutable ^bytes a ^:unsynchronized-mutable ^long n]
  IBuf
  (w [_ x]
    (when (== n (alength a)) (set! a (java.util.Arrays/copyOf a (int (* 2 (alength a))))))
    (aset a (int n) (unchecked-byte x))
    (set! n (unchecked-inc n)))
  (wa [_ b off len]
    (when (> (+ n len) (alength a)) (set! a (java.util.Arrays/copyOf a (int (max (* 2 (alength a)) (+ n len))))))
    (System/arraycopy b (int off) a (int n) (int len))
    (set! n (+ n len)))
  (size [_] n)
  (reset [_] (set! n 0))
  (bytes [_] (java.util.Arrays/copyOf a (int n)))
  (raw [_] a))

(defn- buf ^Buf [^long cap] (Buf. (byte-array (max 16 cap)) 0))

(defn- uleb [^Buf o ^long v]
  (loop [v v]
    (let [b (bit-and v 0x7f) r (unsigned-bit-shift-right v 7)]
      (if (zero? r) (.w o b) (do (.w o (bit-or b 0x80)) (recur r))))))

(defn- sleb [^Buf o ^long v]
  (loop [v v]
    (let [b (bit-and v 0x7f) r (bit-shift-right v 7)]
      (if (or (and (zero? r) (zero? (bit-and b 0x40))) (and (== r -1) (not (zero? (bit-and b 0x40)))))
        (.w o b)
        (do (.w o (bit-or b 0x80)) (recur r))))))

(defn- le [^Buf o ^long v ^long n]
  (loop [k 0] (when (< k n) (.w o (bit-and (unsigned-bit-shift-right v (* 8 k)) 0xff)) (recur (inc k)))))

;; ── instructions: per-opcode tables, built once ───────────────────────────────────────────────────────────────

(def ^:private ^"[Lrun.endive.wasm.types.OpCode;" all-ops (OpCode/values))

;; the encoding kinds, as small ints a `case` dispatches on
(def ^:private enc-code
  {WasmEncoding/VARUINT 0 WasmEncoding/VARSINT32 1 WasmEncoding/VARSINT64 2 WasmEncoding/FLOAT32 3
   WasmEncoding/FLOAT64 4 WasmEncoding/BYTE 5 WasmEncoding/BLOCK_TYPE 6 WasmEncoding/MEMARG 7
   WasmEncoding/VEC_VARUINT 8 WasmEncoding/VEC_CATCH 9})

(def ^:private ^"[[I" sig-table
  "OpCode ordinal -> its signature as enc-code ints (-1: an encoding this backend does not encode)"
  (into-array (Class/forName "[I")
              (map (fn [^OpCode op] (int-array (map #(get enc-code % -1) (OpCode/signature op)))) all-ops)))

(def ^:private ^"[Ljava.lang.Object;" sig-names
  (into-array Object (map (fn [^OpCode op] (vec (OpCode/signature op))) all-ops)))

(defn- block-type [^Buf o ^long v]
  (cond (== v Long/MIN_VALUE) (.w o 0x40)
        (and (>= v 0) (< v 4294967296)) (sleb o v)
        (== (bit-and v -4611686018427387904) 4611686018427387904) (.w o (bit-and v 0xff))
        :else (throw (ex-info (str "endive-wasm: block type operand " v) {:type :endive-wasm/unsupported}))))

(defn- encode
  "encode the instruction op + operands (per OpCode/signature) onto o"
  [^Buf o ^OpCode op ^longs ops]
  (let [c (.opcode op) ord (.ordinal op) ^ints sig (aget sig-table ord) ns (alength sig)]
    (if (> c 0xff)
      (do (.w o (bit-shift-right c 8)) (uleb o (bit-and c 0xff)))
      (.w o c))
    (loop [i 0 k 0]
      (when (< i ns)
        (case (aget sig i)
          0 (do (uleb o (aget ops k)) (recur (inc i) (inc k)))
          1 (do (sleb o (aget ops k)) (recur (inc i) (inc k)))
          2 (do (sleb o (aget ops k)) (recur (inc i) (inc k)))
          3 (do (le o (aget ops k) 4) (recur (inc i) (inc k)))
          4 (do (le o (aget ops k) 8) (recur (inc i) (inc k)))
          5 (do (.w o (aget ops k)) (recur (inc i) (inc k)))
          6 (do (block-type o (aget ops k)) (recur (inc i) (inc k)))
          ;; MEMARG: [align offset memidx]; memidx 0 is the single memory (bit 6 of align marks another)
          7 (let [mi (aget ops (+ k 2))]
              (if (zero? mi)
                (do (uleb o (aget ops k)) (uleb o (aget ops (inc k))))
                (do (uleb o (bit-or (aget ops k) 64)) (uleb o mi) (uleb o (aget ops (inc k)))))
              (recur (inc i) (+ k 3)))
          ;; VEC_VARUINT (br_table): the label vector, then the default as the signature's next VARUINT;
          ;; endive keeps them flat, the default last
          8 (let [n (- (alength ops) k (- ns i 1))]
              (uleb o n)
              (loop [j 0] (when (< j n) (uleb o (aget ops (+ k j))) (recur (inc j))))
              (recur (inc i) (+ k n)))
          ;; VEC_CATCH (try_table): count, then per catch kind + (tag) + label, flat in the operands
          9 (let [n (aget ops k)]
              (uleb o n)
              (recur (inc i)
                     (long (loop [j 0 q (inc k)]
                       (if (== j n) q
                           (let [kind (aget ops q)]
                             (.w o kind)
                             (if (< kind 2)
                               (do (uleb o (aget ops (inc q))) (uleb o (aget ops (+ q 2))) (recur (inc j) (+ q 3)))
                               (do (uleb o (aget ops (inc q))) (recur (inc j) (+ q 2))))))))))
          (throw (ex-info (str "endive-wasm: " op " carries a " (nth (aget sig-names ord) i) " immediate this backend does not encode")
                          {:type :endive-wasm/unsupported :op (str op)})))))))

;; ── the first JIT passes (-O): peephole rewrites over endive's instruction stream ──────────────────────────────
;; Each rule rewrites the TAIL of the instructions emitted so far, so a rewrite that exposes another (a fold whose
;; result folds again) is taken at once. Every rule is stack-neutral and touches no control instruction except as
;; the consumer it keeps (br_if / if), so block structure, branch targets and types are unchanged. No rule removes a
;; side effect or a trap: div / rem / loads / calls are never folded.
;;
;; The stream is two parallel arrays (opcodes, operand arrays) with a fill pointer; a rule reads the last four slots
;; and writes its replacement in place. Rules are tried in this order (the first that matches wins):
(def ^:private rule-names
  [:nop :pure-drop :tee-drop :set-get :fold-i32 :fold-i64 :identity-0 :identity-1 :eq0 :fold-eqz :fold-extend
   :cond-eqz-eqz :cond-ne0 :br-if-0 :reassoc-add])

(defn- rule-ix ^long [k] (long (.indexOf ^java.util.List rule-names k)))

(def ^:private no-ops (long-array 0))

(defmacro ^:private op= [a b] `(identical? ~a ~b))

(defn- fold-i32
  "OpCode -> the i32 fold of (a, b), or nil when op is not an i32 fold"
  [^OpCode op ^long a ^long b]
  (condp identical? op
    OpCode/I32_ADD (+ a b) OpCode/I32_SUB (- a b) OpCode/I32_MUL (* a b)
    OpCode/I32_AND (bit-and a b) OpCode/I32_OR (bit-or a b) OpCode/I32_XOR (bit-xor a b)
    OpCode/I32_SHL (bit-shift-left a (bit-and b 31))
    OpCode/I32_SHR_S (bit-shift-right (long (unchecked-int a)) (bit-and b 31))
    OpCode/I32_SHR_U (unsigned-bit-shift-right (bit-and a 0xffffffff) (bit-and b 31))
    nil))

(defn- fold-i64 [^OpCode op ^long a ^long b]
  (condp identical? op
    OpCode/I64_ADD (unchecked-add a b) OpCode/I64_SUB (unchecked-subtract a b) OpCode/I64_MUL (unchecked-multiply a b)
    OpCode/I64_AND (bit-and a b) OpCode/I64_OR (bit-or a b) OpCode/I64_XOR (bit-xor a b)
    OpCode/I64_SHL (bit-shift-left a (bit-and b 63))
    OpCode/I64_SHR_S (bit-shift-right a (bit-and b 63))
    OpCode/I64_SHR_U (unsigned-bit-shift-right a (bit-and b 63))
    nil))

(def ^:private ^java.util.Set i32-fold-ops
  (set [OpCode/I32_ADD OpCode/I32_SUB OpCode/I32_MUL OpCode/I32_AND OpCode/I32_OR OpCode/I32_XOR
                       OpCode/I32_SHL OpCode/I32_SHR_S OpCode/I32_SHR_U]))
(def ^:private ^java.util.Set i64-fold-ops
  (set [OpCode/I64_ADD OpCode/I64_SUB OpCode/I64_MUL OpCode/I64_AND OpCode/I64_OR OpCode/I64_XOR
                       OpCode/I64_SHL OpCode/I64_SHR_S OpCode/I64_SHR_U]))
;; x op 0 = x (the constant of the op's own type)
(def ^:private ^java.util.Set zero-i32 (set [OpCode/I32_ADD OpCode/I32_SUB OpCode/I32_OR OpCode/I32_XOR OpCode/I32_SHL OpCode/I32_SHR_S OpCode/I32_SHR_U]))
(def ^:private ^java.util.Set zero-i64 (set [OpCode/I64_ADD OpCode/I64_SUB OpCode/I64_OR OpCode/I64_XOR OpCode/I64_SHL OpCode/I64_SHR_S OpCode/I64_SHR_U]))
(def ^:private ^java.util.Set pure-push
  (set [OpCode/LOCAL_GET OpCode/GLOBAL_GET OpCode/I32_CONST OpCode/I64_CONST OpCode/F32_CONST OpCode/F64_CONST]))

;; the rules' op classes as bits per OpCode ordinal (a set lookup hashed the enum on every instruction)
(def ^:private f-pure-push 1) (def ^:private f-i32-fold 2) (def ^:private f-i64-fold 4)
(def ^:private f-zero-i32 8) (def ^:private f-zero-i64 16) (def ^:private f-head 32)
(def ^:private ^"[J" op-flags
  (let [a (long-array (alength all-ops))
        mark (fn [bit ops] (doseq [^OpCode op ops] (aset a (.ordinal op) (bit-or (aget a (.ordinal op)) (long bit)))))]
    (mark f-pure-push pure-push) (mark f-i32-fold i32-fold-ops) (mark f-i64-fold i64-fold-ops)
    (mark f-zero-i32 zero-i32) (mark f-zero-i64 zero-i64)
    ;; every op a rule can end on (the last slot it inspects first)
    (mark f-head (concat i32-fold-ops i64-fold-ops zero-i32 zero-i64
                         [OpCode/NOP OpCode/DROP OpCode/LOCAL_GET OpCode/I32_MUL OpCode/I64_MUL OpCode/I32_EQ OpCode/I64_EQ
                          OpCode/I32_EQZ OpCode/I64_EXTEND_I32_S OpCode/I64_EXTEND_I32_U OpCode/BR_IF OpCode/IF OpCode/I32_ADD]))
    a))
(defmacro ^:private op? [op bit] `(let [o# ~op] (and o# (not (zero? (bit-and (aget op-flags (.ordinal ^OpCode o#)) (long ~bit)))))))

(deftype Stream [^"[Lrun.endive.wasm.types.OpCode;" oo ^"[Ljava.lang.Object;" aa ^longs stats])

(defn- stream ^Stream [^long cap] (Stream. (make-array OpCode (max 8 cap)) (object-array (max 8 cap)) (long-array (count rule-names))))

(defmacro ^:private arg0 [aa i] `(aget ~(with-meta `(aget ~aa (int ~i)) {:tag (quote longs)}) 0))

;; rewrite's helpers over its locals st, oo and aa (closures here were allocated on every call)
(defmacro ^:private hit [rule fill] `(let [r# (int ~rule)] (aset ~(quote st) r# (inc (aget ~(quote st) r#))) (long ~fill)))
(defmacro ^:private put [i op ops] `(let [i# (int ~i)] (aset ~(quote oo) i# ~op) (aset ~(quote aa) i# ~ops)))

(defn- rewrite
  "rewrite the tail of the n slots of s once -> the new fill, or -1 when no rule matches"
  ^long [^Stream s ^long n]
  (let [^"[Lrun.endive.wasm.types.OpCode;" oo (.oo s) ^"[Ljava.lang.Object;" aa (.aa s) ^longs st (.stats s)
        ia (- n 1) ib (- n 2) ic (- n 3) id (- n 4)
        oa (aget oo ia)
        ob (when (>= n 2) (aget oo ib))
        oc (when (>= n 3) (aget oo ic))
        od (when (>= n 4) (aget oo id))]
    (cond
      ;; most instructions end no rule: one table read
      (not (op? oa f-head)) -1
      (op= oa OpCode/NOP) (hit 0 (- n 1))
      (and (op= oa OpCode/DROP) ob (op? ob f-pure-push)) (hit 1 (- n 2))
      (and (op= oa OpCode/DROP) (op= ob OpCode/LOCAL_TEE)) (do (put ib OpCode/LOCAL_SET (aget aa ib)) (hit 2 (- n 1)))
      (and (op= oa OpCode/LOCAL_GET) (op= ob OpCode/LOCAL_SET) (== (arg0 aa ia) (arg0 aa ib)))
      (do (put ib OpCode/LOCAL_TEE (aget aa ib)) (hit 3 (- n 1)))
      (and (op? oa f-i32-fold) (op= ob OpCode/I32_CONST) (op= oc OpCode/I32_CONST))
      (do (put ic OpCode/I32_CONST (long-array [(long (unchecked-int (long (fold-i32 oa (arg0 aa ic) (arg0 aa ib)))))])) (hit 4 (- n 2)))
      (and (op? oa f-i64-fold) (op= ob OpCode/I64_CONST) (op= oc OpCode/I64_CONST))
      (do (put ic OpCode/I64_CONST (long-array [(long (fold-i64 oa (arg0 aa ic) (arg0 aa ib)))])) (hit 5 (- n 2)))
      (and (or (and (op? oa f-zero-i32) (op= ob OpCode/I32_CONST)) (and (op? oa f-zero-i64) (op= ob OpCode/I64_CONST)))
           (zero? (arg0 aa ib)))
      (hit 6 (- n 2))
      (and (or (and (op= oa OpCode/I32_MUL) (op= ob OpCode/I32_CONST)) (and (op= oa OpCode/I64_MUL) (op= ob OpCode/I64_CONST)))
           (== 1 (arg0 aa ib)))
      (hit 7 (- n 2))
      (and (op= oa OpCode/I32_EQ) (op= ob OpCode/I32_CONST) (zero? (arg0 aa ib))) (do (put ib OpCode/I32_EQZ no-ops) (hit 8 (- n 1)))
      (and (op= oa OpCode/I64_EQ) (op= ob OpCode/I64_CONST) (zero? (arg0 aa ib))) (do (put ib OpCode/I64_EQZ no-ops) (hit 8 (- n 1)))
      (and (op= oa OpCode/I32_EQZ) (op= ob OpCode/I32_CONST))
      (do (put ib OpCode/I32_CONST (long-array [(if (zero? (arg0 aa ib)) 1 0)])) (hit 9 (- n 1)))
      (and (op= oa OpCode/I64_EXTEND_I32_S) (op= ob OpCode/I32_CONST))
      (do (put ib OpCode/I64_CONST (long-array [(arg0 aa ib)])) (hit 10 (- n 1)))
      (and (op= oa OpCode/I64_EXTEND_I32_U) (op= ob OpCode/I32_CONST))
      (do (put ib OpCode/I64_CONST (long-array [(bit-and (arg0 aa ib) 0xffffffff)])) (hit 10 (- n 1)))
      ;; a condition's double negation / != 0 before its consumer
      (and (or (op= oa OpCode/BR_IF) (op= oa OpCode/IF)) (op= ob OpCode/I32_EQZ) (op= oc OpCode/I32_EQZ))
      (do (put ic oa (aget aa ia)) (hit 11 (- n 2)))
      (and (or (op= oa OpCode/BR_IF) (op= oa OpCode/IF)) (op= ob OpCode/I32_NE) (op= oc OpCode/I32_CONST) (zero? (arg0 aa ic)))
      (do (put ic oa (aget aa ia)) (hit 12 (- n 2)))
      ;; a br_if on constant 0 is never taken
      (and (op= oa OpCode/BR_IF) (op= ob OpCode/I32_CONST) (zero? (arg0 aa ib))) (hit 13 (- n 2))
      ;; (x + a) + b = x + (a + b), wrapping
      (and (op= oa OpCode/I32_ADD) (op= ob OpCode/I32_CONST) (op= oc OpCode/I32_ADD) (op= od OpCode/I32_CONST))
      (do (put id OpCode/I32_CONST (long-array [(long (unchecked-int (+ (arg0 aa id) (arg0 aa ib))))]))
          (put ic OpCode/I32_ADD no-ops)
          (hit 14 (- n 2)))
      :else -1)))

(defn- optimize!
  "the instructions of fb through the -O rules into s -> the fill"
  ^long [^FunctionBody fb ^Stream s]
  (let [^java.util.List is (.instructions fb)
        ^"[Lrun.endive.wasm.types.OpCode;" oo (.oo s) ^"[Ljava.lang.Object;" aa (.aa s)
        m (.size is)]
    (loop [i 0 n 0]
      (if (== i m)
        n
        (let [^Instruction x (.get is i)]
          (aset oo n (.opcode x)) (aset aa n (.operands x))
          (recur (inc i) (long (loop [n (inc n)] (let [r (rewrite s n)] (if (neg? r) n (recur r)))))))))))

(defn- stats-map [^longs st]
  (into {} (keep-indexed (fn [i k] (let [v (aget st i)] (when (pos? v) [k v]))) rule-names)))

;; ── -O2: memory.size caching ──────────────────────────────────────────────────────────────────────────────────
;; A VS leg checks its own bounds against memory.size (fib: 9,594 sites, 9,359 of them in the 859 functions with two or
;; more). On a shared memory wasmtime reloads the size from the shared definition at each one. This pass keeps the size
;; in a fresh i32 local: the first memory.size of a region becomes `memory.size; local.tee $c`, every later one in the
;; region `local.get $c`.
;;
;; WHY THIS IS CORRECT ON A SHARED MEMORY. Memory only grows, and another thread may grow it at any time. Reusing a read
;; is the same as the program having made its second read right after its first, with no other thread running in
;; between — a legal interleaving — PROVIDED this thread does nothing in between that synchronises or grows: so the
;; cache dies at every call that may (call_indirect, call_ref, an import, a defined function not sync-free: see sync-free), at
;; memory.grow and at every 0xFE atomic (loads, stores, rmw, wait, notify, fence). A loop is entered with the cache dead
;; (a value is never carried round a back edge, so a loop waiting on growth still sees it), and a read is reused only
;; where it dominates: a block or if arm starts with the state before it; else restarts from the if's entry; after any
;; end the cache lives only if it lived at the entry and nothing inside killed it. A stale size can only be SMALLER, so
;; the worst a reuse can do is fail a check the original might pass only in an execution this interleaving excludes.

(defn- atomic? [^OpCode op] (== 0xfe (bit-shift-right (.opcode op) 8)))

(defn- never-free? [^OpCode op]
  (or (op= op OpCode/MEMORY_GROW) (op= op OpCode/CALL_INDIRECT) (op= op OpCode/CALL_REF)
      (op= op OpCode/RETURN_CALL_INDIRECT) (op= op OpCode/RETURN_CALL_REF) (atomic? op)))

(defn sync-free
  "the defined functions (by index into the code section) that can neither grow memory nor synchronise, transitively:
   no memory.grow, no 0xFE atomic, no indirect or ref call, no call to an import (a host function may do anything), and
   calls only to functions that are themselves sync-free (the greatest fixpoint: a recursive cycle of otherwise free
   functions is free) -> a boolean array. One pass over the instructions into flat int arrays (the call edges as
   caller/callee pairs, then a CSR of callers by callee), one worklist pass."
  [^"[Lrun.endive.wasm.types.FunctionBody;" bodies ^long nimports]
  (let [n (alength bodies)
        free (boolean-array n true)
        work (int-array n) 
        ;; edges: callee (code index) and caller, growable
        ecallee (java.util.ArrayList.) ecaller (java.util.ArrayList.)]
    (let [nbad (loop [f 0 nbad 0]
                 (if (== f n) nbad
                     (let [^java.util.List is (.instructions ^FunctionBody (aget bodies f)) m (.size is)
                           bad (loop [i 0 bad false]
                                 (if (== i m) bad
                                     (let [^Instruction x (.get is i) op (.opcode x)]
                                       (cond (never-free? op) (recur (inc i) true)
                                             (or (op= op OpCode/CALL) (op= op OpCode/RETURN_CALL))
                                             (let [g (.operand x 0)]
                                               (if (< g nimports)
                                                 (recur (inc i) true)
                                                 (do (.add ecallee (Integer/valueOf (int (- g nimports)))) (.add ecaller (Integer/valueOf (int f)))
                                                     (recur (inc i) bad))))
                                             :else (recur (inc i) bad)))))]
                       (if bad (do (aset work nbad (int f)) (recur (inc f) (inc nbad))) (recur (inc f) nbad)))))
          ne (.size ecallee)
          start (int-array (inc n))
          _ (dotimes [e ne] (let [c (int (.get ecallee e))] (aset start (inc c) (inc (aget start (inc c))))))
          _ (loop [i 0] (when (< i n) (aset start (inc i) (+ (aget start (inc i)) (aget start i))) (recur (inc i))))
          fill (java.util.Arrays/copyOf start (int n))
          callers (int-array ne)
          _ (dotimes [e ne] (let [c (int (.get ecallee e)) p (aget fill c)]
                              (aset callers p (int (.get ecaller e))) (aset fill c (inc p))))
          ;; worklist: a stack over a growable int array
          stack (java.util.ArrayDeque.)]
      (dotimes [k nbad] (.push stack (Integer/valueOf (aget work k))))
      (loop []
        (when-not (.isEmpty stack)
          (let [i (int (.pop stack))]
            (when (aget free i)
              (aset free i false)
              (loop [p (long (aget start i))] (when (< p (aget start (inc i))) (.push stack (Integer/valueOf (aget callers p))) (recur (inc p))))))
          (recur)))
      free)))

(defn- kills?
  "does op end the cache? a call to a sync-free defined function (free?, by function index) does not"
  [^OpCode op ^longs ops free?]
  (cond (or (op= op OpCode/CALL) (op= op OpCode/RETURN_CALL)) (not (free? (aget ops 0)))
        :else (or (op= op OpCode/CALL_INDIRECT) (op= op OpCode/CALL_REF) (op= op OpCode/RETURN_CALL_INDIRECT)
                  (op= op OpCode/RETURN_CALL_REF) (op= op OpCode/MEMORY_GROW) (atomic? op))))

(defmacro ^:private emit1
  "put op x at slot j of the out arrays o2 / a2 (locals of the caller) -> j + 1"
  [j o x] `(let [j# (long ~j)] (aset ~(quote o2) j# ~o) (aset ~(quote a2) j# ~x) (inc j#)))

(defn- cache-memory-size!
  "the n slots of s, the index a new i32 local gets -> the new fill of out (or -1 when nothing is reused: s unchanged,
   no local needed); out receives the rewritten stream and the def/reuse counts go to (.stats out) slots 0 and 1"
  [^Stream s n local free? ^Stream out ^longs counts]
  (let [n (long n) local (long local)
        ^"[Lrun.endive.wasm.types.OpCode;" oo (.oo s) ^"[Ljava.lang.Object;" aa (.aa s)
        ^"[Lrun.endive.wasm.types.OpCode;" o2 (.oo out) ^"[Ljava.lang.Object;" a2 (.aa out)
        loc (long-array [local])
        entry (boolean-array (inc n)) dirty (boolean-array (inc n))]
    (loop [i 0 j 0 valid false depth 0 defs 0 reuses 0]
      (if (== i n)
        (do (aset counts 0 defs) (aset counts 1 reuses) (if (zero? reuses) -1 j))
        (let [op (aget oo i) ^longs ops (aget aa i)]
          (cond
            (and (op= op OpCode/MEMORY_SIZE) (zero? (aget ops 0)))
            (if valid
              (recur (inc i) (emit1 j OpCode/LOCAL_GET loc) true depth defs (inc reuses))
              (recur (inc i) (emit1 (emit1 j op ops) OpCode/LOCAL_TEE loc) true depth (inc defs) reuses))

            (kills? op ops free?)
            (do (java.util.Arrays/fill dirty 0 (int depth) true)
                (recur (inc i) (emit1 j op ops) false depth defs reuses))

            (or (op= op OpCode/BLOCK) (op= op OpCode/IF) (op= op OpCode/TRY_TABLE))
            (do (aset entry depth valid) (aset dirty depth false)
                (recur (inc i) (emit1 j op ops) valid (inc depth) defs reuses))

            (op= op OpCode/LOOP)
            (do (aset entry depth valid) (aset dirty depth false)
                (recur (inc i) (emit1 j op ops) false (inc depth) defs reuses))

            (op= op OpCode/ELSE)
            (recur (inc i) (emit1 j op ops) (aget entry (dec depth)) depth defs reuses)

            (op= op OpCode/END)
            (if (zero? depth)
              (recur (inc i) (emit1 j op ops) false depth defs reuses)   ; the function's end
              (let [d (dec depth)]
                (recur (inc i) (emit1 j op ops) (and (aget entry d) (not (aget dirty d))) d defs reuses)))

            :else (recur (inc i) (emit1 j op ops) valid depth defs reuses)))))))

(defn- locals! [^Buf o ^FunctionBody fb extra]
  (let [runs (reduce (fn [acc t] (if (and (seq acc) (= t (first (peek acc))))
                                   (conj (pop acc) [t (inc (second (peek acc)))])
                                   (conj acc [t 1])))
                     [] (concat (.localTypes fb) extra))]
    (uleb o (count runs))
    (doseq [[t n] runs] (uleb o n) (.w o (vt-byte t)))))

(defn- emit-body!
  "a function body (nparams: its type's parameter count) onto o -> the instructions emitted; level 1 (-O) runs the
   rules (counts into (.stats s)), level 2 (-O2) then cache-memory-size (counts into msz)"
  [^Buf o ^FunctionBody fb level nparams free? ^Stream s ^Stream s2 ^longs msz]
  (let [^java.util.List is (.instructions fb)]
    (if (< (long level) 1)
      (do (locals! o fb [])
          (dotimes [i (.size is)] (let [^Instruction x (.get is i)] (encode o (.opcode x) (.operands x))))
          (.size is))
      (let [n (optimize! fb s)
            j (if (>= (long level) 2)
                (cache-memory-size! s n (+ (long nparams) (count (.localTypes fb))) free? s2 msz)
                -1)
            [^Stream src len] (if (neg? j) [s n] [s2 j])
            ^"[Lrun.endive.wasm.types.OpCode;" oo (.oo src) ^"[Ljava.lang.Object;" aa (.aa src)]
        (locals! o fb (if (neg? j) [] [ValType/I32]))
        (dotimes [i len] (encode o (aget oo i) (aget aa i)))
        (when-not (neg? j) (aset msz 2 (+ (aget msz 2) (aget msz 0))) (aset msz 3 (+ (aget msz 3) (aget msz 1))))
        len))))


;; ── the module ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- sections
  "[[id start-of-content content-size header-start] …] of the module bytes"
  [^bytes b]
  (loop [p 8 out []]
    (if (>= p (alength b)) out
        (let [id (bit-and (aget b p) 0xff) [sz c] (rd-uleb b (inc p))]
          (recur (+ c sz) (conj out [id c sz p]))))))

(defn- sha256 [^bytes b]
  (apply str (map (fn [x] (format "%02x" (bit-and (int x) 255))) (.digest (MessageDigest/getInstance "SHA-256") b))))

(declare emit-parsed)

(def fast-sections
  "the sections the emitter reads from endive's model: type, import, function, code (every other section is copied
   from the input bytes)"
  [1 2 3 10])

(defn parse
  "module bytes -> endive's model. opts :validate (default true: endive's own validation; wasmtime validates the
   emitted module again at compile) and :sections (default all: decode only these section ids)"
  (^WasmModule [^bytes in] (Parser/parse in))
  (^WasmModule [^bytes in {:keys [validate sections] :or {validate true}}]
   (let [b (reduce (fn [^run.endive.wasm.Parser$Builder b id] (.includeSectionId b (int id)))
                   (.withValidation (Parser/builder) (boolean validate)) sections)]
     (.parse ^Parser (.build ^run.endive.wasm.Parser$Builder b)
             ^java.util.function.Supplier (reify java.util.function.Supplier (get [_] (java.io.ByteArrayInputStream. in)))))))

(defn emit
  "module bytes -> {:bytes emitted :functions n :instructions n :code-identical bool :ms {...}}; level 1 (-O) or 2 (-O2) runs the passes
   (:instructions-out and :rewrites then count them)"
  ([in] (emit in 0))
  ([^bytes in level]
   (let [t0 (System/nanoTime) m (parse in)]
     (emit-parsed in m level t0))))

(defn- function-imports ^long [^WasmModule m]
  (long (count (filter (fn [k] (= "FUNCTION" (str (.importType (.getImport (.importSection m) (int k)))))) (range (.importCount (.importSection m)))))))

(defn model
  "what the emitter reads of a parsed module: {:bodies FunctionBody[] (the code section) :nimp function imports
   :nparams (fn [code index] parameter count)}; m is a WasmModule or already such a map (parse-chunked)"
  [m]
  (if (map? m) m
      (let [^WasmModule m m]
        {:bodies (.functionBodies (.codeSection m)) :nimp (function-imports m)
         :nparams (fn [fi] (.size (.params (.getFunctionType (.functionSection m) (int fi) (.typeSection m)))))})))

(defn parse-chunked
  "the model (see model) through endive's public parser with the code section decoded in k pieces in parallel: one
   small parse of the type and import sections (validation off) and the function section read here give the imports
   and parameter counts;
   the code section's bodies are split by byte size into k runs, each run framed as a module of its own (the input's
   header and raw type section (and datacount, when present), a function section naming those bodies' types, a code
   section of those bodies, byte for byte) and parsed with validation off; the decoded bodies are concatenated in
   order. Bodies are decoded from the same bytes as in a whole-module parse, so the emitted bytes are the same
   (the harness checks it)."
  [^bytes in ^long k]
  (let [secs (sections in)
        sec (fn [id] (some (fn [s] (when (= id (first s)) s)) secs))
        [_ cc csz] (sec 10)
        ;; the type and import sections (endive checks function vs code counts even unvalidated, so not 3 or 10),
        ;; parsed on its own thread alongside the code pieces
        meta-f (future (parse in {:validate false :sections [1 2]}))
        ;; the function section (type index per defined function), read here
        ^ints ftypes (let [[_ c3] (sec 3) [cnt q] (rd-uleb in c3) a (int-array cnt)]
                       (loop [i 0 q q] (when (< i (long cnt)) (let [[v q2] (rd-uleb in q)] (aset a i (int v)) (recur (inc i) q2))))
                       a)
        [n p0] (rd-uleb in cc)
        n (long n)
        ;; body i spans [bs[i], bs[i+1]) including its size prefix
        bs (long-array (inc n))
        _ (loop [i 0 p (long p0)]
            (aset bs i p)
            (when (< i n) (let [[sz q] (rd-uleb in p)] (recur (inc i) (+ (long q) (long sz))))))
        raw (fn [id] (when-let [[_ c sz h] (sec id)] [(long h) (+ (long c) (long sz))]))
        ^Buf prefix (let [^Buf o (buf 4096)]
                 (.wa o in 0 8)
                 (when-let [[a b] (raw 1)] (.wa o in a (- b a)))
                 o)
        datacount (raw 12)
        k (max 1 (min k n))
        total (- (aget bs n) (aget bs 0))
        ;; cut points: the first body at or past each k-th of the bytes
        cuts (vec (distinct (concat [0]
                                    (for [j (range 1 k)]
                                      (let [target (+ (aget bs 0) (quot (* j total) k))]
                                        (loop [i 0] (if (and (< i n) (< (aget bs i) target)) (recur (inc i)) i))))
                                    [n])))
        piece (fn [^long a ^long b]
                (let [^Buf o (buf (+ (.size prefix) (- (aget bs b) (aget bs a)) 64))
                      ^Buf fo (buf 64) ^Buf co (buf (+ (- (aget bs b) (aget bs a)) 16))]
                  (.wa o (.raw ^Buf prefix) 0 (.size ^Buf prefix))
                  (uleb fo (- b a))
                  (loop [i a] (when (< i b) (uleb fo (aget ftypes i)) (recur (inc i))))
                  (.w o 3) (uleb o (.size fo)) (.wa o (.raw fo) 0 (.size fo))
                  (when-let [[x y] datacount] (.wa o in x (- (long y) (long x))))
                  (uleb co (- b a)) (.wa co in (aget bs a) (- (aget bs b) (aget bs a)))
                  (.w o 10) (uleb o (.size co)) (.wa o (.raw co) 0 (.size co))
                  (.functionBodies (.codeSection (parse (.bytes o) {:validate false :sections [1 3 10]})))))
        parts (mapv deref (mapv (fn [[a b]] (future (piece a b))) (partition 2 1 cuts)))
        bodies (into-array FunctionBody (mapcat seq parts))
        ^WasmModule meta @meta-f
        ts (.typeSection meta)]
    {:bodies bodies :nimp (function-imports meta)
     :nparams (fn [fi] (.size (.params (.getType ts (aget ftypes (int fi))))))}))

(defn- emit-range
  "the bodies [a, b) emitted in order into one buffer (each with its size prefix) with this range's own scratch
   streams -> [buf instructions-out instructions-in stats msz]"
  [^"[Lrun.endive.wasm.types.FunctionBody;" bodies a b level nparams free? maxlen size-hint]
  (let [a (long a) b (long b) maxlen (long maxlen) size-hint (long size-hint)
        ^Stream s (stream (inc maxlen)) ^Stream s2 (stream (inc (* 2 maxlen))) msz (long-array 4)
        ^Buf co (buf (+ size-hint 1024)) ^Buf body (buf 65536)]
    (loop [fi a nout 0 nin 0]
      (if (== fi b)
        [co nout nin (.stats s) msz]
        (let [^FunctionBody fb (aget bodies fi)]
          (.reset body)
          (let [k (long (emit-body! body fb level (nparams fi) free? s s2 msz))]
            (uleb co (.size body)) (.wa co (.raw body) 0 (.size body))
            (recur (inc fi) (+ nout k) (+ nin (.size ^java.util.List (.instructions fb))))))))))

(defn- cuts
  "k runs of [0, n) balanced by instruction count -> the boundaries [0 … n]"
  [^"[Lrun.endive.wasm.types.FunctionBody;" bodies ^long k]
  (let [n (alength bodies)
        w (long-array (inc n))]
    (dotimes [i n] (aset w (inc i) (+ (aget w i) (.size ^java.util.List (.instructions ^FunctionBody (aget bodies i))))))
    (vec (distinct (concat [0]
                           (for [j (range 1 k)]
                             (let [t (quot (* j (aget w n)) k)]
                               (loop [i 0] (if (and (< i n) (< (aget w i) t)) (recur (inc i)) i))))
                           [n])))))

(defn emit-parsed
  "emit over an already parsed module m (of the bytes in: a WasmModule or a model map); t0 the parse's start, or nil.
   The function bodies are emitted in k runs in parallel (k: vs.endive.emit.threads, else the processors; runs of a
   few hundred functions or fewer stay on this thread), each with its own scratch streams, and concatenated in order:
   the bytes do not depend on k (the rules and -O2's analysis are per function; sync-free is computed first)."
  [^bytes in m level t0]
  (let [t1 (System/nanoTime) t0 (or t0 t1)
        {:keys [bodies nimp nparams]} (model m)
        nimp (long nimp)
        ^booleans sf (when (>= level 2) (sync-free bodies nimp))
        free? (fn [^long f] (and sf (>= f nimp) (aget sf (int (- f nimp)))))
        ^"[Lrun.endive.wasm.types.FunctionBody;" bodies bodies
        n (alength bodies)
        maxlen (long (reduce max 0 (map (fn [^FunctionBody fb] (.size ^java.util.List (.instructions fb))) bodies)))
        ^Buf o (buf (+ (alength in) 1024))
        k (long (if-let [t (System/getProperty "vs.endive.emit.threads")] (parse-long t)
                  (if (< n 256) 1 (.availableProcessors (Runtime/getRuntime)))))
        secs (sections in)
        code-size (long (or (some (fn [[id _ sz]] (when (= id 10) sz)) secs) 0))
        runs (let [cs (cuts bodies (max 1 k))
                   job (fn [[a b]] (emit-range bodies a b level nparams free? maxlen (quot (* code-size (- (long b) (long a))) (max 1 n))))]
               (if (<= (count cs) 2)
                 [(job [0 n])]
                 (mapv deref (mapv (fn [r] (future (job r))) (partition 2 1 cs)))))
        st (long-array (count rule-names)) msz (long-array 4)
        nout (reduce + (map #(nth % 1) runs)) ninstr (reduce + (map #(nth % 2) runs))]
    (doseq [[_ _ _ ^longs s ^longs z] runs]
      (dotimes [i (alength st)] (aset st i (+ (aget st i) (aget s i))))
      (dotimes [i 4] (aset msz i (+ (aget msz i) (aget z i)))))
    (.wa o in 0 8)
    (doseq [[id c sz h] secs]
      (if (= id 10)
        (let [^Buf head (buf 16)]
          (uleb head n)
          (.w o 10)
          (uleb o (+ (.size head) (long (reduce + (map (fn [[^Buf co]] (.size co)) runs)))))
          (.wa o (.raw head) 0 (.size head))
          (doseq [[^Buf co] runs] (.wa o (.raw co) 0 (.size co))))
        (.wa o in (long h) (- (+ (long c) (long sz)) (long h)))))
    (let [^bytes out (.bytes o) t2 (System/nanoTime)
          rw (merge (stats-map st) (when (pos? (aget msz 3)) {:msize-def (aget msz 2) :msize-reuse (aget msz 3)}))
          code-in (some (fn [[id c sz]] (when (= id 10) (java.util.Arrays/copyOfRange in (int c) (int (+ c sz))))) secs)
          code-out (some (fn [[id c sz]] (when (= id 10) (java.util.Arrays/copyOfRange out (int c) (int (+ c sz))))) (sections out))]
      {:bytes out :functions n :instructions ninstr :instructions-out nout :level level :emit-threads (count runs)
       :rewrites (into (sorted-map) rw)
       :code-identical (java.util.Arrays/equals ^bytes code-in ^bytes code-out)
       :in-bytes (alength in) :out-bytes (alength out)
       :ms {:parse (/ (- t1 t0) 1e6) :emit (/ (- t2 t1) 1e6)}})))

(defn -main [& args]
  (let [level (cond (some #{"-O2"} args) 2 (some #{"-O"} args) 1 :else 0)
        [in & more] (remove #{"-O" "-O2"} args) o (apply hash-map more)]
    (when (or (nil? in) (nil? (get o "-o")))
      (println "usage: endive-wasm <in.wasm> -o <out.wasm> [-O | -O2] [--receipt <r.edn>]") (System/exit 2))
    (try
      (let [r (emit (Files/readAllBytes (Path/of ^String in (into-array String []))) level)]
        (Files/write (Path/of ^String (get o "-o") (into-array String [])) ^bytes (:bytes r)
                     ^"[Ljava.nio.file.OpenOption;" (into-array java.nio.file.OpenOption []))
        (let [rc (assoc (dissoc r :bytes) :in in :out (get o "-o")
                      ;; the digests cost ~70 ms of a cold miss: the CLI's receipt has them, emit-parsed does not
                      :in-sha256 (sha256 (Files/readAllBytes (Path/of ^String in (into-array String [])))) :out-sha256 (sha256 (:bytes r)))]
          (println (pr-str rc))
          (when-let [f (get o "--receipt")] (spit f (str (pr-str rc) "\n"))))
        (System/exit 0))
      (catch clojure.lang.ExceptionInfo e
        (println (str "endive-wasm: " (ex-message e)))
        (System/exit 1)))))

(defn emit-fast
  "emit with the module parsed by parse-chunked over the machine's processors (validation off: wasmtime validates the
   emitted module at compile); the bytes are those of emit (the harness checks it). A module parse-chunked cannot frame
   (no code section, say) falls back to endive's whole, validated parse."
  [^bytes in level]
  (let [t0 (System/nanoTime)
        m (try (parse-chunked in (if-let [k (System/getProperty "vs.endive.parse.pieces")] (parse-long k) (.availableProcessors (Runtime/getRuntime))))
               (catch Exception _ (parse in)))]
    (emit-parsed in m level t0)))
