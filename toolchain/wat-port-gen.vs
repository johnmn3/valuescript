(ns vs.tool.wat-port-gen
  "wat-port-gen — one process of the WAT → port conversion (`vs/toolchain/wat-port-gen` drives it): a kernel WAT
   becomes its wasm-DSL source, `src/vs/kernel/wasm/<name>.vs`, whose `module-form` assembles to the WAT's bytes.

     plan   <in.wat> <budget>                         W <start> <n> lines: the module's fields in windows of at most
                                                      <budget> bytes of field text (a field past it gets one alone)
     head   <in.wat> <out> <ns> <name>                the port's ns form, the WAT's header comments, `(def module-form`
     fields <in.wat> <out> <start> <n> [node-shapes]  the fields [start, start+n) as DSL items, each with the comments
                                                      around it; the last window closes the form

   The DSL is `vs.wasm.parse/wat->vs-raw`'s — the faithful ingest, whose six-WAT round trip assembles byte for byte
   (toolchain/wat-roundtrip) — run one window per process as wat-roundtrip runs it: the window's module is the whole
   module text with every func outside the window cut to its signature, so its funcs convert exactly as in the whole
   module (every vector, list and map is kept until the process exits; the whole of boot.wat or program-runtime.wat
   does not fit one slab).

   The comments come across: the printer walks each DSL item beside its WAT text. A statement sequence (a func body,
   a then / else arm, a block, a loop, a try_table) prints one statement a line, each with the comment lines before
   it and the comment after it on its line, wherever the DSL's statements align with the WAT's one to one (or with
   the faithful ingest's one fold, `<value> (return)` → `(wasm/return <value>)`); a WAT form laid out on one line
   prints on one line. Where nothing aligns, the form prints as a block with every comment inside it hoisted above
   it — a comment is never dropped. `node-shapes` (program-runtime.wat) puts the generated NODE family
   (vs.kernel.wasm.node-shapes, from kernel_collections.vs's table) where irtdfind · irtypename · hgfields · tdget
   and their comments were."
  (:require [vs.wasm.parse :as p]
            [vs.kernel.wasm.node-shapes :as node-shapes]
            [clojure.string :as cs]))

;; ── a character scan of WAT text (codes, never one-character strings) ─────────────────────────

(defn- code-at [s n i] (if (< i n) (.charCodeAt s i) -1))

(defn- ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13)))

(defn- line-end [s n i]
  (loop [i i] (if (or (>= i n) (= (.charCodeAt s i) 10)) i (recur (inc i)))))

(defn- block-comment-end
  "Past the `(; … ;)` at i (they nest)."
  [s n i]
  (loop [i (+ i 2), depth 1]
    (let [c (code-at s n i)
          d (code-at s n (inc i))]
      (cond
        (< c 0)                 (throw (ex-info "wat-port-gen: unterminated block comment" {:at i}))
        (and (= c 40) (= d 59)) (recur (+ i 2) (inc depth))
        (and (= c 59) (= d 41)) (if (= depth 1) (+ i 2) (recur (+ i 2) (dec depth)))
        :else                   (recur (inc i) depth)))))

(defn- string-end
  "Past the string literal whose opening quote is at i."
  [s n i]
  (loop [i (inc i)]
    (let [c (code-at s n i)]
      (cond
        (< c 0)  (throw (ex-info "wat-port-gen: unterminated string" {:at i}))
        (= c 34) (inc i)
        (= c 92) (recur (+ i 2))
        :else    (recur (inc i))))))

(defn- skip-ws [s n i]
  (loop [i i] (if (ws? (code-at s n i)) (recur (inc i)) i)))

(defn- skip-blank
  "The first index at or after i that is no whitespace and in no comment."
  [s n i]
  (loop [i i]
    (let [c (code-at s n i)
          d (code-at s n (inc i))]
      (cond
        (ws? c)                 (recur (inc i))
        (and (= c 59) (= d 59)) (recur (line-end s n i))
        (and (= c 40) (= d 59)) (recur (block-comment-end s n i))
        :else                   i))))

(defn- atom-end [s n i]
  (loop [i i]
    (let [c (code-at s n i)]
      (if (or (< c 0) (ws? c) (= c 40) (= c 41) (= c 59) (= c 34))
        i
        (recur (inc i))))))

(defn- form-end
  "Past the form (list, string or atom) at i."
  [s n i]
  (let [c (code-at s n i)]
    (cond
      (= c 40)
      (loop [j (inc i), depth 1]
        (let [c (code-at s n j)
              d (code-at s n (inc j))]
          (cond
            (< c 0)                 (throw (ex-info "wat-port-gen: unbalanced `(`" {:at i}))
            (= c 34)                (recur (string-end s n j) depth)
            (and (= c 59) (= d 59)) (recur (line-end s n j) depth)
            (and (= c 40) (= d 59)) (recur (block-comment-end s n j) depth)
            (= c 40)                (recur (inc j) (inc depth))
            (= c 41)                (if (= depth 1) (inc j) (recur (inc j) (dec depth)))
            :else                   (recur (inc j) depth))))
      (= c 34) (string-end s n i)
      :else    (atom-end s n i))))

(defn- head-at
  "The head atom of the list whose `(` is at i, or nil when i holds no list."
  [s n i]
  (when (= (code-at s n i) 40)
    (let [j (skip-blank s n (inc i))]
      (vs.core/byte-subs s j (atom-end s n j)))))

(defn- newline-in? [s a b]
  (loop [i a] (cond (>= i b) false (= (.charCodeAt s i) 10) true :else (recur (inc i)))))

(defn- entries
  "The forms and comments in [a, b) of s, in order, up to a `)` that closes the enclosing list: [:form start end]
   and [:comment start end] (a line comment ends at its newline)."
  [s n a b]
  (loop [i a, out (transient [])]
    (let [i (skip-ws s n i)
          c (code-at s n i)
          d (code-at s n (inc i))]
      (cond
        (or (>= i b) (< c 0) (= c 41)) (persistent! out)
        (and (= c 59) (= d 59))        (let [e (line-end s n i)] (recur e (conj! out [:comment i e])))
        (and (= c 40) (= d 59))        (let [e (block-comment-end s n i)] (recur e (conj! out [:comment i e])))
        :else                          (let [e (form-end s n i)] (recur e (conj! out [:form i e])))))))

(defn- kids
  "The entries inside the list whose `(` is at a and which ends at b (past its `)`)."
  [s n a b]
  (entries s n (inc a) (dec b)))

(defn- comments-within
  "Every comment in [a, b), at any depth, as [start end] spans (strings skipped)."
  [s n a b]
  (loop [i a, out (transient [])]
    (if (>= i b)
      (persistent! out)
      (let [c (code-at s n i)
            d (code-at s n (inc i))]
        (cond
          (= c 34)                (recur (string-end s n i) out)
          (and (= c 59) (= d 59)) (let [e (line-end s n i)] (recur e (conj! out [i e])))
          (and (= c 40) (= d 59)) (let [e (block-comment-end s n i)] (recur e (conj! out [i e])))
          :else                   (recur (inc i) out))))))

;; ── the module's fields and the comments between them ─────────────────────────────────────────

(defn- module-at
  "[the index of `(module`, the index just past its head atom, the index of its closing `)`]."
  [src]
  (let [n  (vs.core/byte-count src)
        m0 (skip-blank src n 0)]
    (when-not (= "module" (head-at src n m0))
      (throw (ex-info "wat-port-gen: input does not start with (module …)" {})))
    [m0 (atom-end src n (skip-blank src n (inc m0))) (dec (form-end src n m0))]))

(defn- module-fields
  "The module's fields as [start end] spans, in order."
  [src]
  (let [n (vs.core/byte-count src)
        [_ h close] (module-at src)]
    (loop [i (skip-blank src n h), out (transient [])]
      (if (or (>= i close) (= (code-at src n i) 41))
        (persistent! out)
        (let [e (form-end src n i)]
          (recur (skip-blank src n e) (conj! out [i e])))))))

(def ^:private signature-heads #{"export" "param" "result" "type"})

(defn- signature-of
  "A func's text cut to its signature: `(func` and its leading `$name`, `(export …)`, `(param …)`,
   `(result …)` and `(type …)` children — no locals, no body."
  [t]
  (let [n (vs.core/byte-count t)]
    (loop [i (skip-blank t n (atom-end t n (skip-blank t n 1)))]
      (let [c (code-at t n i)]
        (if (or (< c 0) (= c 41))
          t
          (if (or (= c 36) (contains? signature-heads (head-at t n i)))
            (recur (skip-blank t n (form-end t n i)))
            (str (vs.core/byte-subs t 0 i) ")")))))))

(defn- window-module
  "The module text with every func outside fields [start, start+cnt) cut to its signature."
  [src fields start cnt]
  (let [nf (count fields)
        n  (vs.core/byte-count src)]
    (loop [i 0, out (transient [])]
      (if (>= i nf)
        (str "(module " (cs/join " " (persistent! out)) ")")
        (let [sp (nth fields i)
              t  (vs.core/byte-subs src (first sp) (second sp))
              in? (and (>= i start) (< i (+ start cnt)))]
          (recur (inc i)
                 (conj! out (if (and (not in?) (= "func" (head-at src n (first sp)))) (signature-of t) t))))))))

;; ── lines: [indent text comment] — text "" for a comment line; comment nil or the comment's text ───────────

(def ^:private width 110)

(defn- pad [k] (apply str (repeat k " ")))

(defn- render [l]
  (let [ind (nth l 0) text (nth l 1) cmt (nth l 2)]
    (cond
      (nil? cmt)          (str (pad ind) text)
      (= text "")         (str (pad ind) cmt)
      :else               (str (pad ind) text "   " cmt))))

(defn- rtrim
  "`t` without its trailing whitespace."
  [t]
  (loop [e (vs.core/byte-count t)]
    (if (and (pos? e) (ws? (.charCodeAt t (dec e)))) (recur (dec e)) (vs.core/byte-subs t 0 e))))

(defn- comment-text
  "A comment span's text as VS line comments (a WAT block comment becomes `;;` lines)."
  [s sp]
  (let [t (vs.core/byte-subs s (first sp) (second sp))]
    (if (cs/starts-with? t "(;")
      (mapv (fn [x] (str ";; " (cs/trim x))) (cs/split-lines (vs.core/byte-subs t 2 (- (vs.core/byte-count t) 2))))
      [(rtrim t)])))

(defn- comment-lines [s ind sps]
  (vec (mapcat (fn [sp] (map (fn [t] [ind "" t]) (comment-text s sp))) sps)))

(defn- last-text-index [lines]
  (loop [k (dec (count lines))]
    (cond (< k 0) -1
          (not= "" (nth (nth lines k) 1)) k
          :else (recur (dec k)))))

(defn- close-lines
  "Append `closer` to the text of the last line that has text."
  [lines closer]
  (let [k (last-text-index lines)]
    (if (< k 0)
      (conj lines [0 closer nil])
      (let [l (nth lines k)] (assoc lines k [(nth l 0) (str (nth l 1) closer) (nth l 2)])))))

(defn- attach-trail
  "Put the comment span `sp` on the last line that has text and no comment, else as its own line."
  [s lines sp ind]
  (if (nil? sp)
    lines
    (let [k (last-text-index lines)
          t (comment-text s sp)]
      (if (and (>= k 0) (= k (dec (count lines))) (nil? (nth (nth lines k) 2)) (= 1 (count t)))
        (let [l (nth lines k)] (assoc lines k [(nth l 0) (nth l 1) (first t)]))
        (into lines (map (fn [x] [ind "" x]) t))))))

;; ── the generic printer: a DSL form as lines, at most `width` wide where it can break ──────────────────

(declare pp)

(defn- coll-form? [d] (or (seq? d) (vector? d)))

(defn- pp-elems
  "Elements of a list / vector after `opener` (\"(\" + head, or \"[\"), greedily filled: atoms join the current line
   while it fits; a collection that does not fit starts its own lines at `cind`."
  [opener elems ind cind closer]
  (loop [es elems, lines [[ind opener nil]]]
    (if (empty? es)
      (close-lines lines closer)
      (let [e    (first es)
            es'  (rest es)
            s    (pr-str e)
            k    (dec (count lines))
            cur  (nth lines k)
            cur-len (+ (nth cur 0) (vs.core/byte-count (nth cur 1)))]
        (if (<= (+ cur-len 1 (vs.core/byte-count s)) width)
          (recur es' (assoc lines k [(nth cur 0) (str (nth cur 1) " " s) nil]))
          (if (coll-form? e)
            (recur es' (into lines (pp e cind)))
            (recur es' (conj lines [cind s nil]))))))))

(defn- pp
  "Lines for DSL form `d` at indent `ind`."
  [d ind]
  (let [s (pr-str d)]
    (cond
      (or (not (coll-form? d)) (<= (+ ind (vs.core/byte-count s)) width) (empty? d))
      [[ind s nil]]

      (vector? d)
      (let [v (vec d)]
        (pp-elems (str "[" (pr-str (first v))) (rest v) ind (inc ind) "]"))

      :else
      (pp-elems (str "(" (pr-str (first d))) (rest d) ind (+ ind 2) ")"))))

;; ── statements: the WAT's beside the DSL's ─────────────────────────────────────────────────────────────

(def ^:private flat-immediates {"unreachable" 0 "nop" 0 "return" 0 "br" 1})

(defn- atom-text [s e] (vs.core/byte-subs s (nth e 1) (nth e 2)))

(defn- stmts-of
  "Statements of a run of entries (comments interleaved): [stmts tail], each statement [start end lead trail] —
   lead the comment spans on the lines before it, trail the comment span after it on its last line; tail the
   comments after the last statement. A bare plain instruction is one statement with its immediates."
  [s n es]
  (let [m (count es)]
    (loop [k 0, pending [], out []]
      (if (>= k m)
        [out pending]
        (let [e (nth es k)]
          (if (= :comment (first e))
            (let [lst (when (seq out) (peek out))]
              (if (and lst (empty? pending) (nil? (nth lst 3)) (not (newline-in? s (nth lst 1) (nth e 1))))
                (recur (inc k) [] (conj (pop out) [(nth lst 0) (nth lst 1) (nth lst 2) [(nth e 1) (nth e 2)]]))
                (recur (inc k) (conj pending [(nth e 1) (nth e 2)]) out)))
            (let [imm (when (not= 40 (code-at s n (nth e 1))) (get flat-immediates (atom-text s e)))
                  ;; the immediates: the next `imm` forms (no comment sits inside a plain instruction here)
                  last-k (if (and imm (> imm 0)) (+ k imm) k)
                  end    (nth (nth es (min last-k (dec m))) 2)]
              (recur (inc last-k) [] (conj out [(nth e 1) end pending nil])))))))))

(defn- return-stmt? [s n st]
  (let [a (nth st 0) b (nth st 1)
        t (vs.core/byte-subs s a b)]
    (or (= t "return") (= (cs/replace t " " "") "(return)"))))

(defn- align
  "Pairs [wat-stmt dsl-stmt …] of a statement run, or nil when they do not align: one to one, or the faithful
   ingest's fold of a trailing `<value> (return)` into one `(wasm/return <value>)` — the two WAT statements
   merged into one beside it, every comment of both kept; an empty run beside the `(wasm/nop)` that stands for it."
  [s n ws ds]
  (let [nw (count ws) nd (count ds)]
    (cond
      (= nw nd) (mapv vector ws ds)
      (and (= nw (inc nd)) (pos? nd)
           (let [d (last ds)] (and (seq? d) (= 'wasm/return (first d)) (= 2 (count d))))
           (return-stmt? s n (last ws)))
      (let [w2 (nth ws (- nw 2)) w1 (nth ws (dec nw))
            ;; the merged statement: the value's span through the return's, every comment of both (the value's
            ;; trailing comment leads when the return has its own)
            lead (if (and (nth w2 3) (nth w1 3))
                   (into (conj (nth w2 2) (nth w2 3)) (nth w1 2))
                   (into (nth w2 2) (nth w1 2)))]
        (conj (mapv vector (subvec ws 0 (- nw 2)) (subvec (vec ds) 0 (dec nd)))
              [[(nth w2 0) (nth w1 1) lead (or (nth w1 3) (nth w2 3))] (last ds)]))
      (and (= nw 0) (= nd 1) (= '(wasm/nop) (first ds))) [[nil (first ds)]]
      :else nil)))

(declare print-node)

(defn- print-stmt
  "Lines for one aligned statement (wst nil: a DSL statement with no WAT of its own)."
  [s n d wst ind]
  (if (nil? wst)
    (pp d ind)
    (let [lead (comment-lines s ind (nth wst 2))
          body (print-node s n d (nth wst 0) (nth wst 1) ind)]
      (attach-trail s (into lead body) (nth wst 3) ind))))

(defn- print-run
  "Lines for an aligned statement run, then the run's tail comments; nil when the run does not align."
  [s n wstmts tail ds ind]
  (let [pairs (align s n wstmts ds)]
    (when pairs
      (into (vec (mapcat (fn [pr] (print-stmt s n (second pr) (first pr) ind)) pairs))
            (comment-lines s ind tail)))))

(defn- fallback
  "A form whose WAT does not align: every comment inside the WAT span hoisted above the form."
  [s n d a b ind]
  (into (comment-lines s ind (comments-within s n a b)) (pp d ind)))

(defn- skip-heads
  "The entries of `es` from the first form that is not a label atom ($…) or a list whose head is in `heads`
   (comments before it stay in the run)."
  [s n es heads]
  (loop [k 0, skipped []]
    (if (>= k (count es))
      [skipped []]
      (let [e (nth es k)]
        (if (and (= :form (first e))
                 (let [a (nth e 1)]
                   (or (= 36 (code-at s n a))
                       (and (= 40 (code-at s n a)) (contains? heads (head-at s n a))))))
          (recur (inc k) (conj skipped e))
          (if (= :comment (first e))
            ;; a comment among the heads: keep scanning; it rides into the run if a statement follows
            (let [rest-es (subvec es k)
                  nxt (first (filter (fn [x] (= :form (first x))) rest-es))]
              (if (and nxt (let [a (nth nxt 1)]
                             (or (= 36 (code-at s n a))
                                 (and (= 40 (code-at s n a)) (contains? heads (head-at s n a))))))
                (recur (inc k) (conj skipped e))
                [skipped rest-es]))
            [skipped (subvec es k)]))))))

(defn- header-text [parts] (cs/join " " (map pr-str parts)))

(defn- open-lines
  "The opening line(s) of a container: `(` and its head parts; a last part (a condition, a binding vector) that
   would run the line past `width` breaks over continuation lines under itself."
  [ind parts cmt]
  (let [prefix (str "(" (header-text (butlast parts)) " ")
        lst    (last parts)
        one    (str prefix (pr-str lst))]
    (if (or (<= (+ ind (vs.core/byte-count one)) width) (not (coll-form? lst)))
      [[ind one cmt]]
      (let [ls (pp lst (+ ind (vs.core/byte-count prefix)))]
        (into [[ind (str prefix (nth (first ls) 1)) cmt]] (rest ls))))))

(defn- seq-container
  "A statement container printed one statement a line: `head-parts` on the opening line, the WAT statements
   `es` (entries after the container's own heads) beside the DSL statements `ds`; nil when they do not align."
  [s n head-parts es ds ind skipped]
  (let [[wstmts tail] (stmts-of s n es)
        run (print-run s n wstmts tail ds (+ ind 2))]
    (when run
      (let [hcmts (filterv (fn [e] (= :comment (first e))) skipped)
            open  (open-lines ind head-parts nil)]
        (close-lines (-> open
                         (into (comment-lines s (+ ind 2) (mapv (fn [e] [(nth e 1) (nth e 2)]) hcmts)))
                         (into run))
                     ")")))))

(defn- if-parts
  "The WAT if's parts: [cond-entry then-entry else-entry comments] (comments: those outside the arms; an entry
   nil when absent)."
  [s n a b]
  (let [ks    (kids s n a b)
        forms (filterv (fn [e] (= :form (first e))) ks)
        cmts  (filterv (fn [e] (= :comment (first e))) ks)
        nf    (count forms)
        i0    (if (and (> nf 1) (= "result" (head-at s n (nth (nth forms 1) 1)))) 2 1)]   ;; past `if` [and its result]
    [(when (> nf i0) (nth forms i0))
     (when (> nf (+ i0 1)) (nth forms (+ i0 1)))
     (when (> nf (+ i0 2)) (nth forms (+ i0 2)))
     cmts]))

(defn- arm-run
  "Lines for a then / else arm beside the DSL arm `d` (one statement, or a `wasm/do` of several): nil when
   they do not align."
  [s n arm d ind]
  (let [es (if arm (subvec (kids s n (nth arm 1) (nth arm 2)) 1) [])
        [wstmts tail] (stmts-of s n es)]
    (if (and (seq? d) (= 'wasm/do (first d)))
      (let [run (print-run s n wstmts tail (vec (rest d)) (+ ind 2))]
        (when run (close-lines (into [[ind "(wasm/do" nil]] run) ")")))
      (print-run s n wstmts tail [d] ind))))

(defn- print-if
  "(wasm/when c s…) / (wasm/if [:- T] c t e) beside the WAT `(if …)` at [a, b); nil when it does not align."
  [s n d a b ind]
  (let [[cnd thn els cmts] (if-parts s n a b)
        hd   (first d)
        typed? (and (= 'wasm/if hd) (= :- (nth d 1)))
        c    (if typed? (nth d 3) (nth d 1))
        heads (if typed? [hd :- (nth d 2) c] [hd c])
        spans (mapv (fn [e] [(nth e 1) (nth e 2)]) cmts)
        ;; a comment on the line the condition ends stays on the opening line; the others, and any inside the
        ;; condition, go above the form
        ctrail (when (and cnd (seq spans) (not (newline-in? s (nth cnd 2) (first (first spans))))) (first spans))
        hoist (comment-lines s ind (into (if ctrail (subvec spans 1) spans)
                                         (if cnd (comments-within s n (nth cnd 1) (nth cnd 2)) [])))
        open (open-lines ind heads (when ctrail (first (comment-text s ctrail))))]
    (when thn
      (if (= 'wasm/when hd)
        (let [es (subvec (kids s n (nth thn 1) (nth thn 2)) 1)
              [wstmts tail] (stmts-of s n es)
              run (print-run s n wstmts tail (vec (drop 2 d)) (+ ind 2))
              else-cmts (if els (comments-within s n (nth els 1) (nth els 2)) [])]
          (when run
            (into hoist (close-lines (-> open (into run) (into (comment-lines s (+ ind 2) else-cmts))) ")"))))
        (let [t  (if typed? (nth d 4) (nth d 2))
              e  (if typed? (nth d 5) (nth d 3))
              tr (arm-run s n thn t (+ ind 2))
              er (when tr (if els
                            (arm-run s n els e (+ ind 2))
                            (when (= '(wasm/nop) e) [[(+ ind 2) "(wasm/nop)" nil]])))]
          (when (and tr er)
            (into hoist (close-lines (-> open (into tr) (into er)) ")"))))))))

(defn- print-node
  "Lines for the DSL form `d` beside its WAT form at [a, b)."
  [s n d a b ind]
  (let [h  (when (seq? d) (first d))
        wh (head-at s n a)
        multi? (newline-in? s a b)]
    (or
      (when (and multi? h)
        (cond
          (and (or (= h 'wasm/when) (= h 'wasm/if)) (= wh "if"))
          (print-if s n d a b ind)

          (and (= h 'wasm/block) (= wh "block"))
          (let [typed? (and (> (count d) 2) (= :- (nth d 2)))
                nh (if typed? 4 2)
                [skipped es] (skip-heads s n (subvec (kids s n a b) 1) #{"result"})]
            (seq-container s n (take nh d) es (vec (drop nh d)) ind skipped))

          (and (= h 'wasm/loop) (= wh "loop"))
          (let [[skipped es] (skip-heads s n (subvec (kids s n a b) 1) #{"result"})]
            (seq-container s n (take 2 d) es (vec (drop 2 d)) ind skipped))

          (and (= h 'wasm/try-table) (= wh "try_table"))
          (let [nh (inc (count (take-while (fn [x] (not (vector? x))) (rest d))))   ;; through the clause vector
                [skipped es] (skip-heads s n (subvec (kids s n a b) 1) #{"result" "catch" "catch_all"})]
            (seq-container s n (take (inc nh) d) es (vec (drop (inc nh) d)) ind skipped))

          :else nil))
      (if (seq (comments-within s n a b))
        (fallback s n d a b ind)
        (pp d ind)))))

;; ── a func ──────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private func-heads #{"export" "param" "result" "local" "type"})

(defn- print-defn
  "Lines for a defn beside its WAT func at [a, b): the head, name, opts and params on the opening line; a body
   with locals under its (wasm/let [...]); the statements one a line, beside the func's."
  [s n d a b ind]
  (let [nhead (if (map? (nth d 2)) 4 3)
        heads (take nhead d)
        body  (drop nhead d)
        let?  (and (= 1 (count body)) (seq? (first body)) (= 'wasm/let (first (first body))))
        ds    (vec (if let? (drop 2 (first body)) body))
        [skipped es] (skip-heads s n (subvec (kids s n a b) 1) func-heads)
        [wstmts tail] (stmts-of s n es)
        sind  (if let? (+ ind 4) (+ ind 2))
        run   (when (newline-in? s a b) (print-run s n wstmts tail ds sind))]
    (if (nil? run)
      (fallback s n d a b ind)
      (let [hcmts (comment-lines s (+ ind 2) (mapv (fn [e] [(nth e 1) (nth e 2)])
                                                   (filterv (fn [e] (= :comment (first e))) skipped)))
            open  (open-lines ind heads nil)]
        (if let?
          (close-lines (-> open (into hcmts)
                           (into (open-lines (+ ind 2) ['wasm/let (nth (first body) 1)] nil))
                           (into run))
                       "))")
          (close-lines (-> open (into hcmts) (into run)) ")"))))))

;; ── a window of fields ──────────────────────────────────────────────────────────────────────────────────

(def ^:private item-ind 5)

(defn- gap-comments
  "The comment spans in [a, b) (between two fields)."
  [s n a b]
  (mapv (fn [e] [(nth e 1) (nth e 2)]) (filterv (fn [e] (= :comment (first e))) (entries s n a b))))

(defn- split-trail
  "[trail lead]: the gap's first comment when it sits on the line `prev-end` ends (the previous field's trailing
   comment), and the rest."
  [s gap prev-end]
  (if (and (seq gap) prev-end (not (newline-in? s prev-end (first (first gap)))))
    [(first gap) (subvec gap 1)]
    [nil gap]))

(defn- kind-items
  "{kind [DSL item …]} of the window module's DSL, in its order (vs.wasm.parse module->vs groups by kind and keeps
   each kind's order)."
  [dsl]
  (reduce (fn [m f]
            (let [h (first f)
                  k (cond (or (= h 'wasm/defn) (= h 'wasm/defn-)) "func"
                          (= h 'wasm/import) "import"
                          (= h 'wasm/tag) "tag"
                          (= h 'wasm/global) "global"
                          (= h 'wasm/type) "type"     ;; closures.wat's dispatch-entry types and its table (§C5)
                          (= h 'wasm/table) "table"
                          :else (throw (ex-info (str "wat-port-gen: a module item this port does not carry: " (pr-str h)) {})))]
              (assoc m k (conj (get m k []) f))))
          {}
          (rest dsl)))

(def ^:private generated-funcs #{"$irtdfind" "$irtypename" "$hgfields" "$tdget"})

(defn- func-name-at [s n a]
  (let [j (skip-blank s n (atom-end s n (skip-blank s n (inc a))))]
    (when (= 36 (code-at s n j)) (vs.core/byte-subs s j (atom-end s n j)))))

(defn- gap-of
  "The comment spans before field i (i = the field count: after the last field)."
  [src fields h close i]
  (gap-comments src (vs.core/byte-count src) (if (zero? i) h (second (nth fields (dec i))))
                (if (< i (count fields)) (first (nth fields i)) close)))

(defn- window-lines
  [src fields start cnt node-shapes?]
  (let [n      (vs.core/byte-count src)
        [_ h close] (module-at src)
        nf     (count fields)
        dsl    (p/wat->vs-raw (window-module src fields start cnt))
        items  (kind-items dsl)
        kc     (when node-shapes? (slurp "src/vs/kernel_collections.vs"))]
    (loop [i 0, counts {}, out []]
      (if (>= i (min (+ start cnt) nf))
        (if (>= (+ start cnt) nf)
          ;; the last window: the module's tail comments, and the form closed on its last line of code
          (let [[_ tail] (split-trail src (gap-of src fields h close nf) (second (nth fields (dec nf))))]
            (-> out (close-lines "))") (into (comment-lines src item-ind tail))))
          out)
        (let [sp    (nth fields i)
              a     (first sp) b (second sp)
              kind  (head-at src n a)
              k     (get counts kind 0)
              counts' (assoc counts kind (inc k))]
          (if (< i start)
            (recur (inc i) counts' out)
            (let [[_ lead]  (split-trail src (gap-of src fields h close i) (when (pos? i) (second (nth fields (dec i)))))
                  [trail _] (split-trail src (gap-of src fields h close (inc i)) b)
                  fname     (when (= kind "func") (func-name-at src n a))
                  gen?      (and node-shapes? (contains? generated-funcs fname))]
              (cond
                (and gen? (= fname "$irtdfind"))
                (recur (inc i) counts'
                       (into out (map (fn [t] [0 t nil]) (cs/split-lines (node-shapes/section-text kc item-ind)))))

                gen?
                (recur (inc i) counts' out)

                :else
                (let [d     (nth (get items kind) k)
                      body  (if (= kind "func") (print-defn src n d a b item-ind) (print-node src n d a b item-ind))
                      lines (attach-trail src (into (comment-lines src item-ind lead) body) trail item-ind)]
                  (recur (inc i) counts' (into out lines)))))))))))

(defn- plan-lines
  "W <start> <n> per window: consecutive fields while their text stays within `budget` bytes."
  [fields budget]
  (let [nf (count fields)]
    (loop [k 0, start 0, acc 0, out (transient [])]
      (cond
        (>= k nf)
        (persistent! (if (> k start) (conj! out (str "W " start " " (- k start))) out))

        (and (> k start) (> (+ acc (- (second (nth fields k)) (first (nth fields k)))) budget))
        (recur k k 0 (conj! out (str "W " start " " (- k start))))

        :else
        (recur (inc k) start (+ acc (- (second (nth fields k)) (first (nth fields k)))) out)))))

(defn- head-text
  "The port's ns form, the WAT's header comments (the text before `(module`, verbatim), `(def module-form`."
  [src ns-name nm]
  (let [n  (vs.core/byte-count src)
        [m0 _ _] (module-at src)
        pre (rtrim (vs.core/byte-subs src 0 m0))]
    (str "(ns " ns-name "\n"
         "  \"The wasm-DSL source of the kernel module `" nm "` (VS-DSL phase 2): `module-form`, forward-transpiled by\n"
         "   vs.wasm.transpile and assembled by wabt, is byte-identical to the assembled " nm ".wat — the gate is\n"
         "   `scripts/dsl-port-gate " nm "`. Converted from " nm ".wat by toolchain/wat-port-gen (vs.wasm.parse/wat->vs-raw,\n"
         "   the faithful ingest) with the WAT's comments beside the forms they annotate; the module's own notes follow.\")\n"
         "\n"
         (if (= "" pre) "" (str pre "\n\n"))
         "(def module-form\n"
         "  '(wasm/module")))

(let [args (vec *command-line-args*)
      mode (nth args 0 nil)
      in   (nth args 1 nil)]
  (when (or (nil? in) (not (contains? #{"plan" "head" "fields"} mode)))
    (throw (ex-info "usage: wat-port-gen plan <in.wat> <budget> | head <in.wat> <out> <ns> <name> | fields <in.wat> <out> <start> <n> [node-shapes]" {})))
  (let [src    (slurp in)
        fields (module-fields src)]
    (cond
      (= mode "plan")
      (println (cs/join "\n" (plan-lines fields (read-string (nth args 2)))))

      (= mode "head")
      (let [out (nth args 2)
            t   (head-text src (nth args 3) (nth args 4))]
        (spit out t)
        (println (str "wrote " out " mode=head (" (vs.core/byte-count t) " bytes)")))

      :else
      (let [out   (nth args 2)
            start (read-string (nth args 3))
            cnt   (read-string (nth args 4))
            ns?   (= "node-shapes" (nth args 5 nil))
            t     (cs/join "\n" (map render (window-lines src fields start cnt ns?)))]
        (spit out t)
        (println (str "wrote " out " mode=fields (" (vs.core/byte-count t) " bytes)"))))))
