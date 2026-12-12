(ns veil.app.intelligence
  "Code intelligence for the Veil code editor.

   Provides hover tooltips with mock documentation data and
   go-to-definition support (searching the current document for
   defn/def forms).

   Phase 27 of the Veil code editor.")

;; ── Clojure/VS documentation database (mock) ──────────────────

(def clj-docs
  {"defn"    "Macro: (defn name [params] body) \u2014 Define a function"
   "def"     "Special Form: (def name value) \u2014 Define a var"
   "let"     "Special Form: (let [bindings] body) \u2014 Local bindings"
   "ns"      "Macro: (ns name & refs) \u2014 Set namespace"
   "if"      "Special Form: (if test then else)"
   "fn"      "Special Form: (fn [params] body) \u2014 Anonymous function"
   "map"     "Function: (map f coll) \u2014 Apply f to each element"
   "filter"  "Function: (filter pred coll) \u2014 Filter elements"
   "reduce"  "Function: (reduce f init coll) \u2014 Reduce collection"
   "when"    "Macro: (when test & body) \u2014 Execute body when test is truthy"
   "cond"    "Macro: (cond & clauses) \u2014 Multi-branch conditional"
   "case"    "Macro: (case expr & clauses) \u2014 Constant-time dispatch"
   "loop"    "Special Form: (loop [bindings] body) \u2014 Loop with recur"
   "recur"   "Special Form: (recur & args) \u2014 Tail-position recursive call"
   "do"      "Special Form: (do & exprs) \u2014 Execute expressions in order"
   "str"     "Function: (str & args) \u2014 Concatenate strings"
   "println" "Function: (println & args) \u2014 Print to stdout with newline"
   "conj"    "Function: (conj coll x) \u2014 Add element to collection"
   "assoc"   "Function: (assoc map key val) \u2014 Associate key with value"
   "dissoc"  "Function: (dissoc map key) \u2014 Remove key from map"
   "get"     "Function: (get map key) \u2014 Get value by key"
   "first"   "Function: (first coll) \u2014 Return first element"
   "rest"    "Function: (rest coll) \u2014 Return all but first element"
   "count"   "Function: (count coll) \u2014 Return number of elements"
   "into"    "Function: (into to from) \u2014 Add elements from one coll to another"
   "apply"   "Function: (apply f args) \u2014 Apply function to argument list"
   "atom"    "Function: (atom x) \u2014 Create an atom with initial value"
   "deref"   "Function: (deref ref) \u2014 Dereference a reference type"
   "swap!"   "Function: (swap! atom f & args) \u2014 Atomically update atom"
   "reset!"  "Function: (reset! atom newval) \u2014 Set atom to new value"
   "require" "Macro: (require & specs) \u2014 Load and refer namespaces"
   "import"  "Macro: (import & specs) \u2014 Import Java/JS classes"})

;; ── Symbol lookup ───────────────────────────────────────────────

(defn lookup-symbol
  "Look up documentation for a symbol.
   Returns a documentation string. Falls back to 'Symbol: <name>'
   for unknown symbols."
  [symbol]
  (or (get clj-docs symbol)
      (str "Symbol: " symbol)))

;; ── Go-to-definition ────────────────────────────────────────────

(defn find-definition
  "Search a document string for a definition of the given symbol.
   Looks for (defn <symbol> or (def <symbol> patterns.
   Returns the 1-based line number where the definition is found,
   or nil if not found."
  [doc symbol]
  (when (and doc symbol (pos? (count symbol)))
    (let [lines (.split doc "\n")
          defn-prefix (str "(defn " symbol)
          def-prefix  (str "(def " symbol)
          ;; Looking up "hello" must NOT match "(defn hello-world …".
          ;; After the prefix match, require a word boundary: space,
          ;; tab, newline, `[`, `(`, or end-of-line.
          word-break? (fn [s prefix]
                        (and (.startsWith s prefix)
                             (let [n (count s)
                                   pl (count prefix)]
                               (or (= n pl)
                                   (let [c (subs s pl (inc pl))]
                                     (or (= " " c) (= "\t" c)
                                         (= "\n" c) (= "[" c)
                                         (= "(" c)))))))]
      (loop [i 0]
        (if (>= i (.-length lines))
          nil
          (let [line (aget lines i)
                trimmed (.trim line)]
            (if (or (word-break? trimmed defn-prefix)
                    (word-break? trimmed def-prefix))
              (inc i)
              (recur (inc i)))))))))

;; ── Peek (Phase 34.3) ───────────────────────────────────────────

(defn- skip-one-form
  "Advance past exactly one Clojure form starting at `start` in
   `doc`, including any leading whitespace / comments. Returns the
   new index positioned just after the form. Used by slurp-def to
   skip a `#_<form>` comment."
  [doc start]
  (let [n (vs.core/byte-count doc)
        ws? (fn [c] (or (= " " c) (= "\t" c) (= "\n" c) (= "\r" c) (= "," c)))
        ;; Skip ws + ; line-comments.
        skip-ws (fn [i]
                  (loop [j i]
                    (if (>= j n) j
                      (let [c (vs.core/byte-subs doc j (inc j))]
                        (cond
                          (ws? c) (recur (inc j))
                          (= ";" c) (let [eol (loop [k j]
                                                (if (or (>= k n)
                                                        (= "\n" (vs.core/byte-subs doc k (inc k))))
                                                  k
                                                  (recur (inc k))))]
                                      (recur eol))
                          :else j)))))
        i (skip-ws start)]
    (if (>= i n)
      i
      (let [ch (vs.core/byte-subs doc i (inc i))]
        (cond
          ;; Nested #_ — skip the target form, then the outer #_
          ;; has still consumed one form (this one, via recursion).
          (and (= "#" ch) (< (inc i) n)
               (= "_" (vs.core/byte-subs doc (inc i) (+ i 2))))
          (skip-one-form doc (skip-one-form doc (+ i 2)))

          ;; String literal.
          (= "\"" ch)
          (loop [j (inc i) esc false]
            (cond
              (>= j n) j
              esc (recur (inc j) false)
              (= "\\" (vs.core/byte-subs doc j (inc j))) (recur (inc j) true)
              (= "\"" (vs.core/byte-subs doc j (inc j))) (inc j)
              :else (recur (inc j) false)))

          ;; Balanced open delim.
          (or (= "(" ch) (= "[" ch) (= "{" ch))
          (let [close (cond (= "(" ch) ")" (= "[" ch) "]" :else "}")]
            (loop [j (inc i) depth 1 in-str false esc false in-cmt false]
              (if (>= j n) j
                (let [c (vs.core/byte-subs doc j (inc j))]
                  (cond
                    in-cmt (recur (inc j) depth in-str false
                                  (not= "\n" c))
                    in-str
                    (cond
                      esc (recur (inc j) depth in-str false in-cmt)
                      (= "\\" c) (recur (inc j) depth in-str true in-cmt)
                      (= "\"" c) (recur (inc j) depth false false in-cmt)
                      :else (recur (inc j) depth in-str false in-cmt))
                    (= "\"" c) (recur (inc j) depth true false in-cmt)
                    (= ";" c)  (recur (inc j) depth in-str false true)
                    (= ch c)    (recur (inc j) (inc depth) in-str false in-cmt)
                    (= close c)
                    (let [d (dec depth)]
                      (if (zero? d) (inc j)
                        (recur (inc j) d in-str false in-cmt)))
                    :else (recur (inc j) depth in-str false in-cmt))))))

          ;; #{…} set — treated as balanced like {…} but with two
          ;; opening chars.
          (and (= "#" ch) (< (inc i) n) (= "{" (vs.core/byte-subs doc (inc i) (+ i 2))))
          (skip-one-form doc (inc i))  ; descend into the { subform

          ;; Quote / deref / unquote / syntax-quote — one prefix
          ;; char consumes the following form.
          (or (= "'" ch) (= "`" ch) (= "~" ch) (= "@" ch) (= "^" ch))
          (skip-one-form doc (inc i))

          ;; Atom: consume until whitespace or a close-delim.
          :else
          (loop [j i]
            (if (>= j n) j
              (let [c (vs.core/byte-subs doc j (inc j))]
                (if (or (ws? c) (= ")" c) (= "]" c) (= "}" c))
                  j
                  (recur (inc j)))))))))))

(defn slurp-def
  "Extract the source text of the `(defn …)` or `(def …)` form that
   starts on the given 1-based `start-line` in `doc`. Walks forward
   matching parens until balance returns to zero, then returns the
   enclosed text (including the leading '(').

   Returns nil if `start-line` is out of range or the form is
   unbalanced (e.g., the parser found an opening `(` but the file
   is truncated)."
  [doc start-line]
  (when (and doc start-line (pos? start-line))
    (let [lines (.split doc "\n")
          n (.-length lines)
          idx (dec start-line)]
      (when (< idx n)
        ;; Compute the byte offset where this line starts.
        (let [start-offset (loop [i 0 off 0]
                             (if (>= i idx)
                               off
                               (recur (inc i)
                                      (+ off (.-length (aget lines i)) 1))))]
          ;; Walk forward tracking paren balance. Skip strings,
          ;; ; line-comments, and #_<form> form-comments.
          (loop [i start-offset
                 depth 0
                 in-str false
                 in-cmt false
                 esc false]
            (if (>= i (vs.core/byte-count doc))
              (vs.core/byte-subs doc start-offset)
              (let [ch (vs.core/byte-subs doc i (inc i))]
                (cond
                  in-cmt (recur (inc i) depth in-str
                                (not= "\n" ch) false)

                  in-str
                  (cond
                    esc (recur (inc i) depth in-str in-cmt false)
                    (= "\\" ch) (recur (inc i) depth in-str in-cmt true)
                    (= "\"" ch) (recur (inc i) depth false in-cmt false)
                    :else (recur (inc i) depth in-str in-cmt false))

                  ;; #_ marks the following form as a comment —
                  ;; skip it wholesale via skip-one-form, which
                  ;; understands balanced delims + strings + atoms.
                  (and (= "#" ch)
                       (< (inc i) (vs.core/byte-count doc))
                       (= "_" (vs.core/byte-subs doc (inc i) (+ i 2))))
                  (recur (skip-one-form doc (+ i 2))
                         depth in-str in-cmt false)

                  (= "\"" ch)
                  (recur (inc i) depth true in-cmt false)

                  (= ";" ch)
                  (recur (inc i) depth in-str true false)

                  (= "(" ch)
                  (recur (inc i) (inc depth) in-str in-cmt false)

                  (= ")" ch)
                  (let [d (dec depth)]
                    (if (zero? d)
                      (vs.core/byte-subs doc start-offset (inc i))
                      (recur (inc i) d in-str in-cmt false)))

                  :else
                  (recur (inc i) depth in-str in-cmt false))))))))))
