(ns vs.tool.detranspile-wasm
  "detranspile-wasm — a module that embeds no source text read back as wasm DSL (vs/docs/sourcemap.md): its WAT text
   (`wasm2wat --generate-names --fold-exprs` of the module, `vs detranspile`'s step) lifted by vs.wasm.parse into one
   `(wasm/module …)` form, printed a top-level form a paragraph and a defn's body forms one a line. Best effort, for
   any module (a foreign compiler's too): a form the reader does not lift — an instruction, a sequence, a func, a field
   — stays where it was as `(unknown-op \"<its WAT>\")`. Nothing is read twice and nothing is reclaimed in one
   process, so a module past one slab is read in windows, one process each, `vs detranspile` the driver:

     <in.wat> [-o <out>]                      the whole module in this process (vs.wasm.parse/wat->vs, its best-effort
                                              reading: {:best-effort? true})
     plan <in.wat> <budget>                   `F <funcs>`, then `W <start> <n>` lines: the funcs in windows of at most
                                              <budget> bytes of their text (a func past it gets one alone)
     preamble <in.wat> <head-out> <tail-out>  every field but the funcs (each func read as its signature), lifted
                                              (wat->vs-window :preamble): the module's opening and the fields before
                                              its funcs to <head-out>; the fields after them and its close to <tail-out>
     funcs <in.wat> <start> <n> <out>         the defns of funcs [start, start+n), every other func read as its
                                              signature (wat->vs-window :funcs)
     plain <in.wat> <start> <n> <out>         the same, read without the uplift's post-passes (wat->vs-window
                                              :plain) — the driver's answer to a window whose lifting died
     raw <in.wat> <start> <n> <out>           funcs [start, start+n) as `(unknown-op \"<their WAT>\")`, unread — the
                                              driver's answer to a window whose process died
     hydrate <in.wat> <list> <out> <idx>      the funcs <list> names, read faithfully (wat->vs-hydrate), with the
                                              instruction each defn's body form starts at (a source map's hydrated
                                              text: toolchain/attach-sourcemap.vs --hydrated)

   A window is tried lifted (funcs), then plain, then raw; the windowed text is the head, each window's defns in
   order, then the tail. Refused (exit 1): text that is not a
   module."
  (:require [vs.wasm.parse :as p]
            [vs.toolchain.bytes :as b]
            [clojure.string :as str]
            [vs.file :as file]))

(defn- refuse [msg] (println (str "detranspile: " msg)) (System/exit 1))

(defn- read-text [path] (try (file/read-file path) (catch Exception e (refuse (ex-message e)))))

(defn- write-text [path text] (try (file/write-file path text) (catch Exception e (refuse (ex-message e)))))

;; ── printing ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- pp-form
  "one top-level form: a defn's head on its line and each body form on its own, indented; any other form as it prints"
  [form]
  (if (and (seq? form) (or (= 'defn (first form)) (= 'defn- (first form))
                           (= 'wasm/defn (first form)) (= 'wasm/defn- (first form))))
    (let [has-opts? (map? (nth form 2 nil))
          head (if has-opts?
                 (str "(" (first form) " " (nth form 1) " " (pr-str (nth form 2)) " " (pr-str (nth form 3)))
                 (str "(" (first form) " " (nth form 1) " " (pr-str (nth form 2))))
          body (drop (if has-opts? 4 3) form)]
      (if (empty? body)
        (str head ")")
        (str head "\n" (str/join "\n" (map (fn [b] (str "    " (pr-str b))) body)) ")")))
    (pr-str form)))

(defn- items-text "the forms, each a paragraph" [forms]
  (apply str (map (fn [f] (str "  " (pp-form f) "\n\n")) forms)))

;; ── the module's text: its fields, a func cut to its signature ───────────────────────────────────────────────────
;; Character codes, never one-character strings (vs.wasm.parse's tokenizer note).

(defn- code-at [s n i] (if (< i n) (.charCodeAt s i) -1))
(defn- ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13)))

(defn- line-end [s n i] (loop [i i] (if (or (>= i n) (= (.charCodeAt s i) 10)) i (recur (inc i)))))

(defn- block-comment-end [s n i]
  (loop [i (+ i 2) depth 1]
    (let [c (code-at s n i) d (code-at s n (inc i))]
      (cond (< c 0) n
            (and (= c 40) (= d 59)) (recur (+ i 2) (inc depth))
            (and (= c 59) (= d 41)) (if (= depth 1) (+ i 2) (recur (+ i 2) (dec depth)))
            :else (recur (inc i) depth)))))

(defn- string-end [s n i]
  (loop [i (inc i)]
    (let [c (code-at s n i)] (cond (< c 0) n (= c 34) (inc i) (= c 92) (recur (+ i 2)) :else (recur (inc i))))))

(defn- skip-blank [s n i]
  (loop [i i]
    (let [c (code-at s n i) d (code-at s n (inc i))]
      (cond (ws? c) (recur (inc i))
            (and (= c 59) (= d 59)) (recur (line-end s n i))
            (and (= c 40) (= d 59)) (recur (block-comment-end s n i))
            :else i))))

(defn- atom-end [s n i]
  (loop [i i] (let [c (code-at s n i)] (if (or (< c 0) (ws? c) (= c 40) (= c 41) (= c 59) (= c 34)) i (recur (inc i))))))

(defn- form-end [s n i]
  (let [c (code-at s n i)]
    (cond
      (= c 40) (loop [j (inc i) depth 1]
                 (let [c (code-at s n j) d (code-at s n (inc j))]
                   (cond (< c 0) n
                         (= c 34) (recur (string-end s n j) depth)
                         (and (= c 59) (= d 59)) (recur (line-end s n j) depth)
                         (and (= c 40) (= d 59)) (recur (block-comment-end s n j) depth)
                         (= c 40) (recur (inc j) (inc depth))
                         (= c 41) (if (= depth 1) (inc j) (recur (inc j) (dec depth)))
                         :else (recur (inc j) depth))))
      (= c 34) (string-end s n i)
      :else (atom-end s n i))))

(defn- head-at [s n i]
  (when (= (code-at s n i) 40) (let [j (skip-blank s n (inc i))] (vs.core/byte-subs s j (atom-end s n j)))))

(defn- module-fields
  "the module's fields as [start end] spans, in order — nil when the text is no module"
  [s]
  (let [n (vs.core/byte-count s) m0 (skip-blank s n 0)]
    (when (= "module" (head-at s n m0))
      (let [close (dec (form-end s n m0))]
        (loop [i (skip-blank s n (atom-end s n (skip-blank s n (inc m0)))) out (transient [])]
          (cond (or (>= i close) (= (code-at s n i) 41)) (persistent! out)
                (= (code-at s n i) 36) (recur (skip-blank s n (atom-end s n i)) out)   ;; the module's `$name`
                :else (let [e (form-end s n i)] (recur (skip-blank s n e) (conj! out [i e])))))))))

(def ^:private signature-heads #{"export" "import" "param" "result" "type"})

(defn- signature-of
  "a func's text cut to its signature: `(func`, its `$name`, its `(export …)` `(import …)` `(param …)` `(result …)`
   `(type …)` children — no locals, no body"
  [t]
  (let [n (vs.core/byte-count t)]
    (loop [i (skip-blank t n (atom-end t n (skip-blank t n 1)))]
      (let [c (code-at t n i)]
        (if (or (< c 0) (= c 41))
          t
          (if (or (= c 36) (contains? signature-heads (head-at t n i)))
            (recur (skip-blank t n (form-end t n i)))
            (str (vs.core/byte-subs t 0 i) ")")))))))

(defn- funcs-of "the field indices of the funcs, in order" [s fields]
  (let [n (vs.core/byte-count s)] (vec (keep identity (map-indexed (fn [k sp] (when (= "func" (head-at s n (first sp))) k)) fields)))))

(defn- window-text
  "the module's text with each func whole when (keep? its position among the funcs), else cut to its signature, and
   the fields (keep-field? head) keeps"
  [s fields keep? keep-field?]
  (let [n (vs.core/byte-count s)]
    (loop [k 0 fi 0 out (transient [])]
      (if (>= k (count fields))
        (str "(module " (str/join " " (persistent! out)) ")")
        (let [[a e] (nth fields k) h (head-at s n a) t (vs.core/byte-subs s a e)]
          (cond (= h "func") (recur (inc k) (inc fi) (conj! out (if (keep? fi) t (signature-of t))))
                (keep-field? h) (recur (inc k) fi (conj! out t))
                :else (recur (inc k) fi out)))))))

;; ── the modes ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- lift [src f]
  (try (f src) (catch Exception e (refuse (ex-message e)))))

(defn- fn-item?
  "a func's item in a lifted module: its defn, or the `(unknown-op \"(func …\")` the reader kept"
  [x]
  (and (seq? x)
       (or (contains? '#{defn defn- wasm/defn wasm/defn-} (first x))
           (and (contains? '#{unknown-op wasm/unknown-op} (first x)) (string? (second x))
                (>= (count (second x)) 5) (= (subs (second x) 0 5) "(func")))))

(defn whole [path out]
  (let [src (read-text path)
        dsl (lift src (fn [s] (p/wat->vs s {:best-effort? true})))
        _ (when-not (and (seq? dsl) (= 'wasm/module (first dsl))) (refuse (str path ": not a module")))
        text (str "(wasm/module\n" (items-text (rest dsl)) ")\n")]
    (if out (write-text out text) (print text))))

(defn plan [path budget]
  (let [s (read-text path) fields (module-fields s)
        _ (when (nil? fields) (refuse (str path ": not a module")))
        fs (funcs-of s fields)]
    (println (str "F " (count fs)))
    (loop [k 0 start 0 bytes 0]
      (if (>= k (count fs))
        (when (> k start) (println (str "W " start " " (- k start))))
        (let [[a e] (nth fields (nth fs k)) sz (- e a)]
          (if (and (> k start) (> (+ bytes sz) budget))
            (do (println (str "W " start " " (- k start))) (recur (inc k) k sz))
            (recur (inc k) start (+ bytes sz))))))))

(defn preamble [path head-out tail-out]
  (let [s (read-text path) fields (module-fields s)
        _ (when (nil? fields) (refuse (str path ": not a module")))
        dsl (lift (window-text s fields (fn [_] false) (fn [_] true)) (fn [w] (p/wat->vs-window w :preamble)))
        items (vec (rest dsl))
        first-fn (loop [i 0] (cond (>= i (count items)) (count items) (fn-item? (nth items i)) i :else (recur (inc i))))
        last-fn (loop [i (dec (count items))] (cond (< i 0) -1 (fn-item? (nth items i)) i :else (recur (dec i))))]
    (write-text head-out (str "(wasm/module\n" (items-text (subvec items 0 first-fn))))
    (write-text tail-out (str (items-text (subvec items (max first-fn (inc last-fn)))) ")\n"))))

(defn funcs [path start cnt out part]
  (let [s (read-text path) fields (module-fields s)
        _ (when (nil? fields) (refuse (str path ": not a module")))
        ;; the fields a func's reading needs: its callees' signatures, the types, imports, memories, globals, tables
        ;; and tags it names, the exports that make a defn public — not the data, elem or start
        needed #{"type" "import" "memory" "global" "table" "tag" "export" "rec"}
        dsl (lift (window-text s fields (fn [k] (and (>= k start) (< k (+ start cnt)))) (fn [h] (contains? needed h)))
                  (fn [w] (p/wat->vs-window w part)))
        fns (vec (filter fn-item? (rest dsl)))]
    (write-text out (items-text (subvec fns (min start (count fns)) (min (+ start cnt) (count fns)))))))

(def ^:private raw-open "  (unknown-op \"")
(def ^:private raw-close "\")\n\n")

(defn- esc-of
  "the letter that follows a backslash for byte c inside a string literal (\\\" \\\\ \\n \\t \\r, pr-str's), 0 when c
   stands as itself"
  [c]
  (cond (= c 34) 34 (= c 92) 92 (= c 10) 110 (= c 9) 116 (= c 13) 114 :else 0))

(defn- raw-item
  "s[a, e) as one `(unknown-op \"<its text>\")` paragraph, written into one leaf of its exact size: no pr-str, no str
   of the whole — the copies they make of a function's text ran the 2 GiB slab out on tree-sitter's $ts_query_new
   (212,500 B of WAT)"
  [s a e]
  (let [extra (loop [i a x 0] (if (< i e) (recur (inc i) (if (= 0 (esc-of (.charCodeAt s i))) x (inc x))) x))
        out (b/leaf (+ (vs.core/byte-count raw-open) (- e a) extra (vs.core/byte-count raw-close)))
        p (loop [i a p (b/put-str out 0 raw-open)]
            (if (< i e)
              (let [c (.charCodeAt s i) k (esc-of c)]
                (recur (inc i) (if (= k 0) (b/put8 out p c) (b/put8 out (b/put8 out p 92) k))))
              p))]
    (b/put-str out p raw-close)
    out))

(defn raw [path start cnt out]
  (let [_ (b/init-bytes!)
        s (read-text path) fields (module-fields s)
        _ (when (nil? fields) (refuse (str path ": not a module")))
        fs (funcs-of s fields)
        items (mapv (fn [k] (let [[a e] (nth fields (nth fs k))] (raw-item s a e)))
                    (range start (min (+ start cnt) (count fs))))]
    (write-text out (if (= 1 (count items)) (first items) (b/join-bytes items)))))

(defn- int-arg [x] (loop [i 0 v 0] (if (< i (vs.core/byte-count x)) (recur (inc i) (+ (* v 10) (- (.charCodeAt x i) 48))) v)))

;; ── hydrate: the text a source map shows for a function no source covers ─────────────────────────────────────────
;; A function of a linked program that no position mark covers (the kernel's, THE LINK's own, THE HOIST's twins) is
;; read back from the program itself — `wasm2wat --generate-names --fold-exprs` of it, lifted by
;; vs.wasm.parse/wat->vs-hydrate — and toolchain/attach-sourcemap.vs (--hydrated) maps each defn's head to the
;; function's body and each body form to the instruction its WAT statement starts at. Which instruction that is, is
;; counted here, in the WAT: a folded `(op …)` is one instruction after its operands, `(block|loop|if|try_table …)` two
;; (the `end`), `(else …)` one, `(then …)` none; a bare mnemonic one; immediates, `(param|result|type|local|…)` none.

(def ^:private not-instr-heads #{"param" "result" "type" "local" "export" "import" "catch" "catch_ref" "catch_all"
                                 "catch_all_ref"})
(def ^:private end-heads #{"block" "loop" "if" "try_table" "try"})
(def ^:private not-instr-atoms #{"func" "extern" "any" "eq" "i31" "struct" "array" "exn" "none" "nofunc" "noextern"
                                 "noexn" "inf" "nan" "i8x16" "i16x8" "i32x4" "i64x2" "f32x4" "f64x2" "i32" "i64" "f32"
                                 "f64" "v128" "funcref" "externref" "null"})

(defn- instr-atom? [t]
  (and (> (count t) 0)
       (let [c (.charCodeAt t 0)] (and (>= c 97) (<= c 122)))
       (not (contains? not-instr-atoms t))
       (not (str/includes? t "="))
       (not (str/starts-with? t "nan:"))))

(defn- count-instrs
  "the instructions the WAT text s[a, e) writes"
  [s n a e]
  (loop [i a k 0]
    (let [i (skip-blank s n i)]
      (if (>= i e)
        k
        (let [c (code-at s n i)]
          (cond
            (= c 41) (recur (inc i) k)
            (= c 34) (recur (string-end s n i) k)
            (= c 40) (let [h (head-at s n i)
                           after (atom-end s n (skip-blank s n (inc i)))]
                       (cond (contains? not-instr-heads h) (recur (form-end s n i) k)
                             (= h "then") (recur after k)
                             (contains? end-heads h) (recur after (+ k 2))
                             :else (recur after (inc k))))
            :else (let [j (atom-end s n i)] (recur j (if (instr-atom? (vs.core/byte-subs s i j)) (inc k) k)))))))))

(defn- statements
  "a func's text t: its body's statements as the instruction each starts at (a vector), and the body's instruction
   count — [starts total]. A bare mnemonic starts a statement; an immediate after it belongs to it"
  [t]
  (let [n (vs.core/byte-count t)]
    (loop [i (skip-blank t n (atom-end t n (skip-blank t n 1))) at 0 starts []]
      (let [i (skip-blank t n i) c (code-at t n i)]
        (cond
          (or (< c 0) (= c 41)) [starts at]
          (= c 36) (recur (atom-end t n i) at starts)          ;; the func's $name
          (= c 34) (recur (string-end t n i) at starts)
          (= c 40) (let [e (form-end t n i)]
                     (if (contains? not-instr-heads (head-at t n i))
                       (recur e at starts)
                       (recur e (+ at (count-instrs t n i e)) (conj starts at))))
          :else (let [j (atom-end t n i)]
                  (if (instr-atom? (vs.core/byte-subs t i j))
                    (recur j (inc at) (conj starts at))
                    (recur j at starts))))))))

(defn hydrate
  "the funcs at the positions listed in <list> (one a line, ascending; a position counts the module's funcs, imports
   not among them) as DSL paragraphs to <out>, and to <idx> a line a mapped line: `<pos> <line> -1 <total>` for a
   defn's head (line 0 is <out>'s first; <total> the body's instruction count, its final `end` not among them), then
   `<pos> <line> <instruction>` for each body form — written only when the reading kept one body form a WAT statement"
  [path list out idx]
  (let [s (read-text path) fields (module-fields s)
        _ (when (nil? fields) (refuse (str path ": not a module")))
        fs (funcs-of s fields)
        want (let [t (read-text list) n (vs.core/byte-count t)]
               (loop [p 0 v []]
                 (if (>= p n) v
                     (let [e (line-end t n p)] (recur (inc e) (if (> e p) (conj v (int-arg (vs.core/byte-subs t p e))) v))))))
        keep (set want)
        needed #{"type" "import" "memory" "global" "table" "tag" "export" "rec"}
        dsl (lift (window-text s fields (fn [k] (contains? keep k)) (fn [h] (contains? needed h))) p/wat->vs-hydrate)
        fns (vec (filter fn-item? (rest dsl)))]
    (loop [ws want line 0 text [] ix []]
      (if (empty? ws)
        (do (write-text out (apply str text)) (write-text idx (apply str ix)))
        (let [k (first ws)
              item (when (< k (count fns)) (nth fns k))
              [a e] (nth fields (nth fs k))
              [starts total] (statements (vs.core/byte-subs s a e))
              defn? (and item (seq? item) (contains? '#{defn defn- wasm/defn wasm/defn-} (first item)))
              body (when defn? (drop (if (map? (nth item 2 nil)) 4 3) item))
              ;; a func with locals reads as one `(let [<locals>] …)`: its forms are the statements, one a line under it
              lt (when (and (= (count body) 1) (seq? (first body)) (= 'let (first (first body))) (vector? (second (first body))))
                   (first body))
              para (str "  " (cond (nil? item) (str "(unknown-op " (pr-str (vs.core/byte-subs s a e)) ")")
                                   lt (let [h (pp-form (take (- (count item) 1) item))]   ;; the head and its `)`, which the let's `))` takes
                                        (str (subs h 0 (dec (count h))) "\n    (let " (pr-str (second lt))
                                             (apply str (map (fn [b] (str "\n      " (pr-str b))) (drop 2 lt))) "))"))
                                   :else (pp-form item))
                        "\n\n")
              nl (loop [i 0 c 0] (if (< i (vs.core/byte-count para)) (recur (inc i) (if (= (.charCodeAt para i) 10) (inc c) c)) c))
              forms (if lt (drop 2 lt) body)
              skip (if lt 2 1)   ;; the head's line, and the let's
              ;; pp-form: the head on its line, each body form on its own after it
              lines (when (and defn? (= (count forms) (count starts)) (= (+ skip (count starts)) (dec nl)))
                      (apply str (map-indexed (fn [j st] (str k " " (+ line skip j) " " st "\n")) starts)))]
          (recur (rest ws) (+ line nl) (conj text para)
                 (conj ix (str k " " line " -1 " total "\n") (or lines ""))))))))


(let [args (vec *command-line-args*)
      usage "usage: detranspile-wasm <in.wat> [-o <out>] | plan <in.wat> <budget> | preamble <in.wat> <head-out> <tail-out> | funcs|plain|raw <in.wat> <start> <n> <out> | hydrate <in.wat> <list> <out> <idx>"]
  (cond
    (and (= (count args) 3) (= (nth args 0) "plan")) (plan (nth args 1) (int-arg (nth args 2)))
    (and (= (count args) 4) (= (nth args 0) "preamble")) (preamble (nth args 1) (nth args 2) (nth args 3))
    (and (= (count args) 5) (= (nth args 0) "funcs"))
    (funcs (nth args 1) (int-arg (nth args 2)) (int-arg (nth args 3)) (nth args 4) :funcs)
    (and (= (count args) 5) (= (nth args 0) "plain"))
    (funcs (nth args 1) (int-arg (nth args 2)) (int-arg (nth args 3)) (nth args 4) :plain)
    (and (= (count args) 5) (= (nth args 0) "hydrate"))
    (hydrate (nth args 1) (nth args 2) (nth args 3) (nth args 4))
    (and (= (count args) 5) (= (nth args 0) "raw"))
    (raw (nth args 1) (int-arg (nth args 2)) (int-arg (nth args 3)) (nth args 4))
    (= (count args) 1) (whole (nth args 0) nil)
    (and (= (count args) 3) (= (nth args 1) "-o")) (whole (nth args 0) (nth args 2))
    :else (refuse usage)))
