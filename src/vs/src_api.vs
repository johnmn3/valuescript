;; src_api.vs — the source registry and the structural read/write verbs behind `vs src` / `vs src!` (ns vs.src-api).
;;
;; The resurrection of the retired src_api.js (dd4001732^:src/vs/src_api.js) on the compiled path: the same verbs,
;; the same edit semantics, over vs.cst (the CST) and vs.vsfmt (the formatter), no host interop.
;;
;; ── THE REGISTRY (the design of record, src_api.js's header) ───────────────────────────────────────────────────────
;; Sources live in an atom holding {ns → {:source "…" :file "/abs/path" :version N :cst <root>}} — plus the derived
;; fields below. Every write goes through `swap!` on it, so watches fire (add-watch) and a reader never sees a torn
;; entry: an entry is replaced whole, and the CST an entry holds is never edited after it is stored (an edit parses
;; its own private copy of the def it changes). The key is the file's ns (its `(ns …)` form); a file with no ns form
;; is keyed by its absolute path, and a second file declaring an ns already taken is keyed `<ns>@<abs path>`.
;; Entry fields: :file :ns :version :source :cst (as designed; :source / :cst are filled on first use) · :index (the
;; derived rows below) · :sig [size mtime-ms content-hash] of the bytes the entry holds · :undo (the version numbers an
;; undo! can restore, oldest first) · :keep (versions' sources are kept: true once src! has written the file) ·
;; :cause :at (what made the current version, when) · :dirty :bhash (the buffer holds edits the file does not, and the
;; buffer's content hash) · :doc :eol (the buffer as an eve.text rope and its line ending; in memory only).
;;
;; THE BUFFER (2026-10-16: "edit the source directly as the rope structure, which should get save'd
;; immediately to the cache and save to the file when the agent or user manually saves"). An entry's source is a
;; buffer held as an eve.text rope; every write (src!, insert!, rename!, update-in, undo!) is a text-replace on it and
;; reaches the cache at once (a new version, its source kept as v<N>) — not the file. :sig stays the FILE's signature
;; [size mtime hash], so the buffer is dirty while its hash differs from the file's; a later process loads a dirty
;; entry from the cache whatever the file now holds (its unsaved edits are the truth until saved or reverted). save!
;; writes the buffer to the file — refused when the file changed on disk since it was read, unless forced — and
;; revert! makes the file's bytes a new version (the buffer's stays on the undo stack). Reads (src, list, refs,
;; overview) see the buffer. eval-text is what evaluating a def of the buffer means: its ns form, then the def.
;;
;; THE REGISTRY IS THE CACHE (2026-10-05): the atom is persisted, per file, under a cache directory
;; (`:cache` — the CLI's is ${XDG_CACHE_HOME:-~/.cache}/vs-src), and a later process loads an entry from it without
;; parsing when the file's size and mtime still match. A watch on the atom does the persisting, so the on-disk
;; registry stays live with every swap!. Layout: <cache>/files/<key>/entry (header + index, replaced atomically by
;; write-and-rename), …/log (one line per version), …/v<N> (version N's source, for files with :keep), …/lock (the
;; writers' lock: an exclusive create). <key> is the content-hash of the absolute path.
;;
;; THE INDEX — what the cross-file verbs and the def reads need, so they read rows instead of parsing (a parse costs
;; ~0.25 KB of slab per source byte and ~2.3 µs per byte here, MEASURED 2026-10-06; a compiled program frees nothing):
;;   R <required-ns> <aliases> <refer 0|1>      one per vector in the ns form holding :as or :refer
;;   F <head> <name> <def? 0|1> <start> <end> <line> <arity> <doc>
;;                                              one per top-level list whose head is a symbol and second form names
;;                                              something (the overview's rows; def? marks list-defs' def heads)
;;   T <label>                                  starts each top-level form: the def label of the names after it
;;   N <s|k> <text> <start> <line> <col> <call-start> <call-end>
;;                                              one per symbol / keyword; call-* are the enclosing list's bytes when
;;                                              the symbol is its first form
;; Fields are tab-separated, `\`, tab, newline and return escaped. Byte offsets are UTF-8 bytes (vs.cst's); line and
;; col are the JS twin's (_locOfByte: col in UTF-16 units).
;;
;; Every offset here is a BYTE offset (src-phase0-compiled-cst.md §1), read with the byte-exact legs: .-length .slice
;; .charCodeAt, -find (the runtime's byte search) and -last-byte — `count`, `subs` and str/index-of read characters in
;; this namespace, so they are kept off the sources. The arrays are the language's (vs.core/make-array, aget, aset,
;; alength, conj!). Thread-safety: no module-level mutable state; a registry is a value made by make-registry and
;; passed to every function.
(ns vs.src-api
  (:require [System :as System] [Thread :as Thread] [clojure.string :as str]
            [vs.cst :as cst]
            [vs.vsfmt :as fmt]
            [eve.text :as text]
            [java.io.File :as jf]))

;; ── text ──────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn -join [parts] (apply str parts))

(defn -find
  "the byte index of the first x in s at or after byte `from` (0), nil when there is none — the runtime's byte search"
  ([s x] (-find s x 0))
  ([s x from] (if (> (+ from (.-length x)) (.-length s)) nil (__vs-rt-str-find s x from))))

(defn -last-byte
  "the byte index of the last byte b in s, or -1"
  [s b]
  (loop [i (dec (.-length s))] (cond (< i 0) -1 (= b (.charCodeAt s i)) i :else (recur (dec i)))))

(def -lower-letters "abcdefghijklmnopqrstuvwxyz")

(defn -ascii-lower
  "s with its ASCII capitals lowered, every other byte kept (so a byte offset into it is one into s)"
  [s]
  (let [n (.-length s)
        out (vs.core/make-array 0)]
    (loop [i 0 run 0]
      (if (>= i n)
        (if (= run 0) s (do (vs.core/conj! out (.slice s run n)) (-join out)))
        (let [c (.charCodeAt s i)]
          (if (and (>= c 65) (<= c 90))
            (do (vs.core/conj! out (.slice s run i))
                (vs.core/conj! out (.slice -lower-letters (- c 65) (- c 64)))
                (recur (inc i) (inc i)))
            (recur (inc i) run)))))))

(defn -join-sep
  "the strings of a seqable joined with sep"
  [sep xs]
  (let [out (vs.core/make-array 0)]
    (loop [s (seq xs) first? true]
      (if s
        (do (if first? nil (vs.core/conj! out sep))
            (vs.core/conj! out (str (first s)))
            (recur (next s) false))
        (-join out)))))

(defn -js-truthy?
  "JavaScript truthiness of a CST value (the JS twin's `cstValue(n) || cstRaw(n)` reads it)"
  [v]
  (cond (nil? v) false
        (= v false) false
        (number? v) (if (NaN? v) false (not (== v 0)))
        (string? v) (> (.-length v) 0)
        :else true))

(defn -or-raw
  "the JS twin's `cstValue(n) || cstRaw(n)`"
  [n]
  (if (nil? n)
    nil
    (let [v (cst/cst-value n)] (if (-js-truthy? v) v (cst/cst-raw n)))))

(defn -esc
  "a field for an index row: backslash, tab, newline and return escaped"
  [s]
  (if (and (nil? (-find s "\\")) (nil? (-find s "\t"))
           (nil? (-find s "\n")) (nil? (-find s "\r")))
    s
    (let [out (vs.core/make-array 0) n (.-length s)]
      (loop [i 0 run 0]
        (if (>= i n)
          (do (vs.core/conj! out (.slice s run n)) (-join out))
          (let [c (.charCodeAt s i)
                rep (cond (= c 92) "\\\\" (= c 9) "\\t" (= c 10) "\\n" (= c 13) "\\r" :else nil)]
            (if (nil? rep)
              (recur (inc i) run)
              (do (vs.core/conj! out (.slice s run i))
                  (vs.core/conj! out rep)
                  (recur (inc i) (inc i))))))))))

(defn -unesc
  "-esc undone"
  [s]
  (if (nil? (-find s "\\"))
    s
    (let [out (vs.core/make-array 0) n (.-length s)]
      (loop [i 0 run 0]
        (if (>= i n)
          (do (vs.core/conj! out (.slice s run n)) (-join out))
          (if (= (.charCodeAt s i) 92)
            (let [e (if (< (inc i) n) (.charCodeAt s (inc i)) 92)]
              (vs.core/conj! out (.slice s run i))
              (vs.core/conj! out (cond (= e 116) "\t" (= e 110) "\n" (= e 114) "\r" :else "\\"))
              (recur (+ i 2) (+ i 2)))
            (recur (inc i) run)))))))

(defn -fields
  "the tab-separated fields of a line, an array of strings"
  [line]
  (let [out (vs.core/make-array 0) n (.-length line)]
    (loop [i 0]
      (let [j (-find line "\t" i)]
        (if (nil? j)
          (do (vs.core/conj! out (.slice line i n)) out)
          (do (vs.core/conj! out (.slice line i j)) (recur (inc j))))))))

(defn -field [fs i] (if (< i (vs.core/alength fs)) (vs.core/aget fs i) ""))

(defn -int
  "the decimal integer a string spells (an optional leading -), nil for anything else"
  [s]
  (let [n (if (string? s) (.-length s) 0)]
    (if (= n 0)
      nil
      (let [neg (= (.charCodeAt s 0) 45)]
        (if (and neg (= n 1))
          nil
          (loop [i (if neg 1 0) v 0]
            (if (>= i n)
              (if neg (- 0 v) v)
              (let [c (.charCodeAt s i)]
                (if (and (>= c 48) (<= c 57))
                  (recur (inc i) (+ (* v 10) (- c 48)))
                  nil)))))))))

(defn -int-list
  "the integers of a space-separated string, a vector"
  [s]
  (let [n (.-length s)]
    (loop [i 0 out []]
      (if (>= i n)
        out
        (let [j (or (-find s " " i) n)
              v (-int (.slice s i j))]
          (recur (inc j) (if (nil? v) out (conj out v))))))))

(def -hex-digits "0123456789abcdef")

(defn -hex8
  "an int32 as 8 lowercase hex digits (its unsigned value)"
  [x]
  (let [u (if (< x 0) (+ x 4294967296) x)
        out (vs.core/make-array 8)]
    (loop [i 7 v u]
      (if (< i 0)
        (-join out)
        (let [d (rem v 16)]
          (vs.core/aset out i (.slice -hex-digits d (inc d)))
          (recur (dec i) (quot v 16)))))))

(defn content-hash
  "a 64-bit content hash of a byte string, 16 hex digits — two 32-bit polynomial hashes (31 and 131), the bytes read
   with .charCodeAt; for change detection, not security"
  [s]
  (let [n (.-length s)]
    (loop [i 0 a 0 b 0]
      (if (< i n)
        (let [c (.charCodeAt s i)]
          (recur (inc i) (bit-and (+ (* a 31) c) 0xffffffff) (bit-and (+ (* b 131) c 7) 0xffffffff)))
        (str (-hex8 a) (-hex8 b))))))

(defn -u16-units
  "the UTF-16 length of the character whose UTF-8 lead byte is b (0 for a continuation byte)"
  [b]
  (cond (< b 128) 1 (< b 192) 0 (< b 240) 1 :else 2))

(defn -u16-len
  "a string's UTF-16 length (what the JS twin's .length measured)"
  [s]
  (let [n (.-length s)]
    (loop [i 0 k 0] (if (< i n) (recur (inc i) (+ k (-u16-units (.charCodeAt s i)))) k))))

(defn -u16-prefix
  "the longest prefix of s whose UTF-16 length is at most `units` (a character is never cut)"
  [s units]
  (let [n (.-length s)]
    (loop [i 0 k 0]
      (if (>= i n)
        s
        (let [w (-u16-units (.charCodeAt s i))]
          (if (> (+ k w) units)
            (.slice s 0 i)
            (recur (inc i) (+ k w))))))))

(defn -trim-end-newlines
  "s without its trailing run of newlines"
  [s]
  (loop [e (.-length s)]
    (if (and (> e 0) (= (.charCodeAt s (dec e)) 10)) (recur (dec e)) (.slice s 0 e))))

(defn -ws-byte?
  "a whitespace byte the reader merges into one ws node (vs.cst trivia-chars: space tab return newline comma)"
  [b]
  (or (= b 32) (= b 9) (= b 13) (= b 10) (= b 44)))

(defn -trim-end-ws [s]
  (loop [e (.-length s)]
    (if (and (> e 0) (-ws-byte? (.charCodeAt s (dec e)))) (recur (dec e)) (.slice s 0 e))))

;; ── paths ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn -path-segs [p]
  (let [out (vs.core/make-array 0) n (.-length p)]
    (loop [i 0]
      (if (>= i n)
        out
        (let [j (or (-find p "/" i) n)
              s (.slice p i j)]
          (cond (or (= s "") (= s ".")) nil
                (= s "..") (if (> (vs.core/alength out) 0) (vs.core/pop! out) nil)
                :else (vs.core/conj! out s))
          (recur (inc j)))))))

(defn norm-path
  "an absolute path with . and .. resolved and runs of / collapsed"
  [p]
  (str "/" (-join-sep "/" (-path-segs p))))

(defn abs-path
  "path p resolved against the directory cwd"
  [cwd p]
  (if (= (.indexOf p "/") 0) (norm-path p) (norm-path (str cwd "/" p))))

(defn rel-path
  "Node's path.relative(from, to) over absolute paths"
  [from to]
  (let [a (-path-segs from) b (-path-segs to)
        na (vs.core/alength a) nb (vs.core/alength b)
        k (loop [i 0] (if (and (< i na) (< i nb) (= (vs.core/aget a i) (vs.core/aget b i))) (recur (inc i)) i))
        out (vs.core/make-array 0)]
    (loop [i k] (if (< i na) (do (vs.core/conj! out "..") (recur (inc i))) nil))
    (loop [i k] (if (< i nb) (do (vs.core/conj! out (vs.core/aget b i)) (recur (inc i))) nil))
    (-join-sep "/" out)))

(defn -dirname [p]
  (let [i (-last-byte p 47)] (cond (< i 0) "." (= i 0) "/" :else (.slice p 0 i))))

(defn -basename [p]
  (let [i (-last-byte p 47)] (if (< i 0) p (.slice p (inc i)))))

(defn extname
  "Node's path.extname: the last .suffix of the basename ('' when none, or a leading dot only)"
  [p]
  (let [b (-basename p) i (-last-byte b 46)] (if (<= i 0) "" (.slice b i))))

(def clojure-extensions [".vs" ".cljc" ".clj" ".cljs" ".edn"])

(defn clojure-file?
  "does the path name a Clojure-family file — the files vs.cst's grammar reads (src_cmd.js CLJ_EXTS)"
  [p]
  (let [e (-ascii-lower (extname p))]
    (some (fn [x] (= x e)) clojure-extensions)))

(def script-extensions
  "the JavaScript and TypeScript extensions the retired tools routed to their JS-era language adapters (src/vs/lang/,
   retired): vs.cst's grammar does not read them, so the CLI refuses them and the watcher only announces them"
  [".js" ".mjs" ".cjs" ".jsx" ".ts" ".mts" ".cts" ".tsx"])

(defn script-file? [p]
  (let [e (-ascii-lower (extname p))]
    (some (fn [x] (= x e)) script-extensions)))

;; ── the file system (java.io.File's host layer: one WASI call each, errno as a number) ─────────────────────────────

(defn -now [] (System/currentTimeMillis))

(defn stat
  "{:type 3 directory / 4 regular file :size bytes :mtime ms} of the path, nil when it cannot be stat'ed"
  [p]
  (let [r (jf/-hstat p)] (if (number? r) nil r)))

(defn file? [p] (let [s (stat p)] (if (nil? s) false (= 4 (:type s)))))
(defn dir? [p] (let [s (stat p)] (if (nil? s) false (= 3 (:type s)))))

(defn read-file
  "the bytes of the file at p, as a string; throws when it cannot be read"
  [p]
  (let [r (jf/-hread p)]
    (if (number? r)
      (throw (ex-info (str "cannot read " p ": " (jf/-reason r)) {:vs.src/path p :vs.src/errno r}))
      r)))

(defn -write-mode! [p s mode]
  (let [e (jf/-hwrite p s mode)]
    (if (= e 0)
      nil
      (throw (ex-info (str "cannot write " p ": " (jf/-reason e)) {:vs.src/path p :vs.src/errno e})))))

(defn write-file! [p s] (-write-mode! p s 0))
(defn append-file! [p s] (-write-mode! p s 1))

(defn -rename! [a b]
  (let [e (jf/-hrename a b)]
    (if (= e 0) nil (throw (ex-info (str "cannot rename " a ": " (jf/-reason e)) {:vs.src/path a})))))

(defn delete-file! [p] (jf/-hunlink p) nil)

(defn -atomic-write!
  "writes the file at p whole: a sibling written first, then renamed over it, so a reader sees the old file or the new"
  [p s]
  (let [t (str p ".tmp")]
    (write-file! t s)
    (-rename! t p)))

(defn mkdirs!
  "creates the directory p and its missing parents"
  [p]
  (if (dir? p)
    nil
    (let [parent (-dirname p)]
      (if (or (= parent p) (= parent "/") (= parent ".")) nil (mkdirs! parent))
      (let [e (jf/-hmkdir p)]
        (if (or (= e 0) (= e 20))
          nil
          (throw (ex-info (str "cannot create " p ": " (jf/-reason e)) {:vs.src/path p})))))))

(defn list-dir
  "the names in the directory p, sorted; nil when it cannot be listed"
  [p]
  (let [r (jf/-hlist p)] (if (number? r) nil (vec (sort r)))))

(defn -lock!
  "takes the lock file at p (an exclusive create); waits while another process holds it, breaks a lock left for 30 s"
  [p]
  (loop [waited 0]
    (let [e (jf/-hwrite p (str (-now)) 2)]
      (cond
        (= e 0) p
        (= e 20) (let [st (stat p)]
                   (if (and (not (nil? st)) (> (- (-now) (:mtime st)) 30000))
                     (do (delete-file! p) (recur waited))
                     (if (> waited 10000)
                       (throw (ex-info (str "the registry entry is locked by another process: " p) {:vs.src/path p}))
                       (do (Thread/sleep 5) (recur (+ waited 5))))))
        :else (throw (ex-info (str "cannot lock " p ": " (jf/-reason e)) {:vs.src/path p}))))))

;; ── the walk (the cross-file verbs' file set) ─────────────────────────────────────────────────────────────────────

(defn -walk-into! [p out]
  (let [s (stat p)]
    (cond
      (nil? s) nil
      (= 4 (:type s)) (if (clojure-file? p) (vs.core/conj! out p) nil)
      (= 3 (:type s))
      (doseq [nm (or (list-dir p) [])]
        ;; dotfiles and node_modules skipped, as src_cmd.js's _collectFiles skipped them
        (if (or (= (.indexOf nm ".") 0) (= nm "node_modules"))
          nil
          (-walk-into! (if (= p "/") (str "/" nm) (str p "/" nm)) out)))
      :else nil)))

(defn walk-files
  "the Clojure-family files under the absolute paths (files or directories, walked recursively, dotfiles and
   node_modules skipped), each once, in path order"
  [paths]
  (let [out (vs.core/make-array 0)]
    (doseq [p paths] (-walk-into! p out))
    (vec (distinct (vec out)))))

;; ── the index ─────────────────────────────────────────────────────────────────────────────────────────────────────

;; The line/col cursor: [byte line col] over a source, moved forward only (_locOfByte's count: a newline starts a
;; line, every other character advances col by its UTF-16 length).
(defn -pos-new []
  (let [a (vs.core/make-array 3)] (vs.core/aset a 0 0) (vs.core/aset a 1 1) (vs.core/aset a 2 1) a))

(defn -pos-advance! [pos src target]
  (let [n (.-length src) t (if (> target n) n target)]
    (loop [i (vs.core/aget pos 0) line (vs.core/aget pos 1) col (vs.core/aget pos 2)]
      (if (< i t)
        (let [b (.charCodeAt src i)]
          (if (= b 10)
            (recur (inc i) (inc line) 1)
            (recur (inc i) line (+ col (-u16-units b)))))
        (do (vs.core/aset pos 0 i) (vs.core/aset pos 1 line) (vs.core/aset pos 2 col) pos)))))

(defn line-col
  "[line col] of byte offset `off` in src (_locOfByte)"
  [src off]
  (let [pos (-pos-advance! (-pos-new) src off)] [(vs.core/aget pos 1) (vs.core/aget pos 2)]))

(def -fn-heads ["defn" "defn-" "defmacro"])

(defn -strip-quotes
  "the JS twin's .replace(/^\"|\"$/g, '')"
  [s]
  (let [s (if (= (.indexOf s "\"") 0) (.slice s 1) s)
        n (.-length s)]
    (if (and (> n 0) (= (.charCodeAt s (dec n)) 34)) (.slice s 0 (dec n)) s)))

(defn -arity-doc
  "[arity doc] of a fn def's forms (overviewOfEntries): arity \"~\" (none), \"N\" (a vector), or \"a b c\" (one per
   arity list); doc the first string before it, quotes stripped, or nil"
  [forms]
  (let [n (vs.core/alength forms)]
    (loop [i 2 doc nil]
      (if (>= i n)
        ["~" doc]
        (let [f (vs.core/aget forms i)
              ft (cst/cst-type f)
              doc (if (and (= ft "string") (nil? doc))
                    (let [v (-or-raw f)] (-strip-quotes (if (nil? v) "" (str v))))
                    doc)]
          (cond
            (= ft "vector") [(str (cst/form-count f)) doc]
            (= ft "list")
            [(-join-sep " " (keep (fn [j]
                                    (let [fj (vs.core/aget forms j)]
                                      (if (= (cst/cst-type fj) "list")
                                        (let [inner (cst/collect-form-children fj)]
                                          (if (and (> (vs.core/alength inner) 0) (= (cst/cst-type (vs.core/aget inner 0)) "vector"))
                                            (cst/form-count (vs.core/aget inner 0))
                                            nil))
                                        nil)))
                                  (range i n)))
             doc]
            :else (recur (inc i) doc)))))))

(defn -top-row!
  "the F row of a top-level form (when its head is a symbol and its second form names something) into out; answers
   the form's def label (_containingDef) or nil"
  [out child line]
  (if (and (= (cst/cst-type child) "list") (cst/cst-has-children child))
    (let [forms (cst/collect-form-children child)]
      (if (and (>= (vs.core/alength forms) 2) (= (cst/cst-type (vs.core/aget forms 0)) "symbol"))
        (let [head (-or-raw (vs.core/aget forms 0))
              label (-or-raw (cst/unwrap-meta (vs.core/aget forms 1)))]
          (if (and (string? head) (string? label))
            (let [ad (if (some (fn [h] (= h head)) -fn-heads) (-arity-doc forms) ["~" nil])]
              (vs.core/conj! out "F\t") (vs.core/conj! out (-esc head)) (vs.core/conj! out "\t") (vs.core/conj! out (-esc label))
              (vs.core/conj! out (if (cst/is-def-head head) "\t1\t" "\t0\t"))
              (vs.core/conj! out (str (cst/cst-start-byte child))) (vs.core/conj! out "\t")
              (vs.core/conj! out (str (cst/cst-end-byte child))) (vs.core/conj! out "\t")
              (vs.core/conj! out (str line)) (vs.core/conj! out "\t")
              (vs.core/conj! out (nth ad 0)) (vs.core/conj! out "\t")
              (vs.core/conj! out (let [d (nth ad 1)] (if (nil? d) "~" (-esc d))))
              (vs.core/conj! out "\n"))
            nil)
          label)
        nil))
    nil))

(defn -walk-names!
  "the N rows of a subtree, in document order; cs / ce: the enclosing call form's bytes when node is its head"
  [node cs ce out pos src]
  (let [t (cst/cst-type node)]
    (if (or (= t "symbol") (= t "keyword"))
      (let [sb (cst/cst-start-byte node)]
        (-pos-advance! pos src sb)
        (vs.core/conj! out (if (= t "symbol") "N\ts\t" "N\tk\t"))
        (vs.core/conj! out (-esc (str (-or-raw node)))) (vs.core/conj! out "\t")
        (vs.core/conj! out (str sb)) (vs.core/conj! out "\t")
        (vs.core/conj! out (str (vs.core/aget pos 1))) (vs.core/conj! out "\t")
        (vs.core/conj! out (str (vs.core/aget pos 2)))
        (if (nil? cs)
          (vs.core/conj! out "\t\t\n")
          (do (vs.core/conj! out "\t") (vs.core/conj! out (str cs)) (vs.core/conj! out "\t") (vs.core/conj! out (str ce)) (vs.core/conj! out "\n"))))
      (let [ch (cst/cst-children node)]
        (if (nil? ch)
          nil
          (let [n (cst/children-count ch)
                ;; a list's and an anonymous fn's first form is in call position (refs/callers)
                call? (or (= t "list") (= t "anon-fn"))
                head (if call?
                       (loop [i 0]
                         (if (< i n) (if (cst/is-form-node (cst/children-at ch i)) i (recur (inc i))) -1))
                       -1)
                ncs (if call? (cst/cst-start-byte node) nil)
                nce (if call? (cst/cst-end-byte node) nil)]
            (loop [i 0]
              (if (< i n)
                (do (if (= i head)
                      (-walk-names! (cst/children-at ch i) ncs nce out pos src)
                      (-walk-names! (cst/children-at ch i) nil nil out pos src))
                    (recur (inc i)))
                nil))))))))

(defn ns-form
  "the first top-level list whose head is `ns`, or nil"
  [root]
  (let [n (cst/cst-child-count root)]
    (loop [i 0]
      (if (< i n)
        (let [c (cst/cst-child-at root i)]
          (if (and (cst/is-form-node c) (= (cst/cst-type c) "list"))
            (let [forms (cst/collect-form-children c)]
              (if (and (> (vs.core/alength forms) 0) (= (-or-raw (vs.core/aget forms 0)) "ns"))
                c
                (recur (inc i))))
            (recur (inc i))))
        nil))))

(defn ns-name-of
  "the name the file's ns form declares, or nil"
  [root]
  (let [nf (ns-form root)]
    (if (nil? nf)
      nil
      (let [forms (cst/collect-form-children nf)]
        (if (> (vs.core/alength forms) 1)
          (let [nm (-or-raw (cst/unwrap-meta (vs.core/aget forms 1)))] (if (string? nm) nm nil))
          nil)))))

(defn -require-rows!
  "the R rows of the vectors inside an ns form (_collectAliases: a vector's first form, its :as aliases, :refer)"
  [node out]
  (if (and (= (cst/cst-type node) "vector") (cst/cst-has-children node))
    (let [vf (cst/collect-form-children node) n (vs.core/alength vf)]
      (if (> n 0)
        (let [req (-or-raw (vs.core/aget vf 0))
              aliases (vs.core/make-array 0)
              refer (loop [i 1 refer false]
                      (if (< i n)
                        (let [kw (-or-raw (vs.core/aget vf i))]
                          (if (and (or (= kw ":as") (= kw "as")) (< (inc i) n))
                            (vs.core/conj! aliases (str (-or-raw (vs.core/aget vf (inc i)))))
                            nil)
                          (recur (inc i) (or refer (= kw ":refer") (= kw "refer"))))
                        refer))]
          (if (and (string? req) (or (> (vs.core/alength aliases) 0) refer))
            (do (vs.core/conj! out "R\t") (vs.core/conj! out (-esc req)) (vs.core/conj! out "\t")
                (vs.core/conj! out (-esc (-join-sep " " aliases))) (vs.core/conj! out (if refer "\t1\n" "\t0\n")))
            nil))
        nil))
    nil)
  (let [ch (cst/cst-children node)]
    (if (nil? ch)
      nil
      (let [n (cst/children-count ch)]
        (loop [i 0] (if (< i n) (do (-require-rows! (cst/children-at ch i) out) (recur (inc i))) nil))))))

(defn build-index
  "the index rows of a parsed source (the header's R F T N rows), one string"
  [src root]
  (let [out (vs.core/make-array 0)
        pos (-pos-new)
        n (cst/cst-child-count root)
        nf (ns-form root)]
    (if (nil? nf) nil (-require-rows! nf out))
    (loop [i 0]
      (if (< i n)
        (let [child (cst/cst-child-at root i)]
          (if (cst/is-form-node child)
            (do (-pos-advance! pos src (cst/cst-start-byte child))
                (let [label (-top-row! out child (vs.core/aget pos 1))]
                  (vs.core/conj! out "T\t")
                  (vs.core/conj! out (if (nil? label) "" (-esc (str label))))
                  (vs.core/conj! out "\n"))
                (-walk-names! child nil nil out pos src))
            nil)
          (recur (inc i)))
        (-join out)))))

(defn -line-end
  "the index of the newline ending the line at byte i (the length when it is the last)"
  [s i]
  (let [j (-find s "\n" i)] (if (nil? j) (.-length s) j)))

(defn -line-start
  "the index of the first byte of the line holding byte p"
  [s p]
  (loop [i p] (if (and (> i 0) (not (= (.charCodeAt s (dec i)) 10))) (recur (dec i)) i)))

(defn each-row
  "calls (f fields) for every row of an index whose tag is one of `tags` (a string of one or two tag letters), in
   order; a row of another tag costs no allocation"
  [index tags f]
  (let [n (.-length index)
        t0 (.charCodeAt tags 0)
        t1 (if (> (.-length tags) 1) (.charCodeAt tags 1) -1)]
    (loop [i 0]
      (if (< i n)
        (let [j (-line-end index i)
              c (.charCodeAt index i)]
          (if (and (< i j) (or (= c t0) (= c t1)))
            (f (-fields (.slice index (+ i 2) j)))
            nil)
          (recur (inc j)))
        nil))))

;; ── the registry ──────────────────────────────────────────────────────────────────────────────────────────────────

(def default-budget
  "source bytes one process parses before a cross-file verb hands the rest to its launcher (the CLI's index batches):
   indexing a file costs ~0.5-0.8 KB of slab per source byte (MEASURED 2026-10-06: cst.vs 63 KB -> 80 MB peak, core.vs
   456 KB -> 263 MB, program_runtime.vs 1.1 MB -> 562 MB), against the 2 GiB a compiled program never frees"
  1500000)

(declare -sync-disk!)

(defn make-registry
  "a registry: {:atom (atom {}) …}. opts — :cache the cache directory (nil: memory only), :cwd the directory relative
   paths resolve against (default /), :budget source bytes to parse in this process (default-budget)"
  ([] (make-registry {}))
  ([opts]
   (let [st (atom {})
         reg {:atom st
              :cache (:cache opts)
              :cwd (or (:cwd opts) "/")
              :budget (or (:budget opts) default-budget)
              :files (atom {})       ;; abs path -> key
              :disk (atom {})        ;; abs path -> what the cache holds for it (-disk-record), as this process knows it
              :dirty (atom #{})      ;; the keys the API's next swap! changes (the watch then looks at them alone)
              :parsed (atom 0)       ;; source bytes parsed in this process
              :written (atom {})     ;; abs path -> content hash of this process's last write (watcher: recordWriteHash)
              :paused (atom false)}] ;; true while this process writes a file (watcher: pauseWatcher)
     (add-watch st :vs.src-api/disk (fn [_ _ old new] (-sync-disk! reg old new)))
     reg)))

(defn registry-atom [reg] (:atom reg))
(defn entry [reg key] (get @(:atom reg) key))
(defn entries [reg] @(:atom reg))

(defn key-of-file
  "the registry key of the absolute path, or nil"
  [reg abs]
  (get @(:files reg) abs))

(defn -entry-dir [reg abs]
  (if (nil? (:cache reg)) nil (str (:cache reg) "/files/" (content-hash abs))))

(defn -entry-text
  "an entry as its on-disk text: the header lines, then I and the index rows when it has them"
  [e]
  (let [out (vs.core/make-array 0)
        sig (:sig e)]
    (vs.core/conj! out "vs-src-entry 2\npath\t") (vs.core/conj! out (-esc (:file e)))
    (vs.core/conj! out "\nns\t") (vs.core/conj! out (-esc (or (:ns e) "")))
    (vs.core/conj! out "\nversion\t") (vs.core/conj! out (str (:version e)))
    (vs.core/conj! out "\nsig\t") (vs.core/conj! out (str (nth sig 0))) (vs.core/conj! out "\t") (vs.core/conj! out (str (nth sig 1)))
    (vs.core/conj! out "\t") (vs.core/conj! out (nth sig 2))
    (vs.core/conj! out "\nundo\t") (vs.core/conj! out (-join-sep " " (:undo e)))
    (vs.core/conj! out "\nkeep\t") (vs.core/conj! out (if (:keep e) "1" "0"))
    (vs.core/conj! out "\ncause\t") (vs.core/conj! out (-esc (or (:cause e) "")))
    (vs.core/conj! out "\nat\t") (vs.core/conj! out (str (or (:at e) 0)))
    (vs.core/conj! out "\ndirty\t") (vs.core/conj! out (if (:dirty e) "1" "0"))
    (vs.core/conj! out "\nbhash\t") (vs.core/conj! out (or (:bhash e) ""))
    (vs.core/conj! out "\n")
    (if (nil? (:index e)) nil (do (vs.core/conj! out "I\n") (vs.core/conj! out (:index e))))
    (-join out)))

(defn -parse-entry
  "an entry from its on-disk text, or nil when the text is not one"
  [text]
  (if (not (= (.indexOf text "vs-src-entry 2\n") 0))
    nil
    (let [n (.-length text)]
      (loop [i 15 e {}]
        (if (>= i n)
          e
          (let [j (or (-find text "\n" i) n)
                line (.slice text i j)]
            (if (= line "I")
              (assoc e :index (.slice text (if (< j n) (inc j) n)))
              (let [f (-fields line) k (vs.core/aget f 0)]
                (recur (inc j)
                       (case k
                         "path" (assoc e :file (-unesc (-field f 1)))
                         "ns" (assoc e :ns (let [s (-unesc (-field f 1))] (if (= s "") nil s)))
                         "version" (assoc e :version (or (-int (-field f 1)) 0))
                         "sig" (assoc e :sig [(-int (-field f 1)) (-int (-field f 2)) (-field f 3)])
                         "undo" (assoc e :undo (-int-list (-field f 1)))
                         "keep" (assoc e :keep (= (-field f 1) "1"))
                         "cause" (assoc e :cause (-unesc (-field f 1)))
                         "at" (assoc e :at (or (-int (-field f 1)) 0))
                         "dirty" (assoc e :dirty (= (-field f 1) "1"))
                         "bhash" (assoc e :bhash (let [h (-field f 1)] (if (= h "") nil h)))
                         e))))))))))

(defn -read-cached
  "the cached entry of the absolute path, or nil"
  [reg abs]
  (let [d (-entry-dir reg abs)]
    (if (nil? d)
      nil
      (let [t (jf/-hread (str d "/entry"))]
        (if (number? t)
          nil
          (let [e (-parse-entry t)] (if (and (not (nil? e)) (= (:file e) abs)) e nil)))))))

(defn -def-table
  "the def heads' rows of an index as a log field: name, start, end per def (unit/record separators)"
  [index]
  (let [out (vs.core/make-array 0)]
    (each-row index "F"
              (fn [f]
                (if (= (-field f 2) "1")
                  (do (vs.core/conj! out (-field f 1)) (vs.core/conj! out "\u001f") (vs.core/conj! out (-field f 3))
                      (vs.core/conj! out "\u001f") (vs.core/conj! out (-field f 4)) (vs.core/conj! out "\u001e"))
                  nil)))
    (-join out)))

(defn -version-path [dir v] (str dir "/v" v))

(defn -disk-record
  "the fields of an entry the cache stores (what -sync-disk! compares)"
  [e]
  {:version (:version e) :sig (:sig e) :undo (:undo e) :keep (:keep e) :ns (:ns e) :index? (not (nil? (:index e)))
   :dirty (:dirty e) :bhash (:bhash e)})

(defn -log-line [e]
  (str (:version e) "\t" (or (:at e) 0) "\t" (-esc (or (:cause e) "")) "\t"
       (if (and (:keep e) (not (nil? (:source e)))) "1" "0") "\t"
       (if (nil? (:index e)) "" (-def-table (:index e))) "\n"))

(defn -persist!
  "writes entry e to the cache: for a new version (on-disk record d older, or none) its log line and — :keep — its
   source, and the previous version's when the cache lacks it (o: the in-memory entry e replaced); then the entry"
  [reg d o e]
  (let [dir (-entry-dir reg (:file e))]
    (mkdirs! dir)
    (if (or (nil? d) (> (:version e) (:version d)))
      (do
        (if (and (:keep e) (not (nil? o)) (not (nil? (:source o))) (< (:version o) (:version e))
                 (not (file? (-version-path dir (:version o)))))
          (write-file! (-version-path dir (:version o)) (:source o))
          nil)
        (if (and (:keep e) (not (nil? (:source e))))
          (write-file! (-version-path dir (:version e)) (:source e))
          nil)
        (append-file! (str dir "/log") (-log-line e)))
      nil)
    (-atomic-write! (str dir "/entry") (-entry-text e))))

(defn -sync-key! [reg old new k]
  (let [o (get old k)
        e (get new k)]
    (if (and (not (nil? e)) (not (identical? o e)) (not (nil? (:file e))) (not (nil? (:sig e))))
      (let [d (get @(:disk reg) (:file e))
            r (-disk-record e)]
        (if (= d r)
          nil
          (do (-persist! reg d (if (and (not (nil? o)) (= (:file o) (:file e))) o nil) e)
              (swap! (:disk reg) assoc (:file e) r))))
      nil)))

(defn -sync-disk!
  "the registry atom's watch — the registry is the cache: every file entry a swap! changed in a field the cache stores
   is written to it. The API names the keys it changes (:dirty); a swap! from elsewhere is diffed whole"
  [reg old new]
  (if (nil? (:cache reg))
    (reset! (:dirty reg) #{})
    (let [ks @(:dirty reg)]
      (reset! (:dirty reg) #{})
      (if (empty? ks)
        (doseq [k (keys new)] (-sync-key! reg old new k))
        (doseq [k ks] (-sync-key! reg old new k))))))

(defn -swap-entry!
  "swap!s the registry atom with f, naming key as the entry it changes"
  [reg key f]
  (swap! (:dirty reg) conj key)
  (swap! (:atom reg) f))

(defn -with-lock
  "(f) with the registry entry of `abs` locked (a no-op without a cache)"
  [reg abs f]
  (let [dir (-entry-dir reg abs)]
    (if (nil? dir)
      (f)
      (do (mkdirs! dir)
          (let [lp (-lock! (str dir "/lock"))]
            (try (let [r (f)] (delete-file! lp) r)
                 (catch :default e (delete-file! lp) (throw e))))))))

(defn -key-for
  "the key a file's entry takes: its ns, its path when it has none, <ns>@<path> when another file holds the ns"
  [m abs nsn]
  (cond (nil? nsn) abs
        (let [o (get m nsn)] (or (nil? o) (= (:file o) abs))) nsn
        :else (str nsn "@" abs)))

(defn -install!
  "puts entry e (a file's) into the registry by swap!, under its key; answers the key"
  [reg e]
  (let [abs (:file e)
        old-key (key-of-file reg abs)
        k (atom nil)]
    (reset! k (-key-for (dissoc @(:atom reg) old-key) abs (:ns e)))
    (-swap-entry! reg @k
                  (fn [m]
                    (let [m (if (and (not (nil? old-key)) (= (:file (get m old-key)) abs)) (dissoc m old-key) m)
                          key (-key-for m abs (:ns e))]
                      (reset! k key)
                      (assoc m key e))))
    (swap! (:files reg) assoc abs @k)
    @k))

(defn -sig-matches?
  "does a recorded signature [size mtime hash] still describe the stat'ed file (size and mtime)"
  [sig st]
  (and (not (nil? sig)) (not (nil? st)) (= (nth sig 0) (:size st)) (= (nth sig 1) (:mtime st))))

(defn -push-undo [undo v]
  (let [u (conj (vec (or undo [])) v)] (if (> (count u) 50) (vec (rest u)) u)))

(defn index-source!
  "parses src (counted against the registry's budget) -> [root index ns]"
  [reg src]
  (swap! (:parsed reg) + (.-length src))
  (let [root (cst/parse src)]
    [root (build-index src root) (ns-name-of root)]))

(defn -refresh!
  "the file's entry rebuilt from the cache or by parsing — a changed file is a new version (cause \"external change\").
   The file is stat'ed again under the lock (a writer may have finished while this process waited for it), and before
   it is read: a signature never pairs a later mtime with earlier bytes. reread? reads the file even when its size
   and mtime match the cache (entry-source found other bytes under them)"
  [reg abs st0 mem reread?]
  (-with-lock reg abs
    (fn []
      (let [st (or (stat abs) st0)
            disk (-read-cached reg abs)
            cached (or disk mem)]
        ;; what the cache holds now (another process may have written it since this one last looked)
        (if (nil? disk) nil (swap! (:disk reg) assoc abs (-disk-record disk)))
        (if (and (not reread?) (not (nil? cached)) (not (nil? (:index cached)))
                 (or (:dirty cached) (-sig-matches? (:sig cached) st)))
          (-install! reg (assoc cached :source nil :cst nil :doc nil :file abs))
          (let [src (read-file abs)
                h (content-hash src)
                same (and (not (nil? cached)) (= h (nth (:sig cached) 2)) (= (.-length src) (nth (:sig cached) 0)))
                [root idx nsn] (index-source! reg src)
                version (cond (nil? cached) 0 same (:version cached) :else (inc (:version cached)))
                kept (and (not (nil? cached)) (:keep cached))
                e {:file abs :ns nsn :version version :source src :cst root :index idx
                   :sig [(.-length src) (:mtime st) h]
                   :undo (cond (nil? cached) []
                               (and (not same) kept) (-push-undo (:undo cached) (:version cached))
                               :else (or (:undo cached) []))
                   :keep (if kept true false)
                   :cause (cond (nil? cached) "registered" same (or (:cause cached) "registered") :else "external change")
                   :at (if (and same (not (nil? cached))) (or (:at cached) (-now)) (-now))}]
            (-install! reg e)))))))

(defn load-file!
  "the registry key of the file at the absolute path `abs`, loaded into the registry — kept as it is when its size
   and mtime still match, else from the cache, else parsed and indexed. Throws {:vs.src/not-found abs} when the
   path is not a readable file"
  [reg abs]
  (let [st (stat abs)]
    (if (or (nil? st) (not (= 4 (:type st))))
      (throw (ex-info (str "file not found: " abs) {:vs.src/not-found abs}))
      (let [k (key-of-file reg abs)
            e (if (nil? k) nil (entry reg k))]
        (if (and (not (nil? e)) (= (:file e) abs) (not (nil? (:index e)))
                 (or (:dirty e) (-sig-matches? (:sig e) st)))
          k
          (-refresh! reg abs st e false))))))

(defn load-cached!
  "the registry key of the file when its entry can be had without parsing — kept in memory, or a cache entry whose
   size and mtime still match the file — else nil"
  [reg abs]
  (let [st (stat abs)]
    (if (or (nil? st) (not (= 4 (:type st))))
      nil
      (let [k (key-of-file reg abs)
            e (if (nil? k) nil (entry reg k))]
        (if (and (not (nil? e)) (= (:file e) abs) (not (nil? (:index e)))
                 (or (:dirty e) (-sig-matches? (:sig e) st)))
          k
          (let [disk (-read-cached reg abs)]
            (if (and (not (nil? disk)) (not (nil? (:index disk)))
                     (or (:dirty disk) (-sig-matches? (:sig disk) st)))
              (do (swap! (:disk reg) assoc abs (-disk-record disk))
                  (-install! reg (assoc disk :source nil :cst nil :doc nil :file abs)))
              nil)))))))

(defn register-source!
  "an entry for source text with no file (or a file never read: the text is the truth), keyed by its ns or `name`;
   a later call for the same key is a new version"
  [reg name src]
  (let [[root idx nsn] (index-source! reg src)
        key (or nsn name)
        old (entry reg key)]
    (-swap-entry! reg key
                  (fn [m]
                    (assoc m key {:file nil :ns nsn :version (if (nil? old) 0 (inc (:version old))) :source src
                                  :cst root :index idx :sig nil :undo [] :keep false :cause "registered" :at (-now)})))
    key))

(defn -buffer-text
  "a dirty entry's buffer: its version's source in the cache, checked against the buffer's hash; throws when the cache
   no longer holds it"
  [reg e]
  (let [d (-entry-dir reg (:file e))
        t (if (nil? d) 1 (jf/-hread (-version-path d (:version e))))]
    (if (or (number? t) (not (= (content-hash t) (:bhash e))))
      (throw (ex-info (str "src: the unsaved buffer of " (:file e) " (v" (:version e) ") is not in the cache")
                      {:vs.src/buffer-lost (:file e)}))
      t)))

(defn entry-source
  "the source an entry holds — its buffer. A clean entry's is its file's (read on first use, its content hash checked
   against the signature: bytes that are not the entry's — an edit that kept the file's size and mtime — are re-read as
   a new version); a dirty entry's is the cache's copy of its version"
  [reg key]
  (let [e (entry reg key)]
    (cond
      (not (nil? (:source e))) (:source e)
      (:dirty e) (let [src (-buffer-text reg e)]
                   (-swap-entry! reg key (fn [m] (if (identical? (get m key) e) (assoc m key (assoc e :source src)) m)))
                   src)
      :else
      (let [src (read-file (:file e))]
        (if (= (content-hash src) (nth (:sig e) 2))
          (do (-swap-entry! reg key (fn [m] (if (identical? (get m key) e) (assoc m key (assoc e :source src)) m)))
              src)
          (entry-source reg (-refresh! reg (:file e) (stat (:file e)) e true)))))))

(defn entry-cst
  "the CST of an entry's source (parsed on first use; the stored root is never edited)"
  [reg key]
  (let [e (entry reg key)]
    (if (not (nil? (:cst e)))
      (:cst e)
      (let [src (entry-source reg key)
            e (entry reg key)
            root (do (swap! (:parsed reg) + (.-length src)) (cst/parse src))]
        (-swap-entry! reg key (fn [m] (if (identical? (get m key) e) (assoc m key (assoc e :cst root)) m)))
        root))))

;; ── the buffer as a rope (eve.text) ──────────────────────────────────────────────────────────────────────────────
;; An entry's buffer is held as an eve.text document (:doc, in memory only: built from the buffer's text on first use)
;; and every edit is one text-replace on it: the CST says which bytes a verb changes, the rope takes the change, and
;; the entry's :source is the rope's text. eve.text counts a character per code point and a line break (\n, \r\n, \r)
;; as one; this namespace counts bytes — -rope-offset converts. The rope keeps lines, not their breaks: its text is
;; joined with the buffer's line ending (:eol, the first break's: \r\n or \n), so a file with mixed endings takes its
;; first one at its first edit.

(defn -eol
  "the line ending of a source: \\r\\n when its first break is one, else \\n"
  [src]
  (let [i (-find src "\n")]
    (if (and (not (nil? i)) (> i 0) (= 13 (.charCodeAt src (dec i)))) "\r\n" "\n")))

(defn -joined-byte?
  "is byte i of s not a character of the rope's: a UTF-8 continuation byte, or the \\n of a \\r\\n"
  [s i]
  (let [c (.charCodeAt s i)]
    (or (= (bit-and c 192) 128) (and (= c 10) (> i 0) (= 13 (.charCodeAt s (dec i)))))))

(defn -rope-offset
  "the rope offset of byte b of src"
  [src b]
  (loop [i 0 k 0] (if (>= i b) k (recur (inc i) (if (-joined-byte? src i) k (inc k))))))

(defn -splice-of
  "[a b text]: new is old with bytes [a, b) replaced by text — their common prefix and suffix kept, both ends moved
   to a character's first byte (never inside a UTF-8 sequence or between a \\r and its \\n)"
  [old new]
  (let [n (.-length old) m (.-length new)
        p0 (loop [i 0] (if (and (< i n) (< i m) (= (.charCodeAt old i) (.charCodeAt new i))) (recur (inc i)) i))
        p (loop [j p0] (if (and (> j 0) (< j n) (-joined-byte? old j)) (recur (dec j)) j))
        s0 (loop [j 0] (if (and (< j (- n p)) (< j (- m p)) (= (.charCodeAt old (- n 1 j)) (.charCodeAt new (- m 1 j))))
                         (recur (inc j)) j))
        s (loop [j s0] (if (and (> j 0) (-joined-byte? old (- n j))) (recur (dec j)) j))]
    [p (- n s) (.slice new p (- m s))]))

(defn entry-doc
  "the entry's buffer as an eve.text document (built from its source on first use)"
  [reg key]
  (let [e (entry reg key)]
    (if (not (nil? (:doc e)))
      (:doc e)
      (let [src (entry-source reg key)
            e (entry reg key)
            doc (text/text-from-string src)]
        (-swap-entry! reg key (fn [m] (if (identical? (get m key) e) (assoc m key (assoc e :doc doc :eol (-eol src))) m)))
        doc))))

;; ── reads ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn form-rows
  "the F rows of an entry's index: arrays [head name def? start end line arity doc], in source order"
  [reg key]
  (let [out (vs.core/make-array 0)]
    (each-row (:index (entry reg key)) "F"
              (fn [f]
                (let [r (vs.core/make-array 8)]
                  (vs.core/aset r 0 (-unesc (-field f 0)))
                  (vs.core/aset r 1 (-unesc (-field f 1)))
                  (vs.core/aset r 2 (= (-field f 2) "1"))
                  (vs.core/aset r 3 (-int (-field f 3)))
                  (vs.core/aset r 4 (-int (-field f 4)))
                  (vs.core/aset r 5 (-int (-field f 5)))
                  (vs.core/aset r 6 (-field f 6))
                  (vs.core/aset r 7 (let [d (-field f 7)] (if (= d "~") nil (-unesc d))))
                  (vs.core/conj! out r))))
    out))

(defn list-defs
  "the def names of an entry, in source order (vs.cst/list-defs over the index)"
  [reg key]
  (let [rows (form-rows reg key)]
    (vec (keep (fn [r] (if (vs.core/aget r 2) (vs.core/aget r 1) nil)) (vec rows)))))

(defn find-def-row
  "the F row of def `nm` in an entry, or nil"
  [reg key nm]
  (let [rows (form-rows reg key) n (vs.core/alength rows)]
    (loop [i 0]
      (if (< i n)
        (let [r (vs.core/aget rows i)] (if (and (vs.core/aget r 2) (= (vs.core/aget r 1) nm)) r (recur (inc i))))
        nil))))

(defn path-str
  "a path as src_cmd.js printed it (segments joined by a space)"
  [path]
  (-join-sep " " path))

(defn resolve-path
  "the node at `path` inside node (resolvePath: an integer is a form index, a string a map key), or nil"
  [node path]
  (loop [cur node ps (seq path)]
    (if (nil? ps)
      cur
      (if (or (nil? cur) (nil? (cst/cst-children cur)))
        nil
        (let [seg (first ps)]
          (cond (integer? seg) (recur (cst/form-at cur seg) (next ps))
                (string? seg) (recur (cst/map-get cur seg) (next ps))
                :else nil))))))

(defn def-text
  "the source text of def `nm`, or nil"
  [reg key nm]
  (let [row (find-def-row reg key nm)]
    (if (nil? row) nil (.slice (entry-source reg key) (vs.core/aget row 3) (vs.core/aget row 4)))))

(defn read-raw-at
  "the source of def `nm`, or of the node at `path` inside it, untrimmed (readRawAt); throws when either is missing"
  [reg key nm path]
  (let [text (def-text reg key nm)]
    (if (nil? text) (throw (ex-info (str "src-raw: def \"" nm "\" not found") {})) nil)
    (if (empty? path)
      text
      (let [node (resolve-path (cst/form-at (cst/parse text) 0) path)]
        (if (nil? node)
          (throw (ex-info (str "src-raw: path [" (path-str path) "] not found in " nm) {}))
          (cst/cst-to-string node))))))

(defn read-at
  "the source of def `nm` trimmed, or of the node at `path` inside it (readAt); nil when the entry has no such def;
   throws when the path does not resolve"
  [reg key nm path]
  (let [text (def-text reg key nm)]
    (if (nil? text)
      nil
      (if (empty? path)
        (str/trim text)
        (let [d (cst/form-at (cst/parse text) 0)
              node (resolve-path d path)]
          (if (nil? node)
            (throw (ex-info (str "src: path [" (path-str path) "] out of range — " nm " has " (cst/form-count d)
                                 " children")
                            {}))
            (str/trim (cst/cst-to-string node))))))))

;; ── evaluating the buffer ─────────────────────────────────────────────────────────────────────────────────────────

(defn ns-text
  "the source of the entry's ns form (its buffer's), or nil"
  [reg key]
  (let [rows (form-rows reg key) n (vs.core/alength rows)]
    (loop [i 0]
      (if (< i n)
        (let [r (vs.core/aget rows i)]
          (if (= (vs.core/aget r 0) "ns") (.slice (entry-source reg key) (vs.core/aget r 3) (vs.core/aget r 4)) (recur (inc i))))
        nil))))

(defn eval-text
  "what evaluating def `nm` of the entry's buffer (or the node at `path` inside it) means, as text: the buffer's ns
   form, then that form — evaluated, the form runs in the file's namespace with its requires, as an editor's eval of
   the form at point; a nil `nm`: the whole buffer. Throws when the def or the path is missing"
  [reg key nm path]
  (if (nil? nm)
    (entry-source reg key)
    (let [form (read-raw-at reg key nm path)
          nst (ns-text reg key)]
      (if (nil? nst) form (str nst "\n" form)))))

;; ── writes ────────────────────────────────────────────────────────────────────────────────────────────────────────
;; Every write computes the buffer's new text from the entry's source (an edit parses a private copy of the def it
;; changes; the stored CST is never touched) and swap!s the entry whole: the rope edited (one text-replace over the
;; bytes the edit changed), version + 1, the prior version pushed on the undo stack, the new CST and index. The edited
;; def is formatted (vs.vsfmt, as _formatDefAt formatted only the touched def); every other byte is kept. A write
;; reaches the BUFFER, not the file: the entry is dirty (its text differs from the file's), the cache holds the
;; version's source at once (v<N>, :keep), and the file is written by save! — whose check refuses a file that changed on
;; disk since it was read — or discarded by revert!.

(defn -check-unchanged!
  "throws when the file no longer holds the bytes entry e's signature describes (a save would overwrite an external
   change)"
  [e]
  (let [st (stat (:file e))]
    (if (-sig-matches? (:sig e) st)
      nil
      (let [now (if (nil? st) nil (read-file (:file e)))]
        (if (and (not (nil? now)) (= (content-hash now) (nth (:sig e) 2)))
          nil
          (throw (ex-info (str "src save: " (:file e) " changed on disk since it was read — save --force overwrites it, "
                               "revert takes the file's bytes")
                          {:vs.src/conflict (:file e)})))))))

(defn -write-source!
  "writes a file's new text, with the watcher hooks around it (pauseWatcher + recordWriteHash)"
  [reg abs src]
  (reset! (:paused reg) true)
  (swap! (:written reg) assoc abs (content-hash src))
  (try (write-file! abs src)
       (finally (reset! (:paused reg) false))))

;; the writers' order across processes: a process computes an edit from the buffer it read, so under the file's lock it
;; checks the cache still holds that version (another process's write since would be lost) — as -check-unchanged!
;; checked the file when writes reached it
(defn -check-current!
  "throws when the cache holds a newer version of entry e than this process read"
  [reg e]
  (let [d (if (nil? (:file e)) nil (-read-cached reg (:file e)))]
    (if (and (not (nil? d)) (> (:version d) (:version e)))
      (throw (ex-info (str "src!: " (:file e) "'s buffer changed since it was read (v" (:version d) ", not v"
                           (:version e) ") — run the command again")
                      {:vs.src/conflict (:file e)}))
      nil)))

(defn commit!
  "replaces the buffer of entry `key` with new-src: the rope edited by the bytes new-src changes, then the entry
   swapped whole — version + 1, `undo` the new undo stack (nil: the prior version pushed), `cause` what made it, dirty
   while it differs from the file. `defer?` leaves the index to the next read (no parse now). The file is not
   written (save!). Answers the buffer's new text"
  ([reg key new-src cause] (commit! reg key new-src cause nil false))
  ([reg key new-src cause undo defer?]
   (let [e0 (entry reg key)
         abs (:file e0)
         body (fn []
                (let [_ (-check-current! reg (entry reg key))
                      old (entry-source reg key)
                      doc (entry-doc reg key)
                      e (entry reg key)
                      eol (or (:eol e) (-eol old))
                      sp (-splice-of old new-src)
                      doc2 (text/text-replace doc (-rope-offset old (nth sp 0)) (-rope-offset old (nth sp 1)) (nth sp 2))
                      src (text/text->string doc2 eol)
                      [root idx nsn] (if defer? [nil nil (:ns e)] (index-source! reg src))
                      h (content-hash src)]
                  (-swap-entry! reg key
                         (fn [m]
                           (let [cur (get m key)]
                             (if (not (= (:version cur) (:version e)))
                               (throw (ex-info "src!: the registry entry changed during the edit" {}))
                               nil)
                             (let [dirty (and (not (nil? abs)) (not (= h (nth (:sig cur) 2))))]
                               (assoc m key
                                      (assoc cur :source src :doc doc2 :eol eol :cst root :index idx :ns nsn
                                             :version (inc (:version cur))
                                             :undo (if (nil? undo) (-push-undo (:undo cur) (:version cur)) undo)
                                             :keep true :cause cause :at (-now)
                                             :dirty dirty :bhash (if dirty h nil)))))))
                  src))]
     (if (nil? abs) (body) (-with-lock reg abs body)))))

;; under the file's lock, before save! or revert! decides there is something to do: the newest buffer — another process
;; may have edited it since this one read it (a long-lived process, the nREPL, may hold a clean entry the cache has
;; since made dirty)
(defn -newest! [reg key abs]
  (let [d (-read-cached reg abs)]
    (if (and (not (nil? d)) (> (:version d) (:version (entry reg key))))
      (do (swap! (:disk reg) assoc abs (-disk-record d))
          (-install! reg (assoc d :source nil :cst nil :doc nil :file abs)))
      nil)))

(defn save!
  "writes entry `key`'s buffer to its file (a clean entry: nothing to write). Refuses a file that changed on disk since
   it was read unless force?. Answers {:file :saved? :version}"
  [reg key force?]
  (let [abs (:file (entry reg key))]
    (if (nil? abs)
      (throw (ex-info (str "src save: " key " has no file") {}))
      (-with-lock reg abs
        (fn []
          (-newest! reg key abs)
          (let [e (entry reg key)]
            (if (not (:dirty e))
              {:file abs :saved? false :version (:version e)}
              (let [src (entry-source reg key)]
                (if force? nil (-check-unchanged! e))
                (-write-source! reg abs src)
                (let [st (stat abs)]
                  (-swap-entry! reg key
                         (fn [m]
                           (let [cur (get m key)]
                             (assoc m key (assoc cur :dirty false :bhash nil :at (-now)
                                                 :sig [(.-length src) (:mtime st) (content-hash src)])))))
                  {:file abs :saved? true :version (:version e)})))))))))

(defn revert!
  "discards entry `key`'s unsaved buffer: the file's bytes become a new version (cause \"revert\"), the buffer's
   version kept on the undo stack. Answers {:file :reverted?}"
  [reg key]
  (let [abs (:file (entry reg key))]
    (if (nil? abs)
      {:file abs :reverted? false}
      (-with-lock reg abs
        (fn []
          (-newest! reg key abs)
          (if (not (:dirty (entry reg key)))
            {:file abs :reverted? false}
            (let [src (read-file abs)
                  st (stat abs)
                  [root idx nsn] (index-source! reg src)]
              (-swap-entry! reg key
                     (fn [m]
                       (let [cur (get m key)]
                         (assoc m key
                                (assoc cur :source src :doc nil :eol nil :cst root :index idx :ns nsn
                                       :version (inc (:version cur)) :undo (-push-undo (:undo cur) (:version cur))
                                       :keep true :cause "revert (the file's bytes)" :at (-now) :dirty false :bhash nil
                                       :sig [(.-length src) (:mtime st) (content-hash src)])))))
              {:file abs :reverted? true})))))))

(defn dirty-keys
  "the keys of this registry's entries whose buffers are not saved"
  [reg]
  (vec (keep (fn [[k e]] (if (:dirty e) k nil)) (entries reg))))

(defn dirty-files
  "the files whose unsaved buffers the cache holds (any process's), by their entries in <cache>/files"
  [reg]
  (let [root (if (nil? (:cache reg)) nil (str (:cache reg) "/files"))]
    (if (or (nil? root) (not (dir? root)))
      []
      (vec (keep (fn [d]
                   (let [t (jf/-hread (str root "/" d "/entry"))
                         e (if (number? t) nil (-parse-entry t))]
                     (if (and (not (nil? e)) (:dirty e)) (:file e) nil)))
                 (list-dir root))))))

(defn parse-fragment
  "the one form a fragment's source holds (parseFragment): a fresh wood node; throws on none or several"
  [src]
  (let [root (cst/parse src)
        forms (cst/collect-form-children root)
        n (vs.core/alength forms)]
    (cond (= n 0) (throw (ex-info "src! fragment contained no form" {}))
          (> n 1) (throw (ex-info (str "src! fragment must be a single form, got " n) {}))
          :else (vs.core/aget forms 0))))

(defn format-form
  "one top-level form's text, canonically formatted (vs.vsfmt/format-string, its trailing newline dropped)"
  [text]
  (-trim-end-newlines (fmt/format-string text)))

(defn -edit-chain
  "the ancestor chain of `path` inside node (_resolveEditChain): an array of [parent child-index key-child-index]
   steps (key-child-index: the keyword's index for a map-key segment, else -1), nil when the path does not resolve"
  [node path]
  (let [chain (vs.core/make-array 0)]
    (loop [cur node ps (seq path)]
      (if (nil? ps)
        chain
        (let [ch (cst/cst-children cur)]
          (if (nil? ch)
            nil
            (let [seg (first ps)
                  n (cst/children-count ch)]
              (cond
                (integer? seg)
                (let [hit (loop [i 0 k 0]
                            (if (< i n)
                              (let [c (cst/children-at ch i)]
                                (if (cst/is-form-node c)
                                  (if (= k seg) i (recur (inc i) (inc k)))
                                  (recur (inc i) k)))
                              -1))]
                  (if (< hit 0)
                    nil
                    (do (vs.core/conj! chain [cur hit -1]) (recur (cst/children-at ch hit) (next ps)))))
                (string? seg)
                (let [idx (vs.core/make-array 0)]
                  (loop [i 0] (if (< i n) (do (if (cst/is-form-node (cst/children-at ch i)) (vs.core/conj! idx i) nil)
                                              (recur (inc i))) nil))
                  (let [m (vs.core/alength idx)
                        hit (loop [fi 0]
                              (if (< fi (dec m))
                                (let [kn (cst/children-at ch (vs.core/aget idx fi))]
                                  (if (and (= (cst/cst-type kn) "keyword")
                                           (or (= (cst/cst-value kn) seg) (= (cst/cst-raw kn) seg)))
                                    fi
                                    (recur (+ fi 2))))
                                -1))]
                    (if (< hit 0)
                      nil
                      (do (vs.core/conj! chain [cur (vs.core/aget idx (inc hit)) (vs.core/aget idx hit)])
                          (recur (cst/children-at ch (vs.core/aget idx (inc hit))) (next ps))))))
                :else nil))))))))

(defn -ws-has-newline? [n]
  (and (= (cst/cst-type n) "ws") (not (nil? (-find (or (cst/cst-raw n) "") "\n")))))

(defn -removal-end
  "the children index a removal of the node at index i ends before: past the whitespace after it on its line, a
   comment there, then the whitespace up to the next comment or form (a comment on a later line stays)"
  [parent i]
  (let [n (cst/cst-child-count parent)]
    (loop [j (inc i) seen-nl false]
      (if (>= j n)
        j
        (let [c (cst/cst-child-at parent j)
              t (cst/cst-type c)]
          (cond (or (= t "ws") (= t "newline") (= t "comma")) (recur (inc j) (or seen-nl (-ws-has-newline? c)))
                (and (= t "comment") (not seen-nl)) (recur (inc j) false)
                :else j))))))

(defn -remove-child!
  "removes the children [from, the removal end of to) of a wood parent in place; when no form follows, the whitespace
   before `from` goes too (no `[x ]` left behind)"
  [parent from to]
  (let [end (-removal-end parent to)
        n (cst/cst-child-count parent)
        form-after (loop [j end] (if (< j n) (if (cst/is-form-node (cst/cst-child-at parent j)) true (recur (inc j))) false))
        start (if form-after
                from
                (loop [s from]
                  (if (and (> s 0) (let [t (cst/cst-type (cst/cst-child-at parent (dec s)))]
                                     (or (= t "ws") (= t "newline") (= t "comma"))))
                    (recur (dec s))
                    s)))]
    (cst/cst-splice-children parent start (- end start) (vs.core/make-array 0))))

(defn -splice-def
  "src with bytes [start, end) replaced by text"
  [src start end text]
  (str (.slice src 0 start) text (.slice src end)))

(defn -remove-top-level
  "src without the top-level form at [start, end): the form, the rest of its line's whitespace and comment, and the
   whitespace up to the next comment or form; at the end of the file the whitespace before it goes too"
  [src start end]
  (let [n (.-length src)
        e1 (loop [j end] (if (and (< j n) (let [b (.charCodeAt src j)] (or (= b 32) (= b 9) (= b 44) (= b 13))))
                           (recur (inc j)) j))
        e2 (if (and (< e1 n) (= (.charCodeAt src e1) 59))
             (or (-find src "\n" e1) n)
             e1)
        e3 (loop [j e2] (if (and (< j n) (-ws-byte? (.charCodeAt src j))) (recur (inc j)) j))]
    (if (>= e3 n)
      (let [head (-trim-end-ws (.slice src 0 start))]
        (if (= head "") "" (str head "\n")))
      (str (.slice src 0 start) (.slice src e3)))))

(defn -trivia?
  "whitespace, a newline or a comma: the nodes between a list's forms and comments"
  [n]
  (let [t (cst/cst-type n)]
    (or (= t "ws") (= t "newline") (= t "comma"))))

(defn -newlines
  "the line breaks in a trivia node: a newline node's one, a whitespace run's own count"
  [n]
  (if (= (cst/cst-type n) "newline")
    1
    (let [s (str (or (cst/cst-raw n) ""))
          k (.-length s)]
      (loop [i 0
             c 0]
        (if (< i k) (recur (inc i) (if (= (.charCodeAt s i) 10) (inc c) c)) c)))))

(defn -gap-before
  "the run of trivia nodes that ends at children index s: [the index it starts at, the line breaks in it] — [s+1, 0]
   when the node at s is no trivia"
  [parent s]
  (loop [a s
         nl 0]
    (if (and (>= a 0) (-trivia? (cst/cst-child-at parent a)))
      (recur (dec a) (+ nl (-newlines (cst/cst-child-at parent a))))
      [(inc a) nl])))

(defn -comment-run-start
  "the children index of the first of the comment lines directly over the node at index idx — each comment on a line
   of its own (a comment after a form on its line is that form's), the run unbroken by a blank line — or idx when the
   node has none"
  [parent idx]
  (loop [j idx]
    (let [[a nl] (-gap-before parent (dec j))]
      (if (and (= nl 1) (> a 0)
               (= (cst/cst-type (cst/cst-child-at parent (dec a))) "comment")
               (>= (second (-gap-before parent (- a 2))) 1))
        (recur (dec a))
        j))))

(defn -line-indent
  "the indentation of the node at children index idx when it starts its own line — the whitespace after the last line
   break before it — else nil"
  [parent idx]
  (let [[a nl] (-gap-before parent (dec idx))]
    (if (= nl 0)
      nil
      (let [s (loop [i a
                     out ""]
                (if (< i idx)
                  (recur (inc i)
                         (str out
                              (or (cst/cst-raw (cst/cst-child-at parent i)) "")))
                  out))
            k (-last-byte s 10)]
        (if (< k 0) s (.slice s (inc k)))))))

(def -splice-limit 262144)

(defn -u8len
  "the bytes of the UTF-8 character whose lead byte is b"
  [b]
  (cond
    (< b 128) 1
    (>= b 240) 4
    (>= b 224) 3
    (>= b 192) 2
    :else 1))

(defn -skip-trivia
  "past the whitespace and comments at i (read-interstitial's bytes), at most e"
  [s i e]
  (loop [i i]
    (if (>= i e)
      e
      (let [b (.charCodeAt s i)]
        (cond
          (cst/-ws-byte? b) (recur (inc i))
          (= b 59)
          (recur (loop [j i]
                   (if (and (< j e) (not (= (.charCodeAt s j) 10)))
                     (recur (inc j))
                     j)))
          :else i)))))

(defn -sym-end
  "past the symbol characters at i (read-symbol-chars)"
  [s i e]
  (loop [i i]
    (if (and (< i e) (not (cst/-symbol-term-byte? (.charCodeAt s i))))
      (recur (inc i))
      i)))

(defn -str-end
  "past a string's or a regex's body at i, its closing quote included (read-string-node)"
  [s i e]
  (loop [i i]
    (if (>= i e)
      e
      (let [b (.charCodeAt s i)]
        (cond
          (= b 92)
          (recur (if (< (inc i) e)
                   (+ (inc i) (-u8len (.charCodeAt s (inc i))))
                   (inc i)))
          (= b 34) (inc i)
          :else (recur (inc i)))))))

(declare -node-end)

(defn -coll-end
  "past a collection's children at i and its closer c (read-collection)"
  [s i e c]
  (loop [i i]
    (let [j (-skip-trivia s i e)]
      (cond
        (>= j e) e
        (= (.charCodeAt s j) c) (inc j)
        :else (recur (-node-end s j e))))))

(defn -wrap-end
  "past k nodes at i, each after its trivia (read-wrapping, read-meta)"
  [s i e k]
  (loop [i i
         k k]
    (if (= k 0)
      i
      (let [j (-skip-trivia s i e)]
        (if (>= j e) j (recur (-node-end s j e) (dec k)))))))

(defn -dispatch-end
  "past the `#` form at i (read-dispatch)"
  [s i e]
  (let [b (if (< (inc i) e) (.charCodeAt s (inc i)) 0)]
    (cond
      (= b 123) (-coll-end s (+ i 2) e 125)
      (= b 35)
      (-sym-end s
                (if (and (< (+ i 2) e) (= (.charCodeAt s (+ i 2)) 45))
                  (+ i 3)
                  (+ i 2))
                e)
      (= b 95) (-wrap-end s (+ i 2) e 1)
      (= b 34) (-str-end s (+ i 2) e)
      (= b 40) (-coll-end s (+ i 2) e 41)
      (= b 39) (-wrap-end s (+ i 2) e 1)
      (= b 58)
      (let [j (loop [j (inc i)]
                (if (and (< j e) (not (= (.charCodeAt s j) 123)))
                  (recur (inc j))
                  j))]
        (if (< j e) (-coll-end s (inc j) e 125) j))
      :else (-wrap-end s (-node-end s (inc i) e) e 1))))

(defn -node-end
  "past the node read-node reads at i"
  [s i e]
  (let [b (.charCodeAt s i)]
    (cond
      (= b 40) (-coll-end s (inc i) e 41)
      (= b 91) (-coll-end s (inc i) e 93)
      (= b 123) (-coll-end s (inc i) e 125)
      (= b 34) (-str-end s (inc i) e)
      (= b 58)
      (-sym-end s
                (if (and (< (inc i) e) (= (.charCodeAt s (inc i)) 58))
                  (+ i 2)
                  (inc i))
                e)
      (or (= b 39) (= b 64) (= b 96)) (-wrap-end s (inc i) e 1)
      (= b 126)
      (-wrap-end s
                 (if (and (< (inc i) e) (= (.charCodeAt s (inc i)) 64))
                   (+ i 2)
                   (inc i))
                 e 1)
      (= b 94) (-wrap-end s (inc i) e 2)
      (= b 35) (-dispatch-end s i e)
      (= b 92)
      (cond
        (>= (inc i) e) (inc i)
        (cst/-ascii-letter? (.charCodeAt s (inc i))) (-sym-end s (inc i) e)
        :else (+ (inc i) (-u8len (.charCodeAt s (inc i)))))
      (or (= b 41) (= b 93) (= b 125)) (inc i)
      :else (-sym-end s i e))))

(defn -kids-at
  "the node at [a, b)'s children region: [where its first child's trivia starts, its closer byte (0: none), the most form
   children it holds (-1: any)] — nil for a leaf"
  [s a b]
  (let [c (.charCodeAt s a)
        c2 (if (< (inc a) b) (.charCodeAt s (inc a)) 0)]
    (cond
      (= c 40) [(inc a) 41 -1]
      (= c 91) [(inc a) 93 -1]
      (= c 123) [(inc a) 125 -1]
      (or (= c 39) (= c 64) (= c 96)) [(inc a) 0 1]
      (= c 126) [(if (= c2 64) (+ a 2) (inc a)) 0 1]
      (= c 94) [(inc a) 0 2]
      (= c 35)
      (cond
        (= c2 123) [(+ a 2) 125 -1]
        (= c2 40) [(+ a 2) 41 -1]
        (or (= c2 95) (= c2 39)) [(+ a 2) 0 1]
        (= c2 58)
        (let [j (loop [j (inc a)]
                  (if (and (< j b) (not (= (.charCodeAt s j) 123)))
                    (recur (inc j))
                    j))]
          (if (< j b) [(inc j) 125 -1] nil))
        (or (= c2 35) (= c2 34)) nil
        :else [(inc a) 0 2])
      :else nil)))

(defn -kid-spans
  "the form children of the node at [a, b): a flat array [start end …] in order, nil for a leaf"
  [s a b]
  (let [r (-kids-at s a b)]
    (if (nil? r)
      nil
      (let [[i0 c most] r
            out (vs.core/make-array 0)]
        (loop [i i0
               k 0]
          (let [j (-skip-trivia s i b)]
            (if (or (>= j b) (= k most) (and (> c 0) (= (.charCodeAt s j) c)))
              out
              (let [x (-node-end s j b)]
                (vs.core/conj! out j)
                (vs.core/conj! out x)
                (recur x (inc k))))))))))

(defn -path-span
  "path's node in the node at [a, b) of s, as -edit-chain resolves it, read off the bytes: [its start, its end, where the
   trivia before it starts (its previous sibling's end, else its parent's children region)], nil when the path does not
   resolve"
  [s a b path]
  (loop [a a
         b b
         pe a
         ps (seq path)]
    (if (nil? ps)
      [a b pe]
      (let [kids (-kid-spans s a b)
            seg (first ps)]
        (if (nil? kids)
          nil
          (let [n (quot (vs.core/alength kids) 2)
                from (fn [k]
                       (if (= k 0)
                         (first (-kids-at s a b))
                         (vs.core/aget kids (dec (* 2 k)))))]
            (cond
              (integer? seg)
              (if (and (>= seg 0) (< seg n))
                (recur (vs.core/aget kids (* 2 seg)) (vs.core/aget kids (inc (* 2 seg)))
                       (from seg) (next ps))
                nil)
              (string? seg)
              (let [hit (loop [k 0]
                          (if (< k (dec n))
                            (let [kn (cst/form-at (cst/parse (.slice s
                                                                     (vs.core/aget kids
                                                                           (* 2
                                                                              k))
                                                                     (vs.core/aget kids
                                                                           (inc (*
                                                                                  2
                                                                                  k)))))
                                                  0)]
                              (if (and (= (cst/cst-type kn) "keyword")
                                       (or (= (cst/cst-value kn) seg)
                                           (= (cst/cst-raw kn) seg)))
                                k
                                (recur (+ k 2))))
                            -1))]
                (if (< hit 0)
                  nil
                  (recur (vs.core/aget kids (* 2 (inc hit)))
                         (vs.core/aget kids (inc (* 2 (inc hit)))) (from (inc hit))
                         (next ps))))
              :else nil)))))))

(defn -indent-lines
  "new-src with indent prefixed to its continuation lines (a blank line kept as it is); new-src itself for a nil indent"
  [new-src indent]
  (if (nil? indent)
    new-src
    (str/join "\n"
              (map-indexed (fn [i l]
                             (if (or (= i 0) (= (str/trim l) ""))
                               l
                               (str indent l)))
                           (str/split-lines (str/trim new-src))))))

(defn -fragment-lead
  "a fragment's parse, the children index of its first form, and whether a comment comes before that form: [fr fi noted]"
  [text]
  (let [fr (cst/parse text)
        nf (cst/cst-child-count fr)
        fi (loop [i 0]
             (if (or (>= i nf) (cst/is-form-node (cst/cst-child-at fr i)))
               i
               (recur (inc i))))
        noted (loop [i 0]
                (cond
                  (>= i fi) false
                  (= (cst/cst-type (cst/cst-child-at fr i)) "comment") true
                  :else (recur (inc i))))]
    [fr fi noted]))

(defn -newline-count
  "the line breaks in s"
  [s]
  (let [n (.-length s)]
    (loop [i 0
           k 0]
      (if (< i n) (recur (inc i) (if (= (.charCodeAt s i) 10) (inc k) k)) k))))

(defn -fragment-text
  "a fragment's text as a top-level write lays it down: its form formatted (format-form), after the comment lines
   written above it — those lines as written, a blank line between them and the form kept as one"
  [text]
  (let [[fr fi noted] (-fragment-lead text)
        form (format-form (cst/cst-to-string (parse-fragment text)))]
    (if noted
      (let [lead (.slice text 0 (cst/cst-start-byte (cst/cst-child-at fr fi)))
            k (loop [i (dec (.-length lead))]
                (if (and (>= i 0) (cst/-ws-byte? (.charCodeAt lead i)))
                  (recur (dec i))
                  i))]
        (str (str/trim lead)
             (if (>= (-newline-count (.slice lead (inc k))) 2) "\n\n" "\n") form))
      form)))

(defn -src-comment-run-start
  "where the comment lines directly over the top-level form at start begin — each a line of its own whose first
   non-blank character is `;`, the run unbroken by a blank line — else start"
  [src start]
  (let [ls0 (-line-start src start)]
    (if (not (= (str/trim (.slice src ls0 start)) ""))
      start
      (loop [ls ls0]
        (let [pls (if (= ls 0) -1 (-line-start src (dec ls)))]
          (if (and (>= pls 0)
                   (= (.indexOf (str/trim (.slice src pls (dec ls))) ";") 0))
            (recur pls)
            (if (= ls ls0) start ls)))))))

(defn -big-path-edit
  "write-at!'s path edit of a def of -splice-limit bytes or more: the node -path-span finds is spliced in the source's own
   bytes — from its comment run's start when the new source carries comments — and only the window from its previous
   sibling's end to its own end is parsed (its indentation, its comment run), never the def. nil new-src removes the
   node's bytes"
  [src start end path new-src nm]
  (let [a0 (-skip-trivia src start end)
        span (-path-span src a0 (-node-end src a0 end) path)]
    (if (nil? span)
      (throw (ex-info (str "src!: path [" (path-str path) "] not found in " nm)
                      {}))
      nil)
    (let [[na nb pe] span]
      (if (nil? new-src)
        (-splice-def src na nb "")
        (let [w (cst/parse (.slice src pe nb))
              idx (dec (cst/cst-child-count w))
              text (-indent-lines new-src (-line-indent w idx))
              noted (nth (-fragment-lead text) 2)
              from (if noted
                     (+ pe
                        (cst/cst-start-byte (cst/cst-child-at w
                                                              (-comment-run-start w idx))))
                     na)]
          (-splice-def src from nb
                       (if noted
                         (str/trim text)
                         (cst/cst-to-string (parse-fragment text)))))))))

(defn write-at!
  "src!'s positional edit (writeAt) of def `nm` in entry `key`: `new-src` replaces the def ([] path) or the node at
   `path`; nil `new-src` removes it. A node that starts its own line gives its indentation to the new source's
   continuation lines (the formatter keeps a quoted list's layout as it stands — a wasm-DSL module's `module-form` —
   so a multi-line fragment would otherwise keep the column-0 indentation it was written with), and comment lines
   written above the new source's form replace the comment lines directly over the node (-comment-run-start); a new
   source without them leaves those lines as they are — over a whole def ([] path) as over a node. A def of -splice-limit bytes or more takes a path edit as a
   splice of the node's own bytes, its path read off the bytes (-big-path-edit) instead of the def parsed, printed and
   formatted again: MEASURED, program_runtime.vs's `module-form` (one 6 MB def) exhausted the 2 GiB slab first in the
   formatter's parse of the def, then in the path's own. `cause` names the edit in the history. Answers the new full
   source"
  [reg key nm path new-src cause]
  (let [row (find-def-row reg key nm)]
    (if (nil? row)
      (throw (ex-info (str "src!: def \"" nm "\" not found") {}))
      nil)
    (let [src (entry-source reg key)
          start (vs.core/aget row 3)
          end (vs.core/aget row 4)
          new-full (cond
                     (and (nil? new-src) (empty? path))
                     (-remove-top-level src start end) (empty? path)
                     (-splice-def src
                                  (if (nth (-fragment-lead new-src) 2)
                                    (-src-comment-run-start src start)
                                    start)
                                  end (-fragment-text new-src))
                     (>= (- end start) -splice-limit)
                     (-big-path-edit src start end path new-src nm) :else
                     (let [d (cst/form-at (cst/parse (.slice src start end)) 0)
                           chain (-edit-chain d path)]
                       (if (nil? chain)
                         (throw (ex-info (str "src!: path [" (path-str path)
                                              "] not found in " nm) {}))
                         nil)
                       (let [[parent idx kidx] (vs.core/aget chain (dec (vs.core/alength chain)))]
                         (if (nil? new-src)
                           (-remove-child! parent (if (>= kidx 0) kidx idx) idx)
                           (let [text (-indent-lines new-src
                                                     (-line-indent parent idx))
                                 [fr fi noted] (-fragment-lead text)]
                             (if noted
                               (let [at (-comment-run-start parent idx)
                                     kids (vs.core/make-array 0)]
                                 (loop [i 0]
                                   (if (<= i fi)
                                     (do
                                       (vs.core/conj! kids (cst/cst-child-at fr i))
                                       (recur (inc i)))
                                     nil))
                                 (cst/cst-splice-children parent at
                                                          (- (inc idx) at) kids))
                               (cst/cst-replace-child parent idx
                                                      (parse-fragment text)))))
                         (-splice-def src start end
                                      (format-form (cst/cst-to-string d))))))]
      (commit! reg key new-full cause))))

(defn insert-at!
  "src! insert! (insertAt): new-src's one form before / after def `anchor`, or as the first (body-start) or last
   (body-end) body form of it; a nil anchor appends it at the end of the file. Before, after and at the end, the comment
   lines written above the form come with it (-fragment-text). Answers the new full source"
  [reg key anchor position new-src cause]
  (let [frag (parse-fragment new-src)
        src (entry-source reg key)]
    (if (nil? anchor)
      (let [base (-trim-end-ws src)]
        (commit! reg key
                 (str base (if (= base "") "" "\n\n") (-fragment-text new-src)
                      "\n")
                 cause))
      (let [row (find-def-row reg key anchor)]
        (if (nil? row)
          (throw (ex-info (str "src! insert!: anchor def \"" anchor
                               "\" not found") {}))
          nil)
        (let [start (vs.core/aget row 3)
              end (vs.core/aget row 4)
              text (-fragment-text new-src)]
          (commit! reg key
                   (cond
                     (= position "before")
                     (str (.slice src 0 start) text "\n\n" (.slice src start))
                     (= position "after")
                     (str (.slice src 0 end) "\n\n" text (.slice src end))
                     (or (= position "body-start") (= position "body-end"))
                     (let [d (cst/form-at (cst/parse (.slice src start end)) 0)
                           kids (vs.core/make-array 2)]
                       (vs.core/aset kids 0 (cst/mk-ws "\n  " d))
                       (vs.core/aset kids 1 frag)
                       (if (= position "body-end")
                         (cst/cst-append-children d kids)
                         (let [forms (vs.core/make-array 0)
                               fidx (vs.core/make-array 0)
                               n (cst/cst-child-count d)]
                           (loop [i 0]
                             (if (< i n)
                               (do
                                 (if (cst/is-form-node (cst/cst-child-at d i))
                                   (do
                                     (vs.core/conj! forms (cst/cst-child-at d i))
                                     (vs.core/conj! fidx i))
                                   nil)
                                 (recur (inc i)))
                               nil))
                           (let [head (str (or (-or-raw (vs.core/aget forms 0)) ""))
                                 fn? (or (= (.indexOf head "defn") 0)
                                         (= (.indexOf head "defmacro") 0))
                                 at (or (if (and fn? (>= (vs.core/alength forms) 3))
                                          (loop [i 2]
                                            (if (< i (vs.core/alength forms))
                                              (if
                                                (= (cst/cst-type (vs.core/aget forms i))
                                                   "vector")
                                                (inc (vs.core/aget fidx i))
                                                (recur (inc i)))
                                              nil))
                                          nil) (inc (vs.core/aget fidx 1)))]
                             (cst/cst-splice-children d at 0 kids))))
                       (-splice-def src start end
                                    (format-form (cst/cst-to-string d))))
                     :else
                     (throw (ex-info (str "src! insert!: unknown position \""
                                          position
                                          "\" (use before/after/body-start/body-end)")
                                     {})))
                   cause))))))

(defn insert-in!
  "src! insert! at a path (insertIn): new-src's one form, with the comments written above it, spliced in as the
   sibling before / after the node at `path` inside def `anchor` — the edit a def that is one big form needs (a
   wasm-DSL module's quoted `module-form`, whose new member is a new element of the module's list, which a top-level
   insert! cannot reach and a path replace cannot add). The new lines take the node's own indentation (the formatter
   leaves a quoted list's layout as it stands), and `before` goes above the comment lines that sit directly over the
   node, so they stay with it. Answers the new full source"
  [reg key anchor path position new-src cause]
  (let [row (find-def-row reg key anchor)]
    (if (nil? row)
      (throw (ex-info (str "src! insert!: anchor def \"" anchor "\" not found")
                      {}))
      nil)
    (if (or (= position "before") (= position "after"))
      nil
      (throw (ex-info (str "src! insert!: at a path the position is before or after, not \""
                           position "\"") {})))
    (parse-fragment new-src)
    (let [src (entry-source reg key)
          start (vs.core/aget row 3)
          end (vs.core/aget row 4)
          d (cst/form-at (cst/parse (.slice src start end)) 0)
          chain (-edit-chain d path)]
      (if (nil? chain)
        (throw (ex-info (str "src! insert!: path [" (path-str path)
                             "] not found in " anchor) {}))
        nil)
      (let [[parent idx _] (vs.core/aget chain (dec (vs.core/alength chain)))
            ;; the node's indentation: the whitespace on its own line before it
            lead (if (> idx 0) (cst/cst-child-at parent (dec idx)) nil)
            lead-raw (if (and (some? lead) (= (cst/cst-type lead) "ws"))
                       (str (cst/cst-raw lead))
                       "")
            nl (-last-byte lead-raw 10)
            indent (if (>= nl 0) (.slice lead-raw (inc nl)) lead-raw)
            at (if (= position "after")
                 (inc idx)
                 (-comment-run-start parent idx))
            lines (str/split-lines (str/trim new-src))
            text (str/join "\n"
                           (map-indexed (fn [i l]
                                          (if (or (= i 0) (= (str/trim l) ""))
                                            l
                                            (str indent l))) lines))
            fr (cst/parse text)
            n (cst/cst-child-count fr)
            kids (vs.core/make-array 0)]
        (if (= position "after")
          (do
            (vs.core/conj! kids (cst/mk-newline parent))
            (vs.core/conj! kids (cst/mk-ws indent parent)))
          nil)
        (loop [i 0]
          (if (< i n)
            (do
              (vs.core/conj! kids (cst/cst-child-at fr i))
              (recur (inc i)))
            nil))
        (if (= position "before")
          (do
            (vs.core/conj! kids (cst/mk-newline parent))
            (vs.core/conj! kids (cst/mk-ws indent parent)))
          nil)
        (cst/cst-splice-children parent at 0 kids)
        (commit! reg key
                 (-splice-def src start end (format-form (cst/cst-to-string d)))
                 cause)))))

(defn undo!
  "src! undo! (popUndo): restores the version on top of the entry's undo stack as a new version, and pops it — a
   second undo! goes one further back. Answers the restored version number"
  [reg key]
  (let [e (entry reg key)
        stack (:undo e)]
    (if (empty? stack)
      (throw (ex-info (str "no undo history for " (or (:ns e) (:file e))) {:vs.src/no-undo true}))
      nil)
    (let [p (peek stack)
          src (if (nil? (:file e))
                nil
                (let [t (jf/-hread (-version-path (-entry-dir reg (:file e)) p))] (if (number? t) nil t)))]
      (if (nil? src)
        (throw (ex-info (str "no undo history for " (or (:ns e) (:file e)) " (the source of v" p " is not kept)")
                        {:vs.src/no-undo true}))
        nil)
      (commit! reg key src (str "undo! (restores v" p ")") (pop stack) false)
      p)))

;; ── names: find / refs / callers / rename ─────────────────────────────────────────────────────────────────────────
;; The scans read an index in place: -find finds the pattern, the bytes around a hit say whether it is a name
;; row's text, and only a hit's row is sliced — a compiled program frees nothing, and an index row is ~40 bytes, so a
;; per-row parse of a project's indexes (vs/src: ~1M rows) does not fit the slab.

(defn -t-positions
  "the start of every T row of an index, in order (an array)"
  [index]
  (let [out (vs.core/make-array 0)]
    (if (= (.indexOf index "T\t") 0) (vs.core/conj! out 0) nil)
    (loop [from 0]
      (let [p (-find index "\nT\t" from)]
        (if (nil? p) out (do (vs.core/conj! out (inc p)) (recur (inc p))))))))

(defn -label-at
  "the def label of the T row last before byte p (nil when there is none, or it is empty)"
  [index tpos p]
  (let [k (loop [lo 0 hi (dec (vs.core/alength tpos)) best -1]
            (if (> lo hi)
              best
              (let [mid (quot (+ lo hi) 2)]
                (if (< (vs.core/aget tpos mid) p) (recur (inc mid) hi mid) (recur lo (dec mid) best)))))]
    (if (< k 0)
      nil
      (let [st (+ (vs.core/aget tpos k) 2)
            l (.slice index st (-line-end index st))]
        (if (= l "") nil (-unesc l))))))

(defn -n-fields
  "the fields of the N row starting at byte rs: [type text start line col call-start call-end] (an array)"
  [index rs]
  (-fields (.slice index (+ rs 2) (-line-end index rs))))

(defn -scan-bare!
  "calls (f rs ns-part) for every symbol row (N s) of index whose text's part after its last / is `bare`; rs the row's
   first byte, ns-part the text before that / (nil when there is none)"
  [index bare f]
  (let [bl (.-length bare) n (.-length index)]
    (if (= bl 0)
      nil
      (loop [from 0]
        (let [p (-find index bare from)]
          (if (nil? p)
            nil
            (let [after (+ p bl)
                  b-after (if (< after n) (.charCodeAt index after) 10)
                  b-before (if (> p 0) (.charCodeAt index (dec p)) 10)]
              (if (and (= b-after 9) (or (= b-before 9) (= b-before 47)))
                (let [rs (-line-start index p)]
                  (if (and (= (.charCodeAt index rs) 78) (= (.charCodeAt index (+ rs 1)) 9)
                           (= (.charCodeAt index (+ rs 2)) 115) (= (.charCodeAt index (+ rs 3)) 9)
                           (>= p (+ rs 4))
                           (= (-find index "\t" (+ rs 4)) after))
                    (do (cond (= p (+ rs 4)) (f rs nil)
                              (= b-before 47) (f rs (let [x (.slice index (+ rs 4) (dec p))] (if (= x "") nil x)))
                              :else nil)
                        (recur (inc (-line-end index p))))
                    (recur after)))
                (recur after)))))))))

(defn -aliases
  "the aliases entry e's ns form gives target-ns, and whether it :refers it (_collectAliases) — [alias-set refer?]"
  [e target-ns]
  (let [as (atom #{}) refer (atom false)]
    (if (nil? target-ns)
      nil
      (each-row (:index e) "R"
                (fn [f]
                  (if (= (-unesc (-field f 0)) target-ns)
                    (do (doseq [a (str/split (-unesc (-field f 1)) #" ")]
                          (if (= a "") nil (swap! as conj a)))
                        (if (= (-field f 2) "1") (reset! refer true) nil))
                    nil))))
    [@as @refer]))

(defn -ref-kind
  "does a symbol whose text has ns-part (nil: none) refer to target (refsInEntries' rules)? nil, :qualified or :bare"
  [ns-part target-ns e-ns aliases refer]
  (if (nil? target-ns)
    :bare
    (cond (= ns-part target-ns) :qualified
          (and (not (nil? ns-part)) (contains? aliases ns-part)) :qualified
          (and (nil? ns-part) (= e-ns target-ns)) :bare
          (and (nil? ns-part) refer) :bare
          :else nil)))

(defn -scan-refs!
  "calls (f rs fields kind) for every reference to target in entry e (kind :qualified or :bare)"
  [e target f]
  (let [[tns bare] (let [i (-last-byte target 47)]
                     (if (<= i 0) [nil target] [(.slice target 0 i) (.slice target (inc i))]))
        [aliases refer] (-aliases e tns)]
    (-scan-bare! (:index e) bare
                 (fn [rs ns-part]
                   (let [kind (-ref-kind ns-part tns (:ns e) aliases refer)]
                     (if (nil? kind) nil (f rs kind)))))))

(defn find-each
  "calls (f [file line col def match]) for every symbol and keyword of the entries whose text holds pattern, ASCII
   case-insensitively (findInEntries), in entry order then source order"
  [reg keys pattern f]
  (let [pl (-ascii-lower pattern) pn (.-length pl)]
    (doseq [k keys]
      (let [e (entry reg k)
            index (:index e)
            lc (-ascii-lower index)
            tpos (atom nil)]
        (loop [from 0]
          (let [p (-find lc pl from)]
            (if (nil? p)
              nil
              (let [rs (-line-start lc p)]
                (if (and (= (.charCodeAt lc rs) 110) (= (.charCodeAt lc (+ rs 1)) 9) (>= p (+ rs 4))
                         (<= (+ p pn) (-find lc "\t" (+ rs 4))))
                  (let [fs (-n-fields index rs)]
                    (if (nil? @tpos) (reset! tpos (-t-positions index)) nil)
                    (f [(:file e) (-int (-field fs 3)) (-int (-field fs 4)) (-label-at index @tpos rs)
                        (-unesc (-field fs 1))])
                    (recur (inc (-line-end lc p))))
                  (recur (inc (-line-end lc p))))))))))))

(defn refs-each
  "calls (f [file line col def qualified?]) for every reference to target (\"ns/name\" or a bare name) in the entries
   (refsInEntries)"
  [reg keys target f]
  (doseq [k keys]
    (let [e (entry reg k)
          tpos (atom nil)]
      (-scan-refs! e target
                   (fn [rs kind]
                     (let [fs (-n-fields (:index e) rs)]
                       (if (nil? @tpos) (reset! tpos (-t-positions (:index e))) nil)
                       (f [(:file e) (-int (-field fs 3)) (-int (-field fs 4)) (-label-at (:index e) @tpos rs)
                           (= kind :qualified)])))))))

(defn callers-each
  "calls (f [file line col def call-form]) for every call of target — a reference in a list's (or #(…)'s) first
   position (callersInEntries); line/col and the preview those of the call form (80 UTF-16 units, else 77 + ...)"
  [reg keys target f]
  (doseq [k keys]
    (let [e (entry reg k)
          index (:index e)
          tpos (atom nil)
          hits (vs.core/make-array 0)]
      ;; [call-start call-end label] per call, in source order; the call form is inside the head symbol's top-level
      ;; form, so its def label is the symbol row's
      (-scan-refs! e target
                   (fn [rs kind]
                     (let [fs (-n-fields index rs)]
                       (if (= (-field fs 5) "")
                         nil
                         (do (if (nil? @tpos) (reset! tpos (-t-positions index)) nil)
                             (vs.core/conj! hits (-int (-field fs 5)))
                             (vs.core/conj! hits (-int (-field fs 6)))
                             (vs.core/conj! hits (-label-at index @tpos rs)))))))
      (if (> (vs.core/alength hits) 0)
        (let [src (entry-source reg k)
              pos (-pos-new)]
          (loop [i 0]
            (if (< i (vs.core/alength hits))
              (let [cs (vs.core/aget hits i)
                    text (.slice src cs (vs.core/aget hits (inc i)))]
                (-pos-advance! pos src cs)
                (f [(:file e) (vs.core/aget pos 1) (vs.core/aget pos 2) (vs.core/aget hits (+ i 2))
                    (if (> (-u16-len text) 80) (str (-u16-prefix text 77) "...") text)])
                (recur (+ i 3)))
              nil)))
        nil))))

(defn -collect [each reg keys x]
  (let [out (vs.core/make-array 0)] (each reg keys x (fn [r] (vs.core/conj! out r))) (vec out)))

(defn find-in "find-each's results, a vector" [reg keys pattern] (-collect find-each reg keys pattern))
(defn refs-in "refs-each's results, a vector" [reg keys target] (-collect refs-each reg keys target))
(defn callers-in "callers-each's results, a vector" [reg keys target] (-collect callers-each reg keys target))

(defn rename-in!
  "renames target (\"ns/name\") to new-name in every entry: the def and every reference refs finds (renameInEntries),
   an alias or ns qualifier kept. Answers {:renamed n :keys [touched entry keys]}"
  [reg keys target new-name]
  (let [total (atom 0) touched (vs.core/make-array 0)]
    (doseq [k keys]
      (let [e (entry reg k)
            spots (vs.core/make-array 0)]
        (-scan-refs! e target
                     (fn [rs kind]
                       (let [fs (-n-fields (:index e) rs)]
                         (vs.core/conj! spots (-int (-field fs 2)))
                         (vs.core/conj! spots (-unesc (-field fs 1))))))
        (if (> (vs.core/alength spots) 0)
          (let [src (entry-source reg k)
                out (vs.core/make-array 0)
                end (loop [i 0 pos 0]
                      (if (< i (vs.core/alength spots))
                        (let [start (vs.core/aget spots i)
                              text (vs.core/aget spots (inc i))
                              slash (-last-byte text 47)]
                          (vs.core/conj! out (.slice src pos start))
                          (vs.core/conj! out (if (> slash 0) (str (.slice text 0 slash) "/" new-name) new-name))
                          (recur (+ i 2) (+ start (.-length text))))
                        pos))]
            (vs.core/conj! out (.slice src end))
            (swap! total + (quot (vs.core/alength spots) 2))
            ;; within the budget the touched files are indexed now; past it, on their next read
            (commit! reg k (-join out) (str "src! rename! " target " -> " new-name) nil
                     (> (+ @(:parsed reg) (.-length src)) (:budget reg)))
            (vs.core/conj! touched k))
          nil)))
    {:renamed @total :keys (vec touched)}))

;; ── overview / history ────────────────────────────────────────────────────────────────────────────────────────────

(defn ns-from-path
  "src_cmd.js's nsFromPath: a path relative to cwd, a leading src/ lib/ test/ dropped, the extension dropped, / -> ."
  [rel]
  (let [s (cond (= (.indexOf rel "src/") 0) (.slice rel 4)
                (= (.indexOf rel "lib/") 0) (.slice rel 4)
                (= (.indexOf rel "test/") 0) (.slice rel 5)
                :else rel)
        b (-basename s)
        dot (-last-byte b 46)
        s (if (> dot 0) (.slice s 0 (- (.-length s) (- (.-length b) dot))) s)]
    (str/replace s "/" ".")))

(defn overview-of
  "per entry: {:key :ns :file :defs [{:name :type :arity :line :doc}]} (overviewOfEntries); :arity nil, or a string of
   the arity numbers"
  [reg keys]
  (vec (map (fn [k]
              (let [e (entry reg k)]
                {:key k :ns (:ns e) :file (:file e)
                 :defs (vec (map (fn [r] {:name (vs.core/aget r 1) :type (vs.core/aget r 0)
                                          :arity (if (= (vs.core/aget r 6) "~") nil (vs.core/aget r 6))
                                          :line (vs.core/aget r 5) :doc (vs.core/aget r 7)})
                                 (vec (form-rows reg k))))}))
            keys)))

(defn -log-rows
  "the version log of a file: [{:version :at :cause :kept? :defs {name [start end]}}], oldest first"
  [reg abs]
  (let [dir (-entry-dir reg abs)
        t (if (nil? dir) 1 (jf/-hread (str dir "/log")))]
    (if (number? t)
      []
      (let [out (vs.core/make-array 0)]
        (doseq [line (str/split t #"\n")]
          (if (= line "")
            nil
            (let [f (-fields line)
                  defs (atom {})]
              (doseq [rec (str/split (-field f 4) #"\u001e")]
                (if (= rec "")
                  nil
                  (let [p (str/split rec #"\u001f")]
                    (if (contains? @defs (nth p 0))
                      nil
                      (swap! defs assoc (nth p 0) [(-int (nth p 1)) (-int (nth p 2))])))))
              (vs.core/conj! out {:version (-int (-field f 0)) :at (-int (-field f 1)) :cause (-unesc (-field f 2))
                          :kept? (= (-field f 3) "1") :defs @defs}))))
        (vec out)))))

(defn history-of
  "the versions of an entry's file, newest first: [{:version :at :cause :preview}] — the preview the version's
   source (first 120 characters, newlines as \\n, as historyOfNs printed it), or for def `nm` the def's text at
   that version, listed only where it changed (nil `nm`: every version)"
  [reg key nm]
  (let [e (entry reg key)
        rows (if (nil? (:file e)) [] (-log-rows reg (:file e)))
        dir (if (nil? (:file e)) nil (-entry-dir reg (:file e)))
        ;; a version's source: its v<N> file (written when the version was made, or — for the version before a file's
        ;; first write — by that write), else the entry's own when it is the current version
        src-of (fn [r] (let [t (if (nil? dir) 1 (jf/-hread (-version-path dir (:version r))))]
                         (if (number? t)
                           (if (= (:version r) (:version e)) (entry-source reg key) nil)
                           t)))
        preview (fn [s] (str/replace (-u16-prefix s 120) "\n" "\\n"))
        out (vs.core/make-array 0)]
    (loop [rs (seq rows) prev ::none]
      (if (nil? rs)
        nil
        (let [r (first rs)
              src (src-of r)
              text (if (nil? nm)
                     src
                     (let [se (get (:defs r) nm)]
                       (if (or (nil? se) (nil? src)) nil (.slice src (nth se 0) (nth se 1)))))]
          (if (or (nil? nm) (and (not (nil? text)) (not (= text prev))))
            (vs.core/conj! out {:version (:version r) :at (:at r) :cause (:cause r)
                        :preview (if (nil? text) "(source not kept)" (preview text))})
            nil)
          (recur (next rs) (if (nil? text) prev text)))))
    (vec (reverse (vec out)))))

;; ── ET timestamps (the history's clock; the repository reports times in US Eastern) ───────────────────────────────

(defn -civil
  "[year month day] of a count of days since 1970-01-01 (Hinnant's civil_from_days)"
  [z]
  (let [z (+ z 719468)
        era (quot (if (>= z 0) z (- z 146096)) 146097)
        doe (- z (* era 146097))
        yoe (quot (- doe (quot doe 1460) (- (quot doe 36524)) (quot doe 146096)) 365)
        y (+ yoe (* era 400))
        doy (- doe (- (+ (* 365 yoe) (quot yoe 4)) (quot yoe 100)))
        mp (quot (+ (* 5 doy) 2) 153)
        d (inc (- doy (quot (+ (* 153 mp) 2) 5)))
        m (if (< mp 10) (+ mp 3) (- mp 9))]
    [(if (<= m 2) (inc y) y) m d]))

(defn -days
  "days since 1970-01-01 of a civil date (Hinnant's days_from_civil)"
  [y m d]
  (let [y (if (<= m 2) (dec y) y)
        era (quot (if (>= y 0) y (- y 399)) 400)
        yoe (- y (* era 400))
        doy (+ (quot (+ (* 153 (if (> m 2) (- m 3) (+ m 9))) 2) 5) (dec d))
        doe (+ (* yoe 365) (quot yoe 4) (- (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn -nth-sunday
  "day-of-month of the k-th Sunday of a month (k 1-based)"
  [y m k]
  (let [dow (mod (+ 4 (-days y m 1)) 7)]   ;; 1970-01-01 was a Thursday (4)
    (+ 1 (mod (- 7 dow) 7) (* 7 (dec k)))))

(defn -pad2 [n] (if (< n 10) (str "0" n) (str n)))

(defn et-time
  "epoch ms as US Eastern wall time, `YYYY-MM-DD HH:MM:SS ET` — DST from the second Sunday of March 2:00 EST to
   the first Sunday of November 2:00 EDT (07:00 / 06:00 UTC)"
  [ms]
  (let [day (quot ms 86400000)
        [y _ _] (-civil day)
        dst-start (+ (* 86400000 (-days y 3 (-nth-sunday y 3 2))) (* 7 3600000))
        dst-end (+ (* 86400000 (-days y 11 (-nth-sunday y 11 1))) (* 6 3600000))
        off (if (and (>= ms dst-start) (< ms dst-end)) -4 -5)
        t (+ ms (* off 3600000))
        tday (quot t 86400000)
        [yy mm dd] (-civil tday)
        secs (quot (- t (* tday 86400000)) 1000)]
    (str yy "-" (-pad2 mm) "-" (-pad2 dd) " " (-pad2 (quot secs 3600)) ":" (-pad2 (quot (mod secs 3600) 60)) ":"
         (-pad2 (mod secs 60)) " ET")))

;; ── the runtime-bound API (installSrcApi: src, src-defs, src-raw, src!) ──────────────────────────────────────────
;; What --eval's expression calls (vs.src-eval binds these over its registry as the user namespace's vars). Names may
;; be symbols, strings or keywords; a path's keyword segment is its text (:host -> ":host").

(defn -name-str [x] (if (or (symbol? x) (keyword? x)) (str x) x))

(defn -path-seg [x] (if (or (symbol? x) (keyword? x)) (str x) x))

(defn -split-fqn
  "[ns name] of \"ns/name\", or nil"
  [s]
  (if (string? s)
    (let [i (-last-byte s 47)] (if (<= i 0) nil [(.slice s 0 i) (.slice s (inc i))]))
    nil))

(defn key-of-ns
  "the key of the registry entry of namespace nsn, or nil"
  [reg nsn]
  (let [m (entries reg)]
    (if (and (contains? m nsn) (= (:ns (get m nsn)) nsn))
      nsn
      (some (fn [[k e]] (if (= (:ns e) nsn) k nil)) m))))

(defn -ns-key! [reg nsn who]
  (or (key-of-ns reg nsn) (throw (ex-info (str who ": no source registered for ns \"" nsn "\"") {}))))

(defn -src-args
  "[ns name path] of src's arguments: (ns name & path) or (\"ns/name\" & path)"
  [args]
  (let [a0 (-name-str (first args))
        sp (-split-fqn a0)]
    (if (nil? sp)
      [a0 (-name-str (second args)) (vec (map -path-seg (drop 2 args)))]
      [(nth sp 0) (nth sp 1) (vec (map -path-seg (rest args)))])))

(defn src
  "(src ns name & path) · (src \"ns/name\" & path): the def (or the node at path) trimmed"
  [reg args]
  (let [[nsn nm path] (-src-args args)]
    (read-at reg (-ns-key! reg nsn "src") nm path)))

(defn src-raw
  "src, untrimmed (readRawAt)"
  [reg args]
  (let [[nsn nm path] (-src-args args)]
    (read-raw-at reg (-ns-key! reg nsn "src-raw") nm path)))

(defn src-defs
  "the def names of namespace nsn ([] when it is not registered)"
  [reg nsn]
  (let [k (key-of-ns reg (-name-str nsn))] (if (nil? k) [] (list-defs reg k))))

(def -bang-verbs ["assoc-in" "assoc" "dissoc" "update-in" "replace"])

(defn -as-verb
  "the verb a src! first argument names (a symbol's name or a string), or nil"
  [x]
  (let [s (cond (symbol? x) (name x) (string? x) x :else nil)]
    (if (and (not (nil? s)) (some (fn [v] (= v s)) -bang-verbs)) s nil)))

(defn src!
  "the verb form — (src! 'assoc-in ['ns/name & path] value) · 'assoc · 'replace · (src! 'dissoc ['ns/name & path]) ·
   (src! 'update-in ['ns/name & path] f & args) — or the positional one — (src! ns name path new-src) · (src! ns
   name) removes the def · (src! \"ns/name\" path new-src) · (src! \"ns/name\"). A value that is not a source string
   is printed with opts' :pr-str; update-in reads the node with :read-string. Answers the new full source"
  [reg opts args]
  (let [verb (-as-verb (first args))]
    (if (not (nil? verb))
      (let [pv (vec (second args))]
        (if (empty? pv) (throw (ex-info (str "src! " verb ": path vector needs at least ns/name") {})) nil)
        (let [fqn (-name-str (first pv))
              sp (-split-fqn fqn)]
          (if (nil? sp)
            (throw (ex-info (str "src! " verb ": expected \"ns/name\" as first path element, got \"" fqn "\"") {}))
            nil)
          (let [key (-ns-key! reg (nth sp 0) "src!")
                nm (nth sp 1)
                path (vec (map -path-seg (rest pv)))
                cause (str "src! " verb " " nm (if (empty? path) "" (str " at [" (path-str path) "]")))]
            (cond
              (= verb "dissoc") (write-at! reg key nm path nil cause)
              (= verb "update-in")
              (let [f (nth args 2)
                    v (apply f ((:read-string opts) (read-raw-at reg key nm path)) (drop 3 args))]
                (write-at! reg key nm path ((:pr-str opts) v) cause))
              :else
              (let [v (nth args 2)]
                (write-at! reg key nm path (if (string? v) v ((:pr-str opts) v)) cause))))))
      (let [a0 (-name-str (first args))
            sp (-split-fqn a0)
            n (count args)
            [nsn nm path new-src remove?]
            (if (and (not (nil? sp)) (or (= n 1) (sequential? (second args))))
              [(nth sp 0) (nth sp 1) (if (= n 1) [] (second args)) (if (> n 2) (nth args 2) nil) (= n 1)]
              [a0 (-name-str (second args)) (if (> n 2) (nth args 2) []) (if (> n 3) (nth args 3) nil) (= n 2)])
            key (-ns-key! reg nsn "src!")
            path (vec (map -path-seg (or path [])))]
        (if (and (not remove?) (not (nil? new-src)) (not (string? new-src)))
          (throw (ex-info (if (empty? path)
                            "src!: whole-def replace requires a source string"
                            "src!: replace requires a source-string fragment")
                          {}))
          nil)
        (write-at! reg key nm (if remove? [] path) (if remove? nil new-src)
                   (str "src! " (if (or remove? (nil? new-src)) "remove " "replace ") nm
                        (if (or remove? (empty? path)) "" (str " at [" (path-str path) "]"))))))))

(defn -ns-arg
  "[ns name path] of (f 'ns) · (f 'ns/name & path) · (f \"ns/name\" & path) — name nil for a bare ns"
  [args]
  (let [a0 (-name-str (first args))
        sp (-split-fqn a0)]
    (if (nil? sp) [a0 nil []] [(nth sp 0) (nth sp 1) (vec (map -path-seg (rest args)))])))

(defn src-save!
  "(src-save! 'ns) · (src-save! 'ns true): writes the namespace's buffer to its file (true: over a file changed on
   disk since). Answers {:file :saved? :version}"
  [reg args]
  (let [[nsn _ _] (-ns-arg args)]
    (save! reg (-ns-key! reg nsn "src-save!") (true? (second args)))))

(defn src-revert!
  "(src-revert! 'ns): discards the namespace's unsaved buffer (the file's bytes a new version)"
  [reg args]
  (let [[nsn _ _] (-ns-arg args)]
    (revert! reg (-ns-key! reg nsn "src-revert!"))))

(defn src-dirty
  "the namespaces (or files) whose buffers are not saved"
  [reg]
  (vec (map (fn [k] (or (:ns (entry reg k)) (:file (entry reg k)))) (dirty-keys reg))))

(defn src-eval-text
  "(src-eval 'ns/name & path) · (src-eval 'ns): the text evaluating it means (eval-text) — the def's form (or the
   node at path) after the buffer's ns form, or the whole buffer"
  [reg args]
  (let [[nsn nm path] (-ns-arg args)]
    (eval-text reg (-ns-key! reg nsn "src-eval") nm path)))
