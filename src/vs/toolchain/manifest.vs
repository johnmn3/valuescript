(ns vs.toolchain.manifest
  "The manifests of a landed generation — `valuescript.manifest.json` (the builder: its bytes, import surface, sealed
   table and the `generation` block check-artifact-freshness measures) and `valuescript-core.manifest.json` (the
   minimal core THE LINK derives from it) — and the member source digests they record. The same records as
   vs/scripts/the-link/write-manifest.py and member-src.py; the manifests are written as
   Python's `json.dump(…, indent=2)` writes them, byte for byte.

   What the Python scripts read from git arrives here as explicit inputs: the driver passes the full commit shas, extracts the
   corpus at each commit into a tree (`<tree>/vs/src/vs/…`), runs `members` over each file there, and hashes every file
   the manifest names with `sha256` (one process each), handing the digests over as `<path> <sha256>` lines."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.symtab :as sym]
            [vs.toolchain.seal :as st]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.stream :as stream]
            [vs.file :as file]))

(defn- owned-records
  "the stream's records in order as [name owner zeroed?]: owner is the record's own name, or for a closure record
   (`clo-…`) the nearest preceding named record's (kept.py's owner); zeroed? when m<k>.wasm is missing or empty"
  [d]
  (let [st (stream/read-stream (file/read-file (str d "/all.rec")))]
    (when (:bad-tag st) (throw (ex-info (str "bad tag " (:bad-tag st) " at " (:at st)) {})))
    (loop [k 0 owner nil out []]
      (if (= k (:records st))
        out
        (let [nm (stream/record-name st k) clo? (.startsWith nm "clo-") owner (if clo? owner nm)]
          (recur (inc k) owner (conj out [nm owner (< (stream/file-size (str d "/m" k ".wasm")) 1)])))))))

(defn refuse [msg] (throw (ex-info msg {:refused true})))

(defn- exists? [path] (try (do (file/read-file path) true) (catch Exception e false)))

(defn stem [p] (if (.endsWith p ".wasm") (subs p 0 (- (count p) 5)) p))

;; ── text ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn lines
  "the lines of s as Python's text mode splits them (\\n, \\r\\n and \\r end a line), without their ends"
  [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 start 0 out []]
      (cond (= i n) (if (< start n) (conj out (vs.core/byte-subs s start n)) out)
            (= (.charCodeAt s i) 10) (recur (inc i) (inc i) (conj out (vs.core/byte-subs s start i)))
            (= (.charCodeAt s i) 13) (let [j (if (and (< (inc i) n) (= (.charCodeAt s (inc i)) 10)) (+ i 2) (inc i))]
                                       (recur j j (conj out (vs.core/byte-subs s start i))))
            :else (recur (inc i) start out)))))

(defn- starts? [s p] (.startsWith s p))

(defn line-value
  "the text after `key ` on the line of `text` that starts with it (text is led by a newline), or nil"
  [text key]
  (let [i (or (vs.core/byte-index-of text (str "\n" key " ")) -1)]
    (when (>= i 0)
      (let [a (+ i 2 (vs.core/byte-count key)) n (vs.core/byte-count text)
            e (loop [e a] (if (or (= e n) (= (.charCodeAt text e) 10)) e (recur (inc e))))]
        (vs.core/byte-subs text a e)))))

(defn digests
  "the `<path> <sha256>` lines of the file at path, as a lookup text for `digest`"
  [path]
  (str "\n" (file/read-file path)))

(defn digest
  "the sha256 the digests record for path; refused when they record none"
  [ds path]
  (let [v (line-value ds path)]
    (when (or (nil? v) (not= (count v) 64)) (refuse (str "REFUSED: the digests name no sha256 for " path)))
    v))

;; ── JSON as Python's json.dump(value, indent=2) writes it: an object is [:object k1 v1 k2 v2 …], keys in order ─────

(defn- u-escape [cp] (str "\\u" (wasm/hex2 (quot cp 256)) (wasm/hex2 (mod cp 256))))

(defn- code-point
  "[code point, next index] of the UTF-8 sequence at i of s; an invalid byte reads U+FFFD"
  [s i]
  (let [n (vs.core/byte-count s) c (.charCodeAt s i)
        cont (fn [j] (if (< j n) (let [x (.charCodeAt s j)] (if (= (bit-and x 192) 128) (- x 128) -1)) -1))]
    (cond
      (< c 128) [c (inc i)]
      (and (>= c 194) (< c 224)) (let [x (cont (inc i))] (if (< x 0) [65533 (inc i)] [(+ (* 64 (- c 192)) x) (+ i 2)]))
      (and (>= c 224) (< c 240)) (let [x (cont (inc i)) y (cont (+ i 2))]
                                   (if (or (< x 0) (< y 0)) [65533 (inc i)] [(+ (* 4096 (- c 224)) (* 64 x) y) (+ i 3)]))
      (and (>= c 240) (< c 245)) (let [x (cont (inc i)) y (cont (+ i 2)) z (cont (+ i 3))]
                                   (if (or (< x 0) (< y 0) (< z 0)) [65533 (inc i)]
                                       [(+ (* 262144 (- c 240)) (* 4096 x) (* 64 y) z) (+ i 4)]))
      :else [65533 (inc i)])))

(defn json-string
  "s quoted with Python's ensure_ascii escapes: `\\\"`, `\\\\`, the named control escapes, every other code point
   outside 0x20-0x7e as \\uxxxx (a surrogate pair past the BMP)"
  [s]
  (let [n (vs.core/byte-count s)
        plain? (loop [i 0] (cond (= i n) true
                                 (let [c (.charCodeAt s i)] (or (< c 32) (> c 126) (= c 34) (= c 92))) false
                                 :else (recur (inc i))))]
    (if plain?
      (str "\"" s "\"")
      (loop [i 0 out ["\""]]
        (if (>= i n)
          (apply str (conj out "\""))
          (let [[cp j] (code-point s i)]
            (recur j (conj out (cond (= cp 34) "\\\"" (= cp 92) "\\\\" (= cp 10) "\\n" (= cp 13) "\\r" (= cp 9) "\\t"
                                     (= cp 8) "\\b" (= cp 12) "\\f"
                                     (and (>= cp 32) (<= cp 126)) (vs.core/byte-subs s i j)
                                     (>= cp 65536) (str (u-escape (+ 55296 (quot (- cp 65536) 1024)))
                                                        (u-escape (+ 56320 (mod (- cp 65536) 1024))))
                                     :else (u-escape cp))))))))))

;; A string that begins with `:` is a keyword on this leg — `(string? ":abc")` is false (measured, 2026-10-04) — so a
;; JSON string of that shape (the pair's interned `:require-wasm `) reads back from json-read as a keyword: it is
;; written as the string it is
(defn json-text [v indent]
  (let [inner (str indent "  ")]
    (cond
      (nil? v) "null"
      (true? v) "true"
      (false? v) "false"
      (or (string? v) (keyword? v)) (json-string v)
      (number? v) (str v)
      (and (vector? v) (= (first v) :object))
      (if (= (count v) 1)
        "{}"
        (str "{\n" (apply str (interpose ",\n" (map (fn [k] (str inner (json-string (nth v (inc (* 2 k)))) ": " (json-text (nth v (+ 2 (* 2 k))) inner)))
                                                   (range (quot (dec (count v)) 2)))))
             "\n" indent "}"))
      (vector? v)
      (if (empty? v) "[]" (str "[\n" (apply str (interpose ",\n" (map (fn [x] (str inner (json-text x inner))) v))) "\n" indent "]"))
      :else (refuse (str "json: cannot write " (pr-str v))))))

(defn py-dict
  "an [:object k v …] of string keys and integer values as Python's repr prints a dict: {'k': v, …}"
  [o]
  (str "{" (apply str (interpose ", " (map (fn [k] (str "'" (nth o (inc (* 2 k))) "': " (nth o (+ 2 (* 2 k))))) (range (quot (dec (count o)) 2))))) "}"))

(defn- jfield
  "the value of key k in the JSON object at p of s, read, or nil"
  [s p k]
  (let [at (b/json-field-at s p k)] (if (nil? at) nil (b/json-read s at))))

;; ── the module ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- word? [s]
  (and (> (vs.core/byte-count s) 0)
       (loop [i 0] (cond (= i (vs.core/byte-count s)) true
                         (let [c (.charCodeAt s i)] (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122) (= c 95))) (recur (inc i))
                         :else false))))

(defn import-surface
  "each import module's count of named imports, by module name in byte order — the names wasm-objdump gives a module
   with no name section (`<module.field>`: function and tag imports), whose module part is a word"
  [m]
  (let [mods (keep (fn [x] (when (or (= (:kind x) 0) (= (:kind x) 4))
                             (let [r (:module x) t (vs.core/byte-subs (:bytes m) (first r) (second r))] (when (word? t) t))))
                   (:imports m))
        names (b/sort-strings (vec (distinct mods)))]
    (vec (concat [:object] (mapcat (fn [nm] [nm (count (filter (fn [x] (= x nm)) mods))]) names)))))

(defn memory
  "the module's defined memory 0 as the manifest records it, or nil when it defines none"
  [m]
  (let [sec (wasm/section m 5) s (:bytes m)]
    (when (and sec (> (wasm/uleb s (first sec)) 0))
      (let [p (wasm/leb-end s (first sec)) fl (.charCodeAt s p) mn (wasm/uleb s (inc p))]
        [:object "defined" true "min" mn "max" (if (= 1 (bit-and fl 1)) (wasm/uleb s (wasm/leb-end s (inc p))) nil)
         "shared" (= 2 (bit-and fl 2))]))))

(defn section-sizes
  "the content sizes of the type, import, function, global, elem, code and data sections the module has"
  [m]
  (vec (concat [:object] (mapcat (fn [[nm id]] (let [x (wasm/section m id)] (if x [nm (- (second x) (first x))] [])))
                                 [["type" 1] ["import" 2] ["function" 3] ["global" 6] ["elem" 9] ["code" 10] ["data" 11]]))))

(defn- published?
  "export e = [name kind index] is one of a generation's PUBLISHED MEMBERS (abi.md I1, model-migration U2.1): `tbl`
   (table 0), or `f<i>` / `g<i>` / `t<i>` naming function / global / tag i by its own index"
  [[nm k x]]
  (or (and (= nm "tbl") (= k 1) (= x 0))
      (and (> (vs.core/byte-count nm) 1)
           (= k (get {"f" 0 "g" 3 "t" 4} (vs.core/byte-subs nm 0 1) -1))
           (every? (fn [i] (let [c (.charCodeAt nm i)] (and (>= c 48) (<= c 57)))) (range 1 (vs.core/byte-count nm)))
           (or (= (vs.core/byte-count nm) 2) (not= (.charCodeAt nm 1) 48))
           (= (str x) (vs.core/byte-subs nm 1)))))

(defn- publish-failures
  "the published members are none, or all of them: `tbl` when the module has a table, and every function, global and
   tag index under its own name (imports included); [] when they are"
  [m pub]
  (let [imp-of (fn [k] (count (filter (fn [x] (= (:kind x) k)) (:imports m))))
        tags (let [sec (wasm/section m 13)] (if sec (wasm/uleb (:bytes m) (first sec)) 0))
        want {0 (wasm/func-count m) 3 (+ (imp-of 3) (:nglobals m)) 4 (+ (imp-of 4) tags) 1 (if (wasm/section m 4) 1 0)}
        got (frequencies (map second pub))]
    (if (or (empty? pub) (every? (fn [k] (= (get got k 0) (get want k))) [0 1 3 4]))
      []
      [(str "published members " (count pub) " — I1 wants none or all: tbl " (get want 1) " · f " (get want 0) " · g "
            (get want 3) " · t " (get want 4) ", got " (get got 1 0) " · " (get got 0 0) " · " (get got 3 0) " · "
            (get got 4 0))])))

(defn abi-failures
  "check-abi's verdict on a shipped module (§3.1, §11 I1 + I2): its table not flagged probe, exactly two exports —
   `memory` (memory 0) and `_start` (a function) — beside, on a generation, its PUBLISHED MEMBERS (all or none:
   `tbl` and every function, global and tag by index, U2.1), and no custom section; [] when it holds"
  [m flags]
  (let [n (:nexports m)
        ex0 (map (fn [i] (let [e (wasm/export m i)] [(wasm/export-name m i) (:kind e) (:index e)])) (range n))
        pub (filter published? ex0)
        ex (remove published? ex0)
        nb (count ex)
        customs (count (filter (fn [x] (= (first x) 0)) (:sections m)))]
    (concat
     (if (= 2 (bit-and flags 2)) [(str "the table is flagged " (st/flag-names flags) ": a probe surface is never shipped (§3.4)")] [])
     (if (or (not (or (= nb 2) (= nb 5))) (not (some (fn [e] (= e ["memory" 2 0])) ex)) (not (some (fn [e] (and (= (first e) "_start") (= (second e) 0))) ex)))
       [(str "exports " nb " (beside " (count pub) " published) — I1 wants exactly memory (memory 0) and _start (func)")] [])
     (publish-failures m pub)
     (if (> customs 0) [(str "custom sections " customs " — I2 wants none")] []))))

(defn- abi-check!
  "refused, with check-abi's verdict line, unless the module passes it"
  [what path m sha flags]
  (let [fails (abi-failures m flags)]
    (when (seq fails)
      (refuse (str "REFUSED: the ABI check fails on the " what ":\nABI-CHECK: " path " " (subs sha 0 16) " -> FAILED"
                   (apply str (map (fn [f] (str "\n  " f)) fails)))))))

;; ── the sealed table ────────────────────────────────────────────────────────────────────────────────────────────

(defn table
  "module's sealed table (vs.toolchain.symtab), refused unless its sidecar records the module's sha256"
  [module module-sha]
  (try (sym/table-of module module-sha) (catch Exception e (refuse (str "REFUSED: " (ex-message e))))))

(defn table-flags "the table image's flags (1 gen-0 · 2 probe)" [t] (b/u32-at (:bytes t) 60))

(defn table-bytes "the table image's size" [t] (- (vs.core/byte-count (:bytes t)) 52))

(defn table-rows
  "the table's rows as [kind-name key flags], in table order"
  [t]
  (mapv (fn [r] [(sym/kind-name (sym/row-kind t r)) (sym/row-key t r) (b/u32-at (:bytes t) (+ (:rows t) (* 24 r) 16))])
        (range (:nrows t))))

(def ns-file
  [["vs.reader" "vs/src/vs/reader.vs"] ["vs.ir" "vs/src/vs/ir.vs"] ["vs.analyzer-scope" "vs/src/vs/analyzer_scope.vs"]
   ["vs.macros" "vs/src/vs/macros.vs"] ["vs.analyzer" "vs/src/vs/analyzer.vs"] ["vs.core" "vs/src/vs/core.vs"]
   ["vs.jit.wasm-numtype" "vs/src/vs/jit/wasm_numtype.vs"] ["vs.jit.wasm-builder" "vs/src/vs/jit/wasm_builder.vs"]
   ["vs.jit-wasm" "vs/src/vs/jit_wasm.vs"] ["vs.jit.runtime-abi" "vs/src/vs/jit/runtime_abi.vs"]
   ["vs.compiler-utils" "vs/src/vs/compiler_utils.vs"] ["vs.wasm.backend" "vs/src/vs/wasm/backend.vs"]
   ["vs.wasm.encode" "vs/src/vs/wasm/encode.vs"]
   ["vs.toolchain.sha256" "vs/src/vs/toolchain/sha256.vs"] ["vs.meter.schedule" "vs/src/vs/meter/schedule.vs"]
   ["vs.cost.axioms" "vs/src/vs/cost/axioms.vs"] ["vs.cost.infer" "vs/src/vs/cost/infer.vs"]
   ["vs.toolchain.meter" "vs/src/vs/toolchain/meter.vs"]])   ;; U7 step 5, step 9

(def corpus
  ["vs/src/vs/reader.vs" "vs/src/vs/ir.vs" "vs/src/vs/analyzer_scope.vs" "vs/src/vs/macros.vs" "vs/src/vs/analyzer.vs"
   "vs/src/vs/core.vs" "vs/src/vs/jit/wasm_numtype.vs" "vs/src/vs/jit/wasm_builder.vs" "vs/src/vs/jit_wasm.vs"
   "vs/src/vs/jit/runtime_abi.vs" "vs/src/vs/compiler_utils.vs" "vs/src/vs/wasm/backend.vs" "vs/src/vs/wasm/encode.vs"
   "vs/src/vs/toolchain/sha256.vs" "vs/src/vs/meter/schedule.vs" "vs/src/vs/cost/axioms.vs" "vs/src/vs/cost/infer.vs"
   "vs/src/vs/toolchain/meter.vs"])

(defn- corpus-member? [k] (some (fn [e] (starts? k (str (first e) "/"))) ns-file))

(defn members-of
  "the table's member keys in a corpus namespace, sorted"
  [rows]
  (b/sort-strings (vec (keep (fn [r] (when (and (= (first r) "member") (corpus-member? (second r))) (second r))) rows))))

(defn sig-source-default
  "the member rows whose signature source is the default (I8)"
  [rows]
  (count (filter (fn [r] (and (= (first r) "member") (= 2 (bit-and (bit-shift-right (nth r 2) 1) 3)))) rows)))

;; ── member source digests (member-src.py) ───────────────────────────────────────────────────────────────────────

(def ^:private def-heads #{"def" "defn" "defn-" "defmacro" "defonce" "deftype" "defrecord" "defprotocol" "defmulti"})

(defn- delim? [c] (or (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125) (= c 34) (= c 59) (= c 32) (= c 9) (= c 13) (= c 10) (= c 44)))
(defn- space? [c] (or (= c 32) (= c 9) (= c 13) (= c 10) (= c 44)))
(defn- opener? [c] (or (= c 40) (= c 91) (= c 123)))

(defn top-forms
  "every top-level list of src, normalized as member-src.py normalizes it — `;` comments dropped, whitespace collapsed
   to one space outside strings and character literals, none after an opening bracket or before a closing one (a
   character literal is never an opening bracket: `\\( x` keeps its space) — into one leaf: [the leaf, an int array of
   each form's start and end in it, the form count]"
  [src]
  (b/init-bytes!)
  (let [n (vs.core/byte-count src) out (b/leaf (+ n 1)) bounds (int-array (+ 2 (* 2 (quot n 2))))
        put (fn [q s] (b/put-str out q s))]
    (loop [i 0 q 0 depth 0 ws false last 0 start 0 nf 0]
      (if (>= i n)
        [(vs.core/byte-subs out 0 q) bounds nf]
        (let [c (.charCodeAt src i)]
          (cond
            (= c 59) (recur (loop [j i] (if (and (< j n) (not= (.charCodeAt src j) 10)) (recur (inc j)) j)) q depth true last start nf)
            (and (= c 92) (> depth 0))
            (let [j (loop [j (if (< (inc i) n) (+ i 2) (inc i))] (if (and (< j n) (not (delim? (.charCodeAt src j)))) (recur (inc j)) j))
                  q (if (and ws (not (opener? last))) (b/put8 out q 32) q)]
              (recur j (put q (vs.core/byte-subs src i j)) depth false 92 start nf))
            (= c 34)
            (let [j (loop [j (inc i)] (cond (>= j n) j (= (.charCodeAt src j) 34) j (= (.charCodeAt src j) 92) (recur (+ j 2)) :else (recur (inc j))))
                  e (if (< j n) (inc j) n)]
              (if (> depth 0)
                (let [q (if (and ws (not (opener? last))) (b/put8 out q 32) q)]
                  (recur (inc j) (put q (vs.core/byte-subs src i e)) depth false 34 start nf))
                (recur (inc j) q depth false last start nf)))
            (space? c) (recur (inc i) q depth true last start nf)
            (and (= depth 0) (not= c 40)) (recur (inc i) q depth false last start nf)
            (opener? c)
            (let [start (if (= depth 0) q start)
                  q (if (and (> depth 0) ws (not (opener? last))) (b/put8 out q 32) q)]
              (recur (inc i) (b/put8 out q c) (inc depth) false c start nf))
            (or (= c 41) (= c 93) (= c 125))
            (let [q (b/put8 out q c) depth (dec depth)]
              (if (= depth 0)
                (do (aset bounds (* 2 nf) start) (aset bounds (inc (* 2 nf)) q)
                    (recur (inc i) q depth false c start (inc nf)))
                (recur (inc i) q depth false c start nf)))
            :else
            (let [q (if (and ws (not (opener? last))) (b/put8 out q 32) q)]
              (recur (inc i) (b/put8 out q c) depth false c start nf))))))))

(defn- tokens
  "member-src.py's head tokens of a normalized form: past its opening paren, parens spaced, split on whitespace — the
   first few only"
  [text k]
  (let [n (vs.core/byte-count text)]
    (loop [i 1 st -1 out []]
      (cond
        (>= (count out) k) out
        (>= i n) (if (>= st 0) (conj out (vs.core/byte-subs text st n)) out)
        :else (let [c (.charCodeAt text i)]
                (cond (or (= c 40) (= c 41)) (recur (inc i) -1 (let [o (if (>= st 0) (conj out (vs.core/byte-subs text st i)) out)] (conj o (vs.core/byte-subs text i (inc i)))))
                      (= c 32) (recur (inc i) -1 (if (>= st 0) (conj out (vs.core/byte-subs text st i)) out))
                      (>= st 0) (recur (inc i) st out)
                      :else (recur (inc i) i out)))))))

(defn form-name
  "the name a normalized top-level form defines (its head a def form, `^` metadata tokens skipped), or nil"
  [text]
  (let [ts (tokens text 12)]
    (when (and (seq ts) (contains? def-heads (first ts)))
      (loop [k 1]
        (cond (>= k (count ts)) (if (< (count ts) 12) nil (let [more (tokens text 64)] (loop [k k] (cond (>= k (count more)) nil (starts? (nth more k) "^") (recur (inc k)) :else (nth more k)))))
              (starts? (nth ts k) "^") (recur (inc k))
              :else (nth ts k))))))

(defn undoc
  "a normalized defn / defn- / defmacro form without its docstring — the string right after the name, when a space
   follows it — and any other form as it is: member-src.py --code's rule, the digest of a member's code that
   vs/toolchain/vs1-freeze.vs records per member (sourceDigests) and `source-digests` computes with code?"
  [t]
  (let [n (vs.core/byte-count t)
        h (cond (.startsWith t "(defn- ") 7 (.startsWith t "(defn ") 6 (.startsWith t "(defmacro ") 10 :else -1)]
    (if (< h 0)
      t
      (let [ne (loop [i h] (if (and (< i n) (let [c (.charCodeAt t i)] (not (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 12) (= c 11)))))
                             (recur (inc i)) i))]
        (if (or (= ne h) (>= (inc ne) n) (not= (.charCodeAt t ne) 32) (not= (.charCodeAt t (inc ne)) 34))
          t
          (let [q (inc ne)
                e (loop [j (inc q)]
                    (cond (>= j n) -1
                          (= (.charCodeAt t j) 92) (if (and (< (inc j) n) (not= (.charCodeAt t (inc j)) 10)) (recur (+ j 2)) -1)
                          (= (.charCodeAt t j) 34) j
                          :else (recur (inc j))))]
            (if (and (>= e 0) (< (inc e) n) (= (.charCodeAt t (inc e)) 32))
              (str (vs.core/byte-subs t 0 q) (vs.core/byte-subs t (+ e 2)))
              t)))))))

(defn member-digests
  "the `<name> <digest>` text of a corpus file: every name a top-level form defines (the LAST form of a name wins), its
   form's normalized text's sha256, 16 hex digits"
  [src]
  (let [[text bounds nf] (top-forms src)
        named (loop [k 0 names [] at []]
                (if (= k nf)
                  [names at]
                  (let [t (vs.core/byte-subs text (aget bounds (* 2 k)) (aget bounds (inc (* 2 k)))) nm (form-name t)]
                    (if nm (recur (inc k) (conj names nm) (conj at k)) (recur (inc k) names at)))))
        names (first named) at (second named)
        ix (b/str-index names)]
    (apply str (keep (fn [i] (when (= (b/str-pos ix (nth names i)) i)
                               (let [k (nth at i) t (vs.core/byte-subs text (aget bounds (* 2 k)) (aget bounds (inc (* 2 k))))]
                                 (str (nth names i) " " (subs (sha/hex t) 0 16) "\n"))))
                     (range (count names))))))

(defn- form-table
  "a corpus file's defining forms: {:text :bounds (top-forms) :ix a str-index over the names the forms define, in form
   order — str-pos finds a name's LAST form — :at each name's form}"
  [src]
  (let [[text bounds nf] (top-forms src)]
    (loop [k 0 names [] at []]
      (if (= k nf)
        {:text text :bounds bounds :ix (b/str-index names) :at at}
        (let [nm (form-name (vs.core/byte-subs text (aget bounds (* 2 k)) (aget bounds (inc (* 2 k)))))]
          (if nm (recur (inc k) (conj names nm) (conj at k)) (recur (inc k) names at)))))))

(defn- form-text
  "the normalized text of the last form of the table that defines nm, or nil"
  [t nm]
  (let [p (b/str-pos (:ix t) nm)]
    (when (>= p 0)
      (let [k (nth (:at t) p) bounds (:bounds t)]
        (vs.core/byte-subs (:text t) (aget bounds (* 2 k)) (aget bounds (inc (* 2 k))))))))

(defn- trimmed
  "s without its leading and trailing whitespace (Python's str.strip() over ASCII: tab through carriage return, the
   separators 0x1c-0x1f and space)"
  [s]
  (let [ws? (fn [c] (or (<= 9 c 13) (<= 28 c 32)))
        n (vs.core/byte-count s)
        a (loop [a 0] (if (and (< a n) (ws? (.charCodeAt s a))) (recur (inc a)) a))
        e (loop [e n] (if (and (> e a) (ws? (.charCodeAt s (dec e)))) (recur (dec e)) e))]
    (vs.core/byte-subs s a e)))

(defn name-lines
  "the names of a names text as member-src.py reads them from its stdin: every line stripped, the blank ones skipped"
  [text]
  (vec (keep (fn [l] (let [t (trimmed l)] (when (> (count t) 0) t))) (lines text))))

(defn source-digests
  "member-src.py's lines for names over a corpus tree (the thirteen files at a commit as `<tree>/vs/src/vs/…`, a file the
   commit lacks absent from it), one a name: `<ns/name> <digest> <file>` — the name's namespace is its part before the
   first `/`; the digest the sha256 of the normalized text of the LAST top-level form that defines it, 16 hex digits
   (with code?, of that text without its docstring: undoc), `absent` when no form defines it, `no-file` when the
   namespace is no corpus file's (the file then `-`) or the tree lacks its file"
  [tree names code?]
  (let [cache (atom {})
        table (fn [path]
                (or (get @cache path)
                    (let [src (try (file/read-file (str tree "/" path)) (catch Exception e nil))
                          t (if (nil? src) :no-file (form-table src))]
                      (swap! cache assoc path t)
                      t)))]
    (apply str
           (map (fn [q]
                  (let [i (.indexOf q "/") ns (if (< i 0) q (vs.core/byte-subs q 0 i)) nm (if (< i 0) "" (vs.core/byte-subs q (inc i)))   ;; byte cuts at a byte index (UN §2.6)
                        path (some (fn [e] (when (= (first e) ns) (second e))) ns-file)
                        t (if (nil? path) :no-file (table path))
                        f (if (= t :no-file) nil (form-text t nm))]
                    (str q " "
                         (cond (= t :no-file) "no-file"
                               (nil? f) "absent"
                               :else (subs (sha/hex (if code? (undoc f) f)) 0 16))
                         " " (or path "-") "\n")))
                names))))

(defn pair-digest
  "member q's digest in a tree of member digests (<tree>/<file>.members, the driver's `members` output for each corpus
   file at a commit): the digest, `absent` when no form defines it, `no-file` when the file is not in the tree"
  [tree cache q]
  (let [i (.indexOf q "/") ns (if (< i 0) q (vs.core/byte-subs q 0 i)) nm (vs.core/byte-subs q (inc i))
        path (some (fn [e] (when (= (first e) ns) (second e))) ns-file)]
    (if (nil? path)
      "no-file"
      (let [text (or (get @cache path)
                     (let [t (try (str "\n" (file/read-file (str tree "/" path ".members"))) (catch Exception e ""))]
                       (swap! cache assoc path t) t))]
        (if (= text "") "no-file" (or (line-value text nm) "absent"))))))

(defn pair-source-digests
  "the pair manifest's sourceDigests (vs/toolchain/vs1-freeze: member -> the docstring-free digest of the defining form
   its body was compiled from, for every member whose body is faithful to its source) -> a lookup fn: name -> the
   digest; `none` for a pair member it records none for (a body not compiled from the source there is); `no-pair-body`
   for a name the pair has no member of (the template's body for it is the bake's stub, not compiled source)"
  [path]
  (let [t (file/read-file path) p (b/json-field-at t 0 "sourceDigests") mp (b/json-field-at t 0 "memberNames")]
    (when (or (nil? p) (nil? mp)) (refuse (str "REFUSED: " path " carries no sourceDigests (the pair manifest vs/toolchain/vs1-freeze writes)")))
    (let [es (b/json-read t p) ix (b/str-index (mapv first es)) ds (mapv second es)
          mix (b/str-index (b/json-read t mp))]
      (fn [q] (let [i (b/str-pos ix q)]
                (cond (>= i 0) (nth ds i) (>= (b/str-pos mix q) 0) "none" :else "no-pair-body"))))))

;; ── the core's manifest ─────────────────────────────────────────────────────────────────────────────────────────

(defn named-functions
  "the .names file's functions by namespace (the name's part before `/`, else before `:`), the most first, ties in
   first-appearance order"
  [names-text]
  (let [ks (keep (fn [l] (let [t (.indexOf l "\t")]
                           (when (>= t 0)
                             (let [nm (vs.core/byte-subs l (inc t)) s (.indexOf nm "/")]
                               (if (>= s 0) (vs.core/byte-subs nm 0 s) (let [c (.indexOf nm ":")] (if (>= c 0) (vs.core/byte-subs nm 0 c) nm)))))))
                 (lines names-text))
        order (vec (distinct ks))
        ix (b/str-index order)
        counts (int-array (count order))]
    (doseq [k ks] (let [p (b/str-pos ix k)] (aset counts p (inc (aget counts p)))))
    (let [sorted (b/sort-by-index (fn [x y] (> (aget counts x) (aget counts y))) (vec (range (count order))))]
      (vec (concat [:object] (mapcat (fn [p] [(nth order p) (aget counts p)]) sorted))))))

(defn core-manifest
  "the core's manifest text and its summary line: core and builder are module paths, ds the digests"
  [core builder ds]
  (doseq [s ["symtab" "names"]]
    (when (not (exists? (str (stem core) "." s))) (refuse (str "REFUSED: no " (stem core) "." s " beside the core"))))
  (let [csha (digest ds core)
        sp (str (stem core) ".symtab")
        sc (try (st/read-sidecar sp (file/read-file sp)) (catch Exception e (refuse (str "REFUSED: " (ex-message e)))))
        _ (when (not= (:sha256 sc) csha) (refuse (str "REFUSED: " sp " is not sealed over these bytes (symtab seal " core ")")))
        img (:img sc)
        _ (when-let [why (st/image-refusal img)] (refuse (str "REFUSED: " sp ": " why)))
        flags (st/image-flags img)
        _ (when (= 2 (bit-and flags 2)) (refuse (str "REFUSED: the core's table is flagged " (st/flag-names flags) " — a probe surface is never shipped (§3.4)")))
        cb (file/read-file core)
        m (wasm/parse cb)
        _ (abi-check! "core" core m csha flags)
        isurf (import-surface m)
        secs (section-sizes m)
        names (file/read-file (str (stem core) ".names"))
        bm (str (stem builder) ".manifest.json")
        bsrc (if (exists? bm) (let [t (file/read-file bm) g (b/json-field-at t 0 "generation")] (if (nil? g) nil (jfield t g "sourceCommit"))) nil)
        bsha (digest ds builder)
        sec-of (fn [k] (loop [i 1] (cond (>= i (count secs)) nil (= (nth secs i) k) (nth secs (inc i)) :else (recur (+ i 2)))))
        ;; THE CORE'S MODULES: the module index beside the core, when the core leaves modules out (vs/toolchain/core-modules.vs)
        mods (when (exists? (str (stem core) ".modules")) (str (stem core) ".modules"))
        man [:object
             "artifact" "src/vs/kernel/wasm/valuescript-core.wasm"
             "artifactKind" "core"
             "bytes" (vs.core/byte-count cb)
             "sha256" csha
             "memory" (memory m)
             "importSurface" isurf
             "exports" [:object "count" 2 "start" true "memory" true]
             "sections" secs
             "symtab" [:object "file" "src/vs/kernel/wasm/valuescript-core.symtab" "sha256" (digest ds sp) "rows" (st/image-rows img) "bytes" (vs.core/byte-count img)]
             "names" [:object "file" "src/vs/kernel/wasm/valuescript-core.names" "sha256" (digest ds (str (stem core) ".names"))]
             "builderSha256" bsha
             "builder" [:object "file" "src/vs/kernel/wasm/valuescript.wasm" "bytes" (vs.core/byte-count (file/read-file builder)) "sourceCommit" bsrc]
             "maker" (if mods
                       "THE LINK: `valuescript.wasm core drop <the modules' drop rows> valuescript.wasm` (boot.wat $corelink) — the builder's runtime less its modules, re-derived byte for byte by check-artifact-freshness"
                       "THE LINK: `valuescript.wasm core valuescript.wasm` (boot.wat $corelink) — the builder's runtime, re-derived byte for byte by check-artifact-freshness")
             "functions" (:ndef m)
             "namedFunctions" (named-functions names)]
        man (if mods
              (conj man "modules" [:object "file" "src/vs/kernel/wasm/valuescript-core.modules" "sha256" (digest ds mods)
                                   "maker" "vs/toolchain/core-modules.vs over the builder and vs/toolchain/core-set.tsv (the core enactment)"])
              man)]
    [(str (json-text man "") "\n")
     (str (vs.core/byte-count cb) " B sha " (subs csha 0 16) " builder " (subs bsha 0 16) " functions=" (:ndef m)
          " rows=" (st/image-rows img) " code=" (or (sec-of "code") "None") " data=" (or (sec-of "data") "None") " imports=" (py-dict isurf))]))

;; ── the builder's manifest ──────────────────────────────────────────────────────────────────────────────────────

(defn- in? [ix k] (>= (b/str-pos ix k) 0))

(defn- blank?
  "l is empty or whitespace only (Python's not l.strip())"
  [l]
  (loop [i 0] (cond (= i (vs.core/byte-count l)) true (let [c (.charCodeAt l i)] (or (= c 32) (<= 9 c 13))) (recur (inc i)) :else false)))

(defn- split-commas
  "s split at every comma (Python's str.split(','))"
  [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 start 0 out []]
      (cond (= i n) (conj out (vs.core/byte-subs s start n))
            (= (.charCodeAt s i) 44) (recur (inc i) (inc i) (conj out (vs.core/byte-subs s start i)))
            :else (recur (inc i) start out)))))

(defn- drop-list
  "the stream's drop list (<stream>/dropdel.txt, dropdel's): [the template sha256 it names, the dropped names the artifact
   must have lost]. A name its `# retyped` line gives is a template member the generation defines under another type: its
   old body was dropped and the generation's def has a member row of the same name, so it is not one that left"
  [d]
  (let [p (str d "/dropdel.txt")]
    (if (not (exists? p))
      [nil []]
      (let [[tsha names retyped]
            (reduce (fn [[tsha names retyped] l]
                      (cond (starts? l "# template ") [(let [r (subs l 11) e (.indexOf r " ")] (if (< e 0) r (vs.core/byte-subs r 0 e))) names retyped]
                            (starts? l "# retyped ") [tsha names (into retyped (split-commas (subs l 10)))]
                            (or (blank? l) (starts? l "#")) [tsha names retyped]
                            :else (let [t (.indexOf l "\t") rest (if (< t 0) "" (vs.core/byte-subs l (inc t)))]
                                    [tsha (into names (split-commas rest)) retyped])))
                    [nil [] #{}] (lines (file/read-file p)))]
        [tsha (vec (remove (fn [n] (contains? retyped n)) names))]))))

(defn builder-manifest
  "the builder's manifest text and its summary line. a: {:artifact :template :template-manifest :gen1 :gen2 :gen3
   :stream :source-commit :pair-manifest :repo :source-tree :digests}. A kept, orphan or dropped member's pairDigest is
   the pair manifest's sourceDigests entry for it: the docstring-free digest of the source its body was compiled from.
   With no :gen1/:gen2/:gen3 in a (the manifest tool's `byform` verb) the artifact was produced BY-FORM — its corpus
   taken from the checked-in records tree (vs/records) and linked over the template, no generation windows compiled —
   and the generation block records that method instead of generations and a fixedPoint"
  [a]
  (let [ds (digests (:digests a))
        art (:artifact a)
        tpl (:template a)
        asha (digest ds art)
        tsha (digest ds tpl)
        at (table art asha)
        tt (table tpl tsha)
        flags (table-flags at)
        _ (when (= 2 (bit-and flags 2))
            (refuse (str "REFUSED: the artifact's table is flagged "
                         (st/flag-names flags)
                         " — a probe surface is never shipped (§3.4)")))
        ab (file/read-file art)
        m (wasm/parse ab)
        _ (abi-check! "artifact" art m asha flags)
        _ (doseq [s ["symtab" "names"]]
            (when (not (exists? (str (stem art) "." s)))
              (refuse (str "REFUSED: no " (stem art) "." s
                           " beside the artifact (the landing commits both sidecars)"))))
        corpus-shas (mapv (fn [f]
                            (let [h (digest ds (str (:repo a) "/" f))
                                  c (digest ds (str (:source-tree a) "/" f))]
                              (when (not= h c)
                                (refuse (str "REFUSED: " f
                                             " in the working tree differs from "
                                             (:source-commit a)
                                             " — the recorded source must be the compiled one")))
                              h)) corpus)
        isurf (import-surface m)
        arows (table-rows at)
        members (members-of arows)
        rs (owned-records (:stream a))
        names-ix (b/str-index (mapv first rs))
        kept-rows (filter (fn [r] (nth r 2)) rs)
        owners (b/sort-strings (vec (distinct (keep (fn [r] (second r))
                                                    kept-rows))))
        closure-of (fn [o]
                     (vec (keep (fn [r]
                                  (when (and (starts? (first r) "clo-")
                                             (= (second r) o))
                                    (first r))) kept-rows)))
        tmpl-members (members-of (table-rows tt))
        art-ix (b/str-index members)
        orphans (vec (filter (fn [e]
                               (and (not (in? names-ix e)) (in? art-ix e)))
                             tmpl-members))
        dropped (vec (filter (fn [e]
                               (and (not (in? names-ix e)) (not (in? art-ix e))))
                             tmpl-members))
        src-cache (atom {})
        _ (let [live (filter (fn [q]
                               (not= (pair-digest (:source-tree a) src-cache q)
                                     "absent")) dropped)]
            (when (seq live)
              (refuse (str "REFUSED: " (pr-str (vec live))
                           " left the artifact but their source defn is present at "
                           (:source-commit a)
                           " — THE LINK drops a member only when its source defn was deleted"))))
        [dtsha dnames] (drop-list (:stream a))
        _ (when (not= (b/sort-strings dropped) (b/sort-strings dnames))
            (refuse (str "REFUSED: the members that left the artifact and the ones THE LINK recorded dropping ("
                         (:stream a) "/dropdel.txt) differ")))
        _ (when (and (seq dnames) (not= dtsha tsha))
            (refuse (str "REFUSED: --template " tpl " (" (subs tsha 0 16)
                         ") is not the template dropdel dropped from ("
                         (if dtsha (subs dtsha 0 (min 16 (count dtsha))) "None")
                         ")")))
        ;; no frozen pair ((A)(ii)): every template member is a stub or a kernel body, none compiled from corpus source
        pd (if (:pair-manifest a) (pair-source-digests (:pair-manifest a)) (fn [q] "no-pair-body"))
        tm (file/read-file (:template-manifest a))
        tm-sha (jfield tm 0 "sha256")
        tm-dropped (if (= tm-sha tsha)
                     (let [g (b/json-field-at tm 0 "generation")
                           d (if (nil? g) nil (b/json-field-at tm g "dropped"))]
                       (if (nil? d) [] (b/json-read tm d)))
                     [])
        tmpl-ix (b/str-index tmpl-members)
        dropped-ix (b/str-index dropped)
        carried (vec (keep (fn [o]
                             (let [nm (b/jget o "name")]
                               (when (and (not (in? tmpl-ix nm))
                                          (not (in? art-ix nm))
                                          (not (in? dropped-ix nm)))
                                 [:object
                                  "name"
                                  nm
                                  "pairDigest"
                                  (b/jget o "pairDigest")
                                  "carried"
                                  true]))) tm-dropped))
        _ (let [back (filter (fn [c]
                               (not= (pair-digest (:source-tree a) src-cache
                                                  (nth c 2)) "absent")) carried)]
            (when (seq back)
              (refuse (str "REFUSED: " (pr-str (mapv (fn [c] (nth c 2)) back))
                           " ride as dropped stubs from the template but their source defn is present at "
                           (:source-commit a)))))
        g1 (when (:gen1 a) (digest ds (:gen1 a)))
        g2 (when (:gen2 a) (digest ds (:gen2 a)))
        g3 (when (:gen3 a) (digest ds (:gen3 a)))
        size (fn [p] (vs.core/byte-count (file/read-file p)))
        man [:object
             "artifact"
             "src/vs/kernel/wasm/valuescript.wasm"
             "artifactKind"
             "hostless"
             "bytes"
             (vs.core/byte-count ab)
             "sha256"
             asha
             "memory"
             (memory m)
             "importSurface"
             isurf
             "exports"
             [:object "count" 2 "start" true "memory" true "published" (- (:nexports m) 2)]
             "symtab"
             [:object
              "file"
              "src/vs/kernel/wasm/valuescript.symtab"
              "sha256"
              (digest ds (str (stem art) ".symtab"))
              "rows"
              (:nrows at)
              "bytes"
              (table-bytes at)
              "sigSourceDefault"
              (sig-source-default arows)]
             "names"
             [:object
              "file"
              "src/vs/kernel/wasm/valuescript.names"
              "sha256"
              (digest ds (str (stem art) ".names"))]
             "memberNames"
             members
             "generation"
             (vec (concat [:object
                           "maker"
                           (if (:gen1 a)
                             "THE LINK (vs/scripts/the-link): `compile pair` per window, then `pairlink <template> all.rec`; gen-N+1 = gen-N over the same source"
                             "BY-FORM (vs/toolchain/records.py linkstream over the checked-in records tree vs/records, then `pairlink <template> all.rec`): the corpus taken from its records, no generation windows compiled")
                           "sourceCommit"
                           (:source-commit a)
                           "corpus"
                           (vec (concat [:object]
                                  (mapcat (fn [i]
                                            [(nth corpus i) (nth corpus-shas i)])
                                          (range (count corpus)))))
                           "template"
                           [:object
                            "sha256"
                            tsha
                            "bytes"
                            (size tpl)
                            "was"
                            (jfield tm 0 "artifact")
                            "wasSha256"
                            tm-sha]]
                    (if (:gen1 a)
                      ["gen1"
                       [:object "sha256" g1 "bytes" (size (:gen1 a))]
                       "gen2"
                       [:object "sha256" g2 "bytes" (size (:gen2 a))]
                       "gen3"
                       [:object "sha256" g3 "bytes" (size (:gen3 a))]
                       "fixedPoint"
                       (and (= g2 g3) (= g3 asha))]
                      ["method" "by-form"])
                    ["records"
                     (count rs)
                     "kept"
                     (mapv (fn [o]
                             (let [c (closure-of o)]
                               (vec (concat [:object
                                             "name"
                                             o
                                             "pairDigest"
                                             (pd o)]
                                      (if (seq c) ["closures" c] []))))) owners)
                     "orphans"
                     (mapv (fn [o] [:object "name" o "pairDigest" (pd o)])
                           orphans)
                     "dropped"
                     (into (mapv (fn [o] [:object "name" o "pairDigest" (pd o)])
                                 dropped) carried)]))]]
    [(str (json-text man "") "\n")
     (str (vs.core/byte-count ab) " B sha " (subs asha 0 16)
          (if (:gen1 a)
            (str " fixedPoint=" (if (and (= g2 g3) (= g3 asha)) "True" "False"))
            " method=by-form")
          " kept=" (count owners) " orphans=" (count orphans) " dropped="
          (count dropped)
          (if (seq carried) (str "+" (count carried) " carried") "") " members="
          (count members) " imports=" (py-dict isurf))]))
