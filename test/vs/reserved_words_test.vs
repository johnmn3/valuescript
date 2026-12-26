(ns reserved-words-test
  "Defect sweep R2 (docs/reserved-words.md): a program may not DEFINE a name the language keeps for itself — a
   runtime internal or a special form. The analyzer refuses it at the def (`vs.analyzer/ns-add-def`, and a
   `defmacro` head) with `reserved name: <name> is a runtime internal (it implements <what>); choose another name`
   (or `… is a special form; …`). A refused source cannot be a test file, so the compile refusals themselves are rows
   of vs/test/host-exception/run (§8); this file pins the refusal text the analyzer computes, the names that stay
   free, that this file's own resembling names compile and run, and that THE TABLE (`vs.analyzer/
   reserved-runtime-name`) equals the set derived from its sources. The sources are read relative to the working
   directory: the suite runs from the repository root, and from vs/ too."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.file :as file]
            [vs.analyzer :as an]))

;; ── the names this file defines: each resembles a reserved one and is free ─────────────────────────────────────
(defn less-than? [a b] (< a b))
(defn my-less-than [a b] [:mine a b])
(defn values-equal? [a b] (= a b))
(def throw-error-count 3)
(defn lookup-values [m ks] (mapv (fn [k] (get m k)) ks))
(defn seq-rest-of [xs] (rest xs))
(defn strings-length [s] (count s))

(defn- msg [nm] (an/reserved-name-message "user" nm))
(defn- internal [nm what] (str "reserved name: " nm " is a runtime internal (it implements " what "); choose another name"))
(defn- special [nm] (str "reserved name: " nm " is a special form; choose another name"))

(deftest a-runtime-internal-is-refused-by-name
  (testing "the pre-pass's names, each with what it implements"
    (is (= (internal "less-than" "<") (msg "less-than")))
    (is (= (internal "values-equal" "=") (msg "values-equal")))
    (is (= (internal "values-not-equal" "not=") (msg "values-not-equal")))
    (is (= (internal "greater-or-equal" ">=") (msg "greater-or-equal")))
    (is (= (internal "number-zero?" "zero?") (msg "number-zero?")))
    (is (= (internal "throw-error" "throw") (msg "throw-error")))
    (is (= (internal "try-runtime" "try") (msg "try-runtime")))
    (is (= (internal "lookup-value" "a name read as a value") (msg "lookup-value")))
    (is (= (internal "seq-rest" "a rest parameter") (msg "seq-rest"))))
  (testing "an intern runtime leaf, an emitter intrinsic, the runtime's prefixes"
    (is (= (internal "string-length" "a runtime leaf of the intern table") (msg "string-length")))
    (is (= (internal "align-up" "an emitter intrinsic") (msg "align-up")))
    (is (= (internal "frame-count" "an emitter intrinsic") (msg "frame-count")))
    (is (= "reserved name: vs--bigint is a runtime internal (the vs-- and __vs prefixes are the runtime's); choose another name"
           (msg "vs--bigint")))
    (is (string? (msg "__vs-rt-floor"))))
  (testing "in any namespace but the language's own"
    (is (= (internal "less-than" "<") (an/reserved-name-message "user" "less-than")))
    (is (= (internal "string-length" "a runtime leaf of the intern table")
           (an/reserved-name-message "my.app.core" "string-length")))
    (is (= (internal "lookup-value" "a name read as a value") (an/reserved-name-message "my.app.core" "lookup-value")))
    (is (nil? (an/reserved-name-message "vs.core" "less-than")))
    (is (nil? (an/reserved-name-message "vs.jit-wasm" "align-up")))))

;; a link word the pre-pass writes by its bare name is free in an explicit namespace: the def there is ns/word, which
;; THE LINK's bare lookup never reaches (vs.analyzer/link-word-free-in-ns?). MEASURED before: selmer.filters'
;; (defn parse-number …) stopped usermanager's compile on the default core.
(deftest a-link-word-is-free-in-an-explicit-namespace
  (is (nil? (an/reserved-name-message "my.app.core" "less-than")))
  (is (nil? (an/reserved-name-message "selmer.filters" "parse-number")))
  (is (= (internal "parse-number" "a wide number literal") (an/reserved-name-message "user" "parse-number")))
  (is (= (internal "frame-create" "the slab frame constructor") (an/reserved-name-message "my.app" "frame-create"))))

;; Clojure's true special forms are no Vars, so a namespace may define their names — (defmacro if …), (def do 1) — and the
;; special form still wins at a call (88698bd4ea3, the macro lane's U5; the note in vs.analyzer/reserved-name-message). A
;; macro-like head stays refused unless the namespace excludes it, as Clojure refuses (def let 1).
(deftest a-special-form-is-refused
  (testing "a macro-like special form"
    (doseq [nm ["let" "fn" "loop" "ns" "letfn" "deftype" "defprotocol"]]
      (is (= (special nm) (msg nm)))))
  (testing "a true special form's name is free"
    (doseq [nm ["def" "if" "do" "let*" "fn*" "loop*" "recur" "quote" "throw" "try" "catch" "finally" "new" "set!" "var"
                "js*"]]
      (is (nil? (msg nm))))))

(deftest a-jdk-static-may-carry-a-special-forms-name
  (testing "a JDK class's namespace defines a static under the JDK's own name, reached qualified only"
    (is (nil? (an/reserved-name-message "java.util.regex.Pattern" "quote"))))
  (testing "a macro-like one is free there too, and refused outside a java. namespace"
    (is (nil? (an/reserved-name-message "java.util.regex.Pattern" "let")))
    (is (= (special "let") (an/reserved-name-message "my.app" "let"))))
  (testing "an intrinsic or a word the link reads by its tail stays refused there; a word the pre-pass writes bare is free
            in any explicit namespace (4d11bbc8a1b)"
    (is (= (internal "to-string" "an emitter intrinsic") (an/reserved-name-message "java.lang.Throwable" "to-string")))
    (is (= (internal "frame-create" "the slab frame constructor")
           (an/reserved-name-message "java.lang.Math" "frame-create")))
    (is (nil? (an/reserved-name-message "java.lang.Math" "less-than")))))

(deftest a-name-that-resembles-one-is-free
  (testing "near misses, public core names, macros, js-obj (whose program def the link lets win)"
    (is (every? nil? (map msg ["less-than?" "my-less-than" "values-equal?" "throw-error-count" "lookup-values"
                               "seq-rest-of" "strings-length" "less" "lessthan" "less-than-" "first" "str" "map"
                               "identity" "deref" "defmulti-create" "when" "defn" "defmacro" "js-obj"
                               "frame-slot-nope" "x" "vs-" "_vs" "-vs-test-pass"]))))
  (testing "this file's own resembling defs compiled, and run"
    (is (= true (less-than? 1 2)))
    (is (= [:mine 1 2] (my-less-than 1 2)))
    (is (= true (values-equal? {:a 1} {:a 1})))
    (is (= 3 throw-error-count))
    (is (= [1 nil] (lookup-values {:a 1} [:a :b])))
    (is (= [2 3] (vec (seq-rest-of [1 2 3]))))
    (is (= 3 (strings-length "abc")))))

(deftest the-operators-the-internals-implement-still-work
  (testing "in value position (the pre-pass names) and as an if test (inline)"
    (is (= [true false true true false true] [(< 1 2) (> 1 2) (<= 2 2) (>= 3 2) (= 1 2) (not= 1 2)]))
    (is (= [true true true] [(zero? 0) (pos? 1) (neg? -1)]))
    (is (= true (= {:a [1 2]} {:a [1 2]})))
    (is (= :lt (if (< 1 2) :lt :ge))))
  (testing "throw / try, a fn as a value, a rest parameter"
    (is (= "boom" (try (throw (ex-info "boom" {})) (catch :default e (ex-message e)))))
    (is (= [2 4] (mapv (fn [x] (* 2 x)) [1 2])))
    (is (= [2 3] (mapv inc [1 2])))
    (is (= [2 3] ((fn [a & xs] (vec xs)) 1 2 3)))))

;; ── THE TABLE against its sources ───────────────────────────────────────────────────────────────────────────────
;; Each source is read once (a second read and split of program-runtime.wat's 5.4 MB traps a linked program here).
(defn- source [p]
  (try (file/read-file (str "vs/" p))
       (catch Exception e (file/read-file p))))

;; the kernel ports themselves, comments cut (a pattern reads code, never a comment) — D10-39: the hand-WAT mirrors
;; boot.wat / program-runtime.wat this file read are deleted. MEASURED before (2026-11-03, main 14b7ed0ed9): from the
;; ports, the link's bare words 20 = the mirror's 20, the pre-pass callee names 41 = 41, the bare `prog:` exports 674 = 674
(defn- code-only [text] (str/join "\n" (map (fn [l] (let [i (str/index-of l ";")] (if i (subs l 0 i) l))) (str/split-lines text))))
(def boot-src (code-only (source "src/vs/kernel/wasm/boot.vs")))
(def runtime-src (code-only (source "src/vs/kernel/wasm/program_runtime.vs")))
(def core-lines (str/split-lines (source "src/vs/core.vs")))
(def intern-lines (str/split-lines (source "src/vs/intern.vs")))
(def roster-src (source "src/vs/core_vars.vs"))
(def analyzer-src (source "src/vs/analyzer.vs"))

(def hexdigits "0123456789abcdef")

(defn- le-bytes [lit]                   ;; an i64.const literal (0x… or decimal) -> its 8 bytes, little-endian
  (if (str/starts-with? lit "0x")
    (let [h (subs lit 2)
          h (str (apply str (repeat (- 16 (count h)) "0")) h)]
      (mapv (fn [k] (let [i (- 14 (* 2 k))]
                      (+ (* 16 (str/index-of hexdigits (subs h i (inc i))))
                         (str/index-of hexdigits (subs h (inc i) (+ i 2))))))
            (range 8)))
    (loop [v (parse-long lit) k 0 acc []]
      (if (= k 8) acc (recur (quot v 256) (inc k) (conj acc (mod v 256)))))))

(defn- literal-name [lo hi n]           ;; $mklit's / $lk_bytes16's (lo, hi, n) -> the n-byte name; nil for a
  (let [bs (take (parse-long n) (concat (le-bytes lo) (le-bytes hi)))]   ;; var-registry key (01 "msl"), no name
    (when (and (seq bs) (<= 32 (first bs))) (apply str (map char bs)))))

(defn- between [s from to]              ;; the text of s from the first `from` up to the next `to` after it
  (let [i (str/index-of s from)]
    (when i
      (let [r (subs s i)
            j (str/index-of (subs r (count from)) to)]
        (if j (subs r 0 (+ (count from) j)) r)))))

;; The scans are ONE regex pass per line (re-seq): program-runtime.wat is one 5.36 MB line now (0 newlines, MEASURED),
;; and the loops these replace copied the rest of the line at every marker — `(subs s (+ i (count marker)))`, then
;; `(subs r 0 …)` for the regex — O(markers × line) bytes in a program that frees only what an atom's write replaces:
;; `out of memory: no memory left in the slab, building a runtime block` in rt-text-subs2 under line-tokens (WALLED,
;; run trap, MEASURED). A marker is read as a literal (rx-literal); the token or the triple is the groups after it.
(defn- rx-literal [s]                   ;; s as a regex matching it literally
  (apply str (map (fn [c] (if (str/includes? "\\^$.|?*+()[]{}" (str c)) (str "\\" c) (str c))) s)))

(defn- after-re [marker tail] (re-pattern (str (rx-literal marker) tail)))

(defn- line-tokens [line re]            ;; every token after the marker on one line, up to a space, a quote or a ')'
  (mapv (fn [m] (nth m 1)) (re-seq re line)))

(defn- token-after [lines marker]       ;; every token after `marker` in the lines
  (let [re (after-re marker "([^ )\"]*)")]
    (vec (mapcat (fn [l] (line-tokens l re)) (filter (fn [l] (str/includes? l marker)) lines)))))

(defn- line-triples [line re]           ;; `marker A) (i64.const B) (i32.const N)` on one line -> [[A B N] …], also
  (mapv (fn [m] [(nth m 1) (nth m 2) (nth m 3)]) (re-seq re line)))   ;; $sv_cmpname's `A)) (local.set $hi (i64.const B)) (local.set $tn (i32.const N))`

(defn- triples [lines marker]           ;; the pattern cannot span a `;`, so it reads code, never a comment, as before
  (let [re (after-re marker "(\\w+)\\)+ \\((?:local\\.set \\$hi \\()?i64\\.const (\\w+)\\)+ \\((?:local\\.set \\$tn \\()?i32\\.const (\\d+)\\)")]
    (vec (mapcat (fn [l] (line-triples l re)) (filter (fn [l] (str/includes? l marker)) lines)))))

;; a literal in a port: `(wasm/i64-const "0x…")` or a bare number; three of them (lo, hi, n) after a marker
(def ^:private lit-re "(?:\\(wasm/i64-const \"([^\"]+)\"\\)|(0x[0-9a-fA-F]+|-?[0-9]+))")
(defn- src-triples [text marker-re]     ;; [[lo hi n] …] for every `<marker> lo hi n)` in the text
  (mapv (fn [m] [(or (nth m 1) (nth m 2)) (or (nth m 3) (nth m 4)) (nth m 5)])
        (re-seq (re-pattern (str marker-re lit-re "\\s+" lit-re "\\s+([0-9]+)\\)")) text)))

(defn- link-words []                    ;; boot.vs: THE LINK's named bare words ($lk_prepass_named, $lk_vocab_word)
  (->> [(between boot-src "(wasm/defn- lk_prepass_named " "(wasm/defn") (between boot-src "(wasm/defn- lk_vocab_word " "(wasm/defn")]
       (mapcat (fn [body] (src-triples body "\\(lk_bytes16 p l ")))
       (map (fn [[a b n]] (literal-name a b n)))))

(defn- prepass-names []                 ;; program_runtime.vs: the names the stage-4 pre-pass writes as a callee
  (->> (concat (src-triples runtime-src "\\(mkcallv\\s+\\(mklit\\s+")
               (src-triples runtime-src "\\(intern_leaf\\s+\\(mklit\\s+")
               (src-triples runtime-src "\\(mksym2\\s+0\\s+\\(mklit\\s+")
               ;; $sv_cmpname's rows: (wasm/set! lo …) (wasm/set! hi …) (wasm/set! tn n)
               (mapv (fn [m] [(or (nth m 1) (nth m 2)) (or (nth m 3) (nth m 4)) (nth m 5)])
                     (re-seq (re-pattern (str "\\(wasm/set! lo " lit-re "\\)\\s*\\(wasm/set! hi " lit-re
                                              "\\)\\s*\\(wasm/set! tn ([0-9]+)\\)")) runtime-src)))
       (map (fn [[a b n]] (literal-name a b n)))))

(defn- bare-prog-exports []             ;; program_runtime.vs: `prog:` rows with no namespace (an arity suffix cut)
  (->> (map (fn [m] (nth m 1)) (re-seq #":export \"prog:([^\"]+)\"" runtime-src))
       (map (fn [t] (let [i (str/last-index-of t "/")]
                      (if (and i (re-matches #"\d+" (subs t (inc i)))) (subs t 0 i) t))))
       (remove (fn [t] (str/includes? t "/")))))

(defn- prog-bodies []                   ;; core.vs: the `prog--<S>` bodies a program link reaches by bare S
  (->> core-lines
       (filter (fn [l] (str/starts-with? l "(defn prog--")))
       ;; a name ends at a space or at its line's end: `(defn prog--fold--4` has its docstring on the next line, and the
       ;; nil index stopped the whole file with a NullPointerException, as Clojure's subs does
       (map (fn [l] (let [t (subs l 12)] (subs t 0 (or (str/index-of t " ") (count t))))))
       (remove (fn [t] (str/includes? t "--")))))

(defn- intern-rows []                   ;; intern.vs: every `["name" 0xNN]` row -> [name id]
  (->> intern-lines
       (keep (fn [l] (let [i (str/index-of l "[\"") j (str/index-of l "]")]
                       (when (and i j (< i j))
                         (when-let [m (re-matches #"\[\"([^\"]+)\"\s+0x([0-9a-fA-F]+)\]" (subs l i (inc j)))]
                           [(nth m 1) (reduce (fn [v c] (+ (* 16 v) (str/index-of hexdigits (str c)))) 0
                                              (str/lower-case (nth m 2)))])))))))

(defn- leaf-id? [id] (or (<= 0x1f id 0x3f) (<= 0x65 id 0x7f)))

(defn- public-names []                  ;; the roster ∪ intern.vs's core band outside the runtime-leaf ids
  (let [roster (->> (str/split-lines (subs roster-src (str/index-of roster-src "(def core-var-table")))
                    (map (fn [l] (str/trim l)))
                    (filter (fn [l] (and (< 1 (count l)) (str/starts-with? l "\"") (str/ends-with? l "\""))))
                    (map (fn [l] (subs l 1 (dec (count l))))))]
    (set (concat roster (map first (filter (fn [[_ id]] (and (< id 0x100) (not (leaf-id? id)))) (intern-rows)))))))

(defn- prefixed? [nm] (or (str/starts-with? nm "vs--") (str/starts-with? nm "__vs")))

(defn- derived [words prepass prog bodies]   ;; every runtime internal the sources name, less the public names
  (let [pub (public-names)]
    (->> (concat words prepass prog bodies (map first (filter (fn [[_ id]] (leaf-id? id)) (intern-rows))))
         (remove nil?)
         (remove pub)
         distinct
         sort
         vec)))

(defn- table-rows []                    ;; analyzer.vs: THE TABLE's rows, [name implements] — a name is a literal,
  (->> (str/split-lines (between analyzer-src "(defn reserved-runtime-name " ":else nil))"))   ;; or `(str "a" "b")`
       (map (fn [l] (str/trim l)))
       (filter (fn [l] (str/starts-with? l "(= nm ")))
       (keep (fn [l] (if-let [m (re-find #"^\(= nm \"([^\"]+)\"\) \"([^\"]+)\"" l)]
                       [(nth m 1) (nth m 2)]
                       (when-let [m (re-find #"^\(= nm \(str \"([^\"]+)\" \"([^\"]+)\"\)\) \"([^\"]+)\"" l)]
                         [(str (nth m 1) (nth m 2)) (nth m 3)]))))
       vec))

(deftest the-table-is-its-sources
  (let [words (link-words) prepass (prepass-names) prog (bare-prog-exports) bodies (prog-bodies)
        d (derived words prepass prog bodies)
        rows (table-rows)
        table (vec (sort (map first rows)))
        unprefixed (vec (remove prefixed? d))]
    (testing "the scans read their sources (MEASURED at f6ff748f: 20 link words, 90 internals, 77 rows)"
      (is (= 20 (count (distinct words))))
      (is (some #{"less-than"} words))
      (is (some #{"try-runtime"} prepass))
      (is (some #{"vs--bigint"} prepass))
      (is (some #{"parse-number"} prog))
      (is (some #{"number-zero?"} bodies))
      (is (< 80 (count d)))
      (is (< 70 (count rows))))
    (testing "every derived name without the runtime's prefix is a row: what this prints is the missing row"
      (is (= [] (vec (remove (set table) unprefixed)))))
    (testing "every row is a derived name: what this prints is a stale row"
      (is (= [] (vec (remove (set unprefixed) table)))))
    (testing "no row twice"
      (is (= (count table) (count (distinct table)))))
    (testing "each derived name is refused, a row with what it implements"
      (is (= [] (vec (remove (fn [nm] (string? (msg nm))) d))))
      (is (= [] (vec (remove (fn [[nm what]] (= (internal nm what) (msg nm))) rows)))))))

(deftest every-form-the-analyzer-dispatches-on-is-a-special-form
  (let [dispatch (token-after (str/split-lines (between analyzer-src "(defn vs-dispatch-special " ":else nil)]"))
                              "(= name \"")
        clauses (token-after (str/split-lines (between analyzer-src "(defn vs-try-core " "(defn ")) "(= h \"")]
    (testing "the scans read the dispatch (MEASURED at f6ff748f: 24 heads, catch and finally; 23 since UP1 D3, 736b208:
              syntax-quote left the dispatch — the reader spells ` (clojure.core/syntax-quote …), analyzed ahead of it,
              and a bare syntax-quote is any name)"
      (is (= 23 (count dispatch)))
      (is (not (some #{"syntax-quote"} dispatch)))
      (is (= ["catch" "finally"] (vec clauses))))
    (is (= [] (vec (remove (fn [nm] (if (an/head-never-shadowed? nm) (nil? (msg nm)) (= (special nm) (msg nm))))
                           (concat dispatch clauses)))))))
