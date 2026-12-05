;; cst.vs — Concrete Syntax Tree for ValueScript source: source of truth
;; (ns vs.cst).
;;
;; Every TABLE
;; and every DECISION of the CST layer lives here: the tag vocabulary +
;; delimiter tables, the def-head roster + detector, trivia/form + token
;; classification, leaf value derivation, the whole reader grammar (cursor
;; + every production), the wood builder, wood→metal conversion, both
;; navigation families (form-index + def-finding) and the polymorphic
;; wood/metal accessors and editors. The grammar consumes the tables it
;; ships with — the per-char hot sets are byte tables derived from
;; trivia-chars / symbol-terminators, token classification reads
;; token-exact-tags + numeric-prefix-patterns, leaves derive through
;; leaf-value-kind, def-heads through known-def-head? +
;; def-head-heuristic-pattern — so the vocabulary lives exactly once.
;;
;; Runs compiled (`vs compile` / `vs test`), with no host interop: every
;; value the CST holds is slab-resident, every derivation is .vs. A
;; program requires vs.cst and the launcher compiles this file in front of
;; it. The JS-host façade, the slab-CST registry and the two generators it
;; carried are gone with the JS runtime; parse-incremental-start / -next
;; are the stepper a generator would drive.
;;
;; ── representations ───────────────────────────────────────────────────
;; WOOD — what the grammar builds and the formatter rewrites: a mutable
;; array (make-array: the runtime's slab-resident builder) with one slot
;; per node property (N-TYPE … below), edited in place (vs.core/aset / conj! /
;; pop!). A node's children are an array of nodes; its loc a 4-slot array
;; [line col startByte endByte]. METAL — what convert-node writes: a
;; persistent map { :type :raw :value :open :close :children (vector)
;; :loc (vector [line col startByte endByte]) :def-name :def-kind }.
;; Why arrays and not maps for wood (MEASURED on the compiled path,
;; 2026-10-06): a 2-entry map literal costs ~46 µs and ~7.7 KB of slab and
;; a 4-entry one ~15 KB, and a compiled program frees nothing; parsing a
;; 47 KB file builds ~11k nodes and ~11k locs and formatting it ~10k more
;; nodes — ~0.5 GB as maps, against the slab's 2 GiB ceiling. A 10-slot
;; array costs ~0.6 µs and ~150 B. Arrays also keep the wood semantics the
;; JS twin had: node identity, aliasing and in-place editing.
;; POSITIONS — startByte / endByte are byte offsets into the UTF-8 source,
;; the native index of a string here: (.slice src startByte endByte) is
;; the node's text. line and col count as the JS twin's cursor did (col in
;; UTF-16 units: an astral character advances it by 2).
;;
;; Thread-safety: no module-level mutable state — the
;; parser cursor is a per-call array, builders are per-call records over
;; their source string, everything else is immutable table data (and
;; install-time derivations of it) or a pure fn over its arguments.
(ns vs.cst)

;; ── node type tags ────────────────────────────────────────────────────
;; One vocabulary, shared by wood and metal representations. The tag id IS
;; the index into these tables (T-ROOT = index of "root", …,
;; T-NS-MAP = 25).
(def tag-names
  ["root" "ws" "comment" "symbol" "keyword" "number" "string"
   "boolean" "nil" "char" "regex" "list" "vector" "map" "set"
   "quote" "deref" "syntax-quote" "unquote" "unquote-splicing"
   "meta" "discard" "tagged" "anon-fn" "var-quote" "ns-map"])

;; Delimiters by tag, indexed as tag-names is. This is the one place the
;; delimiter vocabulary lives: the grammar hands them to a builder and the
;; wood builder stamps them on a branch. ns-map's opener carries a
;; source-dependent prefix ("#:ns{"), so its open is supplied by the
;; caller instead.
(def tag-open
  ["" "" "" "" "" "" "" "" "" "" ""
   "(" "[" "{" "#{"
   "'" "@" "`" "~" "~@"
   "^" "#_" "#" "#(" "#'" ""])

(def tag-close
  ["" "" "" "" "" "" "" "" "" "" ""
   ")" "]" "}" "}"
   "" "" "" "" ""
   "" "" "" ")" "" "}"])

(defn tag-name [tag]
  (if (< tag 0)
    "unknown"
    (if (< tag (count tag-names)) (nth tag-names tag) "unknown")))

(defn tag-open-str [tag]
  (if (< tag 0)
    ""
    (if (< tag (count tag-open)) (nth tag-open tag) "")))

(defn tag-close-str [tag]
  (if (< tag 0)
    ""
    (if (< tag (count tag-close)) (nth tag-close tag) "")))

;; Tag ids, derived — the id IS the index; a missing name throws at
;; install rather than minting a silent -1/null id.
(defn -tag-id [nm]
  (loop [i 0]
    (if (< i (count tag-names))
      (if (= (nth tag-names i) nm) i (recur (inc i)))
      (throw (ex-info (str "vs.cst: tag missing from tag-names: " nm) {})))))

(def T-ROOT (-tag-id "root"))
(def T-WS (-tag-id "ws"))
(def T-COMMENT (-tag-id "comment"))
(def T-SYMBOL (-tag-id "symbol"))
(def T-KEYWORD (-tag-id "keyword"))
(def T-NUMBER (-tag-id "number"))
(def T-STRING (-tag-id "string"))
(def T-BOOLEAN (-tag-id "boolean"))
(def T-NIL (-tag-id "nil"))
(def T-CHAR (-tag-id "char"))
(def T-REGEX (-tag-id "regex"))
(def T-LIST (-tag-id "list"))
(def T-VECTOR (-tag-id "vector"))
(def T-MAP (-tag-id "map"))
(def T-SET (-tag-id "set"))
(def T-QUOTE (-tag-id "quote"))
(def T-DEREF (-tag-id "deref"))
(def T-SYNTAX-QUOTE (-tag-id "syntax-quote"))
(def T-UNQUOTE (-tag-id "unquote"))
(def T-UNQUOTE-SPLICING (-tag-id "unquote-splicing"))
(def T-META (-tag-id "meta"))
(def T-DISCARD (-tag-id "discard"))
(def T-TAGGED (-tag-id "tagged"))
(def T-ANON-FN (-tag-id "anon-fn"))
(def T-VAR-QUOTE (-tag-id "var-quote"))
(def T-NS-MAP (-tag-id "ns-map"))

;; ── wood slots ────────────────────────────────────────────────────────
;; A wood node's slots, one per property the JS twin's node objects held.
;; N-MEMO is the per-node cell a formatter memoises in (cst-memo-cell);
;; it belongs to its node and is never copied.
(def N-TYPE 0)
(def N-RAW 1)
(def N-VALUE 2)
(def N-LOC 3)
(def N-CHILDREN 4)
(def N-OPEN 5)
(def N-CLOSE 6)
(def N-DEF-NAME 7)
(def N-DEF-KIND 8)
(def N-MEMO 9)
(def N-SLOTS 10)

;; A wood loc's slots — the metal loc vector's order.
(def L-LINE 0)
(def L-COL 1)
(def L-START 2)
(def L-END 3)

;; The value slot's "no such property" (the JS twin's undefined): nil is a
;; legal value there — the nil token's — so absence is this keyword.
(def -absent :vs.cst/absent)

;; A mutable array (the runtime's builder: make-array, transient) — the
;; core's own test, as its aset row uses it. vector? answers true for
;; arrays and persistent vectors alike.
(defn -builder? [x] (if (vs.core/rt-acc? x) true false))

(defn -new-node [type]
  (let [n (vs.core/make-array N-SLOTS)]
    (vs.core/aset n N-TYPE type)
    (vs.core/aset n N-VALUE -absent)
    n))

;; ── trivia / form classification ──────────────────────────────────────
(defn vec-contains? [xs x]
  (loop [i 0]
    (if (< i (count xs))
      (if (= (nth xs i) x) true (recur (inc i)))
      false)))

;; Node types that are trivia; every other type is a form (isFormNode).
(def trivia-types ["ws" "newline" "comment" "comma"])

(defn form-type? [t]
  (if (vec-contains? trivia-types t) false true))

;; Characters merged into a single ws trivia node (readInterstitial).
(def trivia-chars [" " "\t" "\r" "\n" ","])

;; Characters that terminate a symbol token (readSymbolChars).
(def symbol-terminators
  [" " "\t" "\n" "\r"
   "(" ")" "[" "]" "{" "}"
   "\"" ";" "," "@" "`" "~" "^"])

;; ── token classification (readToken) ──────────────────────────────────
;; Exact-raw classification: raw → tag id. Ids are battery-checked
;; against tag-names ("nil" → the nil tag, "true"/"false" → boolean).
(def token-exact-keys ["nil" "true" "false"])

(def token-exact-tags {"nil" 8 "true" 7 "false" 7})

;; Numeric-candidate prefix patterns (regex source strings, compiled once
;; by re-pattern below). A raw matching either is a number CANDIDATE; it
;; is a number when it is also a JS numeric string (-js-number answers a
;; value for it) — the JS twin's Number() + isNaN test, applied in
;; read-token.
(def numeric-prefix-patterns ["^[+-]?\\d" "^[+-]?\\.\\d"])

;; ── leaf value derivation (wood-leaf) ─────────────────────────────────
;; How `value` derives from (tag, raw), indexed by tag:
;;   "none"       trivia / collections — no value stamped
;;   "raw"        value = raw            (symbol, keyword, char)
;;   "js-string"  the JSON string literal's text decoded (string-token-value;
;;                not JSON-valid: the text between the quotes)
;;   "boolean"    value = (raw == "true")
;;   "nil"        value = nil
;;   "js-number"  value = the number JS Number(raw) reads (-js-number)
;;   "regex-body" value = raw minus #" and " — the pattern
(def leaf-value-derivation
  ["none" "none" "none" "raw" "raw" "js-number" "js-string"
   "boolean" "nil" "raw" "regex-body"
   "none" "none" "none" "none"
   "none" "none" "none" "none" "none"
   "none" "none" "none" "none" "none" "none"])

(defn leaf-value-kind [tag]
  (if (< tag 0)
    "none"
    (if (< tag (count leaf-value-derivation))
      (nth leaf-value-derivation tag)
      "none")))

;; ── def-head detection (findDef / listDefs) ───────────────────────────
(def def-heads
  ["def" "defn" "defn-" "defmacro" "defonce"
   "deftype" "defrecord" "defprotocol" "defmethod" "defmulti"
   "defcheck" "deftest"])

(defn known-def-head? [name] (vec-contains? def-heads name))

;; Heuristic half of isDefHead (regex source): any symbol matching
;; /^def[-A-Z]/ counts as a def head in addition to the roster above.
(def def-head-heuristic-pattern "^def[-A-Z]")

;; ── derived grammar constants ─────────────────────────────────────────
;; One derivation each, at install time, FROM the tables above — the
;; grammar's per-char hot loops then index a 128-slot byte table instead
;; of scanning an Eve vector, and the regex patterns compile once.
;; Immutable after install (rule 11). Every char the two tables name is
;; ASCII, and no byte of a multi-byte UTF-8 sequence is below 128, so the
;; byte test is the char test.
(defn -byte-table [chars]
  (let [t (vs.core/make-array 128)]
    (loop [i 0]
      (if (< i (count chars))
        (do (vs.core/aset t (.charCodeAt (nth chars i) 0) true)
            (recur (inc i)))
        t))))

(def -trivia-bytes (-byte-table trivia-chars))
(def -symbol-term-bytes (-byte-table symbol-terminators))

(defn -in-byte-table? [t b]
  (if (and (>= b 0) (< b 128)) (= (vs.core/aget t b) true) false))

;; The two byte classes as comparisons, never a table read: MEASURED, (vs.core/aget t b) allocates a slab block per call
;; (prog-h-aget-nil -> rt-seqn) that nothing reclaims, and a 6 MB def scanned a byte at a time exhausted the 2 GiB slab
;; (vs src!, program_runtime.vs). They answer exactly what trivia-chars and symbol-terminators list.
(defn -ws-byte? [b]
  (or (= b 32) (= b 9) (= b 13) (= b 10) (= b 44)))
(defn -symbol-term-byte? [b]
  (or (= b 32) (= b 9) (= b 10) (= b 13) (= b 40) (= b 41) (= b 91) (= b 93)
      (= b 123) (= b 125) (= b 34) (= b 59) (= b 44) (= b 64) (= b 96) (= b 126)
      (= b 94)))

(def -num-re-a (re-pattern (nth numeric-prefix-patterns 0)))
(def -num-re-b (re-pattern (nth numeric-prefix-patterns 1)))

(defn numeric-candidate? [raw]
  (if (nil? (re-find -num-re-a raw)) (not (nil? (re-find -num-re-b raw))) true))

(def -def-head-re (re-pattern def-head-heuristic-pattern))

;; Well-known heads plus any symbol matching the heuristic pattern.
;; (The JS twin's `typeof name !== 'string'` guard maps to the nil check;
;; any other non-string matches nothing.)
(defn is-def-head [nm]
  (if (nil? nm)
    false
    (if (known-def-head? nm)
      true
      (if (string? nm) (not (nil? (re-find -def-head-re nm))) false))))

;; ── representation dispatch ───────────────────────────────────────────
;; wood? — a mutable array (see the header); metal nodes are maps.
(defn wood? [n] (-builder? n))

;; ── accessors (wood + metal) ──────────────────────────────────────────
;; Metal: { :type :raw :value :open :close :children (Eve Vector)
;;          :loc (Eve Vector [line col startByte endByte]) :def-name
;;          :def-kind } — same shapes convert-node writes.
(defn cst-type [n]
  (if (nil? n) nil
      (if (wood? n) (vs.core/aget n N-TYPE) (get n :type))))

(defn cst-raw [n]
  (if (nil? n) nil
      (if (wood? n) (vs.core/aget n N-RAW) (get n :raw))))

;; An absent value answers nil, as the JS twin's undefined read as nil.
(defn cst-value [n]
  (if (nil? n) nil
      (if (wood? n)
        (let [v (vs.core/aget n N-VALUE)] (if (identical? v -absent) nil v))
        (get n :value))))

(defn cst-open [n]
  (if (nil? n) ""
      (if (wood? n)
        (let [o (vs.core/aget n N-OPEN)] (if (or (nil? o) (= o false)) "" o))
        (let [o (get n :open)] (if (nil? o) "" o)))))

(defn cst-close [n]
  (if (nil? n) ""
      (if (wood? n)
        (let [c (vs.core/aget n N-CLOSE)] (if (or (nil? c) (= c false)) "" c))
        (let [c (get n :close)] (if (nil? c) "" c)))))

(defn cst-children [n]
  (if (nil? n) nil
      (if (wood? n) (vs.core/aget n N-CHILDREN) (get n :children))))

;; Loc reads. Wood loc: a 4-slot array [line col startByte endByte]; metal
;; loc: a 4-element Eve Vector, the same order.
(defn cst-start-byte [n]
  (if (nil? n) nil
      (if (wood? n)
        (let [loc (vs.core/aget n N-LOC)]
          (if (nil? loc) nil (vs.core/aget loc L-START)))
        (let [loc (get n :loc)]
          (if (nil? loc) nil (nth loc 2))))))

(defn cst-end-byte [n]
  (if (nil? n) nil
      (if (wood? n)
        (let [loc (vs.core/aget n N-LOC)]
          (if (nil? loc) nil (vs.core/aget loc L-END)))
        (let [loc (get n :loc)]
          (if (nil? loc) nil (nth loc 3))))))

(defn cst-line [n]
  (if (nil? n) nil
      (if (wood? n)
        (let [loc (vs.core/aget n N-LOC)]
          (if (nil? loc) nil (vs.core/aget loc L-LINE)))
        (let [loc (get n :loc)]
          (if (nil? loc) nil (nth loc 0))))))

;; children helpers — ch may be an array (wood) or an Eve Vector (metal).
(defn children-count [ch]
  (if (nil? ch) 0
      (if (-builder? ch) (vs.core/alength ch) (count ch))))

(defn children-at [ch i]
  (if (nil? ch) nil
      (if (-builder? ch) (vs.core/aget ch i) (nth ch i))))

(defn cst-has-children [n]
  (if (nil? n) false
      (let [ch (cst-children n)]
        (if (nil? ch) false (> (children-count ch) 0)))))

(defn cst-child-count [n]
  (if (nil? n) 0
      (let [ch (cst-children n)]
        (if (nil? ch) 0 (children-count ch)))))

(defn cst-child-at [n i]
  (if (nil? n) nil
      (let [ch (cst-children n)]
        (if (nil? ch) nil (children-at ch i)))))

;; Extra fields (defName, defKind — the JS/TS parsers' tags).
(defn cst-def-name [n]
  (if (nil? n) nil
      (if (wood? n) (vs.core/aget n N-DEF-NAME) (get n :def-name))))

(defn cst-def-kind [n]
  (if (nil? n) nil
      (if (wood? n) (vs.core/aget n N-DEF-KIND) (get n :def-kind))))

;; The per-node memo cell: what a formatter keys by NODE IDENTITY (the JS
;; twin's WeakMap) lives on the node itself — a slab map cannot key by
;; identity (it hashes a node's content, and an array key traps). Wood
;; only; a metal node has no cell (nil, and a write is dropped). Never
;; copied by cst-with-children / cst-transform: a cell belongs to its node.
(defn cst-memo-cell [n]
  (if (wood? n) (vs.core/aget n N-MEMO) nil))

(defn cst-set-memo-cell! [n v]
  (if (wood? n) (do (vs.core/aset n N-MEMO v) v) nil))

;; ── convert wood CST → metal (slab-resident Eve data) ─────────────────
(declare convert-node)

;; An array (or any indexed coll) → Eve Vector.
(defn -vec-of-array [arr]
  (loop [i 0 v []]
    (if (< i (children-count arr))
      (recur (inc i) (conj v (children-at arr i)))
      v)))

(defn -metal-loc [loc]
  (let [ln (vs.core/aget loc L-LINE) co (vs.core/aget loc L-COL)
        sb (vs.core/aget loc L-START) eb (vs.core/aget loc L-END)]
    [(if (nil? ln) 0 ln)
     (if (nil? co) 0 co)
     (if (nil? sb) 0 sb)
     (if (nil? eb) 0 eb)]))

;; A value rides into metal only when it is a non-object scalar — the JS
;; twin's `typeof !== 'object'` decision: a boolean, a string, or a number
;; that is not NaN (finite or ±Infinity — a 1e999 literal's value rides;
;; NaN cannot reach a value slot from read-token).
(defn -scalar-value? [v]
  (or (= v true) (= v false)
      (if (number? v) (not (NaN? v)) false)
      (string? v)))

(defn convert-node [n]
  (if (nil? n) nil
      (let [loc (vs.core/aget n N-LOC)
            eve-loc (if (nil? loc) nil (-metal-loc loc))
            ch (vs.core/aget n N-CHILDREN)]
        (if (not (nil? ch))
          ;; collection node
          (let [kids (loop [i 0 v []]
                       (if (< i (children-count ch))
                         (recur (inc i) (conj v (convert-node (children-at ch i))))
                         v))
                m {:type (vs.core/aget n N-TYPE) :children kids}
                m (let [o (vs.core/aget n N-OPEN)]
                    (if (and (not (nil? o)) (not (= o ""))) (assoc m :open o) m))
                m (let [c (vs.core/aget n N-CLOSE)]
                    (if (and (not (nil? c)) (not (= c ""))) (assoc m :close c) m))
                ;; an absent raw (every branch but the root) stays off; no
                ;; producer stores a nil raw
                m (let [r (vs.core/aget n N-RAW)]
                    (if (nil? r) m (assoc m :raw r)))
                m (let [v (vs.core/aget n N-VALUE)]
                    (if (and (not (nil? v)) (-scalar-value? v))
                      (assoc m :value v) m))
                m (if (nil? eve-loc) m (assoc m :loc eve-loc))
                m (let [dn (vs.core/aget n N-DEF-NAME)]
                    (if (and (not (nil? dn)) (not (= dn ""))) (assoc m :def-name dn) m))
                m (let [dk (vs.core/aget n N-DEF-KIND)]
                    (if (and (not (nil? dk)) (not (= dk ""))) (assoc m :def-kind dk) m))]
            m)
          ;; leaf node
          (let [m {:type (vs.core/aget n N-TYPE) :raw (vs.core/aget n N-RAW)}
                v (vs.core/aget n N-VALUE)
                m (if (and (not (identical? v -absent)) (not (nil? v)) (-scalar-value? v))
                    (assoc m :value v)
                    (if (and (not (identical? v -absent)) (nil? v)) (assoc m :value nil) m))
                m (if (nil? eve-loc) m (assoc m :loc eve-loc))]
            m)))))

;; ── polymorphic constructors + collection helpers ─────────────────────

(defn mk-ws [raw sibling]
  (if (and (not (nil? sibling)) (not (wood? sibling)))
    {:type "ws" :raw raw}
    (let [n (-new-node "ws")]
      (vs.core/aset n N-RAW raw)
      n)))

(defn mk-newline [sibling]
  (if (and (not (nil? sibling)) (not (wood? sibling)))
    {:type "newline" :raw "\n"}
    (let [n (-new-node "newline")]
      (vs.core/aset n N-RAW "\n")
      n)))

;; The JS twin's Object.assign copy: every slot but the memo cell.
(defn -copy-node [node]
  (let [c (vs.core/make-array N-SLOTS)]
    (loop [i 0]
      (if (< i N-MEMO)
        (do (vs.core/aset c i (vs.core/aget node i)) (recur (inc i)))
        c))))

;; cst-with-children — metal: assoc (structural sharing when unchanged);
;; wood: a copy holding new-children. new-children may be an array or an
;; Eve Vector: wood holds an array as given (the JS twin held its array)
;; and copies anything else into one; metal turns an array into a vector.
(defn cst-with-children [node new-children]
  (if (wood? node)
    (let [c (-copy-node node)]
      (vs.core/aset c N-CHILDREN
            (if (-builder? new-children)
              new-children
              (let [a (vs.core/make-array 0)
                    len (children-count new-children)]
                (loop [i 0]
                  (if (< i len)
                    (do (vs.core/conj! a (children-at new-children i)) (recur (inc i)))
                    a)))))
      c)
    (let [ch (if (-builder? new-children)
               (-vec-of-array new-children)
               new-children)
          old (get node :children)]
      (if (identical? ch old)
        node
        (assoc node :children ch)))))

;; Node identity: the same node, wood or metal (a metal node is a slab
;; value — same value block, same node).
(defn cst-same-node [a b]
  (identical? a b))

(defn child-index-of [parent target]
  (let [ch (cst-children parent)]
    (if (nil? ch)
      -1
      (let [len (children-count ch)]
        (loop [i 0]
          (if (< i len)
            (if (cst-same-node (children-at ch i) target) i (recur (inc i)))
            -1))))))

;; is-form-node consumes the trivia table through form-type?.
(defn is-form-node [n] (form-type? (cst-type n)))

(defn collect-form-children [node]
  (let [out (vs.core/make-array 0)
        len (cst-child-count node)]
    (loop [i 0]
      (if (< i len)
        (do (let [c (cst-child-at node i)]
              (if (is-form-node c) (vs.core/conj! out c) nil))
            (recur (inc i)))
        out))))

(defn children-some [node pred]
  (let [len (cst-child-count node)]
    (loop [i 0]
      (if (< i len)
        (if (pred (cst-child-at node i)) true (recur (inc i)))
        false))))

;; ── editing helpers (wood mutates in place; metal returns a new node) ──
;; The wood arms keep the JS twin's array semantics: a write at the length
;; appends, one past it pads with nil (a JS array's holes); a negative or
;; fractional index writes no element.
(defn -array-set! [arr idx v]
  (if (and (integer? idx) (>= idx 0))
    (do
      (loop []
        (if (< (vs.core/alength arr) idx) (do (vs.core/conj! arr nil) (recur)) nil))
      (if (= idx (vs.core/alength arr)) (vs.core/conj! arr v) (vs.core/aset arr idx v))
      arr)
    arr))

(defn cst-replace-child [node idx new-child]
  (let [ch (cst-children node)]
    (if (nil? ch)
      (throw (ex-info "cstReplaceChild: node has no children" {}))
      (if (-builder? ch)
        (do (-array-set! ch idx new-child) node)
        (assoc node :children (assoc ch idx new-child))))))

(defn cst-splice-children [node start del items]
  (let [ch (cst-children node)]
    (if (nil? ch)
      (throw (ex-info "cstSpliceChildren: node has no children" {}))
      (if (-builder? ch)
        ;; in-place splice: stash the tail, cut to `start` (the JS length
        ;; setter: pads with nil past the end, refuses a negative length),
        ;; push items, re-push the tail (identity preserved).
        (if (< start 0)
          (throw (ex-info "cstSpliceChildren: invalid array length" {}))
          (let [len (vs.core/alength ch)
                tail (vs.core/make-array 0)
                n (children-count items)]
            (loop [k (+ start del)]
              (if (< k len) (do (vs.core/conj! tail (vs.core/aget ch k)) (recur (inc k))) nil))
            (loop []
              (if (> (vs.core/alength ch) start) (do (vs.core/pop! ch) (recur)) nil))
            (loop []
              (if (< (vs.core/alength ch) start) (do (vs.core/conj! ch nil) (recur)) nil))
            (loop [i 0]
              (if (< i n)
                (do (vs.core/conj! ch (children-at items i)) (recur (inc i)))
                nil))
            (loop [i 0]
              (if (< i (vs.core/alength tail))
                (do (vs.core/conj! ch (vs.core/aget tail i)) (recur (inc i)))
                nil))
            node))
        (let [len (count ch)
              n (children-count items)]
          (assoc node :children
                 (loop [i 0 v []]
                   (if (< i start)
                     (recur (inc i) (conj v (nth ch i)))
                     (let [v (loop [j 0 v v]
                               (if (< j n)
                                 (recur (inc j) (conj v (children-at items j)))
                                 v))]
                       (loop [k (+ start del) v v]
                         (if (< k len)
                           (recur (inc k) (conj v (nth ch k)))
                           v)))))))))))

(defn cst-append-children [node items]
  (let [ch (cst-children node)
        n (children-count items)]
    (if (nil? ch)
      (throw (ex-info "cstAppendChildren: node has no children" {}))
      (if (-builder? ch)
        (do (loop [i 0]
              (if (< i n)
                (do (vs.core/conj! ch (children-at items i)) (recur (inc i)))
                nil))
            node)
        (assoc node :children
               (loop [i 0 v ch]
                 (if (< i n)
                   (recur (inc i) (conj v (children-at items i)))
                   v)))))))

;; Recursive bottom-up transform with structural sharing.
(defn cst-transform [node f]
  (if (nil? node)
    node
    (let [ch (cst-children node)
          current
          (if (nil? ch)
            node
            (let [is-metal (not (-builder? ch))
                  len (children-count ch)
                  new-children (vs.core/make-array 0)
                  changed (loop [i 0 changed false]
                            (if (< i len)
                              (let [child (children-at ch i)
                                    nc (cst-transform child f)]
                                (vs.core/conj! new-children nc)
                                (recur (inc i) (if (identical? nc child) changed true)))
                              changed))]
              (if changed
                (if is-metal
                  (assoc node :children (-vec-of-array new-children))
                  (let [c (-copy-node node)]
                    (vs.core/aset c N-CHILDREN new-children)
                    c))
                node)))]
      (f current))))

;; ── serialize CST back to source (lossless) ───────────────────────────
;; One walk pushes every piece onto one array and joins it once: a string
;; grown piece by piece here copies quadratically (MEASURED: 100k pieces
;; past the 2 GiB slab), one join is linear.
(defn -join [parts] (apply str parts))

(defn -collect-text [node out]
  (if (or (nil? node) (= node false))
    nil
    (let [ch (cst-children node)
          raw (cst-raw node)]
      (if (and (not (nil? raw)) (nil? ch))
        (vs.core/conj! out raw)
        (if (not (nil? ch))
          (let [len (children-count ch)]
            (vs.core/conj! out (cst-open node))
            (loop [i 0]
              (if (< i len)
                (do (-collect-text (children-at ch i) out)
                    (recur (inc i)))
                nil))
            (vs.core/conj! out (cst-close node)))
          (if (or (nil? raw) (= raw false)) nil (vs.core/conj! out raw)))))))

(defn cst-to-string [node]
  (let [out (vs.core/make-array 0)]
    (-collect-text node out)
    (-join out)))

;; ── form-index navigation (skip whitespace/comments) ──────────────────
(defn form-count [node]
  (if (or (nil? node) (not (cst-has-children node)))
    0
    (let [len (cst-child-count node)]
      (loop [i 0 n 0]
        (if (< i len)
          (recur (inc i) (if (is-form-node (cst-child-at node i)) (inc n) n))
          n)))))

(defn form-at [node index]
  (if (or (nil? node) (not (cst-has-children node)))
    nil
    (let [len (cst-child-count node)]
      (loop [i 0 n 0]
        (if (< i len)
          (let [c (cst-child-at node i)]
            (if (is-form-node c)
              (if (= n index) c (recur (inc i) (inc n)))
              (recur (inc i) n)))
          nil)))))

;; Get a value from a map CST node by keyword string.
(defn map-get [map-node k]
  (if (or (nil? map-node) (not (cst-has-children map-node)))
    nil
    (let [forms (collect-form-children map-node)
          len (vs.core/alength forms)]
      (loop [i 0]
        (if (< i (- len 1))
          (let [kn (vs.core/aget forms i)
                kt (cst-type kn)]
            (if (and (= kt "keyword")
                     (or (= (cst-value kn) k) (= (cst-raw kn) k)))
              (vs.core/aget forms (+ i 1))
              (recur (+ i 2))))
          nil)))))

;; get-in over form indices (integers) and map keys (strings); the path is
;; an array or a vector.
(defn cst-get-in [node path]
  (let [len (children-count path)]
    (loop [i 0 current node]
      (if (< i len)
        (if (or (nil? current) (not (cst-has-children current)))
          nil
          (let [seg (children-at path i)]
            (if (integer? seg)
              (recur (inc i) (form-at current seg))
              (recur (inc i) (map-get current seg)))))
        current))))

;; ── sexpr rendering (no formatting) ───────────────────────────────────
(declare sexpr)

(defn -sexpr-forms [node]
  (let [out (vs.core/make-array 0)
        len (cst-child-count node)]
    (loop [i 0]
      (if (< i len)
        (do (let [c (cst-child-at node i)]
              (if (is-form-node c) (vs.core/conj! out (sexpr c)) nil))
            (recur (inc i)))
        out))))

;; The strings of an array joined with sep between them.
(defn -join-sep [parts sep]
  (let [n (vs.core/alength parts)
        out (vs.core/make-array 0)]
    (loop [i 0]
      (if (< i n)
        (do (if (> i 0) (vs.core/conj! out sep) nil)
            (vs.core/conj! out (vs.core/aget parts i))
            (recur (inc i)))
        (-join out)))))

(defn sexpr [node]
  (if (or (nil? node) (= node false))
    "nil"
    (let [t (cst-type node)
          raw (cst-raw node)]
      (cond
        (or (= t "symbol") (= t "keyword") (= t "number") (= t "boolean")
            (= t "nil") (= t "char") (= t "regex") (= t "string"))
        raw

        (= t "list") (str "(" (-join-sep (-sexpr-forms node) " ") ")")
        (= t "vector") (str "[" (-join-sep (-sexpr-forms node) " ") "]")
        (= t "map") (str "{" (-join-sep (-sexpr-forms node) " ") "}")
        (= t "set") (str "#{" (-join-sep (-sexpr-forms node) " ") "}")
        (= t "quote") (str "'" (vs.core/aget (-sexpr-forms node) 0))
        (= t "deref") (str "@" (vs.core/aget (-sexpr-forms node) 0))
        (= t "meta") (let [fs (-sexpr-forms node)]
                       (str "^" (vs.core/aget fs 0) " " (vs.core/aget fs 1)))
        (= t "discard") (str "#_" (vs.core/aget (-sexpr-forms node) 0))
        (= t "root") (-join-sep (-sexpr-forms node) "\n")
        :else (if (or (nil? raw) (= raw false)) "" raw)))))

;; ── def finding ───────────────────────────────────────────────────────
(defn unwrap-meta [node]
  (loop [node node]
    (if (and (not (nil? node)) (= (cst-type node) "meta") (cst-has-children node))
      (let [forms (collect-form-children node)]
        (if (= (vs.core/alength forms) 0)
          node
          (recur (vs.core/aget forms (- (vs.core/alength forms) 1)))))
      node)))

;; Shared def-scan step: nil when `child` is not a def form, else the
;; [head-name name-node] pair (a 2-slot array) the three consumers pick
;; apart.
(defn -def-parts [child]
  (if (or (not (is-form-node child))
          (not (= (cst-type child) "list"))
          (not (cst-has-children child)))
    nil
    (let [forms (collect-form-children child)]
      (if (< (vs.core/alength forms) 2)
        nil
        (let [head (vs.core/aget forms 0)]
          (if (not (= (cst-type head) "symbol"))
            nil
            (let [hv (cst-value head)
                  head-val (if (or (nil? hv) (= hv "")) (cst-raw head) hv)]
              (if (not (is-def-head head-val))
                nil
                (let [name-node (unwrap-meta (vs.core/aget forms 1))]
                  (if (nil? name-node)
                    nil
                    (let [pair (vs.core/make-array 2)]
                      (vs.core/aset pair 0 head-val)
                      (vs.core/aset pair 1 name-node)
                      pair)))))))))))

(defn -def-name-of [name-node]
  (let [v (cst-value name-node)]
    (if (or (nil? v) (= v "")) (cst-raw name-node) v)))

(defn find-def [root-node nm]
  (if (or (nil? root-node) (not (cst-has-children root-node)))
    nil
    (let [len (cst-child-count root-node)]
      (loop [i 0]
        (if (< i len)
          (let [child (cst-child-at root-node i)
                tagged (cst-def-name child)]
            (if (and (not (nil? tagged)) (= tagged nm))
              child
              (let [parts (-def-parts child)]
                (if (nil? parts)
                  (recur (inc i))
                  (if (= (-def-name-of (vs.core/aget parts 1)) nm)
                    child
                    (recur (inc i)))))))
          nil)))))

;; The def names, in source order (an array of strings).
(defn list-defs [root-node]
  (let [names (vs.core/make-array 0)]
    (if (or (nil? root-node) (not (cst-has-children root-node)))
      names
      (let [len (cst-child-count root-node)]
        (loop [i 0]
          (if (< i len)
            (do
              (let [child (cst-child-at root-node i)
                    tagged (cst-def-name child)]
                (if (and (not (nil? tagged)) (> (.-length tagged) 0))
                  (vs.core/conj! names tagged)
                  (let [parts (-def-parts child)]
                    (if (nil? parts)
                      nil
                      (let [n (-def-name-of (vs.core/aget parts 1))]
                        (if (not (nil? n)) (vs.core/conj! names n) nil))))))
              (recur (inc i)))
            names))))))

;; The defs with their kinds: an array of {"name" … "kind" …} records.
(defn list-defs-with-kind [root-node]
  (let [result (vs.core/make-array 0)]
    (if (or (nil? root-node) (not (cst-has-children root-node)))
      result
      (let [len (cst-child-count root-node)]
        (loop [i 0]
          (if (< i len)
            (do
              (let [child (cst-child-at root-node i)
                    tagged (cst-def-name child)]
                (if (and (not (nil? tagged)) (> (.-length tagged) 0))
                  (vs.core/conj! result {"name" tagged
                                 "kind" (let [k (cst-def-kind child)]
                                          (if (or (nil? k) (= k "")) "unknown" k))})
                  (let [parts (-def-parts child)]
                    (if (nil? parts)
                      nil
                      (let [n (-def-name-of (vs.core/aget parts 1))]
                        (if (not (nil? n))
                          (vs.core/conj! result {"name" n "kind" (vs.core/aget parts 0)})
                          nil))))))
              (recur (inc i)))
            result))))))

;; ── the one CST grammar — cursor + productions ────────────────────────
;;
;; The cursor is a per-call array (C-SRC … below); the builder contract is
;; unchanged from cst.js: a string-keyed record {"wantsLoc" (line/col
;; tracking on/off) "leaf" (fn [tag start end loc]) "branch" (fn [tag start
;; end kids open close loc])}. Handles are opaque — arrays for the wood
;; builder. The cursor caches the builder's two fns and its wantsLoc.
;; The wood builder's record also says "wood" (and its "src"): the cursor
;; then calls wood-leaf / wood-branch DIRECTLY — the same calls its two fns
;; make — because a call through a fn value of four or more arguments
;; costs ~7.5–13.6 KB of slab and ~85–130 µs here (MEASURED, 2026-10-06;
;; a direct call costs nothing), once per node.
;; Scanning is by byte (.charCodeAt — the string's native index); a
;; character is consumed whole (its UTF-8 sequence), so a token boundary
;; falls where the JS twin's fell.
(def C-SRC 0)
(def C-POS 1)
(def C-LINE 2)
(def C-LS 3)
(def C-B 4)
(def C-WANT-LOC 5)
(def C-LEN 6)
(def C-LEAF 7)
(def C-BRANCH 8)
(def C-WOOD 9)
(def C-WOOD-SRC 10)
(def C-ADJ 11)

(def C-SLOTS 12)

(defn cursor-use-builder [cur builder]
  (vs.core/aset cur C-B builder)
  (vs.core/aset cur C-WANT-LOC (= (get builder "wantsLoc") true))
  (vs.core/aset cur C-LEAF (get builder "leaf"))
  (vs.core/aset cur C-BRANCH (get builder "branch"))
  (vs.core/aset cur C-WOOD (= (get builder "wood") true))
  (vs.core/aset cur C-WOOD-SRC (get builder "src"))
  cur)

(defn make-cursor [source builder]
  (let [cur (vs.core/make-array C-SLOTS)]
    (vs.core/aset cur C-SRC source)
    (vs.core/aset cur C-POS 0)
    (vs.core/aset cur C-LINE 1)
    (vs.core/aset cur C-LS 0)
    (vs.core/aset cur C-ADJ 0)
    (vs.core/aset cur C-LEN (.-length source))
    (cursor-use-builder cur builder)))

(declare wood-leaf)
(declare wood-branch)

(defn -leaf [cur tag start end loc]
  (if (vs.core/aget cur C-WOOD)
    (wood-leaf (vs.core/aget cur C-WOOD-SRC) tag start end loc)
    ((vs.core/aget cur C-LEAF) tag start end loc)))

(defn -branch [cur tag start end kids open close loc]
  (if (vs.core/aget cur C-WOOD)
    (wood-branch tag start end kids open close loc)
    ((vs.core/aget cur C-BRANCH) tag start end kids open close loc)))

(defn at-end? [cur]
  (>= (vs.core/aget cur C-POS) (vs.core/aget cur C-LEN)))

;; The byte at pos+offset; -1 past the end.
(defn -peek-byte [cur offset]
  (let [p (vs.core/aget cur C-POS)]
    (.charCodeAt (vs.core/aget cur C-SRC) (if (= offset 0) p (+ p offset)))))

;; The byte length of the UTF-8 character whose lead byte is b (a stray
;; continuation or invalid lead byte stands alone).
(defn -char-len [b]
  (cond (< b 192) 1 (< b 224) 2 (< b 240) 3 (< b 248) 4 :else 1))

;; The length of the character at byte i, clipped to the source.
(defn -char-len-at [src i len]
  (let [k (-char-len (.charCodeAt src i))]
    (if (> (+ i k) len) (- len i) k)))

;; The character at pos+offset (its UTF-8 sequence), or nil past the end.
(defn peek-at [cur offset]
  (let [i (+ (vs.core/aget cur C-POS) offset)
        len (vs.core/aget cur C-LEN)]
    (if (< i len)
      (let [src (vs.core/aget cur C-SRC)]
        (.slice src i (+ i (-char-len-at src i len))))
      nil)))

;; Consume one character; answer its lead byte. line/col advance as the JS
;; twin's did: a newline starts the next line at col 1, any other
;; character adds its UTF-16 length to col.
(defn -advance! [cur]
  (let [src (vs.core/aget cur C-SRC)
        p (vs.core/aget cur C-POS)
        len (vs.core/aget cur C-LEN)
        b (.charCodeAt src p)
        n (if (>= p len) 1 (-char-len-at src p len))]
    (vs.core/aset cur C-POS (+ p n))
    (if (vs.core/aget cur C-WANT-LOC)
      (if (= b 10)
        (do
          (vs.core/aset cur C-LINE (+ (vs.core/aget cur C-LINE) 1))
          (vs.core/aset cur C-LS (+ p n))
          (vs.core/aset cur C-ADJ 0))
        (if (> n 1)
          (vs.core/aset cur C-ADJ (+ (vs.core/aget cur C-ADJ) (if (= n 4) -2 (- 1 n))))
          nil))
      nil)
    b))

(defn -col [cur]
  (+ (+ 1 (- (vs.core/aget cur C-POS) (vs.core/aget cur C-LS))) (vs.core/aget cur C-ADJ)))

;; Consume one character and answer it.
(defn advance [cur]
  (let [p (vs.core/aget cur C-POS)]
    (-advance! cur)
    (.slice (vs.core/aget cur C-SRC) p (vs.core/aget cur C-POS))))

;; Capture line/col/startByte before a production consumes its opener.
(defn loc-here [cur]
  (if (vs.core/aget cur C-WANT-LOC)
    (let [o (vs.core/make-array 4)]
      (vs.core/aset o L-LINE (vs.core/aget cur C-LINE))
      (vs.core/aset o L-COL (-col cur))
      (vs.core/aset o L-START (vs.core/aget cur C-POS))
      o)
    nil))

;; Finish a node's loc: fill the byte span of a captured loc, or build one
;; from the cursor's CURRENT line/col (the historical behavior for
;; keywords, chars, regexes, ns-maps and trivia).
(defn stamp-loc [cur loc start end]
  (if (not (vs.core/aget cur C-WANT-LOC))
    nil
    (if (not (nil? loc))
      (do
        (if (nil? (vs.core/aget loc L-START)) (vs.core/aset loc L-START start) nil)
        (vs.core/aset loc L-END end)
        loc)
      (let [o (vs.core/make-array 4)]
        (vs.core/aset o L-LINE (vs.core/aget cur C-LINE))
        (vs.core/aset o L-COL (-col cur))
        (vs.core/aset o L-START start)
        (vs.core/aset o L-END end)
        o))))

(declare read-node)

;; Trivia: ws/newline/comma runs merge into one 'ws' node; comments break
;; the merge so they stay individually addressable. The byte set is the
;; trivia-chars table (via -trivia-bytes). Pushes onto `nodes` in place.
(defn read-interstitial [cur nodes]
  (loop []
    (if (at-end? cur)
      nil
      (let [b (-peek-byte cur 0)]
        (cond
          (-ws-byte? b)
          (let [start (vs.core/aget cur C-POS)]
            (loop []
              (if (and (not (at-end? cur)) (-ws-byte? (-peek-byte cur 0)))
                (do (-advance! cur) (recur))
                nil))
            (vs.core/conj! nodes (-leaf cur T-WS start (vs.core/aget cur C-POS)
                                (stamp-loc cur nil start (vs.core/aget cur C-POS))))
            (recur))

          (= b 59)                                   ;; ;
          (let [start (vs.core/aget cur C-POS)]
            (loop []
              (if (and (not (at-end? cur)) (not (= (-peek-byte cur 0) 10)))
                (do (-advance! cur) (recur))
                nil))
            (vs.core/conj! nodes (-leaf cur T-COMMENT start (vs.core/aget cur C-POS)
                                (stamp-loc cur nil start (vs.core/aget cur C-POS))))
            (recur))

          :else nil)))))

;; A bracketed collection. outer-start overrides the start byte for the
;; dispatch forms whose opener begins before the bracket (#{ #( #:ns{).
;; outer-loc: :loc-here → capture here (the JS `undefined` default);
;; nil → defer to the post-consume cursor; a loc → use it.
(defn read-collection [cur tag open close outer-start outer-loc]
  (let [start (if (nil? outer-start) (vs.core/aget cur C-POS) outer-start)
        loc (if (= outer-loc :loc-here) (loc-here cur) outer-loc)
        close-b (.charCodeAt close 0)]
    (-advance! cur)
    (let [kids (vs.core/make-array 0)]
      (loop [closed false done false]
        (if done
          (-branch cur tag start (vs.core/aget cur C-POS) kids open
                   (if closed close "")
                   (stamp-loc cur loc start (vs.core/aget cur C-POS)))
          (if (at-end? cur)
            (recur closed true)
            (do
              (read-interstitial cur kids)
              (if (at-end? cur)
                (recur closed true)
                (if (= (-peek-byte cur 0) close-b)
                  (do (-advance! cur) (recur true true))
                  (do (vs.core/conj! kids (read-node cur))
                      (recur closed false)))))))))))

(defn read-string-node [cur]
  (let [start (vs.core/aget cur C-POS)]
    (-advance! cur)
    (loop []
      (if (at-end? cur)
        nil
        (let [b (-advance! cur)]
          (cond
            (= b 92) (do (if (not (at-end? cur)) (-advance! cur) nil) (recur))   ;; \
            (= b 34) nil                                                          ;; "
            :else (recur)))))
    (-leaf cur T-STRING start (vs.core/aget cur C-POS)
           (stamp-loc cur nil start (vs.core/aget cur C-POS)))))

;; Symbol-token terminator set is the symbol-terminators table (via
;; -symbol-term-bytes).
(defn read-symbol-chars [cur]
  (loop []
    (if (at-end? cur)
      nil
      (if (-symbol-term-byte? (-peek-byte cur 0))
        nil
        (do (-advance! cur) (recur))))))

(defn read-keyword [cur]
  (let [start (vs.core/aget cur C-POS)]
    (-advance! cur)
    (if (= (-peek-byte cur 0) 58) (-advance! cur) nil)        ;; :
    (read-symbol-chars cur)
    (-leaf cur T-KEYWORD start (vs.core/aget cur C-POS)
           (stamp-loc cur nil start (vs.core/aget cur C-POS)))))

;; ── JS numeric strings (the JS twin's Number(raw)) ────────────────────
;; Number(s) trims WhiteSpace / LineTerminator at both ends, then reads a
;; StrNumericLiteral: 0x / 0o / 0b digits (no sign), or an optional sign
;; and Infinity, or digits [. digits?] [e [+-] digits], or . digits
;; [e [+-] digits]. -js-number answers that number, nil where Number reads
;; NaN. A decimal reads through parse-double — the runtime's correctly
;; rounded conversion, whose grammar holds the JS one; a radix literal is
;; exact, rounded to nearest-even past 2^53 as JS rounds it.

;; JS WhiteSpace and LineTerminator code points.
(defn -js-space-cp? [cp]
  (or (= cp 9) (= cp 10) (= cp 11) (= cp 12) (= cp 13) (= cp 32)
      (= cp 160) (= cp 5760) (and (>= cp 8192) (<= cp 8202))
      (= cp 8232) (= cp 8233) (= cp 8239) (= cp 8287) (= cp 12288) (= cp 65279)))

;; The code point of the UTF-8 sequence at byte i of s, n bytes long.
(defn -cp-at [s i n]
  (let [b (.charCodeAt s i)]
    (cond
      (= n 1) b
      (= n 2) (+ (* (bit-and b 31) 64) (bit-and (.charCodeAt s (+ i 1)) 63))
      (= n 3) (+ (* (bit-and b 15) 4096)
                 (* (bit-and (.charCodeAt s (+ i 1)) 63) 64)
                 (bit-and (.charCodeAt s (+ i 2)) 63))
      :else (+ (* (bit-and b 7) 262144)
               (* (bit-and (.charCodeAt s (+ i 1)) 63) 4096)
               (* (bit-and (.charCodeAt s (+ i 2)) 63) 64)
               (bit-and (.charCodeAt s (+ i 3)) 63)))))

;; The byte where the character ending at byte `end` starts.
(defn -char-start-before [s end]
  (loop [i (- end 1)]
    (if (and (> i 0) (= (bit-and (.charCodeAt s i) 192) 128)) (recur (- i 1)) i)))

(defn -digit-value [b]
  (cond (and (>= b 48) (<= b 57)) (- b 48)      ;; 0-9
        (and (>= b 97) (<= b 102)) (- b 87)     ;; a-f
        (and (>= b 65) (<= b 70)) (- b 55)      ;; A-F
        :else 99))

;; Bytes [i, end) of s all digits below radix (one at least)?
(defn -radix-digits? [s i end radix]
  (if (>= i end)
    false
    (loop [k i]
      (if (< k end)
        (if (< (-digit-value (.charCodeAt s k)) radix) (recur (inc k)) false)
        true))))

;; The run of ASCII decimal digits from byte i: its end.
(defn -digits-end [s i end]
  (loop [k i]
    (if (and (< k end) (let [b (.charCodeAt s k)] (and (>= b 48) (<= b 57))))
      (recur (inc k))
      k)))

;; x · 2^k, exact (doubling is exact until it overflows to Infinity).
(defn -scale2 [x k]
  (loop [i 0 v x]
    (if (< i k) (recur (inc i) (* v 2)) v)))

;; The value of digits [i, end) in radix 2^bits (bits 1, 3 or 4): exact
;; below 2^53, else the nearest double, ties to even.
(defn -radix-value [s i end bits]
  (let [radix (-scale2 1 bits)
        start (loop [k i]                              ;; skip leading zeros
                (if (and (< k (- end 1)) (= (-digit-value (.charCodeAt s k)) 0)) (recur (inc k)) k))
        top (-digit-value (.charCodeAt s start))
        top-bits (loop [b 0 v top] (if (> v 0) (recur (inc b) (quot v 2)) b))
        total (+ top-bits (* bits (- end start 1)))]
    (if (<= total 53)
      (loop [k start v 0]
        (if (< k end) (recur (inc k) (+ (* v radix) (-digit-value (.charCodeAt s k)))) v))
      ;; the top 53 bits, then the guard bit, then whether any bit below is set
      (let [r (vs.core/make-array 4)]                           ;; [mantissa bits-taken guard sticky]
        (vs.core/aset r 0 0) (vs.core/aset r 1 0) (vs.core/aset r 2 0) (vs.core/aset r 3 0)
        (loop [k start]
          (if (< k end)
            (let [d (-digit-value (.charCodeAt s k))]
              (loop [j (- (if (= k start) top-bits bits) 1)]
                (if (>= j 0)
                  (let [bit (bit-and (quot d (-scale2 1 j)) 1)
                        taken (vs.core/aget r 1)]
                    (cond (< taken 53) (do (vs.core/aset r 0 (+ (* (vs.core/aget r 0) 2) bit)) (vs.core/aset r 1 (inc taken)))
                          (= taken 53) (do (vs.core/aset r 2 bit) (vs.core/aset r 1 (inc taken)))
                          :else (if (= bit 1) (vs.core/aset r 3 1) nil))
                    (recur (dec j)))
                  nil))
              (recur (inc k)))
            nil))
        (let [m (vs.core/aget r 0)
              up (and (= (vs.core/aget r 2) 1) (or (= (vs.core/aget r 3) 1) (= (mod m 2) 1)))]
          (-scale2 (double (if up (+ m 1) m)) (- total 53)))))))

;; A decimal StrDecimalLiteral over bytes [i, end), after an optional sign?
(defn -js-decimal? [s i end]
  (let [i (if (and (< i end) (let [b (.charCodeAt s i)] (or (= b 43) (= b 45)))) (inc i) i)]
    (if (and (< i end) (= (.charCodeAt s i) 73) (= (.slice s i end) "Infinity"))   ;; I
      true
      (let [a (-digits-end s i end)
            dot (and (< a end) (= (.charCodeAt s a) 46))                           ;; .
            f (if dot (-digits-end s (inc a) end) a)
            digits (+ (- a i) (if dot (- f (inc a)) 0))]
        (if (= digits 0)
          false
          (if (= f end)
            true
            (if (= (bit-or (.charCodeAt s f) 32) 101)                              ;; e E
              (let [e (inc f)
                    e (if (and (< e end) (let [b (.charCodeAt s e)] (or (= b 43) (= b 45)))) (inc e) e)
                    d (-digits-end s e end)]
                (and (> d e) (= d end)))
              false)))))))

(defn -js-number [raw]
  (let [len (.-length raw)
        end (loop [e len]                                ;; trim the end
              (if (> e 0)
                (let [c (-char-start-before raw e)]
                  (if (-js-space-cp? (-cp-at raw c (- e c))) (recur c) e))
                e))
        start (loop [i 0]                                ;; trim the start
                (if (< i end)
                  (let [n (-char-len-at raw i end)]
                    (if (-js-space-cp? (-cp-at raw i n)) (recur (+ i n)) i))
                  i))]
    (if (= start end)
      0
      (let [b0 (.charCodeAt raw start)
            b1 (if (< (+ start 1) end) (bit-or (.charCodeAt raw (+ start 1)) 32) -1)]
        (if (and (= b0 48) (or (= b1 120) (= b1 111) (= b1 98)))   ;; 0x 0o 0b
          (let [bits (cond (= b1 120) 4 (= b1 111) 3 :else 1)]
            (if (-radix-digits? raw (+ start 2) end (-scale2 1 bits))
              (-radix-value raw (+ start 2) end bits)
              nil))
          (if (-js-decimal? raw start end)
            (parse-double (.slice raw start end))
            nil))))))

;; Token classification: exact raws through token-exact-tags, numeric
;; candidates through numeric-prefix-patterns + -js-number.
(defn read-token [cur]
  (let [start (vs.core/aget cur C-POS)
        loc (loc-here cur)]
    (read-symbol-chars cur)
    (let [raw (.slice (vs.core/aget cur C-SRC) start (vs.core/aget cur C-POS))
          exact (get token-exact-tags raw)
          tag (if (nil? exact)
                (if (numeric-candidate? raw)
                  (if (nil? (-js-number raw)) T-SYMBOL T-NUMBER)
                  T-SYMBOL)
                exact)]
      (-leaf cur tag start (vs.core/aget cur C-POS)
             (stamp-loc cur loc start (vs.core/aget cur C-POS))))))

(defn read-wrapping [cur tag prefix-len]
  (let [start (vs.core/aget cur C-POS)
        loc (loc-here cur)
        open (.slice (vs.core/aget cur C-SRC) start (+ start prefix-len))]
    (loop [i 0]
      (if (< i prefix-len) (do (-advance! cur) (recur (inc i))) nil))
    (let [kids (vs.core/make-array 0)]
      (read-interstitial cur kids)
      (if (not (at-end? cur)) (vs.core/conj! kids (read-node cur)) nil)
      (-branch cur tag start (vs.core/aget cur C-POS) kids open ""
               (stamp-loc cur loc start (vs.core/aget cur C-POS))))))

(defn read-meta [cur]
  (let [start (vs.core/aget cur C-POS)
        loc (loc-here cur)]
    (-advance! cur)
    (let [kids (vs.core/make-array 0)]
      (read-interstitial cur kids)
      (if (not (at-end? cur)) (vs.core/conj! kids (read-node cur)) nil)
      (read-interstitial cur kids)
      (if (not (at-end? cur)) (vs.core/conj! kids (read-node cur)) nil)
      (-branch cur T-META start (vs.core/aget cur C-POS) kids "^" ""
               (stamp-loc cur loc start (vs.core/aget cur C-POS))))))

;; An ASCII letter (the JS twin's /[a-zA-Z]/ over one char).
(defn -ascii-letter? [b]
  (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122))))

(defn read-char-literal [cur]
  (let [start (vs.core/aget cur C-POS)]
    (-advance! cur)
    (if (at-end? cur)
      nil
      (if (-ascii-letter? (-peek-byte cur 0))
        (read-symbol-chars cur)
        (-advance! cur)))
    (-leaf cur T-CHAR start (vs.core/aget cur C-POS)
           (stamp-loc cur nil start (vs.core/aget cur C-POS)))))

(defn read-dispatch [cur]
  (let [start (vs.core/aget cur C-POS)
        ch2 (-peek-byte cur 1)]
    (cond
      ;; set literal #{...}
      (= ch2 123)
      (do (-advance! cur)
          (read-collection cur T-SET "#{" "}" start :loc-here))

      ;; symbolic values ##Inf ##-Inf ##NaN — one symbol token, so the
      ;; second # is NOT treated as another dispatch form (that would eat
      ;; subsequent tokens as a tagged literal's value and derail paren
      ;; balance for the rest of the file).
      (= ch2 35)
      (do (-advance! cur)
          (-advance! cur)
          (if (and (not (at-end? cur)) (= (-peek-byte cur 0) 45)) (-advance! cur) nil)
          (read-symbol-chars cur)
          (-leaf cur T-SYMBOL start (vs.core/aget cur C-POS)
                 (stamp-loc cur nil start (vs.core/aget cur C-POS))))

      ;; discard #_form
      (= ch2 95)
      (let [loc (loc-here cur)]
        (-advance! cur)
        (-advance! cur)
        (let [kids (vs.core/make-array 0)]
          (read-interstitial cur kids)
          (if (not (at-end? cur)) (vs.core/conj! kids (read-node cur)) nil)
          (-branch cur T-DISCARD start (vs.core/aget cur C-POS) kids "#_" ""
                   (stamp-loc cur loc start (vs.core/aget cur C-POS)))))

      ;; regex #"pattern"
      (= ch2 34)
      (do (-advance! cur)
          (-advance! cur)
          (loop []
            (if (at-end? cur)
              nil
              (let [c (-advance! cur)]
                (cond
                  (= c 92) (do (if (not (at-end? cur)) (-advance! cur) nil) (recur))
                  (= c 34) nil
                  :else (recur)))))
          (-leaf cur T-REGEX start (vs.core/aget cur C-POS)
                 (stamp-loc cur nil start (vs.core/aget cur C-POS))))

      ;; anonymous fn #(...) — one node whose children are the list's,
      ;; with the loc anchored on the # rather than on the (.
      (= ch2 40)
      (let [loc (loc-here cur)]
        (-advance! cur)
        (read-collection cur T-ANON-FN "#(" ")" start loc))

      ;; var quote #'sym
      (= ch2 39)
      (let [loc (loc-here cur)]
        (-advance! cur)
        (-advance! cur)
        (let [kids (vs.core/make-array 0)]
          (read-interstitial cur kids)
          (if (not (at-end? cur)) (vs.core/conj! kids (read-node cur)) nil)
          (-branch cur T-VAR-QUOTE start (vs.core/aget cur C-POS) kids "#'" ""
                   (stamp-loc cur loc start (vs.core/aget cur C-POS)))))

      ;; namespaced map #:ns{...} / #::ns{...}. The prefix is scanned
      ;; first so it can ride the open delimiter; the children are the
      ;; map's own, which keeps a single node per ns-map in both reps.
      (= ch2 58)
      (do (-advance! cur)
          (loop []
            (if (and (not (at-end? cur)) (not (= (-peek-byte cur 0) 123)))
              (do (-advance! cur) (recur))
              nil))
          (if (not (at-end? cur))
            (let [prefix (.slice (vs.core/aget cur C-SRC) start (vs.core/aget cur C-POS))]
              (read-collection cur T-NS-MAP (str prefix "{") "}" start nil))
            (-leaf cur T-SYMBOL start (vs.core/aget cur C-POS)
                   (stamp-loc cur nil start (vs.core/aget cur C-POS)))))

      ;; tagged literal #tag value
      :else
      (let [loc (loc-here cur)]
        (-advance! cur)
        (let [kids (vs.core/make-array 0)]
          (vs.core/conj! kids (read-node cur))
          (read-interstitial cur kids)
          (if (not (at-end? cur)) (vs.core/conj! kids (read-node cur)) nil)
          (-branch cur T-TAGGED start (vs.core/aget cur C-POS) kids "#" ""
                   (stamp-loc cur loc start (vs.core/aget cur C-POS))))))))

(defn read-node [cur]
  (let [b (-peek-byte cur 0)]
    (cond
      (= b 40) (read-collection cur T-LIST "(" ")" nil :loc-here)      ;; (
      (= b 91) (read-collection cur T-VECTOR "[" "]" nil :loc-here)    ;; [
      (= b 123) (read-collection cur T-MAP "{" "}" nil :loc-here)      ;; {
      (= b 34) (read-string-node cur)                                  ;; "
      (= b 58) (read-keyword cur)                                      ;; :
      (= b 39) (read-wrapping cur T-QUOTE 1)                           ;; '
      (= b 64) (read-wrapping cur T-DEREF 1)                           ;; @
      (= b 96) (read-wrapping cur T-SYNTAX-QUOTE 1)                    ;; `
      (= b 126) (if (= (-peek-byte cur 1) 64)                          ;; ~ ~@
                  (read-wrapping cur T-UNQUOTE-SPLICING 2)
                  (read-wrapping cur T-UNQUOTE 1))
      (= b 94) (read-meta cur)                                         ;; ^
      (= b 35) (read-dispatch cur)                                     ;; #
      (= b 92) (read-char-literal cur)                                 ;; \
      ;; unexpected closer — consume one char as a symbol so the
      ;; round-trip preserves the byte and the loop can't hang
      (or (= b 41) (= b 93) (= b 125))
      (let [start (vs.core/aget cur C-POS)]
        (-advance! cur)
        (-leaf cur T-SYMBOL start (vs.core/aget cur C-POS)
               (stamp-loc cur nil start (vs.core/aget cur C-POS))))
      :else (read-token cur))))

(defn read-all [cur]
  (let [nodes (vs.core/make-array 0)]
    (loop []
      (if (at-end? cur)
        nodes
        (do
          (read-interstitial cur nodes)
          (if (at-end? cur)
            nodes
            (do (vs.core/conj! nodes (read-node cur))
                (recur))))))))

;; ── the wood builder ──────────────────────────────────────────────────
;; Wood nodes (the slots above): leaves carry type raw value? loc?,
;; branches type children open close loc — `value` derived from
;; (tag, raw) through the leaf-value-derivation table.

;; JSON string-token validity — stands in for the JS twin's
;; try { JSON.parse } catch: a token this accepts decodes through
;; -json-string-decode; everything else takes the text between the quotes.
;; Mirrors JSON.parse's string grammar: closing unescaped quote required,
;; no raw control chars (< 0x20), escapes limited to " \ / b f n r t and
;; uXXXX. Byte-wise is char-wise here: every byte the grammar names is
;; ASCII, and a multi-byte character's bytes are all ≥ 0x80.
(defn -hex-digit? [c]
  (or (and (>= c 48) (<= c 57))       ;; 0-9
      (and (>= c 65) (<= c 70))       ;; A-F
      (and (>= c 97) (<= c 102))))    ;; a-f

(defn -valid-json-string? [raw]
  (let [len (.-length raw)]
    (if (or (< len 2)
            (not (= (.charCodeAt raw 0) 34))
            (not (= (.charCodeAt raw (- len 1)) 34)))
      false
      (loop [i 1]
        (if (>= i (- len 1))
          (= i (- len 1))                        ;; landed exactly on the closer
          (let [c (.charCodeAt raw i)]
            (cond
              (< c 32) false                     ;; raw control char
              (= c 34) false                     ;; interior unescaped quote
              (= c 92)                           ;; backslash escape
              (if (>= (+ i 1) (- len 1))
                false                            ;; escape can't reach past closer
                (let [e (.charCodeAt raw (+ i 1))]
                  (cond
                    ;; " \ / b f n r t
                    (or (= e 34) (= e 92) (= e 47) (= e 98)
                        (= e 102) (= e 110) (= e 114) (= e 116))
                    (recur (+ i 2))
                    (= e 117)                    ;; \uXXXX
                    (if (and (< (+ i 5) (- len 1))
                             (-hex-digit? (.charCodeAt raw (+ i 2)))
                             (-hex-digit? (.charCodeAt raw (+ i 3)))
                             (-hex-digit? (.charCodeAt raw (+ i 4)))
                             (-hex-digit? (.charCodeAt raw (+ i 5))))
                      (recur (+ i 6))
                      false)
                    :else false)))
              :else (recur (inc i)))))))))

;; The 4 hex digits at byte i, as a number.
(defn -hex4 [s i]
  (+ (* (-digit-value (.charCodeAt s i)) 4096)
     (* (-digit-value (.charCodeAt s (+ i 1))) 256)
     (* (-digit-value (.charCodeAt s (+ i 2))) 16)
     (-digit-value (.charCodeAt s (+ i 3)))))

;; The character a one-letter JSON escape stands for.
(defn -json-escape-str [e]
  (cond (= e 98) (str (char 8))           ;; \b
        (= e 102) (str (char 12))         ;; \f
        (= e 110) "\n"
        (= e 114) "\r"
        (= e 116) "\t"
        :else (str (char e))))            ;; \" \\ \/

;; What JSON.parse answers for a token -valid-json-string? accepts: the
;; text between the quotes with its escapes decoded — a \uXXXX high/low
;; surrogate pair is one character, a lone surrogate stays itself (the
;; runtime's 3-byte encoding of it, as \uXXXX in a string literal reads).
(defn -json-string-decode [raw]
  (let [len (.-length raw)
        last (- len 1)
        out (vs.core/make-array 0)]
    (loop [i 1 run 1]
      (if (>= i last)
        (do (if (< run i) (vs.core/conj! out (.slice raw run i)) nil)
            (-join out))
        (if (= (.charCodeAt raw i) 92)
          (let [e (.charCodeAt raw (+ i 1))]
            (if (< run i) (vs.core/conj! out (.slice raw run i)) nil)
            (if (= e 117)
              (let [u (-hex4 raw (+ i 2))
                    lo (if (and (>= u 55296) (<= u 56319)            ;; a high surrogate …
                                (< (+ i 11) last)
                                (= (.charCodeAt raw (+ i 6)) 92)
                                (= (.charCodeAt raw (+ i 7)) 117))
                         (-hex4 raw (+ i 8))
                         -1)]
                (if (and (>= lo 56320) (<= lo 57343))               ;; … and its low half
                  (do (vs.core/conj! out (str (vs.core/char (+ 65536 (* (- u 55296) 1024) (- lo 56320)))))
                      (recur (+ i 12) (+ i 12)))
                  (do (vs.core/conj! out (str (vs.core/char u)))
                      (recur (+ i 6) (+ i 6)))))
              (do (vs.core/conj! out (-json-escape-str e))
                  (recur (+ i 2) (+ i 2)))))
          (recur (inc i) run))))))

;; raw from byte `from` up to its last character, exclusive (the JS twin's
;; .slice(from, -1); the last character is dropped whole).
(defn -slice-inner [raw from]
  (let [len (.-length raw)
        end (if (= len 0) 0 (-char-start-before raw len))]
    (if (< end from) "" (.slice raw from end))))

(defn string-token-value [raw]
  (if (-valid-json-string? raw)
    (-json-string-decode raw)
    (-slice-inner raw 1)))

;; WHICH derivation applies per tag is the leaf-value-derivation table;
;; the derivations themselves are the JS twin's (JSON.parse, Number) in .vs.
(defn wood-leaf [src tag start end loc]
  (let [raw (.slice src start end)
        n (-new-node (tag-name tag))
        kind (leaf-value-kind tag)]
    (vs.core/aset n N-RAW raw)
    (cond
      (= kind "none") nil        ;; trivia, or a collection tag reaching leaf() (empty coll)
      (= kind "js-string") (vs.core/aset n N-VALUE (string-token-value raw))
      (= kind "nil") (vs.core/aset n N-VALUE nil)
      (= kind "boolean") (vs.core/aset n N-VALUE (= raw "true"))
      (= kind "js-number") (vs.core/aset n N-VALUE (-js-number raw))
      (= kind "regex-body") (vs.core/aset n N-VALUE (-slice-inner raw 2))
      (= kind "raw") (vs.core/aset n N-VALUE raw)
      :else nil)
    (if (not (nil? loc))
      (vs.core/aset n N-LOC loc)
      nil)
    n))

;; `open` may be nil to take the tag's default; ns-maps pass a prefix.
(defn wood-branch [tag start end kids open close loc]
  (let [n (-new-node (tag-name tag))]
    (vs.core/aset n N-CHILDREN kids)
    (vs.core/aset n N-OPEN (if (nil? open) (tag-open-str tag) open))
    (vs.core/aset n N-CLOSE close)
    (vs.core/aset n N-LOC loc)
    n))

(defn wood-builder [src]
  {"src" src
   "wantsLoc" true
   "wood" true
   "leaf" (fn [tag start end loc] (wood-leaf src tag start end loc))
   "branch" (fn [tag start end kids open close loc]
              (wood-branch tag start end kids open close loc))})

;; ── parse entry points ────────────────────────────────────────────────
(defn parse [source]
  (let [cur (make-cursor source (wood-builder source))
        children (read-all cur)
        root (-new-node "root")
        l (vs.core/make-array 4)]
    (vs.core/aset root N-CHILDREN children)
    (vs.core/aset root N-RAW source)
    (vs.core/aset l L-LINE 1)
    (vs.core/aset l L-COL 1)
    (vs.core/aset l L-START 0)
    (vs.core/aset l L-END (.-length source))
    (vs.core/aset root N-LOC l)
    root))

;; Incremental stepper — what a generator over the source drives: each
;; call returns the next batch (an array: a trivia run, then at most one
;; form); an empty batch means end of input.
(defn parse-incremental-start [source]
  (make-cursor source (wood-builder source)))

(defn parse-incremental-next [cur]
  (let [nodes (vs.core/make-array 0)]
    (if (at-end? cur)
      nodes
      (do
        (read-interstitial cur nodes)
        (if (at-end? cur)
          nodes
          (do (vs.core/conj! nodes (read-node cur))
              nodes))))))
