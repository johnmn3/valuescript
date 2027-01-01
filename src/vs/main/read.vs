;; read.vs — the text readers of the `vs` command's composition (ns vs.main.read), BUILD-CUTOVER §5a group 2.
;;
;; What scripts/vs-wasm-leg reads a source's text with, ported: scripts/cljs-ns's form reader (`requires`,
;; `gitdeps`, `guarded`, `scan`, `symtab-ns` — a reader of noise-stripped text that knows lists, vectors, maps, sets,
;; reader conditionals, prefixes and metadata, and nothing of evaluation) and the leg's awk scanners (code_text,
;; ns_form_src, first_form_is_ns) and greps (ns_requires_raw's top-level require scan). Each answers what the tool it
;; replaces answers on the same bytes; test/vs/main/ab.vs compares them against the bash, file by file.
;;
;; Text is read by BYTE, through the three host methods that index bytes in every namespace — .charCodeAt, .-length
;; and .slice (MEASURED 2026-11-23 on the shipped pair: `.substring`, `.indexOf` and `.lastIndexOf` index characters,
;; in a user namespace and a {:vs/lang true} one alike, although docs/semantics.md §Strings says bytes; so none of
;; them is used here): the bash front runs in the POSIX locale, where mawk, grep and sed read bytes, and cljs-ns's
;; structural characters are all ASCII, so a byte reading and its code-point reading agree.
;; A user namespace (Clojure's model); requires clojure.string only.

(ns vs.main.read
  "The text readers the `vs` front composes a program with: scripts/cljs-ns's reader and vs-wasm-leg's awk scanners,
   in ValueScript (BUILD-CUTOVER §5a group 2)."
  (:require [clojure.string :as str]))

;; ── bytes ────────────────────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private token-end-bytes
  "cljs-ns TOKEN_END: ' \\t\\r\\n,()[]{}\";'"
  #{32 9 13 10 44 40 41 91 93 123 125 34 59})

(def ^:private ws-bytes
  "cljs-ns Reader.ws: ' \\t\\r\\n,'"
  #{32 9 13 10 44})

(defn- token-end? [c] (contains? token-end-bytes c))

(defn- string-end
  "The index of the `\"` that closes a string whose text starts at `i` (a `\\` skips the byte after it), or past the
   end of the text (n or n+1) when none does — cljs-ns's `while j < n and s[j] != '\"': j += 2 if s[j] == '\\\\' else 1`."
  [s i n]
  (loop [j i]
    (if (and (< j n) (not= 34 (.charCodeAt s j)))
      (recur (if (= 92 (.charCodeAt s j)) (+ j 2) (inc j)))
      j)))

(defn- token-end
  "The first index at or after `i` whose byte ends a token (TOKEN_END), or n."
  [s i n]
  (loop [j i]
    (if (and (< j n) (not (token-end? (.charCodeAt s j)))) (recur (inc j)) j)))

(defn- line-end
  "The index of the first newline at or after `i`, or n."
  [s i n]
  (loop [j i]
    (if (and (< j n) (not= 10 (.charCodeAt s j))) (recur (inc j)) j)))

;; ── cljs-ns strip_noise ──────────────────────────────────────────────────────────────────────────────────────────────

(defn strip-noise
  "`src` with every string blanked to \"\" (kept verbatim with `keep-strings`), every `;` comment and every character
   literal (`\\x`, `\\newline`: the backslash and the token after it, as one space) removed — cljs-ns strip_noise."
  ([src] (strip-noise src false))
  ([src keep-strings]
   (let [n (.-length src)]
     (loop [i 0 start 0 out []]
       (if (>= i n)
         (str/join (conj out (.slice src start n)))
         (let [c (.charCodeAt src i)]
           (cond
             (= c 59) (let [j (line-end src i n)]
                        (recur j j (conj out (.slice src start i))))
             (= c 34) (let [j (string-end src (inc i) n)
                            k (min (inc j) n)]
                        (recur k k (conj out (.slice src start i)
                                         (if keep-strings (.slice src i k) "\"\""))))
             (and (= c 92) (< (inc i) n)) (let [j (token-end src (+ i 2) n)]
                                            (recur j j (conj out (.slice src start i) " ")))
             :else (recur (inc i) start out))))))))

;; ── cljs-ns Reader ───────────────────────────────────────────────────────────────────────────────────────────────────
;; A form is a token (a string: a symbol, a keyword, a number, `"` for a blanked string), or a vector:
;;   [:coll "(" items] · [:coll "[" items] · [:coll "{" items] · [:coll "#{" items]   a collection and its forms
;;   [:rc splice? items]   a reader conditional (#? / #?@) and its forms, unselected
;;   [:end c]              a closing bracket (the byte), where cljs-ns returns ('end', c)
;;   [:meta m f]           ^m f, read with `keep` (else the metadata is dropped)
;;   [:str text]           a string's text, read with `keep` (else the token `"`)

(defn coll-form?
  "Is `f` a collection form, of the open bracket `open` when one is given (\"(\" \"[\" \"{\" \"#{\")."
  ([f] (and (vector? f) (= :coll (nth f 0))))
  ([f open] (and (coll-form? f) (= open (nth f 1)))))

(defn- rc-form? [f] (and (vector? f) (= :rc (nth f 0))))

(defn- end-form? [f] (and (vector? f) (= :end (nth f 0))))

(defn- ws-end [s i n]
  (loop [i i] (if (and (< i n) (contains? ws-bytes (.charCodeAt s i))) (recur (inc i)) i)))

(declare read-form)

(defn- read-until
  "[items i]: the forms read from `i` up to a closing bracket (any one, as cljs-ns's until) or the end of the text."
  [s i n keep]
  (loop [i i items []]
    (let [[f j] (read-form s i n keep)]
      (if (or (nil? f) (end-form? f))
        [items j]
        (recur j (conj items f))))))

(defn read-form
  "[form i]: the form of `s` (n bytes) at `i` and the index after it; [nil i] at the end of the text — cljs-ns
   Reader.form, case for case. `keep` keeps metadata ([:meta m f]) and strings ([:str text]), as Reader(text, keep=True)."
  [s i n keep]
  (let [i (ws-end s i n)]
    (if (>= i n)
      [nil i]
      (let [c (.charCodeAt s i)]
        (cond
          (or (= c 40) (= c 91) (= c 123))
          (let [[items j] (read-until s (inc i) n keep)]
            [[:coll (cond (= c 40) "(" (= c 91) "[" :else "{") items] j])

          (or (= c 41) (= c 93) (= c 125)) [[:end c] (inc i)]

          (= c 35)                                                  ; #
          (let [nx (if (< (inc i) n) (.charCodeAt s (inc i)) -1)]
            (cond
              (= nx 63) (let [i (+ i 2)                             ; #? / #?@, then one byte for its (
                              splice (and (< i n) (= 64 (.charCodeAt s i)))
                              i (inc (ws-end s (if splice (inc i) i) n))
                              [items j] (read-until s i n keep)]
                          [[:rc splice items] j])
              (= nx 95) (let [[_ j] (read-form s (+ i 2) n keep)]  ; #_ discards the next form
                          (read-form s j n keep))
              (= nx 123) (let [[items j] (read-until s (+ i 2) n keep)] [[:coll "#{" items] j])
              (= nx 40) (let [[items j] (read-until s (+ i 2) n keep)] [[:coll "(" items] j])
              :else (let [[tag j] (read-form s (inc i) n keep)]    ; a tag, then the form it tags
                      (if (nil? tag) [nil j] (read-form s j n keep)))))

          (or (= c 39) (= c 96) (= c 126) (= c 64) (= c 94))       ; ' ` ~ @ ^
          (let [i (inc i)
                i (if (and (= c 126) (< i n) (= 64 (.charCodeAt s i))) (inc i) i)]
            (if (= c 94)
              (let [[m j] (read-form s i n keep)]
                (if keep
                  (let [[f k] (read-form s j n keep)] [[:meta m f] k])
                  (read-form s j n keep)))
              (read-form s i n keep)))

          (= c 34)
          (if keep
            (let [j (string-end s (inc i) n)]
              [[:str (.slice s (inc i) (min j n))] (min (inc j) n)])
            (let [j (loop [j (inc i)] (cond (>= j n) -1 (= 34 (.charCodeAt s j)) j :else (recur (inc j))))]
              ["\"" (if (neg? j) n (inc j))]))

          :else
          (let [j (token-end s i n)
                j (if (= j i) (inc j) j)]
            [(.slice s i j) j]))))))

(defn read-forms
  "Every top-level form of the (noise-stripped) text `s`, in order."
  ([s] (read-forms s false))
  ([s keep]
   (let [n (.-length s)]
     (loop [i 0 out []]
       (let [[f j] (read-form s i n keep)]
         (if (nil? f) out (recur j (conj out f))))))))

(defn select
  "`items` with every reader conditional replaced by its selection for `feature` (\"clj\" \"cljs\" \"vs\"), then
   :default — a splicing one splices its list or vector, one with no match is dropped — inside every collection
   too: cljs-ns select."
  [items feature]
  (let [want (str ":" feature)]
    (reduce
     (fn [out it]
       (cond
         (rc-form? it)
         (let [pairs (nth it 2)
               np (count pairs)
               chosen (loop [k 0]
                        (when (< k (dec np))
                          (let [p (nth pairs k)]
                            (if (or (= p want) (= p ":default")) [(nth pairs (inc k))] (recur (+ k 2))))))]
           (if (nil? chosen)
             out
             (let [ch (first chosen)]
               (if (and (nth it 1) (or (coll-form? ch "(") (coll-form? ch "[")))
                 (into out (select (nth ch 2) feature))
                 (into out (select [ch] feature))))))
         (coll-form? it) (conj out [:coll (nth it 1) (select (nth it 2) feature)])
         :else (conj out it)))
     [] items)))

(defn- token? [x] (string? x))

(defn- name-token?
  "A token that names something: neither a keyword nor a blanked string."
  [x]
  (and (token? x) (not (str/starts-with? x ":")) (not (str/starts-with? x "\""))))

(declare unmeta)

(defn libspecs
  "The libraries one :require / :use spec names, each as the items of a spec of its own, [name option …]. Clojure's rule
   (core.clj load-libs, libspec?, load-lib): a symbol is a library, and so is a vector whose second item is absent, nil or
   a keyword; every other vector, and a list, is a prefix list, (prefix lib [lib :as a] …), and what stands in one is a
   library under its prefix. MEASURED before (2026-12-28): compojure.handler's (:use [ring.middleware params …]) read as
   the library ring.middleware, which nobody has"
  [spec]
  (let [nm (fn [x] (let [x (unmeta x)] (when (name-token? x) x)))]
    (if-not (coll-form? spec)
      (if (nm spec) [[spec]] [])
      (let [items (nth spec 2) o (nth items 1 nil) p (nm (first items))]
        (cond
          (and (coll-form? spec "[") (seq items)
               (or (nil? o) (= o "nil") (rc-form? o) (and (token? o) (str/starts-with? o ":")))) [items]
          (and p (or (coll-form? spec "[") (coll-form? spec "(")))
          (vec (keep (fn [x] (let [x (unmeta x) s (if (coll-form? x) (nth x 2) [x]) n (nm (first s))]
                               (when n (into [(str p "." n)] (rest s)))))
                     (rest items)))
          :else [])))))

(defn spec-names
  "The namespaces one :require / :use spec loads (libspecs): none of [ns :as-alias a] without an :as, which only names one."
  [spec]
  (let [has? (fn [s k] (boolean (some (fn [x] (= x k)) s)))]
    (vec (filter name-token? (map (fn [s] (unmeta (first s)))
                                  (remove (fn [s] (and (has? s ":as-alias") (not (has? s ":as")))) (libspecs spec)))))))

(defn distinct-strings
  "`xs` with every repeat dropped, first occurrences in order (awk '!seen[$0]++')."
  [xs]
  (first (reduce (fn [[out seen] x] (if (contains? seen x) [out seen] [(conj out x) (conj seen x)]))
                 [[] #{}] xs)))

(defn- ns-form-of
  "The first top-level `(ns …)` form of noise-stripped text `s`, or nil."
  [s keep]
  (let [n (.-length s)]
    (loop [i 0]
      (let [[f j] (read-form s i n keep)]
        (cond
          (nil? f) nil
          (and (coll-form? f "(") (seq (nth f 2)) (= "ns" (first (nth f 2)))) f
          :else (recur j))))))

(defn- require-clause?
  "Is `clause` a (:require …) or (:use …) clause."
  [clause]
  (and (coll-form? clause "(") (seq (nth clause 2))
       (let [h (first (nth clause 2))] (or (= h ":require") (= h ":use")))))

(defn requires
  "The namespaces the first ns form of the source text `src` requires, in order, each once: its :require and :use
   specs in every shape, its reader conditionals selected for `feature` then :default — cljs-ns requires."
  [src feature]
  (if-let [f (ns-form-of (strip-noise src) false)]
    (distinct-strings
     (reduce (fn [acc clause]
               (if (require-clause? clause)
                 (reduce (fn [acc spec] (into acc (spec-names spec))) acc (rest (nth clause 2)))
                 acc))
             [] (rest (select (nth f 2) feature))))
    []))

;; ── cljs-ns guarded ──────────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private require-heads #{"require" "clojure.core/require" "use" "clojure.core/use"})

(defn- guarded-walk
  "[inside outside] after the form `f`: a require / use form's names go to `inside` when it sits in a try, else to
   `outside`; an ns form's :require / :use names go to `outside`; every other collection is walked."
  [acc f in-try]
  (if-not (coll-form? f)
    acc
    (let [items (nth f 2)
          head (first items)
          lst (coll-form? f "(")]
      (cond
        (and lst (seq items) (contains? require-heads head))
        (reduce (fn [acc spec] (update acc (if in-try 0 1) into (spec-names spec))) acc (rest items))
        (and lst (seq items) (= head "ns"))
        (reduce (fn [acc clause]
                  (if (require-clause? clause)
                    (reduce (fn [acc spec] (update acc 1 into (spec-names spec))) acc (rest (nth clause 2)))
                    acc))
                acc (rest items))
        :else
        (let [t (or in-try (and lst (seq items) (or (= head "try") (= head "clojure.core/try"))))]
          (reduce (fn [acc it] (guarded-walk acc it t)) acc items))))))

(defn guarded
  "The namespaces `src` loads only by a (require 'x) inside a try form — a guarded probe for an optional library —
   and never outside one (its ns form, a top-level require): cljs-ns guarded."
  [src feature]
  (let [[inside outside] (reduce (fn [acc f] (reduce (fn [acc g] (guarded-walk acc g false)) acc (select [f] feature)))
                                 [[] #{}] (read-forms (strip-noise src)))]
    (distinct-strings (remove (fn [nm] (contains? outside nm)) inside))))

;; ── vs-wasm-leg code_text ────────────────────────────────────────────────────────────────────────────────────────────

(defn code-lines
  "The text of `src` outside strings and comments, line by line (a string's text and a `;` comment dropped, a `\\x`
   escape skipped with the byte after it) — vs-wasm-leg code_text: one line per line of the source (a last line with
   no newline is a line), a string's state carried across lines, an escape never across one.
   mark: what is left where a string or a `\\x` stood, nothing when nil."
  ([src] (code-lines src nil))
  ([src mark]
  (let [n (.-length src)]
    (loop [i 0 ins false line [] out []]
      (if (>= i n)
        (if (and (= i n) (pos? n) (not= 10 (.charCodeAt src (dec n))))
          (conj out (str/join line))
          out)
        (let [c (.charCodeAt src i)]
          (cond
            (= c 10) (recur (inc i) ins [] (conj out (str/join line)))
            ins (cond (= c 92) (recur (if (and (< (inc i) n) (not= 10 (.charCodeAt src (inc i)))) (+ i 2) (inc i))
                                      ins line out)
                      (= c 34) (recur (inc i) false line out)
                      :else (recur (inc i) true line out))
            (= c 34) (recur (inc i) true (if mark (conj line mark) line) out)
            (= c 59) (let [j (line-end src i n)] (recur j false line out))
            (= c 92) (recur (if (and (< (inc i) n) (not= 10 (.charCodeAt src (inc i)))) (+ i 2) (inc i))
                            false (if mark (conj line mark) line) out)
            :else (let [j (loop [j (inc i)]
                            (if (and (< j n) (let [d (.charCodeAt src j)] (not (or (= d 10) (= d 34) (= d 59) (= d 92)))))
                              (recur (inc j)) j))]
                    (recur j false (conj line (.slice src i j)) out)))))))))

;; ── vs-wasm-leg ns_requires_raw's top-level require scan ─────────────────────────────────────────────────────────────

(def ^:private space-bytes
  "POSIX [[:space:]] in the C locale: space \\t \\n \\v \\f \\r"
  #{32 9 10 11 12 13})

(defn- alpha? [c] (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122))))

(defn- lib-byte?
  "[a-zA-Z0-9.*+!?_$-]"
  [c]
  (or (alpha? c) (and (>= c 48) (<= c 57)) (= c 46) (= c 42) (= c 43) (= c 33) (= c 63) (= c 95) (= c 36) (= c 45)))

(defn- starts-at? [s i lit] (= lit (.slice s i (min (.-length s) (+ i (.-length lit))))))

(defn- require-form-end
  "The end (exclusive) of grep's `\\((clojure\\.core/)?(require|use)[[:space:]]([^()]|\\([^()]*\\))*\\)` matched at `i`
   (where `s` holds a `(`), or nil when no match starts there. A quoted list in it, a prefix list, may hold lists itself."
  [s i n]
  (let [h (inc i)
        h (if (starts-at? s h "clojure.core/") (+ h 13) h)
        h (cond (starts-at? s h "require") (+ h 7) (starts-at? s h "use") (+ h 3) :else nil)]
    (when (and h (< h n) (contains? space-bytes (.charCodeAt s h)))
      (loop [j (inc h)]
        (when (< j n)
          (let [c (.charCodeAt s j)]
            (cond
              (= c 41) (inc j)
              (and (= c 40) (or (= 39 (.charCodeAt s (dec j))) (starts-at? s j "(quote")))
              (let [k (loop [k (inc j) d 1]
                        (cond (= d 0) k (>= k n) nil
                              :else (recur (inc k) (let [b (.charCodeAt s k)] (cond (= b 40) (inc d) (= b 41) (dec d) :else d)))))]
                (when k (recur k)))
              (= c 40) (let [k (loop [k (inc j)]
                                 (cond (>= k n) nil
                                       (= 41 (.charCodeAt s k)) (inc k)
                                       (= 40 (.charCodeAt s k)) nil
                                       :else (recur (inc k))))]
                         (when k (recur k)))
              :else (recur (inc j)))))))))

(defn- quoted-libs
  "The libraries quoted in `m`, a require or use form's text, in order: after a `'` or a `(quote ` a name
   ([a-zA-Z][a-zA-Z0-9.*+!?_$-]*), or a spec in brackets that starts with one, read by libspecs."
  [m]
  (let [n (.-length m)]
    (loop [q 0 out []]
      (if (>= q n)
        out
        (let [r (cond (= 39 (.charCodeAt m q)) (inc q)
                      (and (starts-at? m q "(quote") (< (+ q 6) n) (contains? space-bytes (.charCodeAt m (+ q 6))))
                      (loop [r (+ q 7)] (if (and (< r n) (contains? space-bytes (.charCodeAt m r))) (recur (inc r)) r))
                      :else nil)
              at? (fn [i] (and (< i n) (alpha? (.charCodeAt m i))))]
          (cond
            (nil? r) (recur (inc q) out)
            (at? r) (let [e (loop [e (inc r)] (if (and (< e n) (lib-byte? (.charCodeAt m e))) (recur (inc e)) e))]
                      (recur e (conj out (.slice m r e))))
            (and (< r n) (or (= 91 (.charCodeAt m r)) (= 40 (.charCodeAt m r))) (at? (inc r)))
            (let [[f j] (read-form m r n false)] (recur j (into out (spec-names f))))
            :else (recur (inc q) out)))))))

(defn quotes-requires?
  "Can `src` hold a form top-level-requires reads: `(require` or `(use`, clojure.core/ before it or not. The words are asked
   for first: they are found in the text as it lies, and most files hold none of them."
  [src]
  (boolean (some (fn [w] (str/includes? src w)) ["(require" "(use" "(clojure.core/require" "(clojure.core/use"])))

(declare lf-ws-end lf-form)

(defn- never-read?
  "is the form at `i` one that is not evaluated, a `(comment …)`"
  [s i n]
  (let [h (inc i)
        h (if (starts-at? s h "clojure.core/") (+ h 13) h)
        e (+ h 7)]
    (and (starts-at? s h "comment") (or (>= e n) (= 41 (.charCodeAt s e)) (contains? space-bytes (.charCodeAt s e))))))

(defn- drops? "is there a `#_` at `i`, one that begins a form and is no part of a word before it" [s i n]
  (and (= 35 (.charCodeAt s i)) (< (inc i) n) (= 95 (.charCodeAt s (inc i)))
       (or (= i 0) (let [c (.charCodeAt s (dec i))] (or (contains? space-bytes c) (contains? #{40 41 44 91 93 123 125} c))))))

(defn- form-end "past the bracket that closes the one at `i`; n when none does" [s i n]
  (loop [j (inc i) depth 1]
    (cond (= depth 0) j
          (>= j n) n
          :else (let [c (.charCodeAt s j)] (recur (inc j) (cond (= c 40) (inc depth) (= c 41) (dec depth) :else depth))))))

(defn top-level-requires
  "The libraries the require and use forms of `src` quote, outside strings and comments, a `(comment …)` and a form behind
   `#_` among them: Clojure evaluates neither. MEASURED before (2026-12-31, usermanager): next.jdbc.connection's rich comment
   requires next.jdbc.sql, which requires next.jdbc, which requires next.jdbc.connection, so next.jdbc.sql was compiled before
   the file it calls; of three small files of that shape one's macro call was compiled as a function's — vs-wasm-leg
   ns_requires_raw's scan: code_text's lines joined by spaces, every `(require …)` / `(use …)` (clojure.core/
   qualified or not) with at most one level of parentheses inside, then every lib quoted in it, `'a.b`, `'[a.b …]`,
   `(quote a.b)`, `(quote [a.b …])`, a prefix list's (libspecs) among them."
  [src]
  (let [s (if (quotes-requires? src) (str/join (map (fn [l] (str l " ")) (code-lines src "\"\""))) "")
        n (.-length s)]
    (loop [i 0 out []]
      (if (>= i n)
        out
        (cond (drops? s i n) (recur (lf-form s (lf-ws-end s (+ i 2) n) n (atom {})) out)   ;; the form it drops, of two in a row both
              (not= 40 (.charCodeAt s i)) (recur (inc i) out)
              (never-read? s i n) (recur (form-end s i n) out)
              :else (if-let [e (require-form-end s i n)]
                      (recur e (into out (quoted-libs (.slice s i e))))
                      (recur (inc i) out)))))))

(defn source-lines
  "The lines of `src` as awk reads its records: split at each newline, a last line with no newline kept, none after
   a final newline."
  [src]
  (let [n (.-length src)]
    (loop [i 0 out []]
      (if (>= i n)
        out
        (let [j (line-end src i n)]
          (recur (inc j) (conj out (.slice src i j))))))))

(defn defmacro-line?
  "Does a line of the text `t` spell `(defmacro`, at its head or after anything but a quote. The word is asked for first."
  [t]
  (boolean (and t (str/includes? t "(defmacro")
                (some (fn [l] (re-find #"(^|[^\"])\(defmacro([ \t\n\r\f\v]|$)" l)) (source-lines t)))))

(declare lf-tok-end)

(defn form-ns-name
  "the namespace an `(ns ...)` form names, or nil: the name after the metadata before it, which may be a map over several
   lines. MEASURED before (2026-12-28, usermanager): com.stuartsierra.dependency's form, `(ns ^{:author ...`, named the
   namespace `^{:author`, so no file was seen to require it, and com.stuartsierra.component compiled without it"
  [nsf]
  ;; read from the form's front by byte: the form holds the surface's 518 names, and a trim of it walks them all
  (when nsf
    (let [n (.-length nsf)
          s (loop [i (lf-ws-end nsf (+ 3 (lf-ws-end nsf 0 n)) n)]
              (if (and (< i n) (= 94 (.charCodeAt nsf i)))
                (recur (lf-ws-end nsf (lf-form nsf (lf-ws-end nsf (inc i) n) n (atom {})) n))
                i))
          e (if (< s n) (lf-tok-end nsf s n) s)]
      (when (< s e) (.slice nsf s e)))))

;; ── vs-wasm-leg ns_form_src, first_form_is_ns ────────────────────────────────────────────────────────────────────────

(defn- blanks-end
  "The index of the first byte of `line` at or after `i` that is neither a space nor a tab."
  [line i]
  (let [n (.-length line)]
    (loop [i i] (if (and (< i n) (let [c (.charCodeAt line i)] (or (= c 32) (= c 9)))) (recur (inc i)) i))))

(defn- ns-line?
  "awk /^[ \\t]*\\(ns([ \\t]|$)/"
  [line]
  (let [n (.-length line)
        i (blanks-end line 0)]
    (and (starts-at? line i "(ns")
         (or (= n (+ i 3)) (let [c (.charCodeAt line (+ i 3))] (or (= c 32) (= c 9)))))))

(defn- ns-form-line
  "One line of ns_form_src's walk: [text depth ins done?] — the line's text up to a `;` outside a string (a `\\x`
   kept with the byte after it), each bracket outside a string counted, stopping after the bracket that closes the
   form (done?)."
  [line d ins]
  (let [n (.-length line)]
    (loop [i 0 d d ins ins o []]
      (if (>= i n)
        [(str/join o) d ins false]
        (let [c (.charCodeAt line i)]
          (cond
            ins (cond (= c 92) (recur (+ i 2) d ins (conj o (.slice line i (min n (+ i 2)))))
                      (= c 34) (recur (inc i) d false (conj o "\""))
                      :else (recur (inc i) d ins (conj o (.slice line i (inc i)))))
            (= c 34) (recur (inc i) d true (conj o "\""))
            (= c 59) [(str/join o) d ins false]
            (= c 92) (recur (+ i 2) d ins (conj o (.slice line i (min n (+ i 2)))))
            :else (let [d (cond (or (= c 40) (= c 91) (= c 123)) (inc d)
                                (or (= c 41) (= c 93) (= c 125)) (dec d)
                                :else d)
                        o (conj o (.slice line i (inc i)))]
                    (if (= d 0) [(str/join o) d ins true] (recur (inc i) d ins o)))))))))

(defn ns-form-src
  "The source of the first line-leading `(ns …)` form of `src`, strings kept and comments dropped, one string per
   line (the first line's leading blanks removed) — vs-wasm-leg ns_form_src; [] when no line starts one."
  [src]
  (let [ls (source-lines src)
        start (loop [k 0] (cond (>= k (count ls)) nil (ns-line? (nth ls k)) k :else (recur (inc k))))]
    (if (nil? start)
      []
      (loop [k start d 0 ins false out []]
        (if (>= k (count ls))
          out
          (let [line (nth ls k)
                line (if (= k start) (.slice line (blanks-end line 0) (.-length line)) line)
                [text d ins done] (ns-form-line line d ins)]
            (if done (conj out text) (recur (inc k) d ins (conj out text)))))))))

(defn first-form-is-ns?
  "Is the first line of `src` that is neither blank nor a `;` line (blank meaning spaces and tabs) a line-leading
   `(ns …)` — vs-wasm-leg first_form_is_ns; false for a source with no such line."
  [src]
  (let [blank? (fn [line]
                 (let [i (blanks-end line 0)]
                   (or (= i (.-length line)) (= 59 (.charCodeAt line i)))))]
    (if-let [line (first (remove blank? (source-lines src)))]
      (ns-line? line)
      false)))

;; ── cljs-ns gitdeps ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- atom-text
  "cljs-ns _atom_text: the text of a token or a kept string, else nil."
  [x]
  (cond (string? x) x
        (and (vector? x) (= :str (nth x 0))) (nth x 1)
        :else nil))

(defn unescape
  "cljs-ns _unescape: every backslash that escapes a byte other than a newline removed (re.sub(r'\\\\(.)', r'\\1', t))."
  [t]
  (let [n (.-length t)]
    (loop [i 0 start 0 out []]
      (cond
        (>= i n) (str/join (conj out (.slice t start n)))
        (and (= 92 (.charCodeAt t i)) (< (inc i) n) (not= 10 (.charCodeAt t (inc i))))
        (recur (+ i 2) (inc i) (conj out (.slice t start i)))
        :else (recur (inc i) start out)))))

(defn- meta-map
  "cljs-ns _meta_map: a ^meta form as {key text} — a map {:k v …} (a kept string's text unescaped), or a bare keyword
   ^:k → {\":k\" \"true\"}."
  [m]
  (cond
    (and (string? m) (str/starts-with? m ":")) {m "true"}
    (coll-form? m "{")
    (let [items (nth m 2) n (count items)]
      (loop [k 0 out {}]
        (if (>= k (dec n))
          out
          (let [key (atom-text (nth items k)) v (nth items (inc k)) val (atom-text v)]
            (recur (+ k 2) (if (and (string? key) (some? val)) (assoc out key (if (vector? v) (unescape val) val)) out))))))
    :else {}))

(defn- spec-git-dep
  "The [ns repo pin] one :require spec names, or nil (cljs-ns git_deps' body for one spec)."
  [spec]
  (when (and (coll-form? spec "[") (seq (nth spec 2)))
    (let [items (nth spec 2)
          h (first items)
          [meta head] (if (and (vector? h) (= :meta (nth h 0))) [(meta-map (nth h 1)) (nth h 2)] [{} h])]
      (when-not (or (not (string? head)) (str/starts-with? head ":") (contains? meta ":js"))
        (let [opts (loop [k 1 o {}]
                     (if (>= k (dec (count items)))
                       o
                       (let [key (atom-text (nth items k)) v (nth items (inc k)) val (atom-text v)]
                         (recur (+ k 2) (if (and (string? key) (str/starts-with? key ":") (some? val))
                                          (assoc o key (if (vector? v) (unescape val) val))
                                          o)))))
              pick (fn [ks] (some (fn [[from k]] (let [v (get (if (= from :meta) meta opts) k)] (when (and v (not= v "")) v))) ks))
              repo (or (pick [[:meta ":git/repo"] [:opts ":git/repo"]]) "")
              pin (or (pick [[:meta ":git/sha"] [:opts ":sha"] [:meta ":git/tag"] [:opts ":tag"] [:meta ":git/branch"] [:opts ":branch"]]) "")
              repo (if (= repo "")
                     (if-let [m (re-matches #"io\.(github|gitlab)\.([^.]+)\.(.+)" head)]
                       (str "https://" (nth m 1) ".com/" (nth m 2) "/" (nth m 3))
                       "")
                     repo)]
          (when-not (= repo "") [head repo pin]))))))

(defn git-deps
  "The git dependencies the first ns form of `src` names, its reader conditionals selected for `feature`: [ns repo
   pin] each, each once — a :require spec whose lib symbol carries ^{:git/repo R :git/sha S} (or :git/tag,
   :git/branch), whose options carry :git/repo / :sha / :tag / :branch, or whose lib is io.github.<user>.<repo> /
   io.gitlab.<user>.<repo> (https://github.com/<user>/<repo>); none for a spec naming a JavaScript module (a string
   head, ^:js) or naming no repo — cljs-ns git_deps."
  [src feature]
  (if-let [f (ns-form-of (strip-noise src true) true)]
    (let [specs (reduce (fn [acc clause] (if (require-clause? clause) (into acc (mapcat libspecs (rest (nth clause 2)))) acc))
                        [] (rest (select (nth f 2) feature)))]
      (distinct-strings (keep (fn [s] (spec-git-dep [:coll "[" s])) specs)))
    []))

;; ── cljs-ns scan ─────────────────────────────────────────────────────────────────────────────────────────────────────
;; Python's \w is read as [A-Za-z0-9_] here, and every byte of a non-ASCII character as a word byte.

(defn- w-byte? [c] (or (alpha? c) (and (>= c 48) (<= c 57)) (= c 95) (>= c 128)))

(defn- name-start? [c] (or (alpha? c) (= c 95) (= c 36)))

(defn- name-end
  "The end of [\\w$]* from `i`."
  [s i n]
  (loop [j i] (if (and (< j n) (let [c (.charCodeAt s j)] (or (w-byte? c) (= c 36)))) (recur (inc j)) j)))

(defn- free-before?
  "(?<![\\w.$/-]) at `i`: the byte before is none of a word byte, `.`, `$`, `/`, `-`."
  [s i]
  (or (zero? i) (let [c (.charCodeAt s (dec i))] (not (or (w-byte? c) (= c 46) (= c 36) (= c 47) (= c 45))))))

(defn- prefixed-names
  "finditer of (?<![\\w.$/-])<lit>([A-Za-z_$][\\w$]*) over `s`: each name."
  [s lit]
  (let [n (.-length s) k (.-length lit)]
    (loop [i 0 out []]
      (if (> (+ i k) n)
        out
        (if (and (starts-at? s i lit) (free-before? s i) (< (+ i k) n) (name-start? (.charCodeAt s (+ i k))))
          (let [e (name-end s (+ i k 1) n)] (recur e (conj out (.slice s (+ i k) e))))
          (recur (inc i) out))))))

(def ^:private implicit-js
  ["Math" "JSON" "Date" "Number" "Object" "String" "Array" "Promise" "Symbol" "Error" "RegExp" "Boolean" "console"])

(defn- implicit-globals
  "finditer of (?<![\\w.$/-])(Math|JSON|…|console)/[A-Za-z_$] over `s`: each global's name."
  [s]
  (let [n (.-length s)]
    (loop [i 0 out []]
      (if (>= i n)
        out
        (let [g (when (free-before? s i)
                  (some (fn [g] (let [k (.-length g)]
                                  (when (and (starts-at? s i (str g "/")) (< (+ i k 1) n) (name-start? (.charCodeAt s (+ i k 1))))
                                    g)))
                        implicit-js))]
          (if g (recur (+ i (.-length g) 2) (conj out g)) (recur (inc i) out)))))))

(defn- goog-names
  "finditer of (?<![\\w.$/-])(goog(?:\\.[A-Za-z_$][\\w$]*)+) over `s`."
  [s]
  (let [n (.-length s)]
    (loop [i 0 out []]
      (if (> (+ i 4) n)
        out
        (if (and (starts-at? s i "goog") (free-before? s i))
          (let [e (loop [e (+ i 4)]
                    (if (and (< (inc e) n) (= 46 (.charCodeAt s e)) (name-start? (.charCodeAt s (inc e))))
                      (recur (name-end s (+ e 2) n))
                      e))]
            (if (> e (+ i 4)) (recur e (conj out (.slice s i e))) (recur (inc i) out)))
          (recur (inc i) out))))))

(defn- member-names
  "finditer of \\(\\.-?([A-Za-z_$][\\w$]*) over `s`."
  [s]
  (let [n (.-length s)]
    (loop [i 0 out []]
      (if (>= (inc i) n)
        out
        (if (and (= 40 (.charCodeAt s i)) (= 46 (.charCodeAt s (inc i))))
          (let [j (if (and (< (+ i 2) n) (= 45 (.charCodeAt s (+ i 2)))) (+ i 3) (+ i 2))]
            (if (and (< j n) (name-start? (.charCodeAt s j)))
              (let [e (name-end s (inc j) n)] (recur e (conj out (.slice s j e))))
              (recur (inc i) out)))
          (recur (inc i) out))))))

(defn scan
  "What the CLJS spellings of the sources `srcs` need from the runtime, one finding each, each once, in order —
   cljs-ns scan: per source, `G <Name>` for each global js/Name, then each goog/global.Name, then each implicit js/
   namespace (Math/floor …: `G Math`); `N goog.a.B` for each goog name; `M <name>` for each (.name / (.-name; `#` when
   it holds #js."
  [srcs]
  (distinct-strings
   (mapcat (fn [src]
             (let [t (strip-noise src)]
               (concat (map (fn [x] (str "G " x)) (prefixed-names t "js/"))
                       (map (fn [x] (str "G " x)) (prefixed-names t "goog/global."))
                       (map (fn [x] (str "G " x)) (implicit-globals t))
                       (map (fn [x] (str "N " x)) (goog-names t))
                       (map (fn [x] (str "M " x)) (member-names t))
                       (when (str/includes? t "#js") ["#"]))))
           srcs)))

;; ── last_form, eval_source (THE EVAL CONTRACT) ── moved here from vs.main.run (2026-11-30, jolt-clj-body c-followup): the
;; text-only half of -e, so a WASI tool needing no host, build or run (toolchain/eval-entry.vs, bin/vs's -e entry on the
;; leg, deleted with that bash 2026-12-08) composed it with this namespace alone. MEASURED before: eval-entry.vs requiring vs.main.run compiled in 12m37s
;; (load ~33; it composed the whole front). Provenance: John 7:06 PM ET (fresh clone's warm vs -e 2.3-2.6 s), John
;; 1:58 PM ET ("That should be ms"), coordinator 7:53 PM ET broadcast (the shared gate).

;; last_form's byte classes as comparisons, and its head names as sets built once at load. MEASURED before (callgrind,
;; the native -e snapshot, 2026-12-02, `vs -e '(+ 1 2 7)'`): a `#{…}` literal in a scan loop was built on every byte —
;; last-form took 19.3M of the run's 45.9M instructions, 17.8M of them constructing those sets.
(defn- lf-ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 12) (= c 44)))
(defn- lf-delim? [c] (or (lf-ws? c) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125) (= c 34) (= c 59)))
(defn- lf-close? [c] (or (= c 41) (= c 93) (= c 125)))
(defn- lf-quote? [c] (or (= c 39) (= c 96) (= c 64)))
(def ^:private lf-def-heads #{"def" "defn" "defn-" "defonce"})
(def ^:private lf-nil-heads #{"ns" "in-ns" "require" "use" "import" "refer" "refer-clojure" "alias" "declare" "load"
                              "load-file" "extend" "extend-type" "extend-protocol"})

(defn- lf-ws-end
  "last_form's ws: past blanks (space \\t \\n \\r \\f ,) and `;` comments."
  [s i n]
  (loop [i i]
    (if (>= i n)
      i
      (let [c (.charCodeAt s i)]
        (cond (lf-ws? c) (recur (inc i))
              (= c 59) (recur (loop [j i] (if (and (< j n) (not= 10 (.charCodeAt s j))) (recur (inc j)) j)))
              :else i)))))

(defn- lf-tok-end [s i n]
  (loop [i i] (if (and (< i n) (not (lf-delim? (.charCodeAt s i)))) (recur (inc i)) i)))

(declare lf-form)

(defn- lf-str
  "last_form's str: past a string whose text starts at `i` (a `\\` skips the byte after it); bad when unterminated."
  [s i n st]
  (loop [i i] (cond (>= i n) (do (swap! st assoc :bad true) n)
                    (= 92 (.charCodeAt s i)) (recur (+ i 2))
                    (= 34 (.charCodeAt s i)) (inc i)
                    :else (recur (inc i)))))

(defn- lf-coll
  "last_form's coll: past a collection whose forms start at `i` and that `close` closes."
  [s i n st close]
  (loop [i i]
    (if (:bad @st)
      n
      (let [i (lf-ws-end s i n)]
        (if (>= i n)
          (do (swap! st assoc :bad true) n)
          (let [c (.charCodeAt s i)]
            (cond (= c close) (inc i)
                  (lf-close? c) (do (swap! st assoc :bad true) n)
                  (and (= c 35) (< (inc i) n) (= 95 (.charCodeAt s (inc i)))) (recur (lf-form s (lf-ws-end s (+ i 2) n) n st))
                  :else (recur (lf-form s i n st)))))))))

(defn- lf-form
  "last_form's form: the end (exclusive) of the form at `i`; st (an atom) records :bad and :tagged."
  [s i n st]
  (if (>= i n)
    (do (swap! st assoc :bad true) n)
    (let [c (.charCodeAt s i)
          d (if (< (inc i) n) (.charCodeAt s (inc i)) -1)]
      (cond
        (= c 40) (lf-coll s (inc i) n st 41)
        (= c 91) (lf-coll s (inc i) n st 93)
        (= c 123) (lf-coll s (inc i) n st 125)
        (lf-close? c) (do (swap! st assoc :bad true) n)
        (= c 34) (lf-str s (inc i) n st)
        (= c 92) (lf-tok-end s (+ i 2) n)
        (lf-quote? c) (lf-form s (lf-ws-end s (inc i) n) n st)
        (= c 126) (lf-form s (lf-ws-end s (if (= d 64) (+ i 2) (inc i)) n) n st)
        (= c 94) (lf-form s (lf-ws-end s (lf-form s (lf-ws-end s (inc i) n) n st) n) n st)
        (= c 35) (cond (= d 123) (lf-coll s (+ i 2) n st 125)
                       (= d 40) (lf-coll s (+ i 2) n st 41)
                       (= d 34) (lf-str s (+ i 2) n st)
                       (= d 39) (lf-form s (lf-ws-end s (+ i 2) n) n st)
                       (= d 95) (lf-form s (lf-ws-end s (lf-form s (lf-ws-end s (+ i 2) n) n st) n) n st)
                       (= d 63) (lf-form s (lf-ws-end s (if (and (< (+ i 2) n) (= 64 (.charCodeAt s (+ i 2)))) (+ i 3) (+ i 2)) n) n st)
                       (= d 35) (lf-tok-end s (+ i 2) n)
                       :else (do (swap! st assoc :tagged true) (lf-form s (lf-ws-end s (lf-tok-end s (inc i) n) n) n st)))
        :else (lf-tok-end s i n)))))

(defn last-form
  "last_form: the reader's top-level forms closely enough to wrap the last one — {:count :start :end :kind :name
   :body} (0-based byte span, end exclusive; kind :wrap an expression, :value a def / defn / defn- / defonce of
   :name, :do a (do …) whose children start at :body, :nil anything else or no form), or :malformed (an unterminated
   string or collection, a stray or mismatched close) or :tagged (the last form holds a tagged literal)."
  [text]
  (let [s (if (or (= text "") (str/ends-with? text "\n")) text (str text "\n"))
        n (.-length s)
        st (atom {:bad false :tagged false})]
    (loop [i 0 cnt 0 ls 0 le 0 lt false]
      (let [i (lf-ws-end s i n)]
        (cond
          (:bad @st) :malformed
          (>= i n)
          (cond
            lt :tagged
            (= cnt 0) {:count 0 :start 0 :end 0 :kind :nil :name "-" :body 0}
            :else
            (let [head-i (lf-ws-end s (inc ls) n)
                  head-j (lf-tok-end s head-i n)
                  head (.slice s head-i head-j)]
              (cond
                (not= 40 (.charCodeAt s ls)) {:count cnt :start ls :end le :kind :wrap :name "-" :body 0}
                (= head "do") {:count cnt :start ls :end le :kind :do :name "-" :body head-j}
                (contains? lf-def-heads head)
                (let [i (loop [i (lf-ws-end s head-j n)]
                          (if (= 94 (.charCodeAt s i)) (recur (lf-ws-end s (lf-form s (lf-ws-end s (inc i) n) n st) n)) i))
                      nm (.slice s i (lf-tok-end s i n))]
                  (if (or (= nm "") (re-find #"^[0-9:\"\\#(\[{]" nm))
                    {:count cnt :start ls :end le :kind :nil :name "-" :body 0}
                    {:count cnt :start ls :end le :kind :value :name nm :body 0}))
                (or (str/starts-with? head "def")
                    (contains? lf-nil-heads head))
                {:count cnt :start ls :end le :kind :nil :name "-" :body 0}
                :else {:count cnt :start ls :end le :kind :wrap :name "-" :body 0})))
          (and (= 35 (.charCodeAt s i)) (< (inc i) n) (= 95 (.charCodeAt s (inc i))))
          (recur (lf-form s (lf-ws-end s (+ i 2) n) n st) cnt ls le lt)
          :else
          (do (swap! st assoc :tagged false)
              (let [e (lf-form s i n st)]
                (if (:bad @st) :malformed (recur e (inc cnt) i e (:tagged @st))))))))))

(defn eval-source
  "eval_source: the program `eval` and `-e` compile — `text` with its last value printed by scripts/eval-render.vs
   (`rend`): an expression wrapped where it stands, `(let [vs--eval-v <it>\\n] (println (\\n<rend>\\n vs--eval-v)))`; a
   last (do …)'s children unrolled, its last child taking that place; a def's value, or nil, printed by a form added
   at the end; a malformed or tagged source left as it is."
  [text rend]
  (let [r (last-form text)
        n (.-length text)
        sl (fn [a z] (.slice text (min a n) (min z n)))]
    (cond
      (keyword? r) text
      (= :do (:kind r))
      (str (sl 0 (:start r)) (eval-source (sl (:body r) (dec (:end r))) rend) (sl (:end r) n))
      (= :wrap (:kind r))
      (str (sl 0 (:start r)) "(let [vs--eval-v " (sl (:start r) (:end r)) "\n] (println (\n" rend "\n vs--eval-v)))" (sl (:end r) n))
      :else
      (str text "\n(println (\n" rend "\n " (if (= :value (:kind r)) (:name r) "nil") "))\n"))))


;; ── THE DEFAULT CORE (docs/cohost-in-vs/PLAN.md K6) ─────────────────────────────────────────────────────────────────
;; A program's namespace refers cohost.core's public functions — stock clojure/core.clj, emitted as VS source
;; (vendor/cohost-core) — in place of VS's: compose.vs core-surface-text writes the refer into the ns form. These are
;; its readers: cohost.core's publics read from the emitted file, and a source's ns form found by byte offset.

(defn printed-forms
  "`text` as clojure.main's -e evaluates it: every top-level form where it stands, each one's value printed by prn when it is
   not nil (a def's is its var); a form that must stay at the top level (ns, require, defmacro …) is left as it is, and
   so is a text that does not read"
  ([text] (printed-forms text true))
  ([text every?]
   (loop [text (str text "\n") every? every? last? true out ""]
     (let [r (last-form text)]
       (if (or (keyword? r) (= 0 (:count r)))
         (str text out)
         (let [form (.slice text (:start r) (:end r))
               shown (fn [v] (str "(let [vs--v " v "\n] (when (some? vs--v) (binding [*print-namespace-maps* true] (prn vs--v))))"))
               form (if (not (or every? last?))
                      form
                      (case (:kind r)
                        :wrap (shown form)
                        :value (str form " " (shown (str "#'" (:name r))))
                        :do (printed-forms (.slice text (:body r) (dec (:end r))) false)
                        form))]
           (recur (.slice text 0 (:start r)) every? false (str form (.slice text (:end r) (.-length text)) out))))))))

(defn- spaces [k] (str/join (repeat k " ")))

(defn blank-noise
  "`src` with the bytes of every string (its quotes kept), every `;` comment and every character literal turned to
   spaces: the same length, so an index read in it is an index into `src`."
  [src]
  (let [n (.-length src)]
    (loop [i 0 start 0 out []]
      (if (>= i n)
        (str/join (conj out (.slice src start n)))
        (let [c (.charCodeAt src i)]
          (cond
            (= c 59) (let [j (line-end src i n)] (recur j j (conj out (.slice src start i) (spaces (- j i)))))
            (= c 34) (let [j (string-end src (inc i) n)
                           k (min (inc j) n)]
                       (recur k k (conj out (.slice src start i) "\"" (spaces (- k i (if (< j n) 2 1))) (if (< j n) "\"" ""))))
            (and (= c 92) (< (inc i) n)) (let [j (token-end src (+ i 2) n)]
                                           (recur j j (conj out (.slice src start i) (spaces (- j i)))))
            :else (recur (inc i) start out)))))))

(defn ns-form-span
  "[start end] of the first top-level `(ns …)` form of `src` (`end` the index after its closing bracket), or nil."
  [src]
  (let [b (blank-noise src)
        n (.-length b)]
    (loop [i 0]
      (let [s (ws-end b i n)
            [f j] (read-form b i n false)]
        (cond
          (nil? f) nil
          (and (coll-form? f "(") (seq (nth f 2)) (= "ns" (first (nth f 2)))) [s j]
          :else (recur j))))))

(defn- unmeta [f] (if (and (vector? f) (= :meta (nth f 0))) (unmeta (nth f 2)) f))

(defn- private-meta?
  "Does the def name `f` (as read with `keep`) carry ^:private or ^{:private true}."
  [f]
  (and (vector? f) (= :meta (nth f 0))
       (let [m (nth f 1)]
         (or (= m ":private")
             (and (coll-form? m "{") (some (fn [x] (= x ":private")) (nth m 2)))
             (private-meta? (nth f 2))))))

(defn- macro-fn?
  "Is `v` a macro's function as cohost's emitter writes one: (fn ([&form &env …] …)) or (fn [&form &env …] …), the
   defmacro its expansion left behind with the setMacro call dropped."
  [v]
  (and (coll-form? v "(") (seq (nth v 2))
       (contains? #{"fn" "fn*" "clojure.core/fn" "clojure.core/fn*"} (first (nth v 2)))
       (let [args (rest (nth v 2))
             args (if (and (token? (first args)) (name-token? (first args))) (rest args) args)
             a (unmeta (first args))
             form? (fn [p] (and (coll-form? p "[") (= "&form" (first (nth p 2)))))]
         (boolean (or (form? a) (and (coll-form? a "(") (form? (unmeta (first (nth a 2))))))))))

(defn core-publics
  "The public functions and vars of the emitted cohost.core source `src`, in order, once each: every top-level
   (def name v) — bare or as (do (def name v) …) — that is not private, not qualified, not the emitter's own helper (a `$`
   in the name: `is$clojure_lang_ISeq`, `dot$meta`; clojure.core has none) and whose value is not a macro's function
   (macro-fn?: VS keeps its own macros, which are the compiler's). A name's LAST def or defonce decides, as the var's
   last def leaves its meta: core.clj declares `(def ^:dynamic *loaded-libs* nil)` early and makes it
   `(defonce ^{:private true …} *loaded-libs* …)` later. MEASURED before (K6, usermanager on the cohost-in dev image,
   2026-12-08): the program's default-core refer named *loaded-libs*, private in cohost.core, and the analyzer's refer
   check threw `*loaded-libs* does not exist` at its ns form."
  [src]
  (let [rows (keep (fn [f]
                     (let [items (when (coll-form? f "(") (nth f 2))
                           h (first items)
                           d (cond (contains? #{"def" "defonce" "clojure.core/defonce"} h) items
                                   (and (= "do" h) (coll-form? (second items) "(") (= "def" (first (nth (second items) 2))))
                                   (nth (second items) 2))
                           nm (when d (unmeta (second d)))]
                       (when (and (token? nm) (name-token? nm) (not (str/includes? nm "/")) (not (str/includes? nm "$")))
                         [nm (= "def" (first d)) (or (private-meta? (second d)) (macro-fn? (nth d 2 nil)))])))
                   (read-forms (strip-noise src) true))
        hidden (reduce (fn [m [nm _ h?]] (assoc m nm h?)) {} rows)]
    (distinct-strings (keep (fn [[nm def? _]] (when (and def? (not (get hidden nm))) nm)) rows))))

(def ^:private def-heads
  #{"def" "defn" "defn-" "defmacro" "defmulti" "defonce" "deftype" "defrecord" "defprotocol" "definline" "defstruct"})

(defn own-names
  "The names `src` must keep for itself against a referred core: what its ns form's (:refer-clojure :exclude …) names,
   what its other :require / :use specs refer by name, and every name a top-level def form of it defines (`declare`'s
   too) — #{name …}. With (:refer-clojure :only [n …]), :only holds the names it takes from a core: {:only #{…}} beside."
  [src]
  (let [txt (strip-noise src)
        nsf (ns-form-of txt false)
        clauses (when nsf (rest (nth nsf 2)))
        kv (fn [items k] (loop [xs items] (cond (empty? xs) nil (= k (first xs)) (second xs) :else (recur (rest xs)))))
        names-of (fn [v] (if (coll-form? v "[") (filter name-token? (nth v 2)) []))
        rc (some (fn [c] (when (and (coll-form? c "(") (= ":refer-clojure" (first (nth c 2)))) (rest (nth c 2)))) clauses)
        refers (mapcat (fn [c]
                         (when (require-clause? c)
                           (mapcat (fn [s] (names-of (kv (rest s) ":refer"))) (mapcat libspecs (rest (nth c 2))))))
                       clauses)
        defs (mapcat (fn [f]
                       (let [items (when (coll-form? f "(") (nth f 2))]
                         (cond (contains? def-heads (first items)) (let [nm (unmeta (second items))] (when (and (token? nm) (name-token? nm)) [nm]))
                               (= "declare" (first items)) (filter name-token? (map unmeta (rest items)))
                               :else nil)))
                     (read-forms txt true))]
    {:own (set (concat (names-of (kv rc ":exclude")) refers defs))
     :only (when-let [o (kv rc ":only")] (set (names-of o)))}))

(defn ns-name-of
  "The name of the first top-level `(ns …)` form of `src`, or nil."
  [src]
  (when-let [f (ns-form-of (strip-noise src) true)]
    (let [nm (unmeta (second (nth f 2)))] (when (and (token? nm) (name-token? nm)) nm))))
