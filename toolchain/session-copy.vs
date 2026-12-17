(ns vs.tool.session-copy
  "session-copy <builder.wasm> <out.wasm> — THE SESSION's copy of a builder: the module a host runs `session exec` in,
   so that THE LINK's DELTA (boot.vs $lk_delta: `pairlink <builder> program delta …`) can be instantiated against it.
   Every index stays the builder's — function, global, tag, type, table entry, data segment — and every body, global
   init and segment is the builder's byte for byte. Three things change, all on the module's edges:
     * exports: beside `memory` and `_start`, `tbl` (table 0), `f<i>` every function, `g<i>` every global, `t<i>`
       every tag — the names a delta imports (`c.f<i>` …);
     * table 0 loses its maximum, so a host can grow it to a delta's rows;
     * the memory is IMPORTED (`env.memory`, the builder's own limits) instead of defined, so the host makes it first and
       can serve the session's WASI from a module that names the same memory.
     * THE DATA, ONCE (model-migration U2.1, 2026-10-30): every ACTIVE data segment becomes PASSIVE, and an exported
       `init-memory` (a new last function of type () -> ()) runs each one's `memory.init` at its original offset and
       then `data.drop`s it. An active segment re-runs at every instantiation, so a second instance over the shared
       memory reset live words (MEASURED, dynamic-link-abi.md §10a: @0 17 -> 86 and @65508 17,016,448 -> 86,107,744 were
       written back). The embedder calls `init-memory` exactly once, on the instance whose memory it has just created,
       before `_start`; a thread's instance never calls it and so writes nothing at instantiation. Segment indices are
       unchanged (the driver's own passive segments and its `memory.init`s are the builder's), and the DataCount section
       already counts every segment.
   A SESSION-ONLY flavor; this copy is never landed. A builder that already publishes its members (abi.md I1's
   generation exports, model-migration U2.1) keeps its exports and table: the copy moves the memory and the data. Run
   compiled, with the directory holding both files preopened as `/`. Prints `session-copy: <functions> functions
   <globals> globals <tags> tags · table <min> · <bytes> B`. Exit 0 · 1 not a module of that shape · 2 usage."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]))

(defn- fail [msg] (println (str "session-copy: " msg)) (System/exit 1))

(defn- sections
  "the sections of s, in file order: [id payload-start end section-start]"
  [s]
  (loop [p 8 out []]
    (if (< p (vs.core/byte-count s))
      (let [q (wasm/leb-end s (+ p 1)) e (+ q (wasm/uleb s (+ p 1)))]
        (recur e (conj out [(.charCodeAt s p) q e p])))
      out)))

(defn- find-sec [secs id] (first (filter (fn [x] (= (first x) id)) secs)))

(defn- vcount "a vector section's count" [s sec] (if sec (wasm/uleb s (nth sec 1)) 0))

(defn- after-count "past a vector section's count" [s sec] (wasm/leb-end s (nth sec 1)))

(defn- section-bytes [id payload] (b/join-bytes [(b/byte-str id) (b/uleb (vs.core/byte-count payload)) payload]))

(defn- entry "an import or export name, its kind byte and index (or, for an import, its type bytes)"
  [nm kind tail]
  (b/join-bytes [(b/uleb (vs.core/byte-count nm)) nm (b/byte-str kind) tail]))

(defn- named-exports
  "the export entries `<prefix><i>` of kind for i in [0, n)"
  [prefix kind n]
  (loop [i 0 out []]
    (if (< i n) (recur (+ i 1) (conj out (entry (str prefix i) kind (b/uleb i)))) out)))

(defn- data-segs
  "the data section's segments: [flags offset start end] — offset the active segment's `i32.const` (nil for a passive one),
   [start, end) its bytes; a segment of any other shape is refused"
  [s sec]
  (loop [p (after-count s sec) i 0 out []]
    (if (>= i (vcount s sec))
      out
      (let [fl (wasm/uleb s p) q (wasm/leb-end s p)]
        (cond
          (= fl 1) (let [l (wasm/uleb s q) a (wasm/leb-end s q)] (recur (+ a l) (+ i 1) (conj out [1 nil a (+ a l)])))
          (= fl 0) (let [_ (when (not= (.charCodeAt s q) 0x41) (fail "an active data segment's offset is not i32.const"))
                         off (wasm/sleb s (+ q 1))
                         q2 (wasm/leb-end s (+ q 1))
                         _ (when (not= (.charCodeAt s q2) 0x0b) (fail "an active data segment's offset is not one i32.const"))
                         l (wasm/uleb s (+ q2 1)) a (wasm/leb-end s (+ q2 1))]
                     (recur (+ a l) (+ i 1) (conj out [0 off a (+ a l)])))
          :else (fail (str "data segment " i " has flags " fl " (memory 0 only)")))))))

(defn- sleb-bytes [v] (b/bytes-of-ints (wasm/enc-s v)))

(defn- init-body
  "init-memory's body: `memory.init k 0` of every active segment k at its offset, then `data.drop k` — no locals"
  [segs]
  (let [code (b/join-bytes
               (concat [(b/byte-str 0)]
                       (mapcat (fn [k]
                                 (let [[fl off a e] (nth segs k)]
                                   (if (= fl 0)
                                     [(b/byte-str 0x41) (sleb-bytes off) (b/byte-str 0x41) (sleb-bytes 0)
                                      (b/byte-str 0x41) (sleb-bytes (- e a))
                                      (b/byte-str 0xfc) (b/uleb 8) (b/uleb k) (b/byte-str 0)
                                      (b/byte-str 0xfc) (b/uleb 9) (b/uleb k)]
                                     [])))
                               (range (count segs)))
                       [(b/byte-str 0x0b)]))]
    (b/join-bytes [(b/uleb (vs.core/byte-count code)) code])))

(let [args (vec *command-line-args*) in (get args 0) out (get args 1)]
  (when (or (nil? in) (nil? out))
    (println "usage: session-copy <builder.wasm> <out.wasm>")
    (System/exit 2))
  (b/init-bytes!)
  (let [s (slurp in)
        _ (when (or (< (vs.core/byte-count s) 8) (not= (.charCodeAt s 1) 0x61)) (fail (str in " is not a wasm module")))
        secs (sections s)
        imp (find-sec secs 2) fsec (find-sec secs 3) tab (find-sec secs 4) msec (find-sec secs 5)
        gsec (find-sec secs 6) xsec (find-sec secs 7) tsec (find-sec secs 13)
        _ (when (or (nil? imp) (nil? fsec) (nil? tab) (nil? msec) (nil? xsec))
            (fail "a builder has imports, functions, a table, a memory and exports"))
        _ (when (or (not= (vcount s tab) 1) (not= (vcount s msec) 1)) (fail "one table and one memory expected"))
        nimp (vcount s imp)
        nf (+ nimp (vcount s fsec))
        ng (vcount s gsec)
        nt (vcount s tsec)
        ;; the memory's limits, as written (flags · min · max)
        mlim (vs.core/byte-subs s (after-count s msec) (nth msec 2))
        ;; table 0: funcref · its minimum (the maximum dropped)
        tp (after-count s tab)
        _ (when (not= (.charCodeAt s tp) 0x70) (fail "table 0 is not funcref"))
        tmin (wasm/uleb s (+ tp 2))
        nx (vcount s xsec)
        ;; THE DATA, ONCE: the segments, the new type (() -> ()) at index ntype, init-memory at function index nf
        tysec (find-sec secs 1) csec (find-sec secs 10) dsec (find-sec secs 11)
        _ (when (or (nil? tysec) (nil? csec) (nil? dsec) (nil? (find-sec secs 12)))
            (fail "a builder has types, code, data and a data count"))
        segs (data-segs s dsec)
        ntype (vcount s tysec)
        init-exp (entry "init-memory" 0 (b/uleb nf))
        ;; a builder whose image already PUBLISHES its members (boot.vs $lk_ixexp, model-migration U2.1: `tbl`, f<i>,
        ;; g<i>, t<i> and the lifted table max) keeps its exports and its table as they are: only the memory moves
        published (loop [p (after-count s xsec) i 0]
                    (if (>= i nx) false
                        (let [l (wasm/uleb s p) q (wasm/leb-end s p)]
                          (if (= (vs.core/byte-subs s q (+ q l)) "tbl") true
                              (recur (wasm/leb-end s (+ q l 1)) (+ i 1))))))
        payload
        (fn [[id st e hd]]
          (cond
            (= id 2) (section-bytes 2 (b/join-bytes [(b/uleb (+ nimp 1)) (vs.core/byte-subs s (after-count s imp) e)
                                                     (b/join-bytes [(b/uleb 3) "env" (b/uleb 6) "memory"
                                                                    (b/byte-str 2) mlim])]))
            (= id 1) (section-bytes 1 (b/join-bytes [(b/uleb (+ ntype 1)) (vs.core/byte-subs s (after-count s tysec) e)
                                                     (b/byte-str 0x60) (b/byte-str 0) (b/byte-str 0)]))
            (= id 3) (section-bytes 3 (b/join-bytes [(b/uleb (+ (vcount s fsec) 1)) (vs.core/byte-subs s (after-count s fsec) e)
                                                     (b/uleb ntype)]))
            (and published (= id 4)) (vs.core/byte-subs s hd e)
            (= id 4) (section-bytes 4 (b/join-bytes [(b/uleb 1) (b/byte-str 0x70) (b/byte-str 0) (b/uleb tmin)]))
            (= id 5) ""
            (and published (= id 7)) (section-bytes 7 (b/join-bytes [(b/uleb (+ nx 1)) (vs.core/byte-subs s (after-count s xsec) e)
                                                                     init-exp]))
            (= id 7) (section-bytes 7 (b/join-bytes
                                       (concat [(b/uleb (+ nx 1 nf ng nt 1)) (vs.core/byte-subs s (after-count s xsec) e)
                                                (entry "tbl" 1 (b/uleb 0))]
                                               (named-exports "f" 0 nf)
                                               (named-exports "g" 3 ng)
                                               (named-exports "t" 4 nt)
                                               [init-exp])))
            (= id 10) (section-bytes 10 (b/join-bytes [(b/uleb (+ (vcount s csec) 1)) (vs.core/byte-subs s (after-count s csec) e)
                                                       (init-body segs)]))
            (= id 11) (section-bytes 11 (b/join-bytes
                                         (concat [(b/uleb (count segs))]
                                                 (map (fn [[fl off a e2]]
                                                        (b/join-bytes [(b/byte-str 1) (b/uleb (- e2 a)) (vs.core/byte-subs s a e2)]))
                                                      segs))))
            :else (vs.core/byte-subs s hd e)))
        bytes (b/join-bytes (into [(vs.core/byte-subs s 0 8)] (map payload secs)))]
    (spit out bytes)
    (println (str "session-copy: " nf " functions " ng " globals " nt " tags · table " tmin " · "
                  (count (filter (fn [g] (= (first g) 0)) segs)) " active segments made passive (init-memory, function " nf ") · "
                  (vs.core/byte-count bytes) " B"))))
