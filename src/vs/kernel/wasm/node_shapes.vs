(ns vs.kernel.wasm.node-shapes
  "The NODE type-descriptor family of program-runtime.vs — irtdfind · irtypename · hgfields · tdget —
   generated from kernel_collections.vs's NODE shape table (`-build-node-shapes`, its rows in source
   order, each row's typekey from its `(def node-… 0x…)`), never written by hand.

   `(section-text kc-src indent)` is the generated section of program_runtime.vs, byte for byte: the
   BEGIN/END marker lines and the four defns between them, every line indented `indent` spaces.
   `toolchain/wat-port-gen` writes it into the port; `scripts/dsl-port-gate program-runtime` regenerates
   it from the tree's table and fails when the port's section differs (STALE).

   On this leg a descriptor IS the node typekey, so the family is four dispatches on it: irtdfind (the
   typekey when it names a shape, else 0), irtypename (the shape's name as a STRING leaf), hgfields
   (the field names as a 'vec ' FORM of STRING leaves) and tdget (a field's slot, raw, by name: field k
   sits at byte 24 + 4k of the node). A name rides `mklit` packed little-endian into two i64s (bytes
   0-7, 8-15) and its length.

   Each shape's LAST field is not in hgfields / tdget: the generator that first wrote program-runtime.wat's
   section stopped one field short (IRCall answers `fn` but not `args`, IRIf `test` and `then` but not
   `else`, IRLocal nothing). This generator reproduces that, so the port assembles to the committed
   kernel's bytes (`family-fields`); a fix changes the artifact and lands on its own. Its text is read in bytes
   (`.charCodeAt`, `.indexOf`, `.slice`, `.-length`: a `vs.` namespace's host legs), as the packed names are."
  (:require [clojure.string :as cs]))

;; ── reading the table out of kernel_collections.vs (its text: the file is far too large to read whole) ──

(defn- code-at [s n i] (if (< i n) (.charCodeAt s i) -1))

(defn- line-end [s n i]
  (loop [i i] (if (or (>= i n) (= (.charCodeAt s i) 10)) i (recur (inc i)))))

(defn- string-end
  "Past the string literal whose opening quote is at i."
  [s n i]
  (loop [i (inc i)]
    (let [c (code-at s n i)]
      (cond
        (< c 0)  (throw (ex-info "node-shapes: unterminated string" {:at i}))
        (= c 34) (inc i)
        (= c 92) (recur (+ i 2))
        :else    (recur (inc i))))))

(defn- form-end
  "Past the form whose opening bracket is at i (strings, comments and character literals skipped)."
  [s n i]
  (loop [j (inc i), depth 1]
    (let [c (code-at s n j)]
      (cond
        (< c 0)                               (throw (ex-info "node-shapes: unbalanced form" {:at i}))
        (= c 34)                              (recur (string-end s n j) depth)
        (= c 59)                              (recur (line-end s n j) depth)
        (= c 92)                              (recur (+ j 2) depth)
        (or (= c 40) (= c 91) (= c 123))      (recur (inc j) (inc depth))
        (or (= c 41) (= c 93) (= c 125))      (if (= depth 1) (inc j) (recur (inc j) (dec depth)))
        :else                                 (recur (inc j) depth)))))

(defn- typekeys
  "{\"node-irliteral\" 1313622356 …}: every `(def node-<x> <int>)` line of the source."
  [src]
  (loop [lines (cs/split-lines src), out {}]
    (if (empty? lines)
      out
      (let [ln (first lines)]
        (if (cs/starts-with? ln "(def node-")
          (let [f (read-string ln)]
            (recur (rest lines) (assoc out (str (nth f 1)) (nth f 2))))
          (recur (rest lines) out))))))

(defn- row-of
  "[name typekey [[field kind] …]] of one row of the table: `(aset o node-<x> (-mk-shape \"<name>\" <fields>))`, its
   fields an array of `(-fld \"f\" \"k\")`."
  [keys f]
  (let [k     (get keys (str (nth f 2)))
        shape (nth f 3)
        flds  (rest (nth shape 2))]
    (when (nil? k)
      (throw (ex-info (str "node-shapes: no (def " (nth f 2) " …) for a row") {})))
    [(nth shape 1) k (mapv (fn [fld] [(nth fld 1) (nth fld 2)]) flds)]))

(defn rows
  "The NODE shape table of kernel_collections.vs's text, in source order: [[name typekey [[field kind] …]] …]."
  [src]
  (let [at (let [i (.indexOf src "(defn -build-node-shapes")] (when (>= i 0) i))]
    (when (nil? at)
      (throw (ex-info "node-shapes: kernel_collections.vs has no (defn -build-node-shapes …)" {})))
    (let [form  (read-string (.slice src at (form-end src (.-length src) at)))
          lets  (nth form 3)
          keys  (typekeys src)]
      (loop [body (drop 2 lets), out []]
        (if (empty? body)
          out
          (let [f (first body)]
            (recur (rest body)
                   (if (and (seq? f) (= 'aset (first f))) (conj out (row-of keys f)) out))))))))

;; ── the values the family spells ──────────────────────────────────────────────────────────────────────

(def ^:private hex-digits "0123456789abcdef")

(defn- hex
  "`0x…` for a non-negative integer below 2^53."
  [v]
  (if (zero? v)
    "0x0"
    (loop [v v, out ""]
      (if (zero? v)
        (str "0x" out)
        (recur (quot v 16) (str (nth hex-digits (rem v 16)) out))))))

(defn- byte-hex [b] (str (nth hex-digits (quot b 16)) (nth hex-digits (rem b 16))))

(defn- packed
  "The i64 mklit takes for bytes [lo, lo+8) of `s` (little-endian), as the DSL's typed const — `0` past its
   end. Spelled in hex: the bytes are its digits, and an i64 past 2^53 has no exact number here."
  [s lo]
  (let [n (.-length s)]
    (if (>= lo n)
      "0"
      (loop [i (dec (min n (+ lo 8))), out ""]
        (if (< i lo)
          (str "(wasm/i64-const \"0x" out "\")")
          (recur (dec i) (str out (byte-hex (.charCodeAt s i)))))))))

(defn- lit
  "`(mklit <bytes 0-7> <bytes 8-15> <length>)` — the STRING leaf of an ASCII name of at most 16 bytes."
  [s]
  (when (> (.-length s) 16)
    (throw (ex-info (str "node-shapes: mklit packs 16 bytes at most: " s) {})))
  (str "(mklit " (packed s 0) " " (packed s 8) " " (.-length s) ")"))

(defn- lit-ceq
  "`(lit_ceq <x> <bytes 0-7> <bytes 8-15> <length>)` — `x`'s text equals the ASCII name `s`, compared against
   the packed bytes in place: no STRING leaf is built for the compare (program_runtime.vs THE LITERAL WITHOUT A
   LEAF; a leaf built per compare was never freed — 1,738,725 leaves, 86.5 MB, at the 1,000th request of eve g0)."
  [x s]
  (when (> (count s) 16)
    (throw (ex-info (str "node-shapes: lit_ceq packs 16 bytes at most: " s) {})))
  (str "(lit_ceq " x " " (packed s 0) " " (packed s 8) " " (count s) ")"))

(defn- family-fields
  "The fields a row's hgfields / tdget arms carry: all but the LAST (the ns docstring says why)."
  [row]
  (let [flds (nth row 2)]
    (if (empty? flds) [] (subvec flds 0 (dec (count flds))))))

;; ── the four defns, as lines (each [depth text]: depth in steps of 2 spaces past the section's indent) ──

(defn- arm-comment [row] (str "   ;; '" (first row) "'"))

(defn- irtdfind-lines [rows]
  (concat
    [[0 "(wasm/defn irtdfind [t]"]
     [1 "(wasm/let [v 0]"]
     [2 "(wasm/set! v (uzs t))"]]
    (map (fn [row] [2 (str "(wasm/when (wasm/= v " (hex (nth row 1)) ") (wasm/return v))" (arm-comment row))]) rows)
    [[2 "0))"]]))

(defn- irtypename-lines [rows]
  (concat
    [[0 "(wasm/defn irtypename [t]"]
     [1 "(wasm/let [v 0]"]
     [2 "(wasm/set! v (uzs t))"]]
    (map (fn [row] [2 (str "(wasm/when (wasm/= v " (hex (nth row 1)) ") (wasm/return " (lit (first row)) "))"
                           (arm-comment row))])
         rows)
    [[2 "0))"]]))

(defn- hgfields-arm [row]
  (let [flds (family-fields row)]
    (concat
      [[2 (str "(wasm/when (wasm/= v " (hex (nth row 1)) ")" (arm-comment row))]
       [3 (str "(wasm/set! o (mkblk 0x76656320 " (count flds) "))")]]
      (map-indexed (fn [k fld] [3 (str "(wasm/i32-store (wasm/+ o " (+ 24 (* 4 k)) ") " (lit (first fld)) ")")]) flds)
      [[3 "(wasm/return o))"]])))

(defn- hgfields-lines [rows]
  (concat
    [[0 ";; h.g `fields` on a descriptor: the shape's field names as a 'vec ' FORM of STRING leaves"]
     [0 "(wasm/defn hgfields [td]"]
     [1 "(wasm/let [v 0 o 0]"]
     [2 "(wasm/set! v (uzs td))"]]
    (mapcat hgfields-arm rows)
    [[2 "(wasm/unreachable)))"]]))

(defn- tdget-arm [row]
  (let [flds (family-fields row)]
    (concat
      [[2 (str "(wasm/when (wasm/= tk " (hex (nth row 1)) ")" (arm-comment row))]]
      (map-indexed (fn [k fld]
                     [3 (str "(wasm/when " (lit-ceq "field" (first fld)) " "
                             "(wasm/return (wasm/i32-load (wasm/+ node " (+ 24 (* 4 k)) "))))")])
                   flds)
      [[3 "(wasm/unreachable))"]])))

(defn- tdget-lines [rows]
  (concat
    [[0 ";; tdGet [td node field]: the named slot of an IR node, raw (i32 fields raw, ref fields the offset)"]
     [0 "(wasm/defn tdget [td node field]"]
     [1 "(wasm/let [tk 0]"]
     [2 "(wasm/when (wasm/<= node 0) (wasm/unreachable))"]
     [2 "(wasm/when (wasm/<u node 65536) (wasm/unreachable))"]
     [2 "(wasm/when (wasm/zero? (kernel/string_is_string field)) (wasm/unreachable))"]
     [2 "(wasm/set! tk (wasm/i32-load node))"]]
    (mapcat tdget-arm rows)
    [[2 "(wasm/unreachable)))"]]))

(def begin-marker ";; ── BEGIN GENERATED: the NODE type-descriptor family")
(def end-marker ";; ── END GENERATED: the NODE type-descriptor family")

(defn section-text
  "The generated section of program_runtime.vs for kernel_collections.vs's text `kc-src`, every line
   indented `indent` spaces, the BEGIN and END marker lines included; lines joined by newlines, no final one."
  [kc-src indent]
  (let [rs   (rows kc-src)
        pad  (apply str (repeat indent " "))
        head [[0 begin-marker]
              [0 (str ";;    — generated by vs.kernel.wasm.node-shapes from kernel_collections.vs's NODE shape table ("
                      (count rs) " rows), never by hand.")]
              [0 ";;    A descriptor on this leg IS the node typekey. `scripts/dsl-port-gate program-runtime` regenerates this"]
              [0 ";;    section from the table and fails when it differs (STALE)."]]
        body (concat head (irtdfind-lines rs) (irtypename-lines rs) (hgfields-lines rs) (tdget-lines rs)
                     [[0 end-marker]])]
    (cs/join "\n" (map (fn [l] (str pad (apply str (repeat (* 2 (first l)) " ")) (second l))) body))))
