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

;; ── instructions ──────────────────────────────────────────────────────────────────────────────────────────

(defn- opcode! [^ByteArrayOutputStream o ^OpCode op]
  (let [c (.opcode op)]
    (if (> c 0xff)
      (do (.write o (int (bit-shift-right c 8))) (uleb! o (bit-and c 0xff)))
      (.write o (int c)))))

(defn- encode!
  "encode the instruction op + operands (per OpCode/signature) onto o"
  [^ByteArrayOutputStream o ^OpCode op ^longs ops]
  (let [sig (vec (OpCode/signature op))]
    (opcode! o op)
    (loop [i 0 k 0]
      (when (< i (count sig))
        (let [e (nth sig i)]
          (condp = e
            WasmEncoding/VARUINT (do (uleb! o (aget ops k)) (recur (inc i) (inc k)))
            WasmEncoding/VARSINT32 (do (sleb! o (aget ops k)) (recur (inc i) (inc k)))
            WasmEncoding/VARSINT64 (do (sleb! o (aget ops k)) (recur (inc i) (inc k)))
            WasmEncoding/FLOAT32 (do (le! o (aget ops k) 4) (recur (inc i) (inc k)))
            WasmEncoding/FLOAT64 (do (le! o (aget ops k) 8) (recur (inc i) (inc k)))
            WasmEncoding/BYTE (do (.write o (int (aget ops k))) (recur (inc i) (inc k)))
            WasmEncoding/BLOCK_TYPE (do (block-type! o (aget ops k)) (recur (inc i) (inc k)))
            ;; MEMARG: [align offset memidx]; memidx 0 is the single memory (bit 6 of align marks another)
            WasmEncoding/MEMARG (let [mi (aget ops (+ k 2))]
                                  (if (zero? mi)
                                    (do (uleb! o (aget ops k)) (uleb! o (aget ops (inc k))))
                                    (do (uleb! o (bit-or (aget ops k) 64)) (uleb! o mi) (uleb! o (aget ops (inc k)))))
                                  (recur (inc i) (+ k 3)))
            ;; VEC_VARUINT (br_table): the label vector, then the default as the signature's next VARUINT;
            ;; endive keeps them flat, the default last
            WasmEncoding/VEC_VARUINT (let [n (- (alength ops) k (- (count sig) i 1))]
                                       (uleb! o n)
                                       (dotimes [j n] (uleb! o (aget ops (+ k j))))
                                       (recur (inc i) (+ k n)))
            ;; VEC_CATCH (try_table): count, then per catch kind + (tag) + label, flat in the operands
            WasmEncoding/VEC_CATCH (let [n (aget ops k)]
                                     (uleb! o n)
                                     (recur (inc i)
                                            (loop [j 0 q (inc k)]
                                              (if (= j n) q
                                                  (let [kind (aget ops q)]
                                                    (.write o (int kind))
                                                    (if (< kind 2)
                                                      (do (uleb! o (aget ops (inc q))) (uleb! o (aget ops (+ q 2))) (recur (inc j) (+ q 3)))
                                                      (do (uleb! o (aget ops (inc q))) (recur (inc j) (+ q 2)))))))))
            (throw (ex-info (str "endive-wasm: " op " carries a " e " immediate this backend does not encode")
                            {:type :endive-wasm/unsupported :op (str op)}))))))))

;; ── the first JIT passes (-O): peephole rewrites over endive's instruction stream ──────────────────────────────
;; Each rule rewrites the TAIL of the instructions emitted so far, so a rewrite that exposes another (a fold whose
;; result folds again) is taken at once. Every rule is stack-neutral and touches no control instruction except as
;; the consumer it keeps (br_if / if), so block structure, branch targets and types are unchanged. No rule removes a
;; side effect or a trap: div / rem / loads / calls are never folded.

(def ^:private i32-fold
  {OpCode/I32_ADD + OpCode/I32_SUB - OpCode/I32_MUL * OpCode/I32_AND bit-and OpCode/I32_OR bit-or OpCode/I32_XOR bit-xor
   OpCode/I32_SHL (fn [a b] (bit-shift-left a (bit-and b 31)))
   OpCode/I32_SHR_S (fn [a b] (bit-shift-right (long (unchecked-int a)) (bit-and b 31)))
   OpCode/I32_SHR_U (fn [a b] (unsigned-bit-shift-right (bit-and a 0xffffffff) (bit-and b 31)))})

(def ^:private i64-fold
  {OpCode/I64_ADD unchecked-add OpCode/I64_SUB unchecked-subtract OpCode/I64_MUL unchecked-multiply
   OpCode/I64_AND bit-and OpCode/I64_OR bit-or OpCode/I64_XOR bit-xor
   OpCode/I64_SHL (fn [a b] (bit-shift-left a (bit-and b 63)))
   OpCode/I64_SHR_S (fn [a b] (bit-shift-right a (bit-and b 63)))
   OpCode/I64_SHR_U (fn [a b] (unsigned-bit-shift-right a (bit-and b 63)))})

;; x op 0 = x
(def ^:private zero-identity #{OpCode/I32_ADD OpCode/I32_SUB OpCode/I32_OR OpCode/I32_XOR OpCode/I32_SHL OpCode/I32_SHR_S OpCode/I32_SHR_U
                               OpCode/I64_ADD OpCode/I64_SUB OpCode/I64_OR OpCode/I64_XOR OpCode/I64_SHL OpCode/I64_SHR_S OpCode/I64_SHR_U})
(def ^:private pure-push #{OpCode/LOCAL_GET OpCode/GLOBAL_GET OpCode/I32_CONST OpCode/I64_CONST OpCode/F32_CONST OpCode/F64_CONST})

(defn- i32c [v] [OpCode/I32_CONST (long-array [(long (unchecked-int v))])])
(defn- i64c [v] [OpCode/I64_CONST (long-array [(long v)])])
(defn- op-of [x] (first x))
(defn- arg0 ^long [x] (aget ^longs (second x) 0))

(defn- rewrite
  "the rewritten tail [k replacement rule] for out (a vector of [op operands]) or nil"
  [out]
  (let [n (count out) at (fn [i] (nth out (- n i))) a (at 1)
        b (when (>= n 2) (at 2)) c (when (>= n 3) (at 3)) d (when (>= n 4) (at 4))
        oa (op-of a) ob (some-> b op-of) oc (some-> c op-of)]
    (cond
      (= oa OpCode/NOP) [1 [] :nop]
      (and (= oa OpCode/DROP) (pure-push ob)) [2 [] :pure-drop]
      (and (= oa OpCode/DROP) (= ob OpCode/LOCAL_TEE)) [2 [[OpCode/LOCAL_SET (second b)]] :tee-drop]
      (and (= oa OpCode/LOCAL_GET) (= ob OpCode/LOCAL_SET) (= (arg0 a) (arg0 b))) [2 [[OpCode/LOCAL_TEE (second b)]] :set-get]
      (and (i32-fold oa) (= ob OpCode/I32_CONST) (= oc OpCode/I32_CONST)) [3 [(i32c ((i32-fold oa) (arg0 c) (arg0 b)))] :fold-i32]
      (and (i64-fold oa) (= ob OpCode/I64_CONST) (= oc OpCode/I64_CONST)) [3 [(i64c ((i64-fold oa) (arg0 c) (arg0 b)))] :fold-i64]
      (and (zero-identity oa) (#{OpCode/I32_CONST OpCode/I64_CONST} ob) (zero? (arg0 b))
           (= (str ob) (str/replace (str oa) #"_.*" "_CONST"))) [2 [] :identity-0]
      (and (#{OpCode/I32_MUL OpCode/I64_MUL} oa) (#{OpCode/I32_CONST OpCode/I64_CONST} ob) (= 1 (arg0 b))
           (= (str ob) (str/replace (str oa) #"_.*" "_CONST"))) [2 [] :identity-1]
      (and (= oa OpCode/I32_EQ) (= ob OpCode/I32_CONST) (zero? (arg0 b))) [2 [[OpCode/I32_EQZ (long-array 0)]] :eq0]
      (and (= oa OpCode/I64_EQ) (= ob OpCode/I64_CONST) (zero? (arg0 b))) [2 [[OpCode/I64_EQZ (long-array 0)]] :eq0]
      (and (= oa OpCode/I32_EQZ) (= ob OpCode/I32_CONST)) [2 [(i32c (if (zero? (arg0 b)) 1 0))] :fold-eqz]
      (and (= oa OpCode/I64_EXTEND_I32_S) (= ob OpCode/I32_CONST)) [2 [(i64c (arg0 b))] :fold-extend]
      (and (= oa OpCode/I64_EXTEND_I32_U) (= ob OpCode/I32_CONST)) [2 [(i64c (bit-and (arg0 b) 0xffffffff))] :fold-extend]
      ;; a condition's double negation / != 0 before its consumer
      (and (#{OpCode/BR_IF OpCode/IF} oa) (= ob OpCode/I32_EQZ) (= oc OpCode/I32_EQZ)) [3 [a] :cond-eqz-eqz]
      (and (#{OpCode/BR_IF OpCode/IF} oa) (= ob OpCode/I32_NE) (= oc OpCode/I32_CONST) (zero? (arg0 c))) [3 [a] :cond-ne0]
      ;; a br_if on constant 0 is never taken
      (and (= oa OpCode/BR_IF) (= ob OpCode/I32_CONST) (zero? (arg0 b))) [2 [] :br-if-0]
      ;; (x + a) + b = x + (a + b), wrapping
      (and (= oa OpCode/I32_ADD) (= ob OpCode/I32_CONST) (= oc OpCode/I32_ADD) d (= (op-of d) OpCode/I32_CONST))
      [4 [(i32c (+ (arg0 d) (arg0 b))) [OpCode/I32_ADD (long-array 0)]] :reassoc-add]
      :else nil)))

(defn optimize
  "[op operands] vector -> [optimized vector, {rule count}]"
  [instrs]
  (loop [[x & more :as xs] instrs out [] stats {}]
    (if (empty? xs)
      [out stats]
      (let [[out stats] (loop [out (conj out x) stats stats]
                          (if-let [[k rep rule] (rewrite out)]
                            (recur (into (subvec out 0 (- (count out) k)) rep) (update stats rule (fnil inc 0)))
                            [out stats]))]
        (recur more out stats)))))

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

(def ^:private kills-cache
  #{OpCode/CALL OpCode/CALL_INDIRECT OpCode/CALL_REF OpCode/RETURN_CALL OpCode/RETURN_CALL_INDIRECT OpCode/RETURN_CALL_REF
    OpCode/MEMORY_GROW})

(def ^:private never-free
  #{OpCode/MEMORY_GROW OpCode/CALL_INDIRECT OpCode/CALL_REF OpCode/RETURN_CALL_INDIRECT OpCode/RETURN_CALL_REF})

(defn sync-free
  "the defined functions (by index into the code section) that can neither grow memory nor synchronise, transitively:
   no memory.grow, no 0xFE atomic, no indirect or ref call, no call to an import (a host function may do anything), and
   calls only to functions that are themselves sync-free (the greatest fixpoint: a recursive cycle of otherwise free
   functions is free) -> a boolean array"
  [bodies ^long nimports]
  (let [n (count bodies)
        info (mapv (fn [^FunctionBody fb]
                     (reduce (fn [[bad cs] ^Instruction i]
                               (let [op (.opcode i)]
                                 (cond (or (never-free op) (= 0xfe (bit-shift-right (.opcode op) 8))) [true cs]
                                       (#{OpCode/CALL OpCode/RETURN_CALL} op)
                                       (let [f (.operand i 0)] (if (< f nimports) [true cs] [bad (conj cs (- f nimports))]))
                                       :else [bad cs])))
                             [false #{}] (.instructions fb)))
                   bodies)
        callers (reduce (fn [m [i [_ cs]]] (reduce (fn [m c] (update m c (fnil conj []) i)) m cs)) {} (map-indexed vector info))
        free (boolean-array n true)]
    (loop [work (vec (keep-indexed (fn [i [bad _]] (when bad i)) info))]
      (if (empty? work)
        free
        (let [i (peek work) work (pop work)]
          (if (aget free i)
            (do (aset free i false) (recur (into work (get callers i))))
            (recur work)))))))

(defn- kills?
  "does op end the cache? a call to a sync-free defined function (free?, by function index) does not"
  [^OpCode op ^longs ops free?]
  (cond (#{OpCode/CALL OpCode/RETURN_CALL} op) (not (free? (aget ops 0)))
        :else (or (kills-cache op) (= 0xfe (bit-shift-right (.opcode op) 8)))))

(defn cache-memory-size
  "[op operands] vector, the index a new i32 local gets -> [vector, {:msize-def n :msize-reuse n}] (the vector unchanged,
   and no local needed, when nothing is reused)"
  [xs local free?]
  (let [loc (long-array [local])]
    (loop [i 0 out (transient []) valid false frames [] defs 0 reuses 0]
      (if (= i (count xs))
        (if (zero? reuses) [xs {}] [(persistent! out) {:msize-def defs :msize-reuse reuses}])
        (let [[^OpCode op ^longs ops :as x] (nth xs i)]
          (cond
            (and (= op OpCode/MEMORY_SIZE) (zero? (aget ops 0)))
            (if valid
              (recur (inc i) (conj! out [OpCode/LOCAL_GET loc]) true frames defs (inc reuses))
              (recur (inc i) (-> out (conj! x) (conj! [OpCode/LOCAL_TEE loc])) true frames (inc defs) reuses))

            (kills? op ops free?)
            (recur (inc i) (conj! out x) false (mapv (fn [f] (assoc f :dirty true)) frames) defs reuses)

            (#{OpCode/BLOCK OpCode/IF OpCode/TRY_TABLE} op)
            (recur (inc i) (conj! out x) valid (conj frames {:entry valid :dirty false}) defs reuses)

            (= op OpCode/LOOP)
            (recur (inc i) (conj! out x) false (conj frames {:entry valid :dirty false}) defs reuses)

            (= op OpCode/ELSE)
            (recur (inc i) (conj! out x) (:entry (peek frames)) frames defs reuses)

            (= op OpCode/END)
            (if (empty? frames)
              (recur (inc i) (conj! out x) false frames defs reuses)   ; the function's end
              (let [f (peek frames)]
                (recur (inc i) (conj! out x) (and (:entry f) (not (:dirty f))) (pop frames) defs reuses)))

            :else (recur (inc i) (conj! out x) valid frames defs reuses)))))))

(defn- locals! [^ByteArrayOutputStream o ^FunctionBody fb extra]
  (let [runs (reduce (fn [acc t] (if (and (seq acc) (= t (first (peek acc))))
                                   (conj (pop acc) [t (inc (second (peek acc)))])
                                   (conj acc [t 1])))
                     [] (concat (.localTypes fb) extra))]
    (uleb! o (count runs))
    (doseq [[t n] runs] (uleb! o n) (.write o (int (vt-byte t))))))

(defn- emit-body
  "a function body (nparams: its type's parameter count) -> [its bytes, instructions emitted, {rule count}]; level 1
   (-O) runs optimize, level 2 (-O2) optimize then cache-memory-size"
  [^FunctionBody fb level nparams free?]
  (let [o (ByteArrayOutputStream.)
        xs (mapv (fn [^Instruction i] [(.opcode i) (.operands i)]) (.instructions fb))
        [xs stats] (if (>= level 1) (optimize xs) [xs {}])
        [xs s2] (if (>= level 2) (cache-memory-size xs (+ nparams (count (.localTypes fb))) free?) [xs {}])
        stats (merge stats s2)]
    (locals! o fb (if (seq s2) [ValType/I32] []))
    (doseq [[op ops] xs] (encode! o op ops))
    [(.toByteArray o) (count xs) stats]))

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

(defn parse
  "module bytes -> endive's model (run.endive.wasm.Parser/parse)"
  ^WasmModule [^bytes in] (Parser/parse in))

(defn emit
  "module bytes -> {:bytes emitted :functions n :instructions n :code-identical bool :ms {...}}; level 1 (-O) or 2 (-O2) runs the passes
   (:instructions-out and :rewrites then count them)"
  ([in] (emit in 0))
  ([^bytes in level]
   (let [t0 (System/nanoTime) m (parse in)]
     (emit-parsed in m level t0))))

(defn emit-parsed
  "emit over an already parsed module m (of the bytes in); t0 the parse's start, or nil"
  [^bytes in ^WasmModule m level t0]
  (let [t1 (System/nanoTime) t0 (or t0 t1)
        bodies (.functionBodies (.codeSection m))
        nimp (long (count (filter (fn [k] (= "FUNCTION" (str (.importType (.getImport (.importSection m) (int k)))))) (range (.importCount (.importSection m))))))
        ^booleans sf (when (>= level 2) (sync-free bodies nimp))
        free? (fn [f] (and sf (>= f nimp) (aget sf (int (- f nimp)))))
        o (ByteArrayOutputStream.)
        ninstr (atom 0) nout (atom 0) rw (atom {})]
    (.write o in 0 8)
    (doseq [[id c sz h] (sections in)]
      (if (= id 10)
        (let [co (ByteArrayOutputStream.)]
          (uleb! co (alength bodies))
          (doseq [[fi ^FunctionBody fb] (map-indexed vector bodies)]
            (let [np (.size (.params (.getFunctionType (.functionSection m) (int fi) (.typeSection m))))
                  [^bytes bb k stats] (emit-body fb level np free?)]
              (swap! ninstr + (count (.instructions fb))) (swap! nout + k) (swap! rw (fn [m] (merge-with + m stats)))
              (uleb! co (alength bb)) (.write co bb 0 (alength bb))))
          (let [cb (.toByteArray co)]
            (.write o 10) (uleb! o (alength cb)) (.write o cb 0 (alength cb))))
        (.write o in (int h) (int (- (+ c sz) h)))))
    (let [out (.toByteArray o) t2 (System/nanoTime)
          code-in (some (fn [[id c sz]] (when (= id 10) (java.util.Arrays/copyOfRange in (int c) (int (+ c sz))))) (sections in))
          code-out (some (fn [[id c sz]] (when (= id 10) (java.util.Arrays/copyOfRange out (int c) (int (+ c sz))))) (sections out))]
      {:bytes out :functions (alength bodies) :instructions @ninstr :instructions-out @nout :level level
       :rewrites (into (sorted-map) @rw)
       :code-identical (java.util.Arrays/equals ^bytes code-in ^bytes code-out)
       :in-sha256 (sha256 in) :out-sha256 (sha256 out) :in-bytes (alength in) :out-bytes (alength out)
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
        (let [rc (assoc (dissoc r :bytes) :in in :out (get o "-o"))]
          (println (pr-str rc))
          (when-let [f (get o "--receipt")] (spit f (str (pr-str rc) "\n"))))
        (System/exit 0))
      (catch clojure.lang.ExceptionInfo e
        (println (str "endive-wasm: " (ex-message e)))
        (System/exit 1)))))
