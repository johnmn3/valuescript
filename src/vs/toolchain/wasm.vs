(ns vs.toolchain.wasm
  "vs.toolchain.wasm — the wasm binary reader of the ported toolchain (vs/toolchain/README.md).

   A module is its bytes: a binary (the core's value, `slurp-bytes`), or a byte string still reaching here (`slurp`,
   wasi/path-read). `parse` and `parse-code` take either and read ONE string view of a binary (`view`: the core has no
   binary sub-range row yet, so a reader that cuts many fields reads one view in place, as vs.base.wire's decode does);
   `.charCodeAt` reads one byte of it, and the map's :bytes is that view. `parse`
   locates every section and reads the ones the toolchain decides from: types, imports (every kind), functions,
   globals, exports, start, elements, code bodies, custom sections by name (the LAST of a name wins). One instruction
   decoder, `instr-end`, carries exactly what THE LINK carries (MVP, sign extension, bulk memory, reference types,
   atomics, legacy exceptions and try_table, tail calls, multi-memory memargs); a body it cannot walk to its end is
   reported, never guessed. On that decoder: `walk` (a body's calls, return_calls and ref.funcs) and `refs` (the funcs
   and globals a body names). Malformed input is refused with an ex-info naming the defect. What is built on the
   reader has a namespace of its own, so a program that requires the reader compiles the reader alone:
   vs.toolchain.callgraph (THE LINK's by-name trampolines, the call graph, roots, reach) and vs.toolchain.facts (the
   stable text form).

   The per-function tables (types, bodies, exports, globals) are int arrays: every persistent conj / assoc costs
   kilobytes on the compiled path (vs/toolchain/README.md, \"Memory\"), and the builder has 9,920 functions.
   Solution code (rule 16): no host interop; every computation here is the language's own.")

;; ── bytes and LEB128 ────────────────────────────────────────────────────────────────────────────────────

(defn uleb
  "the unsigned LEB128 at p (64-bit wraparound: an i64's ten bytes read without overflow)"
  [s p]
  (loop [p p r 0 m 1]
    (let [c (.charCodeAt s p)]
      (if (< c 128)
        (unchecked-add r (unchecked-multiply c m))
        (recur (+ p 1) (unchecked-add r (unchecked-multiply (- c 128) m)) (unchecked-multiply m 128))))))

(defn sleb
  "the signed LEB128 at p (64-bit wraparound: an i64's ten bytes read as the i64)"
  [s p]
  (loop [p p r 0 m 1]
    (let [c (.charCodeAt s p)]
      (if (< c 128)
        (if (< c 64)
          (unchecked-add r (unchecked-multiply c m))
          (unchecked-subtract (unchecked-add r (unchecked-multiply c m)) (unchecked-multiply m 128)))
        (recur (+ p 1) (unchecked-add r (unchecked-multiply (- c 128) m)) (unchecked-multiply m 128))))))

(defn leb-end
  "the offset after the LEB128 at p"
  [s p]
  (if (< (.charCodeAt s p) 128) (+ p 1) (recur s (+ p 1))))

(defn enc-u
  "the unsigned LEB128 bytes of v, a vector"
  [v]
  (loop [v v out []]
    (let [c (rem v 128) v (quot v 128)]
      (if (> v 0) (recur v (conj out (+ c 128))) (conj out c)))))

(defn enc-s
  "the signed LEB128 bytes of v, a vector"
  [v]
  (loop [v v out []]
    (let [c (mod v 128) v (quot (- v c) 128)]
      (if (or (and (= v 0) (< c 64)) (and (= v -1) (>= c 64)))
        (conj out c)
        (recur v (conj out (+ c 128)))))))

(defn refuse "throws the ex-info that names a defect" [msg data] (throw (ex-info msg data)))

(defn view
  "module bytes b as the string the reader reads in place: a binary's one view (rt-bin-str, one copy: no binary
   sub-range row yet), a byte string as it is"
  [b]
  (if (binary? b) (vs.core/rt-bin-str b) b))

(defn- limits-end [s p]
  (let [fl (.charCodeAt s p) q (leb-end s (+ p 1))]
    (if (odd? fl) (leb-end s q) q)))

(defn- limits [s p]
  (let [fl (.charCodeAt s p) mn (uleb s (+ p 1)) q (leb-end s (+ p 1))]
    {:flags fl :min mn :max (if (odd? fl) (uleb s q) nil)}))

;; ── the instruction decoder ─────────────────────────────────────────────────────────────────────────────

(defn- blocktype-end [s p]
  (let [x (.charCodeAt s p)]
    (if (or (= x 0x40) (and (>= x 0x6f) (<= x 0x7f))) (+ p 1) (leb-end s p))))

(defn- catches-end [s p]
  (let [m (uleb s p)]
    (loop [i 0 p (leb-end s p)]
      (if (< i m)
        (let [kk (.charCodeAt s p) q (leb-end s (+ p 1))]
          (recur (+ i 1) (if (< kk 2) (leb-end s q) q)))
        p))))

(defn- lebs-end [s p k]
  (if (> k 0) (recur s (leb-end s p) (- k 1)) p))

(defn- memarg-end [s p]
  (let [q (leb-end s p)]
    (leb-end s (if (= 0 (bit-and (uleb s p) 64)) q (leb-end s q)))))

(defn instr-end
  "the offset after the instruction at p, or -1 at an opcode the walk does not carry"
  [s p]
  (let [op (.charCodeAt s p) q (+ p 1)]
    (case op                                   ; `case` never matches 0 (the status file): 0x00 reaches the cond
      (0x02 0x03 0x04 0x06) (blocktype-end s q)
      0x1f (catches-end s (blocktype-end s q))
      (0x10 0x12 0xd2) (leb-end s q)
      (0x11 0x13) (leb-end s (leb-end s q))
      (0x0c 0x0d 0x07 0x18 0x08 0x09 0x20 0x21 0x22 0x23 0x24 0x25 0x26 0x41 0x42) (leb-end s q)
      (0x3f 0x40 0xd0) (+ q 1)
      0x43 (+ q 4)
      0x44 (+ q 8)
      0x0e (lebs-end s (leb-end s q) (+ (uleb s q) 1))
      0x1c (+ (leb-end s q) (uleb s q))
      0xfc (let [sub (uleb s q) r (leb-end s q)]
             (cond (<= sub 7) r
                   (= sub 10) (+ r 2)
                   (= sub 11) (+ r 1)
                   (= sub 8) (+ (leb-end s r) 1)
                   (or (= sub 9) (= sub 13)) (leb-end s r)
                   (or (= sub 12) (= sub 14)) (leb-end s (leb-end s r))
                   (and (>= sub 15) (<= sub 17)) (leb-end s r)
                   :else -1))
      0xfe (let [sub (uleb s q) r (leb-end s q)]
             (if (= sub 3) (+ r 1) (leb-end s (leb-end s r))))
      (cond (and (>= op 0x28) (<= op 0x3e)) (memarg-end s q)
            (or (<= op 0x01) (= op 0x05) (= op 0x0b) (= op 0x0f) (= op 0x1a) (= op 0x1b) (= op 0xd1)
                (= op 0x0a) (= op 0x19) (and (>= op 0x45) (<= op 0xc4))) q
            :else -1))))

;; An edge is one int: target × 4 + kind, kind 0 `call` (0x10) · 1 `return_call` (0x12) · 2 `ref.func` (0xd2).

(defn edge-op
  "the opcode of edge e"
  [e]
  (let [k (rem e 4)] (cond (= k 0) 0x10 (= k 1) 0x12 :else 0xd2)))

(defn edge-target
  "the function edge e names"
  [e]
  (quot e 4))

(defn edge-of "the edge a call / return_call / ref.func (op) makes to function x" [op x] (+ (* x 4) (cond (= op 0x10) 0 (= op 0x12) 1 :else 2)))

(defn walk-into
  "the walk of [p, e): every call / return_call / ref.func as an edge into out from index n -> the next index, or
   (- -1 next) when the walk stops short of e (an opcode it does not carry) or overruns it"
  [s p e out n]
  (loop [p p n n]
    (if (< p e)
      (let [op (.charCodeAt s p)]
        (if (or (= op 0x10) (= op 0x12) (= op 0xd2))
          (do (vs.core/aset out n (edge-of op (uleb s (+ p 1))))
              (recur (leb-end s (+ p 1)) (+ n 1)))
          (let [q (instr-end s p)]
            (if (< q 0) (- -1 n) (recur q n)))))
      (if (= p e) n (- -1 n)))))

(defn edge-pairs "the edges [a, b) of out as [[opcode target] …]" [out a b]
  (loop [i a v []] (if (< i b) (recur (+ i 1) (conj v [(edge-op (vs.core/aget out i)) (edge-target (vs.core/aget out i))])) v)))

(defn walk-range
  "the walk of [p, e) -> [calls reached-e?]: calls are [opcode funcidx] of every call (0x10), return_call (0x12) and
   ref.func (0xd2) in order; reached-e? is false at an opcode the walk does not carry, or when the walk overruns e"
  [s p e]
  (let [out (vs.core/int-array (+ 1 (quot (- e p) 2))) n (walk-into s p e out 0)]
    (if (< n 0) [(edge-pairs out 0 (- -1 n)) false] [(edge-pairs out 0 n) true])))

;; ── the module ──────────────────────────────────────────────────────────────────────────────────────────

(defn- magic? [s]
  (and (>= (.-length s) 8)
       (= (.charCodeAt s 0) 0) (= (.charCodeAt s 1) 0x61) (= (.charCodeAt s 2) 0x73) (= (.charCodeAt s 3) 0x6d)
       (= (.charCodeAt s 4) 1) (= (.charCodeAt s 5) 0) (= (.charCodeAt s 6) 0) (= (.charCodeAt s 7) 0)))

(defn- leb-end-within
  "the offset after the LEB128 at p, or nil when it does not end before n"
  [s p n]
  (loop [p p] (cond (>= p n) nil (< (.charCodeAt s p) 128) (+ p 1) :else (recur (+ p 1)))))

(defn- read-sections [s]
  ;; a section's size LEB must end inside the module: MEASURED before (2026-11-27), a module cut after a section's id
  ;; byte read past its last byte and threw with no message instead of this refusal
  (let [n (.-length s)]
    (loop [p 8 out []]
      (if (< p n)
        (let [q (leb-end-within s (+ p 1) n) e (when q (+ q (uleb s (+ p 1))))]
          (if (or (nil? e) (> e n))
            (refuse "section sizes overrun the module" {:section (count out) :at p})
            (recur e (conj out [(.charCodeAt s p) q e p]))))
        out))))

(defn section
  "the [start end] of the first section with id sid, or nil"
  [m sid]
  (loop [xs (:sections m)]
    (when (seq xs)
      (let [[i st e] (first xs)] (if (= i sid) [st e] (recur (rest xs)))))))

(defn- read-customs [s secs]
  (loop [i 0 out {}]
    (if (< i (count secs))
      (let [[sid st e] (nth secs i)]
        (if (= sid 0)
          (let [nl (uleb s st) q (leb-end s st)]
            (recur (+ i 1) (assoc out (.slice s q (+ q nl)) [(+ q nl) e i])))
          (recur (+ i 1) out)))
      out)))

(defn- vec-count [s sec] (if sec (uleb s (first sec)) 0))

(defn- read-types
  "the types section -> an int array of each type's [start end), two slots a type"
  [s sec n]
  (let [out (vs.core/int-array (* 2 n))]
    (loop [i 0 p (if sec (leb-end s (first sec)) 0)]
      (if (< i n)
        (if (not= (.charCodeAt s p) 0x60)
          (refuse (str "type form " (.charCodeAt s p) " not handled") {:type i :at p})
          (let [q (+ p 1) q (+ (leb-end s q) (uleb s q)) q (+ (leb-end s q) (uleb s q))]
            (vs.core/aset out (* 2 i) p) (vs.core/aset out (+ (* 2 i) 1) q)
            (recur (+ i 1) q)))
        out))))

(defn- read-name [s p]
  (let [l (uleb s p) q (leb-end s p)] [q (+ q l)]))

;; GC proposal: a (ref null? ht) value/table type is 0x63/0x64 followed by an s33 heap type, not one byte.
;; MEASURED 2026-11-29 (W4-A): TeaVM 0.14 wasm-gc modules carry them; the one-byte read put the cursor inside the
;; heap type. Every pre-GC type byte is one byte, so an MVP module reads exactly as before.
(defn- ref-type-end [s q]
  (let [t (.charCodeAt s q)] (if (or (= t 0x63) (= t 0x64)) (leb-end s (+ q 1)) (+ q 1))))

(defn- read-imports [s sec]
  (if sec
    (let [n (uleb s (first sec))]
      (loop [i 0 p (leb-end s (first sec)) out []]
        (if (< i n)
          (let [mn (read-name s p) nm (read-name s (second mn)) k (.charCodeAt s (second nm)) q (+ (second nm) 1)
                [desc e] (condp = k             ; condp, not case: `case` never matches 0 (the status file)
                           0 [{:type (uleb s q)} (leb-end s q)]
                           1 (let [lq (ref-type-end s q)]
                               [(assoc (limits s lq) :reftype (.charCodeAt s q)) (limits-end s lq)])
                           2 [(limits s q) (limits-end s q)]
                           3 (let [vq (ref-type-end s q)]
                               [{:valtype (.charCodeAt s q) :mut (.charCodeAt s vq)} (+ vq 1)])
                           4 [{:attribute (.charCodeAt s q) :type (uleb s (+ q 1))} (leb-end s (+ q 1))]
                           (refuse (str "import kind " k " not handled") {:import i :at p}))]
            (recur (+ i 1) e (conj out (assoc desc :module mn :name nm :kind k))))
          out)))
    []))

(defn- read-ftypes
  "the type of every function, the function imports' first, then the function section's -> an int array"
  [s imports sec nimp ndef]
  (let [out (vs.core/int-array (+ nimp ndef))]
    (loop [xs imports f 0]
      (when (seq xs)
        (if (= 0 (:kind (first xs)))
          (do (vs.core/aset out f (:type (first xs))) (recur (rest xs) (+ f 1)))
          (recur (rest xs) f))))
    (loop [i 0 p (if sec (leb-end s (first sec)) 0)]
      (when (< i ndef) (vs.core/aset out (+ nimp i) (uleb s p)) (recur (+ i 1) (leb-end s p))))
    out))

(defn- read-exports
  "the export section -> an int array, six slots an export: name start, name end, kind, index, entry start, entry end"
  [s sec n]
  (let [out (vs.core/int-array (* 6 n))]
    (loop [i 0 p (if sec (leb-end s (first sec)) 0)]
      (when (< i n)
        (let [[a b] (read-name s p) q (+ b 1) e (leb-end s q) o (* 6 i)]
          (vs.core/aset out o a) (vs.core/aset out (+ o 1) b) (vs.core/aset out (+ o 2) (.charCodeAt s b)) (vs.core/aset out (+ o 3) (uleb s q))
          (vs.core/aset out (+ o 4) p) (vs.core/aset out (+ o 5) e)
          (recur (+ i 1) e))))
    out))

(defn- read-bodies
  "the code section -> an int array, three slots a body: entry start (its size), body start, body end"
  [s sec n]
  (let [out (vs.core/int-array (* 3 n))]
    (loop [i 0 p (if sec (leb-end s (first sec)) 0)]
      (when (< i n)
        (let [q (leb-end s p) e (+ q (uleb s p)) o (* 3 i)]
          (vs.core/aset out o p) (vs.core/aset out (+ o 1) q) (vs.core/aset out (+ o 2) e)
          (recur (+ i 1) e))))
    out))

(defn- const-expr
  "the const expression at p -> [the funcs its ref.funcs name, the offset after its end]"
  [s p]
  (loop [p p out []]
    (let [op (.charCodeAt s p) q (+ p 1)]
      (cond (= op 0x0b) [out q]
            (= op 0xd2) (recur (leb-end s q) (conj out (uleb s q)))
            (or (= op 0x41) (= op 0x42) (= op 0x23)) (recur (leb-end s q) out)
            (= op 0x43) (recur (+ q 4) out)
            (= op 0x44) (recur (+ q 8) out)
            (= op 0xd0) (recur (+ q 1) out)
            :else (refuse (str "const-expr opcode " op " not handled") {:at p})))))

(defn- read-globals
  "the global section -> [an int array, two slots a global: entry start, entry end; the funcs the inits name]"
  [s sec n]
  (let [out (vs.core/int-array (* 2 n))]
    (loop [i 0 p (if sec (leb-end s (first sec)) 0) fs []]
      (if (< i n)
        (let [[xs e] (const-expr s (+ p 2))]
          (vs.core/aset out (* 2 i) p) (vs.core/aset out (+ (* 2 i) 1) e)
          (recur (+ i 1) e (if (seq xs) (into fs xs) fs)))
        [out fs]))))

(defn- read-elem-funcs [s sec]
  (if sec
    (let [n (uleb s (first sec))]
      (loop [i 0 p (leb-end s (first sec)) out []]
        (if (< i n)
          (let [fl (uleb s p) p (leb-end s p)
                p (if (or (= fl 2) (= fl 6)) (leb-end s p) p)
                p (if (or (= fl 0) (= fl 2) (= fl 4) (= fl 6)) (second (const-expr s p)) p)
                p (if (or (= fl 1) (= fl 2) (= fl 3) (= fl 5) (= fl 6) (= fl 7)) (+ p 1) p)
                cnt (uleb s p)
                [p out] (loop [j 0 p (leb-end s p) out out]
                          (if (< j cnt)
                            (if (< fl 4)
                              (recur (+ j 1) (leb-end s p) (conj out (uleb s p)))
                              (let [[fs q] (const-expr s p)] (recur (+ j 1) q (into out fs))))
                            [p out]))]
            (recur (+ i 1) p out))
          out)))
    []))

(defn parse
  "the module in the bytes b (a binary or a byte string: `view`) -> a map: :bytes (the view) · :sections [[id start
   end header]] in file order · :customs {name [payload-start end section-index]} (the LAST section of a name) ·
   :imports (maps: :module and :name byte ranges, :kind, the kind's fields) · :nimp (function imports) · :ndef (defined
   functions) · :start (or nil) · :elem-funcs · :global-funcs; the per-function and per-entry tables are read through
   the accessors below. Refuses (ex-info) bytes that are not a module"
  [b]
  (let [s (view b)]
    (when-not (magic? s) (refuse "not a wasm module" {:bytes (.-length s)}))
    (let [secs (read-sections s)
          m {:bytes s :sections secs}
          imports (read-imports s (section m 2))
          nimp (count (filter (fn [x] (= 0 (:kind x))) imports))
          ndef (vec-count s (section m 3))
          nbodies (vec-count s (section m 10))
          ntypes (vec-count s (section m 1))
          nexports (vec-count s (section m 7))
          nglobals (vec-count s (section m 6))
          [globals global-funcs] (read-globals s (section m 6) nglobals)
          st (section m 8)]
      (when (not= nbodies ndef)
        (refuse (str nbodies " bodies for " ndef " functions") {}))
      (assoc m
             :customs (read-customs s secs)
             :ntypes ntypes :types (read-types s (section m 1) ntypes)
             :imports imports
             :nimp nimp :ndef ndef
             :ftypes (read-ftypes s imports (section m 3) nimp ndef)
             :nexports nexports :exports (read-exports s (section m 7) nexports)
             :start (if st (uleb s (first st)) nil)
             :bodies (read-bodies s (section m 10) ndef)
             :nglobals nglobals :globals globals
             :elem-funcs (read-elem-funcs s (section m 9))
             :global-funcs global-funcs))))

(defn parse-imports
  "the module in the bytes b -> {:bytes :sections :imports} and nothing more: the section walk and the import
   section (entries as `parse` gives them). A reader of imports alone — the Layer-2 proof — must not refuse a module
   for a section it never reads: MEASURED 2026-11-29 (W4-A), `parse` refuses a TeaVM 0.14 wasm-gc module
   (\"const-expr opcode 0 not handled\", in its globals) whose import section reads clean. Refuses (ex-info) bytes
   that are not a module, and section sizes that overrun it"
  [b]
  (let [s (view b)]
    (when-not (magic? s) (refuse "not a wasm module" {:bytes (.-length s)}))
    (let [m {:bytes s :sections (read-sections s)}]
      (assoc m :imports (read-imports s (section m 2))))))

(defn- func-import-count
  "the function imports of import section sec, counted by reading its entries in place — no map, vector or string an
   import, as drophc reads a module's imports: attach-sourcemap parses every record module of a compile, and a compiled
   program frees nothing (MEASURED, the A5+A2+source-map collation: src_eval_test's 1,334-form compile, 3,136 record
   modules, ran the 2 GiB slab out at ~1 MB a module, most of it read-imports' maps). Refuses what read-imports refuses"
  [s sec]
  (if sec
    (let [n (uleb s (first sec))]
      (loop [i 0 p (leb-end s (first sec)) c 0]
        (if (< i n)
          (let [q1 (+ (leb-end s p) (uleb s p))       ;; past the module name
                q2 (+ (leb-end s q1) (uleb s q1))     ;; past the field name
                k (.charCodeAt s q2)
                q (+ q2 1)
                e (condp = k                          ;; condp, not case: `case` never matches 0 (read-imports' note)
                    0 (leb-end s q)
                    1 (limits-end s (+ q 1))
                    2 (limits-end s q)
                    3 (+ q 2)
                    4 (leb-end s (+ q 1))
                    (refuse (str "import kind " k " not handled") {:import i :at p}))]
            (recur (+ i 1) e (if (= k 0) (+ c 1) c)))
          c)))
    0))

(defn parse-code
  "parse's part for a tool that reads code only (toolchain/attach-sourcemap.vs, after every link): :bytes :sections
   :customs :nimp :ndef :bodies — func-count, body, body-start, body-end, code-start and section answer on it as on
   parse's map; the imports (counted, never read into maps: func-import-count), types, function types, exports, globals
   and element segments are not read. Takes a binary or a byte string (`view`). Refuses what parse refuses of those it
   reads"
  [b]
  (let [s (view b)]
    (when-not (magic? s) (refuse "not a wasm module" {:bytes (.-length s)}))
    (let [secs (read-sections s)
          m {:bytes s :sections secs}
          nimp (func-import-count s (section m 2))
          ndef (vec-count s (section m 3))]
      (when (not= (vec-count s (section m 10)) ndef)
        (refuse (str (vec-count s (section m 10)) " bodies for " ndef " functions") {}))
      (assoc m
             :customs (read-customs s secs)
             :nimp nimp
             :ndef ndef
             :bodies (read-bodies s (section m 10) ndef)))))

;; ── accessors ───────────────────────────────────────────────────────────────────────────────────────────

(defn func-count "the number of functions, imports included" [m] (+ (:nimp m) (:ndef m)))

(defn func-type "the type index of function f" [m f] (vs.core/aget (:ftypes m) f))

(defn type-range "type t's bytes [start end)" [m t] [(vs.core/aget (:types m) (* 2 t)) (vs.core/aget (:types m) (+ (* 2 t) 1))])

(defn nparams
  "the number of parameters of function f"
  [m f]
  (uleb (:bytes m) (+ (vs.core/aget (:types m) (* 2 (func-type m f))) 1)))

(defn body
  "defined function f's code entry -> [entry-start body-start body-end]"
  [m f]
  (let [o (* 3 (- f (:nimp m))) b (:bodies m)] [(vs.core/aget b o) (vs.core/aget b (+ o 1)) (vs.core/aget b (+ o 2))]))

(defn body-start "where defined function f's body begins, past its size" [m f] (vs.core/aget (:bodies m) (+ (* 3 (- f (:nimp m))) 1)))

(defn body-end "where defined function f's body ends" [m f] (vs.core/aget (:bodies m) (+ (* 3 (- f (:nimp m))) 2)))

(defn code-start
  "the offset of defined function f's first instruction, past its locals"
  [m f]
  (let [s (:bytes m) b (body-start m f) n (uleb s b)]
    (loop [i 0 p (leb-end s b)]
      (if (< i n) (recur (+ i 1) (+ (leb-end s p) 1)) p))))

(defn export
  "export i -> {:name [start end] :kind :index :start :end} (the entry's range)"
  [m i]
  (let [x (:exports m) o (* 6 i)]
    {:name [(vs.core/aget x o) (vs.core/aget x (+ o 1))] :kind (vs.core/aget x (+ o 2)) :index (vs.core/aget x (+ o 3))
     :start (vs.core/aget x (+ o 4)) :end (vs.core/aget x (+ o 5))}))

(defn export-kind "export i's kind" [m i] (vs.core/aget (:exports m) (+ (* 6 i) 2)))

(defn export-index "export i's index" [m i] (vs.core/aget (:exports m) (+ (* 6 i) 3)))

(defn export-name "export i's name" [m i] (let [x (:exports m) o (* 6 i)] (.slice (:bytes m) (vs.core/aget x o) (vs.core/aget x (+ o 1)))))

(defn global-range "global g's entry [start end): valtype, mutability, init expression" [m g]
  [(vs.core/aget (:globals m) (* 2 g)) (vs.core/aget (:globals m) (+ (* 2 g) 1))])

(defn func-exports
  "{funcidx [the names it is exported under]} over the function exports, in export order"
  [m]
  (loop [i 0 out {}]
    (if (< i (:nexports m))
      (recur (+ i 1) (if (= 0 (export-kind m i))
                       (assoc out (export-index m i) (conj (get out (export-index m i) []) (export-name m i)))
                       out))
      out)))

(defn func-names
  "the name section's function names (subsection 1) -> an array over the function indices, nil where none; every
   entry nil when the module has no name section"
  [m]
  (let [s (:bytes m) r (get (:customs m) "name") nf (func-count m) out (vs.core/make-array nf)]
    (when r
      (loop [p (first r)]
        (when (< p (second r))
          (let [sid (.charCodeAt s p) q (leb-end s (+ p 1)) e (+ q (uleb s (+ p 1)))]
            (when (= sid 1)
              (let [n (uleb s q)]
                (loop [i 0 t (leb-end s q)]
                  (when (< i n)
                    (let [x (uleb s t) [a b] (read-name s (leb-end s t))]
                      (when (< x nf) (vs.core/aset out x (.slice s a b)))
                      (recur (+ i 1) b))))))
            (recur e)))))
    out))

(defn vs-calls
  "the vs-calls section's rows: [t arity name funcidx row-start row-end]"
  [m]
  (let [s (:bytes m) r (get (:customs m) "vs-calls")]
    (if (nil? r)
      []
      (let [n (uleb s (first r))]
        (loop [i 0 p (leb-end s (first r)) out []]
          (if (< i n)
            (let [[a b] (read-name s (+ p 2)) e (leb-end s b)]
              (recur (+ i 1) e (conj out [(.charCodeAt s p) (.charCodeAt s (+ p 1)) (.slice s a b) (uleb s b) p e])))
            out))))))

;; ── the walk ────────────────────────────────────────────────────────────────────────────────────────────

(defn walk
  "defined function f's walk -> [calls ok?]: calls as `walk-range`; ok? when the walk reaches the body's end exactly
   and the body ends in `end`"
  [m f]
  (let [s (:bytes m) e (body-end m f) [calls ok] (walk-range s (code-start m f) e)]
    [calls (and ok (= (.charCodeAt s (- e 1)) 0x0b))]))

(defn refs
  "defined function f's references -> {:funcs [every call / return_call / ref.func target] :globals [every global.get /
   global.set index] :indirect? (a call_indirect / return_call_indirect is present) :ok? (the walk reached the end)}"
  [m f]
  (let [s (:bytes m) e (body-end m f)]
    (loop [p (code-start m f) fs [] gs [] ind false]
      (if (< p e)
        (let [op (.charCodeAt s p) q (instr-end s p)]
          (cond (< q 0) {:funcs fs :globals gs :indirect? ind :ok? false}
                (or (= op 0x10) (= op 0x12) (= op 0xd2)) (recur q (conj fs (uleb s (+ p 1))) gs ind)
                (or (= op 0x23) (= op 0x24)) (recur q fs (conj gs (uleb s (+ p 1))) ind)
                (or (= op 0x11) (= op 0x13)) (recur q fs gs true)
                :else (recur q fs gs ind)))
        {:funcs fs :globals gs :indirect? ind :ok? (= p e)}))))

(defn reduce-sites
  "folds (g acc kind start) over defined function f's immediates a rewrite can patch, in order, from init -> the last
   acc, or nil when the walk does not reach the body's end. kind is :func (a call / return_call / ref.func's function) ·
   :type and :table (a call_indirect / return_call_indirect's two) · :blocktype (a block / loop / if / try / try_table's
   type index; the empty and value block types are no site) · :global (a global.get / global.set's) · :i32 (an
   i32.const's); start is the immediate's LEB128, (leb-end s start) its end, (site-value m kind start) its value. g takes
   three arguments: a call through a function value gaps at four (the status file)"
  [m f g init]
  (let [s (:bytes m) e (body-end m f)]
    (loop [p (code-start m f) acc init]
      (if (< p e)
        (let [op (.charCodeAt s p) q (instr-end s p) a (+ p 1)]
          (if (< q 0)
            nil
            (recur q (cond (or (= op 0x10) (= op 0x12) (= op 0xd2)) (g acc :func a)
                           (or (= op 0x11) (= op 0x13)) (g (g acc :type a) :table (leb-end s a))
                           (or (= op 0x02) (= op 0x03) (= op 0x04) (= op 0x06) (= op 0x1f))
                           (if (< (sleb s a) 0) acc (g acc :blocktype a))   ; a type index is s33 >= 0; 0x40 and the
                           (or (= op 0x23) (= op 0x24)) (g acc :global a)   ; value types read negative
                           (= op 0x41) (g acc :i32 a)
                           :else acc))))
        (if (= p e) acc nil)))))

(defn site-value
  "the value of a `reduce-sites` site: signed for :i32 and :blocktype, else unsigned"
  [m kind start]
  (if (or (= kind :i32) (= kind :blocktype)) (sleb (:bytes m) start) (uleb (:bytes m) start)))

;; ── a byte in hex ───────────────────────────────────────────────────────────────────────────────────────

(def ^:private hex-digits "0123456789abcdef")

(def ^:private hex-bytes
  (let [a (vs.core/make-array 256)]
    (loop [c 0]
      (when (< c 256)
        (vs.core/aset a c (str (.slice hex-digits (quot c 16) (+ (quot c 16) 1)) (.slice hex-digits (rem c 16) (+ (rem c 16) 1))))
        (recur (+ c 1))))
    a))

(defn hex2 "the two lowercase hex digits of the byte c" [c] (vs.core/aget hex-bytes c))
