(ns vs.tool.dsl-backend
  "dsl-backend.vs — the parity driver of the IR → wasm-DSL backend (vs.wasm.backend, VS-DSL phase 4). Compiled by the
   artifact and linked over the builder (it names the compiler's namespaces), run under wasmtime with vs/ preopened as
   `/`:

     dsl-backend.wasm <prelude.vs | -> <source.vs> <out-dir> <first-root> [<window> [gapcheck]]

   Reads the prelude (the CLI's composed prelude for the source — clojure.test's runtime, the required libraries'
   sources, the carried namespaces' value defs: scripts/vs-wasm-leg --print-argv names it — or `-` for none) and the
   source, and runs the compiler's own stages on it as the builder's compile verb does — read
   (vs.reader/read-string-all), analyze form by form with the ns context threaded (vs.analyzer-scope/parse-ns-form,
   vs.analyzer/vs-analyze, opts {allowUnresolved true}), IR (vs.ir/vs-emit-ir-inner) — then, for every top-level IR
   root from <first-form> on (a top-level `do` unrolled), takes the input the UNI frame is handed on the link path
   (boot.wat $e4_emit: a fn def's IRFn itself; any other root, a value def's init included, wrapped as `(fn [] root)`):

     1. the DSL backend frames it (vs.wasm.backend/uni-module, gap-mode 1): a `(wasm/module …)` form, or its gap — the
        thrown {:dsl-gap why} this driver catches (a gap is never a trip). The form is rebuilt as lists and vectors
        (as-lists: vs-to-wat refuses a list form and a vector form, the backend's own representation), written as
        <out>/d<k>.vs (pr-str) and transpiled by vs.wasm.transpile/vs-to-wat to <out>/d<k>.wat;
     2. only when the backend framed it, the current UNI framer — the byte emitter: vs.jit.runtime-abi/wuni-module-for
        under VS_UNI_FRAME=bytes, which toolchain/dsl-backend-parity passes (a builder before the flip has no other) —
        frames the SAME node in this process, into a fresh 'WBUF' record; its bytes are written as <out>/o<k>.wasm. A trip here is a
        divergence (the backend framed a node the current frame gaps on); it kills the process, and the driver's last
        `F <k>` line names the node, so toolchain/dsl-backend-parity restarts past it.

   The prelude's forms are analyzed (in order, the ns context threaded through them as through the file's) and never
   emitted; roots are counted over the source's forms only. `A <form>` is printed before each source form is analyzed
   (a trip in analysis is then attributable). One line per root on stdout: `F <k> <form> <typekey>` before it, then `D <k> <bytes of WAT>` or
   `G <k> <why>` (the backend's gap); after a D, `E <k> <bytes>` (the form written by vs.wasm.encode, <out>/e<k>.wasm)
   or `EE <k> <why>` (its refusal), then `O <k> <bytes>` (the current frame's module); after a dsl-surface G, the root
   framed again under gap-mode 2 (as the builder frames it) and written by the encoder, `SE <k> <bytes>`
   (<out>/se<k>.wasm), beside the current frame's `SO <k> <bytes>` (<out>/so<k>.wasm). Both modules see one
   process's interned leaves, so their i32.const leaf operands agree. The comparison is toolchain/dsl-parity.py's.

   <window> (default 50) bounds the roots one process frames: state accumulates across roots in one process (a
   root can trap ~200 roots into a run and frame at parity in a fresh one), so having framed <window> roots from
   <first-root> on, the driver prints `N <next-root>` instead of framing the next one, analyzes no further form, and
   exits 0; toolchain/dsl-backend-parity restarts it at <next-root> (re-analyzing the forms before it, unframed).

   `gapcheck` checks a gap's claim: where the backend gaps, the current framer frames the same node too. The current
   frame's own gap is a trip (the unresolved vs.jit-wasm/emit-gap), so a root whose gap is the current frame's ends the
   process there; `Q <k> <bytes>` instead says the current frame framed a root the backend gapped on — an arm still to
   port, whatever its gap says. The parity script runs it one root per process over the roots that gapped."
  (:require [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as asc]
            [vs.ir :as ir]
            [vs.jit-wasm :as jw]
            [vs.jit.runtime-abi :as ra]
            [vs.jit.wasm-builder :as wb]
            [vs.wasm.transpile :as tp]
            [vs.wasm.backend :as be]
            [vs.wasm.encode :as enc]
            [vs.toolchain.bytes :as b]))

(def ndo 0x4e444f20)
(def ndef 0x4e444546)
(def nfn 0x4e464e20)

(defn irfn0
  "(fn [] body) as an IRFn node — program-runtime.wat $irfn0's layout: params an empty 'list' form, body, meta 0,
   selfSlot 0, variadic 0"
  [body]
  (let [p (frame-create 0x6c697374 0)
        n (frame-create nfn 5)]
    (frame-set-slot-offset n 0 p)
    (frame-set-slot-offset n 1 body)
    (frame-set-slot-int n 2 0)
    (frame-set-slot-int n 3 0)
    (frame-set-slot-int n 4 0)
    n))

(defn frame-input
  "the node the UNI frame is handed for a root (boot.wat $e4_emit, the link path)"
  [nd]
  (if (= (jw/ir-type-key nd) ndef)
    (let [init (jw/ir-get nd "init")]
      (if (and (not (nil? init)) (= (jw/ir-type-key init) nfn)) init (irfn0 init)))
    (irfn0 nd)))

(defn mb-bytes
  "the 'WBUF' record's bytes as a byte string"
  [mb]
  (let [n (wb/wasm-buffer-length mb)
        buf (b/leaf n)]
    (loop [i 0] (when (< i n) (b/put8 buf i (wb/-wasm-buffer-slab-byte-at mb i)) (recur (inc i))))
    buf))

;; the node tags program-runtime $ma_walk reads (decimal, as it writes them): IRLocal, IRCall, IRSymRef
(def NLOC 1313623875)
(def NCAL 1313030476)
(def NSYM 1314085197)

(defn- walkable?
  "program-runtime $pw_ok: an IR node or a 'list' form block, not one of the four it does not walk into"
  [x]
  (and (or (jw/-ir-slab-list? x) (jw/-ir-node-block? x))
       (let [tk (jw/-ir-slab-type-key x)]
         (not (or (= tk 1313952800) (= tk 1313622356) (= tk 1314280006) (= tk 1313755936))))))

(defn- self-name-walk
  "program-runtime $ma_walk over x, as $masplit runs it on each arity of a multi-arity def: a ref to the def's self slot
   ss becomes an IRSymRef of the def's name nm — a call resolved by (name, arity) at the link — unless it is the callee
   of a call of np args (np: this arity's) outside a nested fn, the one self-call the frames emit as `call $entry`. A
   nested fn is walked with in? set. $co_drop (the slot taken out of a nested fn's closedOver) is not mirrored."
  [x ss nm np in?]
  (when (and (walkable? x) (not (= (jw/-ir-slab-type-key x) NLOC)))
    (let [call? (= (jw/-ir-slab-type-key x) NCAL)
          n (frame-count x)]
      (loop [i 0]
        (when (< i n)
          (when (> (frame-slot-int x (int i)) 65535)   ;; $irnode_p / $irlist_p: a raw scalar is no block
            (let [c (frame-slot-offset x (int i))]          ;; (the index form of -ir-slab-nth)
              (if (and (jw/-ir-node-block? c) (= (jw/-ir-slab-type-key c) NLOC))
                (when (and (= (frame-slot-int c 0) ss)
                           (or (not call?) (not (= i 0)) in? (not (= (jw/ir-count (frame-slot-offset x 1)) np))))
                  (let [s (frame-create NSYM 1)]
                    (frame-set-slot-int s 0 nm)
                    (frame-set-slot-offset x (int i) s)))
                (self-name-walk c ss nm np (or in? (and (jw/-ir-node-block? c) (= (jw/-ir-slab-type-key c) nfn)))))))
          (recur (inc i)))))))

(defn- arity-roots
  "a MULTI-ARITY fn def's arities, each a def root of its own, as boot.wat $e4_emit's split hands them to the frames
   (program-runtime $masplit-all under `link`: one def per arity, each arity's sibling-arity self-calls the def's name),
   so the frames are only ever handed one arity's IRFn. MEASURED before (EM1 B3): the driver handed the UNI frame the
   unsplit IRFn — its params nil, its body the arities' 'list' — and both frames gapped on `w5-emit-typed: type
   1818850164`, eve.map's five `hash-map-from-header`-like roots (the spike's \"list-literal roots\"); split by its
   arities alone, two of them kept a sibling-arity self-call that vs2wat refused (`entry: arity mismatch`). Not
   mirrored: $masplit's private names for a rest arity and a wide one (both frames see the same name), $masplit_deep
   and $lfhoist. A single-arity def, a quoted list and any other node are themselves."
  [nd]
  (let [init (if (= (jw/ir-type-key nd) ndef) (jw/ir-get nd "init") nil)]
    (if (and (not (nil? init)) (= (jw/ir-type-key init) nfn) (nil? (jw/ir-get init "params")))
      (let [ars (jw/ir-get init "body")
            n (if (nil? ars) 0 (jw/ir-count ars))
            ss (frame-slot-int init 3)                           ;; IRFn [params body meta selfSlot variadic]
            nm (frame-slot-int nd 0)]                            ;; IRDef [nameId init meta]
        (loop [i 0 out []]
          (if (< i n)
            (let [a (jw/ir-nth ars i)
                  d (frame-create ndef 3)]
              (when (< ss 0)
                (self-name-walk (frame-slot-offset a 1) ss nm (jw/ir-count (frame-slot-offset a 0)) false))
              (frame-set-slot-int d 0 nm)
              (frame-set-slot-offset d 1 a)
              (frame-set-slot-offset d 2 0)
              (recur (inc i) (conj out d)))
            out)))
      [nd])))

(defn roots
  "the top-level IR roots of one form's IR node, a top-level `do` unrolled, a multi-arity def split by its arities"
  [nd]
  (if (= (jw/ir-type-key nd) ndo)
    (let [fs (jw/ir-get nd "forms")
          n (if (nil? fs) 0 (jw/ir-count fs))]
      (loop [i 0 out []] (if (< i n) (recur (inc i) (into out (roots (jw/ir-nth fs i)))) out)))
    (arity-roots nd)))

(defn frame
  "the backend's module for the frame input fin under gap-mode m (1: vs-to-wat's surface, 2: the encoder's), or its gap
   value — a program catches the backend's thrown {:dsl-gap why} (vs.wasm.backend: in the builder a gap is the frame's
   own)"
  [fin m]
  (reset! be/gap-mode m)
  (try (be/uni-module fin) (catch :default e (if (be/gap? e) e (throw e)))))

(defn as-lists
  "the backend's form with every list form (vs.compiler-utils: vs.form-runtime/isList, not seq?) rebuilt as a list and
   every vector form (vs.form-runtime/isVector, not vector?) as a vector — what vs.wasm.transpile/vs-to-wat reads; vectors
   and maps keep their elements' conversion"
  [f]
  (cond (vs.form-runtime/isList f) (apply list (map as-lists (mapv (fn [i] (nth f i)) (range (count f)))))
        (vs.form-runtime/isVector f) (mapv (fn [i] (as-lists (vs.form-runtime/formNth f i))) (range (vs.form-runtime/formCount f)))
        (vector? f) (mapv as-lists f)
        (map? f) (into {} (map (fn [[k v]] [k (as-lists v)]) f))
        :else f))

(defn encode
  "the encoder's bytes for the form r, or its refusal (a thrown {:encode why}) as a string"
  [r]
  (let [me (wb/wasm-buf-new)
        why (try (enc/write-uni-module! me r) nil
                 (catch :default e (if (map? e) (str (:encode e)) (str (ex-message e)))))]
    (if (nil? why) [(mb-bytes me) nil] [nil why])))

(defn- analyze-all
  "the analyzed IR of each form, the ns context threaded; mark prints `A <form>` before each (the source, not the
   prelude). Calls (f i node) per form; a truthy answer stops the walk (the driver's window is full)."
  [forms sc nsc0 opts mark f]
  (let [n (count forms)]
    (loop [i 0 nsc nsc0]
      (if (< i n)
        (let [fm (nth forms i)
              _ (when mark (println "A" i))
              c (asc/parse-ns-form fm)
              nsc2 (if (nil? c) nsc c)
              node (ir/vs-emit-ir-inner (an/vs-analyze fm sc nsc2 opts))]
          (if (f i node) nsc2 (recur (inc i) nsc2)))
        nsc))))

(let [[pre src out first-root window gapcheck] *command-line-args*
      start (if (nil? first-root) 0 (js/parseInt first-root 10))
      win (if (nil? window) 50 (max 1 (js/parseInt window 10)))
      gck (= gapcheck "gapcheck")
      _ (b/init-bytes!)
      sc (asc/sc-new)
      ;; the 'map ' record the reader builds — the receiver the h.g allowUnresolved row serves, as $dopts0's
      opts (first (rd/read-string-all "{\"allowUnresolved\" true}" nil))
      nsc0 (if (= pre "-") (asc/nsc-new nil)
               (analyze-all (rd/read-string-all (slurp pre) nil) sc (asc/nsc-new nil) opts false (fn [i node] nil)))
      kc (atom 0)
      nf (atom 0)]
  (analyze-all (rd/read-string-all (slurp src) nil) sc nsc0 opts true
    (fn [i node]
      (let [rs (roots node)]
        (loop [j 0]
          (if (>= j (count rs))
            false
            (let [kk @kc]
              (if (and (>= kk start) (>= @nf win))
                (do (println "N" kk) true)
                (do
                  (swap! kc inc)
                  (when (>= kk start)
                    (swap! nf inc)
                    (let [nd (nth rs j)
                          fin (frame-input nd)]
                      (println "F" kk i (jw/ir-type-key nd))
                      (let [r (frame fin 1)]
                        (if (be/gap? r)
                          (do (println "G" kk (be/gap-why r))
                              ;; a dsl-surface gap: vs-to-wat cannot spell the form, the encoder can — framed under
                              ;; gap-mode 2 (as the builder frames it), its bytes against the current frame's
                              (when (= "dsl-surface:" (subs (str (be/gap-why r)) 0 (min 12 (count (str (be/gap-why r))))))
                                (let [r2 (frame fin 2)]
                                  (when (not (be/gap? r2))
                                    (let [[bs why] (encode r2)]
                                      (if (nil? why)
                                        (do (spit (str out "/se" kk ".wasm") bs) (println "SE" kk (vs.core/byte-count bs)))
                                        (println "EE" kk why)))
                                    (let [mb (wb/wasm-buf-new)]
                                      (ra/wuni-module-for mb fin)
                                      (let [bs (mb-bytes mb)]
                                        (spit (str out "/so" kk ".wasm") bs)
                                        (println "SO" kk (vs.core/byte-count bs)))))))
                              (when gck
                                (let [mb (wb/wasm-buf-new)]
                                  (ra/wuni-module-for mb fin)
                                  (println "Q" kk (wb/wasm-buffer-length mb)))))
                          (let [rl (as-lists r)
                                wat (tp/vs-to-wat rl)]
                            (spit (str out "/d" kk ".vs") (pr-str rl))
                            (spit (str out "/d" kk ".wat") wat)
                            (println "D" kk (vs.core/byte-count wat))
                            ;; the encoder's bytes for the same form (vs.wasm.encode, the compile path's writer)
                            (let [[bs why] (encode r)]
                              (if (nil? why)
                                (do (spit (str out "/e" kk ".wasm") bs) (println "E" kk (vs.core/byte-count bs)))
                                (println "EE" kk why)))
                            (let [mb (wb/wasm-buf-new)]
                              (ra/wuni-module-for mb fin)
                              (let [bs (mb-bytes mb)]
                                (spit (str out "/o" kk ".wasm") bs)
                                (println "O" kk (vs.core/byte-count bs)))))))))
                  (recur (inc j)))))))))))
