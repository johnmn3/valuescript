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

   A window is tried lifted (funcs), then plain, then raw; the windowed text is the head, each window's defns in
   order, then the tail. Refused (exit 1): text that is not a
   module."
  (:require [System :as System] [vs.wasm.parse :as p]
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
  (when (= (code-at s n i) 40) (let [j (skip-blank s n (inc i))] (.slice s j (atom-end s n j)))))

(defn- module-fields
  "the module's fields as [start end] spans, in order — nil when the text is no module"
  [s]
  (let [n (.-length s) m0 (skip-blank s n 0)]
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
  (let [n (.-length t)]
    (loop [i (skip-blank t n (atom-end t n (skip-blank t n 1)))]
      (let [c (code-at t n i)]
        (if (or (< c 0) (= c 41))
          t
          (if (or (= c 36) (contains? signature-heads (head-at t n i)))
            (recur (skip-blank t n (form-end t n i)))
            (str (.slice t 0 i) ")")))))))

(defn- funcs-of "the field indices of the funcs, in order" [s fields]
  (let [n (.-length s)] (vec (keep identity (map-indexed (fn [k sp] (when (= "func" (head-at s n (first sp))) k)) fields)))))

(defn- window-text
  "the module's text with each func whole when (keep? its position among the funcs), else cut to its signature, and
   the fields (keep-field? head) keeps"
  [s fields keep? keep-field?]
  (let [n (.-length s)]
    (loop [k 0 fi 0 out (transient [])]
      (if (>= k (count fields))
        (str "(module " (str/join " " (persistent! out)) ")")
        (let [[a e] (nth fields k) h (head-at s n a) t (.slice s a e)]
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
        out (b/leaf (+ (.-length raw-open) (- e a) extra (.-length raw-close)))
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

(defn- int-arg [x] (loop [i 0 v 0] (if (< i (.-length x)) (recur (inc i) (+ (* v 10) (- (.charCodeAt x i) 48))) v)))

(let [args (vec *command-line-args*)
      usage "usage: detranspile-wasm <in.wat> [-o <out>] | plan <in.wat> <budget> | preamble <in.wat> <head-out> <tail-out> | funcs|plain|raw <in.wat> <start> <n> <out>"]
  (cond
    (and (= (count args) 3) (= (nth args 0) "plan")) (plan (nth args 1) (int-arg (nth args 2)))
    (and (= (count args) 4) (= (nth args 0) "preamble")) (preamble (nth args 1) (nth args 2) (nth args 3))
    (and (= (count args) 5) (= (nth args 0) "funcs"))
    (funcs (nth args 1) (int-arg (nth args 2)) (int-arg (nth args 3)) (nth args 4) :funcs)
    (and (= (count args) 5) (= (nth args 0) "plain"))
    (funcs (nth args 1) (int-arg (nth args 2)) (int-arg (nth args 3)) (nth args 4) :plain)
    (and (= (count args) 5) (= (nth args 0) "raw"))
    (raw (nth args 1) (int-arg (nth args 2)) (int-arg (nth args 3)) (nth args 4))
    (= (count args) 1) (whole (nth args 0) nil)
    (and (= (count args) 3) (= (nth args 1) "-o")) (whole (nth args 0) (nth args 2))
    :else (refuse usage)))
