(ns vs.host.endive-wasm
  "Track A (John, 2026-11-30 10:09 AM ET): a wasm-EMITTING backend for endive — the first working path.
   endive's frontend parses the module (run.endive.wasm.Parser: types, imports, the per-function instruction
   stream with operands and immediates, AnnotatedInstruction); this backend emits a wasm module from that
   model instead of JVM bytecode, and the host (wasmtime: `vs.host.jvm` in this JVM through FFM, or the
   wasmtime CLI) compiles and instantiates the emitted module.

     clojure -M:endive-wasm <in.wasm> -o <out.wasm> [--receipt <r.edn>]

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
  (:import [java.io ByteArrayOutputStream]
           [java.nio.file Files Path]
           [java.security MessageDigest]
           [run.endive.wasm Parser WasmModule]
           [run.endive.wasm.types AnnotatedInstruction FunctionBody Instruction OpCode ValType WasmEncoding]))

(set! *warn-on-reflection* true)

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
  "encode instruction ins (opcode + operands, per OpCode/signature) onto o"
  [^ByteArrayOutputStream o ^Instruction ins]
  (let [op (.opcode ins) sig (vec (OpCode/signature op)) ops (.operands ins)]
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

(defn- locals! [^ByteArrayOutputStream o ^FunctionBody fb]
  (let [runs (reduce (fn [acc t] (if (and (seq acc) (= t (first (peek acc))))
                                   (conj (pop acc) [t (inc (second (peek acc)))])
                                   (conj acc [t 1])))
                     [] (.localTypes fb))]
    (uleb! o (count runs))
    (doseq [[t n] runs] (uleb! o n) (.write o (int (vt-byte t))))))

(defn- emit-body ^bytes [^FunctionBody fb]
  (let [o (ByteArrayOutputStream.)]
    (locals! o fb)
    (doseq [ins (.instructions fb)] (encode! o ins))
    (.toByteArray o)))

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

(defn emit
  "module bytes -> {:bytes emitted :functions n :instructions n :code-identical bool :ms {...}}"
  [^bytes in]
  (let [t0 (System/nanoTime)
        ^WasmModule m (Parser/parse in)
        t1 (System/nanoTime)
        bodies (.functionBodies (.codeSection m))
        o (ByteArrayOutputStream.)
        ninstr (atom 0)]
    (.write o in 0 8)
    (doseq [[id c sz h] (sections in)]
      (if (= id 10)
        (let [co (ByteArrayOutputStream.)]
          (uleb! co (alength bodies))
          (doseq [^FunctionBody fb bodies]
            (let [bb (emit-body fb)]
              (swap! ninstr + (count (.instructions fb)))
              (uleb! co (alength bb)) (.write co bb 0 (alength bb))))
          (let [cb (.toByteArray co)]
            (.write o 10) (uleb! o (alength cb)) (.write o cb 0 (alength cb))))
        (.write o in (int h) (int (- (+ c sz) h)))))
    (let [out (.toByteArray o) t2 (System/nanoTime)
          code-in (some (fn [[id c sz]] (when (= id 10) (java.util.Arrays/copyOfRange in (int c) (int (+ c sz))))) (sections in))
          code-out (some (fn [[id c sz]] (when (= id 10) (java.util.Arrays/copyOfRange out (int c) (int (+ c sz))))) (sections out))]
      {:bytes out :functions (alength bodies) :instructions @ninstr
       :code-identical (java.util.Arrays/equals ^bytes code-in ^bytes code-out)
       :in-sha256 (sha256 in) :out-sha256 (sha256 out) :in-bytes (alength in) :out-bytes (alength out)
       :ms {:parse (/ (- t1 t0) 1e6) :emit (/ (- t2 t1) 1e6)}})))

(defn -main [& args]
  (let [[in & more] args o (apply hash-map more)]
    (when (or (nil? in) (nil? (get o "-o")))
      (println "usage: endive-wasm <in.wasm> -o <out.wasm> [--receipt <r.edn>]") (System/exit 2))
    (try
      (let [r (emit (Files/readAllBytes (Path/of ^String in (into-array String []))))]
        (Files/write (Path/of ^String (get o "-o") (into-array String [])) ^bytes (:bytes r)
                     ^"[Ljava.nio.file.OpenOption;" (into-array java.nio.file.OpenOption []))
        (let [rc (assoc (dissoc r :bytes) :in in :out (get o "-o"))]
          (println (pr-str rc))
          (when-let [f (get o "--receipt")] (spit f (str (pr-str rc) "\n"))))
        (System/exit 0))
      (catch clojure.lang.ExceptionInfo e
        (println (str "endive-wasm: " (ex-message e)))
        (System/exit 1)))))
