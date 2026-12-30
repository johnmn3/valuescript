(ns vs.toolchain.session
  "vs.toolchain.session — the build side of THE SESSION's start (toolchain/session-start.vs; the port of
   toolchain/session-start.py's partition, caches and harvest, build-as-library item 8 / BUILD-CUTOVER C9):

     * THE RECORDS RULES the partition reads — a name's directory (esc / unesc), a source's top-level forms
       (split-forms), a record's digest with its provenance lines left out (record-digest), a `built/` stamp's digest
       with THE MACRO EDGE (stamp-digest, resolve-dep), the deps-first order (order-defs) — each records.py's
       function of the same name, byte for byte in what it decides;
     * THE PARTITION of the startup set against the current sources: installable (fresh), drop-hc (builtin, the
       template's member serves it), stale with its reason; harvest's closure over the `built/` stamps;
     * THE CACHES' keys: a source's form digests (`forms-<sha256>.digests`) and the install bundle's
       (`bundle-<sha256>[-t].vsrb`, over the fresh set's names and record digests and records.py's own bytes), and
       whether the builder's boot reads the bundle's tag 9 (its .names sidecar lists program/iltmpl);
     * THE HARVEST'S REQUEST STREAM: `<op> <id> <n>\\n` + n bytes, the requests session-start.py sends THE SESSION —
       `inst` the bundle, per edited file its ns form and a `load`, then `dump` — and the records sequence after it;
     * the plan as Python's json.dumps printed it (indent 1, ensure_ascii).

   Bytes are strings of one character per byte (vs.file). A source's text forms (split-forms-text, ses.py's splitter)
   read code points: Python's str.isspace / str.isalnum decide there, both exact through Latin-1; past U+00FF a
   character counts as alphanumeric (it matters only to a character literal followed directly by such a character)."
  {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.sha256 :as sha]))

(def format-tag "session-start 1")

;; ── bytes and text ───────────────────────────────────────────────────────────────────────────────────────────────
;; A byte is read with the kernel's vs.core/rt-str-byte-at (-1 past the end), never `.charCodeAt` — host interop at
;; ~2 µs a call (MEASURED 2026-11-24: a .charCodeAt loop over the 2,770 vs.core records, 5.1 s).

(defn- at?
  "does t hold k at position p?"
  [t p k]
  (let [e (+ p (count k))] (and (<= e (count t)) (= (subs t p e) k))))

(defn starts? [t k] (at? t 0 k))

(declare byte1)

(defn- find-str
  "the first position >= p of the bytes sub in t, or -1 (the kernel's own search, vs.core/rt-str-find, as read-line
   finds its newline)"
  [t sub p]
  (if (>= p (count t)) -1 (let [r (vs.core/rt-str-find t sub p)] (if (nil? r) -1 r))))

(defn- index-of "the first position >= p of byte c in t, or -1" [t c p] (find-str t (byte1 c) p))

(defn- last-index-of
  "the last position of byte c in t, or -1"
  [t c]
  (loop [i (dec (count t))] (cond (< i 0) -1 (= (vs.core/rt-str-byte-at t i) c) i :else (recur (dec i)))))

(defn has-byte? [t c from] (>= (index-of t c from) 0))

(defn index-of-byte "the first position >= p of byte c in t, or -1" [t c p] (index-of t c p))

(defn byte-string "the one-byte string of byte c" [c] (byte1 c))

(defn last-index-of-byte "the last position of byte c in t, or -1" [t c] (last-index-of t c))

(defn parse-uint "the value of a run of ASCII digits, nil for anything else (an empty run included)" [x]
  (when (and (string? x) (pos? (count x)) (every? (fn [i] (<= 48 (vs.core/rt-str-byte-at x i) 57)) (range (count x))))
    (reduce (fn [v i] (+ (* 10 v) (- (vs.core/rt-str-byte-at x i) 48))) 0 (range (count x)))))

(defn sort-bytes "the strings of v in byte order (Python's sorted over these names and digests)" [v] (vec (sort v)))

(defn split-on
  "t's pieces between the bytes c, every piece kept (bytes.split(c): a trailing c leaves an empty last piece)"
  [t c]
  (loop [p 0 out []]
    (let [i (index-of t c p)]
      (if (< i 0) (conj out (subs t p)) (recur (inc i) (conj out (subs t p i)))))))

(defn text-lines
  "the lines of a file as Python's text-mode iteration yields them, each without its newline (no empty last line)"
  [t]
  (let [ls (split-on t 10)] (if (= "" (peek ls)) (pop ls) ls)))

(defn- py-space?
  "Python's str.isspace of code point c"
  [c]
  (or (<= 9 c 13) (= c 32) (<= 28 c 31) (= c 133) (= c 160) (= c 5760) (<= 8192 c 8202) (= c 8232) (= c 8233)
      (= c 8239) (= c 8287) (= c 12288)))

(defn- py-alnum?
  "Python's str.isalnum of code point c (Latin-1 exactly: letters, digits and the numeric superscripts and fractions)"
  [c]
  (cond (< c 128) (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122))
        (< c 192) (or (= c 170) (= c 178) (= c 179) (= c 181) (= c 185) (= c 186) (<= 188 c 190))
        (< c 256) (and (not= c 215) (not= c 247))
        :else true))

(defn- utf8-at
  "[code point, byte length] of the UTF-8 sequence at p of t"
  [t p]
  (let [n (count t) c (vs.core/rt-str-byte-at t p)
        k (cond (< c 128) 1 (< c 224) 2 (< c 240) 3 :else 4)
        k (if (> (+ p k) n) 1 k)]
    (if (= k 1)
      [c 1]
      (loop [i 1 v (bit-and c (cond (= k 2) 31 (= k 3) 15 :else 7))]
        (if (= i k) [v k] (recur (inc i) (+ (* v 64) (bit-and (vs.core/rt-str-byte-at t (+ p i)) 63))))))))

(defn universal-newlines
  "text as Python's text-mode read gives it: every \\r\\n and lone \\r a \\n"
  [t]
  (if (not (has-byte? t 13 0))
    t
    (let [n (count t)]
      (loop [i 0 s 0 out []]
        (cond (>= i n) (b/join-bytes (conj out (subs t s)))
              (= (vs.core/rt-str-byte-at t i) 13)
              (let [nl (and (< (inc i) n) (= (vs.core/rt-str-byte-at t (inc i)) 10))]
                (recur (if nl (+ i 2) (inc i)) (if nl (+ i 2) (inc i)) (conj out (subs t s i) "\n")))
              :else (recur (inc i) s out))))))

(def ^:private hex-digits "0123456789abcdef")

(defn- hex2 [c] (str (subs hex-digits (quot c 16) (inc (quot c 16))) (subs hex-digits (rem c 16) (inc (rem c 16)))))

(defn- hex-val "0-15 for a lowercase hex digit's byte, else -1" [c] (cond (<= 48 c 57) (- c 48) (<= 97 c 102) (- c 87) :else -1))

(defn join "os.path.join of a directory and a relative name" [d x] (if (= (subs d (max 0 (dec (count d)))) "/") (str d x) (str d "/" x)))

(defn- byte1 "the one-byte string of byte c" [c] (when (nil? @b/byte-state) (b/init-bytes!)) (b/byte-str c))

;; ── the records rules (records.py: esc, unesc, def_dir, sha, record_digest, resolve_dep, stamp_digest, order_defs,
;; split_forms) ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- safe? [c] (or (<= 97 c 122) (<= 48 c 57) (= c 46) (= c 95) (= c 45)))

(defn esc
  "a name half as its directory: bytes outside [a-z0-9._-] as %XX, a leading '.' too"
  [s]
  (b/join-bytes (map-indexed (fn [i _] (let [c (vs.core/rt-str-byte-at s i)]
                                      (if (and (safe? c) (not (and (= i 0) (= c 46)))) (subs s i (inc i)) (str "%" (hex2 c)))))
                          (range (count s)))))

(defn unesc
  "a directory name's bytes: every %xx (lowercase hex) the byte it names"
  [s]
  (let [n (count s)]
    (loop [p 0 out []]
      (let [i (find-str s "%" p)]
        (if (< i 0)
          (if (= p 0) s (b/join-bytes (conj out (subs s p))))
          (let [a (if (<= (+ i 3) n) (hex-val (vs.core/rt-str-byte-at s (inc i))) -1)
                b (if (<= (+ i 3) n) (hex-val (vs.core/rt-str-byte-at s (+ i 2))) -1)]
            (if (and (>= a 0) (>= b 0))
              (recur (+ i 3) (conj out (subs s p i) (byte1 (+ (* 16 a) b))))
              (recur (inc i) (conj out (subs s p (inc i)))))))))))

(defn split-name
  "[ns name] of a qualified name: at its first '/' past byte 0, else [\"_\" name]"
  [name]
  (let [i (if (starts? name "/") -1 (index-of name 47 1))]
    (if (> i 0) [(subs name 0 i) (subs name (inc i))] ["_" name])))

(defn def-dir [root name] (let [[ns n] (split-name name)] (join (join root (esc ns)) (esc n))))

(def ^:private hex-pairs (atom nil))

(defn sha
  "the sha256 of the bytes of s (a binary, hashed in place, or a byte string), lowercase hex (the kernel's digest,
   vs.toolchain.sha256's; its 32 bytes written as pairs from a table into one leaf; a binary's digest is a binary, read
   through its 32-byte view)"
  [s]
  (let [t (or @hex-pairs (reset! hex-pairs (mapv hex2 (range 256))))
        d (vs.core/rt-crypto-sha256 s)
        d (if (binary? d) (vs.core/rt-bin-str d) d)]
    (let [out (b/leaf 64)]
      (loop [i 0] (when (< i 32) (b/put-str out (* 2 i) (nth t (bit-and (vs.core/rt-str-byte-at d i) 255))) (recur (inc i))))
      out)))

;; the file system through the program runtime's WASI arms, as java/io/File.vs's host layer reaches it (a stat is the
;; filestat bytes or an errno). MEASURED 2026-11-24: `(java.io.File. p)` compiled in this tool's closure is an
;; `unreachable` (session-start's exists? was `call; local.set; unreachable`), so the arms are called here directly.
(defn exists? [p] (not (number? (wasi/path-filestat p))))

(defn dir? [p] (let [r (wasi/path-filestat p)] (and (not (number? r)) (= (vs.core/rt-str-byte-at r 16) 3))))

(defn u64 "the little-endian u64 at byte k of st" [st k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (vs.core/rt-str-byte-at st (+ k j)))))))

(defn- dirents
  "acc and the names in one fd_readdir buffer (a 24-byte dirent header — d_next u64 · d_ino u64 · d_namlen u32 ·
   d_type u8 — then the name) but . and ..: [names offset-of-the-last-complete-entry (-1: none)]"
  [acc buf]
  (let [n (count buf)]
    (loop [k 0 out acc last -1]
      (if (> (+ k 24) n)
        [out last]
        (let [nl (+ (vs.core/rt-str-byte-at buf (+ k 16)) (* 256 (vs.core/rt-str-byte-at buf (+ k 17))))]
          (if (> (+ k 24 nl) n)
            [out last]
            (let [x (subs buf (+ k 24) (+ k 24 nl))]
              (recur (+ k 24 nl) (if (or (= x ".") (= x "..")) out (conj out x)) k))))))))

(defn list-dir
  "the names in directory p (without . and ..), in the directory's own order; [] when it cannot be read"
  [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        acc
        (let [[acc last] (dirents acc r)]
          ;; a full buffer may hold more: read on from the last complete entry's d_next
          (if (or (< (count r) 16384) (< last 0)) acc (recur (u64 r last) acc)))))))

(defn mkdirs!
  "makes directory p and its missing parents"
  [p]
  (when (not (dir? p))
    (let [i (last-index-of p 47)]
      (when (> i 0) (mkdirs! (subs p 0 i)))
      (wasi/path-create-directory p)))
  nil)

(defn rename! "renames file a to b" [a b] (wasi/path-rename a b))

(def provenance ["layout " "load " "minter " "of " "order "])

(defn- line-end "the position of the newline ending the line at s, or the text's end" [t s]
  (let [e (find-str t "\n" s)] (if (< e 0) (count t) e)))

(defn- lines-starting
  "the start positions of t's lines (cut at its newlines) that begin with k, in order; nk is \"\\n\" + k"
  [t k nk]
  (loop [p 0 out (if (at? t 0 k) [0] [])]
    (let [i (find-str t nk p)]
      (if (< i 0) out (recur (inc i) (conj out (inc i)))))))

(defn record-digest
  "sha256 of a `record` file's bytes with its provenance lines (layout, load, minter, of, order) left out: the lines between them
   kept as runs of the text, joined by a newline as bytes.split / join leaves them"
  [raw]
  (let [n (count raw)
        starts (vec (sort (mapcat (fn [k] (lines-starting raw k (str "\n" k))) provenance)))]
    (if (empty? starts)
      (sha raw)
      (let [runs (loop [ss starts from 0 out []]
                   (if (empty? ss)
                     (if (< from 0) out (conj out (subs raw from)))
                     (let [s (first ss) e (line-end raw s)]
                       (recur (rest ss) (if (< e n) (inc e) -1) (if (> s from) (conj out (subs raw from (dec s))) out)))))]
        (sha (b/join-bytes (interpose "\n" runs)))))))

(defn resolve-dep
  "a dependency's text -> the definition whose record a stamp names: the name itself, a bare name vs.core's; nil"
  [root text]
  (let [cand (if (has-byte? text 47 1) text (str "vs.core/" text))]
    (when (exists? (str (def-dir root cand) "/record")) cand)))

(defn- deps-lines [root name]
  (let [dp (str (def-dir root name) "/deps")] (if (exists? dp) (text-lines (slurp dp)) [])))

(defn stamp-digest
  "the digest (12 hex) a `built/` stamp of dep carries: its record-digest — for a vs.macros definition, the digest of
   its closure within vs.macros (THE MACRO EDGE): `<name> <record-digest>\\n` for every vs.macros definition its deps
   reach, sorted. nil when dep has no record. memo: an atom of name -> digest (nil kept too)"
  [root dep memo]
  (if (contains? @memo dep)
    (get @memo dep)
    (let [rp (str (def-dir root dep) "/record")
          v (cond
              (not (exists? rp)) nil
              (not (starts? dep "vs.macros/")) (subs (record-digest (slurp rp)) 0 12)
              :else
              (let [seen (loop [seen #{dep} todo [dep]]
                           (if (empty? todo)
                             seen
                             (let [[seen todo] (reduce (fn [[seen todo] line]
                                                         (let [d (resolve-dep root line)]
                                                           (if (and d (starts? d "vs.macros/") (not (contains? seen d)))
                                                             [(conj seen d) (conj todo d)]
                                                             [seen todo])))
                                                       [seen (pop todo)] (deps-lines root (peek todo)))]
                               (recur seen todo))))]
                (subs (sha (b/join-bytes (map (fn [n] (str n " " (record-digest (slurp (str (def-dir root n) "/record"))) "\n"))
                                           (sort-bytes (vec seen)))))
                      0 12)))]
      (swap! memo assoc dep v)
      v)))

(defn order-defs
  "deps first (each definition after every dependency of the set it names), ties by name; a cycle's first member first"
  [root names]
  (let [deps (into {} (map (fn [n] [n (sort-bytes (deps-lines root n))]) names))]
    (loop [todo (sort-bytes (vec names)) stack [] state {} out []]
      (if (empty? stack)
        (if (empty? todo)
          out
          (let [n (first todo)]
            (if (contains? state n)
              (recur (rest todo) stack state out)
              (recur (rest todo) [[n (get deps n)]] (assoc state n 1) out))))
        (let [[n xs] (peek stack)]
          (if (empty? xs)
            (recur todo (pop stack) (assoc state n 2) (conj out n))
            (let [x (first xs) stack (conj (pop stack) [n (rest xs)])]
              (if (and (contains? deps x) (not (contains? state x)))
                (recur todo (conj stack [x (get deps x)]) (assoc state x 1) out)
                (recur todo stack state out)))))))))

(defn- backslash-before
  "the first backslash in t at or past p and before e, or -1 — searched within [p, e) only: a file of many strings and
   few backslashes (program_runtime.vs: 112,640 quotes, 160 backslash lines) made an unbounded search quadratic"
  [t p e]
  (if (< p e) (let [b (find-str (subs t p e) "\\" 0)] (if (>= b 0) (+ p b) -1)) -1))

(defn- string-end
  "the position past a string's closing quote, the string's body starting at p (records.py's scan: a backslash skips
   the byte after it); past n when it never closes"
  [t p n]
  (loop [p p]
    (let [q (find-str t "\"" p) b (backslash-before t p (if (< q 0) n q))]
      (cond (>= b 0) (recur (+ b 2))
            (< q 0) (inc (max p n))
            :else (inc q)))))

(defn split-forms
  "a source's top-level forms, as bytes (records.py split_forms: comments, strings, chars, brackets; a byte is a
   Latin-1 character to its space and alphanumeric tests). Comments and strings are crossed by search, the rest a byte
   at a time"
  [t]
  (let [n (count t)
        piece (fn [s e] (subs t s (min e n)))]
    (loop [i 0 depth 0 start -1 out []]
      (if (>= i n)
        (if (>= start 0) (conj out (subs t start)) out)
        (let [c (vs.core/rt-str-byte-at t i)]
          (cond
            ;; a run of letters, digits and `-./` starts a form or goes on in one, and says nothing else: walked by itself,
            ;; past the tests below and the loop's state. MEASURED 2026-12-27, usermanager's 96 files: 789 -> 348 ms
            (or (and (>= c 97) (<= c 122)) (and (>= c 45) (<= c 57)))
            (recur (loop [j (inc i)]
                     (if (and (< j n) (let [d (vs.core/rt-str-byte-at t j)] (or (and (>= d 97) (<= d 122)) (and (>= d 45) (<= d 57))))) (recur (inc j)) j))
                   depth (if (< start 0) i start) out)
            (= c 59) (recur (let [j (find-str t "\n" i)] (if (< j 0) n j)) depth start out)
            (= c 34) (let [st (if (< start 0) i start) j (string-end t (inc i) n)]
                       (if (= depth 0) (recur j depth -1 (conj out (piece st j))) (recur j depth st out)))
            (= c 92) (let [st (if (< start 0) i start)
                           j (loop [j (+ i 2)] (if (and (< j n) (py-alnum? (vs.core/rt-str-byte-at t j))) (recur (inc j)) j))]
                       (if (= depth 0) (recur j depth -1 (conj out (piece st j))) (recur j depth st out)))
            (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (inc depth) (if (< start 0) i start) out)
            (or (= c 41) (= c 93) (= c 125)) (if (and (= depth 1) (>= start 0))
                                                (recur (inc i) 0 -1 (conj out (subs t start (inc i))))
                                                (recur (inc i) (dec depth) start out))
            (or (= c 32) (= c 10) (= c 44) (py-space? c)) (if (and (= depth 0) (>= start 0))
                                          (recur (inc i) depth -1 (conj out (subs t start i)))
                                          (recur (inc i) depth start out))
            :else (recur (inc i) depth (if (< start 0) i start) out)))))))

(defn- cp-len
  "the byte length of the UTF-8 character at p (1 past the end or for a stray byte)"
  [t p n]
  (let [c (vs.core/rt-str-byte-at t p)
        k (cond (< c 128) 1 (< c 224) 2 (< c 240) 3 :else 4)]
    (if (> (+ p k) n) 1 k)))

(defn- cp-at "the code point at p" [t p] (if (< (vs.core/rt-str-byte-at t p) 128) (vs.core/rt-str-byte-at t p) (first (utf8-at t p))))

(defn- text-string-end
  "the position past a string's closing quote as ses.py's text scan finds it, the body starting at p: a backslash
   skips itself and the character after it; n when it never closes"
  [t p n]
  (loop [p p]
    (let [q (find-str t "\"" p) b (backslash-before t p (if (< q 0) n q))]
      (cond (>= b 0) (recur (if (< (inc b) n) (+ b 1 (cp-len t (inc b) n)) (inc b)))
            (< q 0) n
            :else (inc q)))))

(defn split-forms-text
  "a source's top-level forms as ses.py splits its text (session-start.py split_forms_text), each as its bytes: a
   comment runs through its newline, a string does not end a form, a character literal skips two characters.
   Comments and strings are crossed by search, the rest a character at a time"
  [t]
  (let [n (count t)
        piece (fn [s e] (subs t s (min e n)))]
    (loop [i 0 depth 0 start -1 out []]
      (if (>= i n)
        (if (>= start 0) (conj out (subs t start)) out)
        (let [c (cp-at t i) k (cp-len t i n)]
          (cond
            (= c 59) (recur (let [j (find-str t "\n" i)] (if (< j 0) n (inc j))) depth start out)
            (= c 34) (recur (text-string-end t (inc i) n) depth (if (< start 0) i start) out)
            (= c 92) (let [st (if (< start 0) i start)
                           j (if (< (inc i) n) (+ i 1 (cp-len t (inc i) n)) (inc i))
                           j (loop [j j] (if (and (< j n) (py-alnum? (cp-at t j))) (recur (+ j (cp-len t j n))) j))]
                       (if (= depth 0) (recur j depth -1 (conj out (piece st j))) (recur j depth st out)))
            (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (inc depth) (if (< start 0) i start) out)
            (or (= c 41) (= c 93) (= c 125)) (if (and (= depth 1) (>= start 0))
                                                (recur (inc i) 0 -1 (conj out (subs t start (inc i))))
                                                (recur (inc i) (dec depth) start out))
            (or (py-space? c) (= c 44)) (if (and (= depth 0) (>= start 0))
                                          (recur (+ i k) depth -1 (conj out (subs t start i)))
                                          (recur (+ i k) depth start out))
            :else (recur (+ i k) depth (if (< start 0) i start) out)))))))

;; ── a form's defined name (session-start.py DEF_HEAD, its backtracking order) ──────────────────────────────────────

(def def-words ["defn" "defn-" "def" "defmacro" "defonce" "defmulti" "deftype" "defrecord" "defprotocol"])

(defn- ws-len
  "the byte length of the whitespace character (Python's str.isspace) at p of t, 0 when none is there"
  [t p]
  (if (>= p (count t)) 0 (let [[c k] (utf8-at t p)] (if (py-space? c) k 0))))

(defn- skip-spaces [t p] (loop [p p] (let [k (ws-len t p)] (if (> k 0) (recur (+ p k)) p))))

(defn- run-end
  "the end of the run of characters from p that are neither whitespace nor (when brackets?) a bracket"
  [t p brackets?]
  (let [n (count t)]
    (loop [j p]
      (if (or (>= j n) (> (ws-len t j) 0)
              (and brackets? (let [c (vs.core/rt-str-byte-at t j)] (or (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125)))))
        j
        (recur (+ j (second (utf8-at t j))))))))

(defn- meta-ends
  "the ends of one `^…` metadata item and the whitespace after it at p, in the regex's order: a `{…}` map of one level
   of braces, then any run of non-whitespace"
  [t p]
  (let [n (count t)]
    (if (or (>= p n) (not= (vs.core/rt-str-byte-at t p) 94))
      []
      (let [q (inc p)
            m (when (and (< q n) (= (vs.core/rt-str-byte-at t q) 123))
                (loop [j (inc q)]
                  (cond (>= j n) nil
                        (= (vs.core/rt-str-byte-at t j) 125) (inc j)
                        (= (vs.core/rt-str-byte-at t j) 123) nil
                        :else (recur (inc j)))))
            s (run-end t q false)
            ok (fn [e] (when (and e (> (ws-len t e) 0)) (skip-spaces t e)))]
        (vec (remove nil? [(ok m) (when (> s q) (ok s))]))))))

(defn- name-at [t p] (let [e (run-end t p true)] (when (> e p) (subs t p e))))

(defn- after-meta
  "the name after any metadata items from p, trying another item before the name, as the regex's greedy * backtracks"
  [t p]
  (or (some (fn [q] (after-meta t q)) (meta-ends t p)) (name-at t p)))

(defn def-head
  "the name a top-level form defines — `(` · whitespace · a def word · whitespace · `^meta` items · the name — or nil
   (session-start.py DEF_HEAD, a str regex: its whitespace is Python's str.isspace). Matched at the form's start,
   leading whitespace allowed"
  [form]
  (let [n (count form) p (skip-spaces form 0)]
    (when (and (< p n) (= (vs.core/rt-str-byte-at form p) 40))
      (let [p (skip-spaces form (inc p))]
        (some (fn [w]
                (let [e (+ p (count w))]
                  (when (and (at? form p w) (> (ws-len form e) 0))
                    (after-meta form (skip-spaces form e)))))
              def-words)))))

(defn duplicate-defs
  "[[name [form index …]] …] for every name two top-level forms define, in first-definition order"
  [forms]
  (let [[order seen] (reduce (fn [[order seen] [i f]]
                               (let [nm (def-head f)]
                                 (cond (nil? nm) [order seen]
                                       (contains? seen nm) [order (update seen nm conj i)]
                                       :else [(conj order nm) (assoc seen nm [i])])))
                             [[] {}] (map-indexed vector forms))]
    (vec (keep (fn [nm] (let [ix (get seen nm)] (when (> (count ix) 1) [nm ix]))) order))))

(defn- heads-in
  "the names a form's text defines, itself or in a form inside it (`(when debug? (defn f …))`), the def word with its namespace or
   without (`(clojure.core/defn f …)`, as code after an in-ns writes it), each once; words in a string or a comment that read as a
   definition count as one"
  [form]
  (let [n (.-length form)]
    (reduce (fn [out [k at]]
              (loop [p 0 out out]
                (let [i (if (< p n) (vs.core/rt-str-find form k p) -1)]
                  (if (or (nil? i) (< i 0))
                    out
                    (let [h (def-head (str "(" (.slice form (+ i at) n)))] (recur (inc i) (if (nil? h) out (conj out h))))))))
            #{} [["(def" 1] ["(clojure.core/def" 14]])))

(defn twice-defined
  "the digests of those of a file's forms that define a name another of them defines too (heads-in)"
  [forms]
  (let [heads (mapv heads-in forms)
        n (frequencies (mapcat seq heads))]
    (set (keep (fn [[f hs]] (when (some (fn [h] (> (get n h) 1)) hs) (sha f))) (map vector forms heads)))))

(defn ns-form
  "the first top-level form that starts `(ns` and whitespace after its whitespace (str.lstrip), or nil. Any whitespace:
   MEASURED before (2026-12-19, usermanager's THE INCREMENTAL RUN): clojure.java.data and clojure.tools.macro write
   `(ns` with the name on the next line, read as no ns form, and the whole harvest of the program's libraries was refused"
  [forms]
  (first (filter (fn [f] (let [p (skip-spaces f 0)] (and (at? f p "(ns") (> (ws-len f (+ p 3)) 0)))) forms)))

;; ── the partition ────────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private odd-breaks (atom nil))

(defn- odd-break?
  "does t hold a line break other than \\n (\\r, \\v, \\f, \\x1c-\\x1e, U+0085, U+2028, U+2029)?"
  [t]
  (let [seps (or @odd-breaks
                 (reset! odd-breaks (vec (concat (map byte1 [13 11 12 28 29 30])
                                                 [(str (byte1 194) (byte1 133)) (str (byte1 226) (byte1 128) (byte1 168))
                                                  (str (byte1 226) (byte1 128) (byte1 169))]))))]
    (boolean (some (fn [x] (>= (find-str t x 0) 0)) seps))))

(defn- line-breaks
  "the lines of a record as Python's str.splitlines of its UTF-8 text cuts them (\\n, \\r\\n, \\r, \\v, \\f, \\x1c-\\x1e,
   U+0085, U+2028, U+2029) — split at its newlines when it holds no other break"
  [t]
  (if (not (odd-break? t))
    (text-lines t)
    (let [n (count t)]
      (loop [i 0 s 0 out []]
        (if (>= i n)
          (if (< s n) (conj out (subs t s)) out)
          (let [c (vs.core/rt-str-byte-at t i)
                k (cond (= c 13) (if (and (< (inc i) n) (= (vs.core/rt-str-byte-at t (inc i)) 10)) 2 1)
                        (or (= c 10) (= c 11) (= c 12) (<= 28 c 30)) 1
                        (and (= c 194) (< (inc i) n) (= (vs.core/rt-str-byte-at t (inc i)) 133)) 2
                        (and (= c 226) (< (+ i 2) n) (= (vs.core/rt-str-byte-at t (inc i)) 128)
                             (or (= (vs.core/rt-str-byte-at t (+ i 2)) 168) (= (vs.core/rt-str-byte-at t (+ i 2)) 169))) 3
                        :else 0)]
            (if (= k 0) (recur (inc i) s out) (recur (+ i k) (+ i k) (conj out (subs t s i))))))))))

;; `overflow throw`: THE OVERFLOW MODE a record was compiled under (type-system unit N; UN-one-number-system.md §2.4a) —
;; written only for a `--long-overflow throw` compile (vs.toolchain.records write, --overflow=throw), absent for the
;; default. It is a line of the record, not a provenance line, so record-digest and every stamp over it differ by mode.
(def header-keys {"name" :name "source" :source "span" :span "link" :link "overflow" :overflow "of" :of})

(def header-lines [["name " "\nname " :name] ["source " "\nsource " :source] ["span " "\nspan " :span] ["link " "\nlink " :link]
                   ["overflow " "\noverflow " :overflow] ["of " "\nof " :of]])

(defn read-record-header
  "{name source span link overflow of} of a record's text, from its header lines (the last line of a key wins; a value is
   the line's second space-separated field; :overflow nil for a record of the default mode). A record cut only at
   newlines is read at the keys' own lines"
  [raw]
  (if (odd-break? raw)
    (reduce (fn [r line]
              (if (or (starts? line "module ") (starts? line "leaf "))
                r
                (let [parts (split-on line 32) kw (get header-keys (first parts))]
                  (if (and (>= (count parts) 2) kw) (assoc r kw (second parts)) r))))
            {:name nil :source nil :span nil :link nil :overflow nil :of nil} (line-breaks raw))
    (reduce (fn [r [k nk kw]]
              (let [ss (lines-starting raw k nk)]
                (if (empty? ss)
                  r
                  (let [p (+ (peek ss) (count k)) e (line-end raw p) sp (find-str raw " " p)]
                    (assoc r kw (subs raw p (if (and (>= sp 0) (< sp e)) sp e)))))))
            {:name nil :source nil :span nil :link nil :overflow nil :of nil} header-lines)))

(defn collect
  "[names-in-order {name {:dir :record :record-sha :stamps :value?}}] for every record under the namespaces (:stamps the
   names in its built/ directory, nil when it has none; :value? — it has a value module, `kind=2`, code its load runs)"
  [root namespaces]
  (reduce (fn [acc ns]
            (let [nd (join root (esc ns))]
              (if (not (dir? nd))
                acc
                (reduce (fn [[order infos] sub]
                          (let [d (join nd sub) rp (join d "record")]
                            (if (not (exists? rp))
                              [order infos]
                              (let [raw (slurp rp) r (read-record-header raw) nm (:name r) bd (join d "built")]
                                [(if (contains? infos nm) order (conj order nm))
                                 (assoc infos nm {:dir d :record r :record-sha (record-digest raw)
                                                  :stamps (when (dir? bd) (list-dir bd))
                                                  :value? (>= (find-str raw " kind=2" 0) 0)})]))))
                        acc (sort-bytes (list-dir nd))))))
          [[] {}] namespaces))

(defn source-digests
  "the set of a source file's top-level form digests (split-forms), nil when the file is gone — cached on disk at
   <cache>/forms-<sha256 of the file>.digests (sorted, one a line)"
  [vsdir cache source]
  (let [p (join vsdir source)]
    (when (exists? p)
      (let [data (slurp p)
            key (join cache (str "forms-" (sha data) ".digests"))]
        (if (exists? key)
          (set (remove (fn [x] (= x "")) (mapcat (fn [l] (split-on l 32)) (split-on (slurp key) 10))))
          (let [dig (set (map sha (split-forms data)))
                tmp (str key ".tmp-" (System/currentTimeMillis))]
            (spit tmp (b/join-bytes (interpose "\n" (sort-bytes (vec dig)))))
            (rename! tmp key)
            dig))))))

(defn- with-rest-arms
  "a program's collected records with the rest arm of each function of several arities. `(defn f ([] …) ([a & r] …))` is two
   records: f, and its rest arm `\\x01vaf` under a namespace of that spelling, with no stamps of its own; the arm is f's code, so it
   carries f's. An arm with no f (a macro's: its record is the macro) is none of these. MEASURED before (2026-12-27, clout):
   instaparse.combinators-source/ord stood fresh without its arm, so an edited launch installed it with the arm unresolved,
   and clout.core/route-parser, which calls it as it loads, stayed nil: `No matching clause:`"
  [root namespaces [order infos]]
  (let [va (str (byte1 1) "va")
        [names arms] (collect root (map (fn [n] (str va n)) namespaces))]
    (reduce (fn [[order infos] nm]
              (if-let [f (get infos (subs nm 3))]
                [(conj order nm) (assoc infos nm (assoc (get arms nm) :stamps (:stamps f)))]
                [order infos]))
            [order infos] names)))

(defn- stamp-parts
  "[dependency digest12] of a `built/` stamp's file name `<esc dep>@<digest12>`"
  [f]
  (let [i (last-index-of f 64)] [(unesc (subs f 0 i)) (subs f (inc i))]))

(defn- span-digest "the digest of a span `sha256:<hex>`: the text after its first ':'" [s]
  (subs s (inc (index-of s 58 0))))

(defn partition-set
  "the startup set split by the records rules: {:infos :order :fresh :stale :builtin :stale-files :why}.
   builtin = link drop-hc; stale = a span not among its source's forms, a source gone, a stamp naming a deleted or
   older dependency — and with closure? every definition built against a stale one, transitively over the stamps;
   stale-files = the stale definitions' sources, deps first. vsdir: the tree the sources are read from.
   In passes, each a plain map: the records; every distinct stamp name parsed once; every distinct dependency's stamp
   digest once (the namespaces' own from their record digests, any other by stamp-digest); every source scanned once.
   mode: THE OVERFLOW MODE the set is read for, \"wrap\" (the default, and the five-argument call's) or \"throw\" — a
   record compiled under the other mode (its `overflow ` line: header-keys) is stale, whatever its span and stamps.
   own?: the tree is a program's own (vs run): a drop-hc record is one of its definitions as any other is, not a member the
   built-in core serves in its place, so there is no builtin; and a body with no span of its own (a protocol's method, a
   lifted closure) stands while the form it came from does (its `of ` line), and a function's rest arm stands or falls with
   the function (with-rest-arms). MEASURED before (2026-12-27): 393 records of the kept
   programs were never fresh, so each launch of those compiled them again"
  ([root vsdir namespaces cache closure?] (partition-set root vsdir namespaces cache closure? "wrap"))
  ([root vsdir namespaces cache closure? mode] (partition-set root vsdir namespaces cache closure? mode false))
  ([root vsdir namespaces cache closure? mode own?]
  (let [[order infos] (cond->> (collect root namespaces) own? (with-rest-arms root namespaces))
        builtin? (fn [n] (and (not own?) (= (:link (:record (get infos n))) "drop-hc")))
        checked (remove builtin? order)
        at-of (fn [r] (or (:span r) (when own? (or (:of r) "sha256:-"))))   ;; the form a record comes from
        builtin (set (filter builtin? order))
        parts (reduce (fn [m n] (reduce (fn [m f] (if (contains? m f) m (assoc m f (stamp-parts f)))) m (:stamps (get infos n))))
                      {} order)
        own (into {} (keep (fn [n] (when-not (starts? n "vs.macros/") [n (subs (:record-sha (get infos n)) 0 12)])) order))
        memo (atom own)
        cur (reduce (fn [m [dep _]] (if (contains? m dep) m (assoc m dep (stamp-digest root dep memo)))) own (vals parts))
        sources (reduce (fn [m n] (let [r (:record (get infos n))]
                                    (if (and (at-of r) (not (contains? m (:source r))))
                                      (assoc m (:source r) (source-digests vsdir cache (:source r)))
                                      m)))
                        {} checked)
        why (reduce
             (fn [why name]
               (let [info (get infos name) r (:record info)
                     bad (when (not= (or (:overflow r) "wrap") mode)
                           (str "overflow " (or (:overflow r) "wrap") ": compiled under the other --long-overflow mode"))
                     bad (or bad
                             (when (at-of r)
                               (let [dig (get sources (:source r))]
                                 (cond (nil? dig) "source file gone"
                                       (not (contains? dig (span-digest (at-of r)))) "span not in source (source moved)"))))
                     bad (or bad
                             (some (fn [f]
                                     (let [[dep d12] (get parts f) c (get cur dep)]
                                       (cond (nil? c) (str "stamp: " dep " deleted")
                                             (not= c d12) (str "stamp: built against an older " dep)
                                             :else nil)))
                                   (:stamps info)))]
                 (if bad (assoc why name bad) why)))
             (into {} (map (fn [n] [n "drop-hc"]) builtin)) checked)
        seeds (set (remove (fn [n] (contains? builtin n)) (keys why)))
        [seeds why]
        (if (not closure?)
          [seeds why]
          (let [rdeps (reduce (fn [m name]
                                (reduce (fn [m f] (update m (first (get parts f)) (fn [s] (conj (or s #{}) name))))
                                        m (:stamps (get infos name))))
                              {} order)]
            (loop [work (vec seeds) seeds seeds why why]
              (if (empty? work)
                [seeds why]
                (let [n (peek work)
                      cs (remove (fn [c] (or (contains? seeds c) (contains? builtin c))) (sort-bytes (vec (get rdeps n #{}))))]
                  (recur (into (pop work) cs) (into seeds cs)
                         (reduce (fn [w c] (assoc w c (str "closure: built against " n ", which recompiles"))) why cs)))))))
        stale (sort-bytes (vec seeds))
        fresh (sort-bytes (vec (remove (fn [n] (or (contains? seeds n) (contains? builtin n))) order)))
        stale-files (reduce (fn [acc n] (let [s (:source (:record (get infos n)))] (if (some (fn [x] (= x s)) acc) acc (conj acc s))))
                            [] (order-defs root stale))]
    {:infos infos :order order :fresh fresh :stale stale :builtin (sort-bytes (vec builtin))
     :stale-files stale-files :why why})))

(defn run-installs
  "the names `vs run` may install ahead of a program\x27s source, of a partition p: the fresh fn definitions — not a
   file\x27s top-level forms (`__form<n>`), and not a value definition (a record with a value module). An installed record
   runs before the whole source, in the bundle\x27s order (dependencies as recorded, then names), so a value installed
   there ran before what it needs: a defrecord before the protocol it implements, a `(def x (multi :k))` before the
   defmethod. Each compiles from its source at its own place instead, as Clojure loads it; a fn definition\x27s load only
   publishes it, whatever the order. MEASURED before (2026-12-22 ET, pair f5e58ef8e00f64db): usermanager stopped at
   `RUN-TRIP form 9816 throw … swap: not an atom`, form 9816 clout.core/CompiledRoute, its protocol clout.core/Route
   installed after it. Nor one of a name its file defines more than once (:twice, the digests of such forms: twice-defined):
   each has the name from its own place on. MEASURED before (2026-12-30): a second `(defn f …)` put into a file that had one, the
   first was installed and not compiled, the second's record took its place under the one name, and a call between the two
   stopped at `Attempting to call unbound fn: #'d/f`, at every launch"
  [p]
  (let [twice (or (:twice p) #{})]
    (vec (remove (fn [n] (or (>= (find-str n "/__form" 0) 0) (:value? (get (:infos p) n))
                             (and (seq twice) (let [r (:record (get (:infos p) n)) at (or (:span r) (:of r))] (and (some? at) (contains? twice (span-digest at)))))))
                 (:fresh p)))))

;; ── the caches ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn type-fits?
  "does a record's type text t go into the bundle's tag 11 under limit (its byte count at most limit; nil: no limit)?
   no text never does"
  [t limit]
  (and (some? t) (or (nil? limit) (<= (count t) limit))))

(defn bundle-key
  "the install bundle's key: sha256 over `session-start 1`, records.py's sha256 (hex) and, per fresh name,
   `<name>\\0<record-sha>\\n`; types?: also THE TYPE TABLE (U1 §2.6), `<name>\\0<text>\\n` per typed record by name,
   after `type-limit <n>\\n` when the bundle carries only texts of at most n bytes (type-limit) — the limit is named,
   not applied, so the key reads the same texts the bundle writer filters"
  ([records-tool-sha infos fresh] (bundle-key records-tool-sha infos fresh false))
  ([records-tool-sha infos fresh types?] (bundle-key records-tool-sha infos fresh types? nil))
  ([records-tool-sha infos fresh types? limit]
   (sha (b/join-bytes (concat [format-tag records-tool-sha] (mapcat (fn [n] [n (byte1 0) (:record-sha (get infos n)) "\n"]) fresh)
                              (when (and types? (some? limit)) [(str "type-limit " limit "\n")])
                              (when types?
                                (mapcat (fn [n] (let [t (:type (:record (get infos n)))] (when (some? t) [n (byte1 0) t "\n"])))
                                        (sort-bytes (vec (keys infos))))))))))

(defn builder-long-texts?
  "does the builder's install hold a type text past 10,216 B? its .names sidecar lists program/leg!stext, the text
   boot.vs ses_install's tag 11 makes at any length. A builder without it handed kernel string_intern's -1 for such a
   text to ty-install! and threw at `inst` (MEASURED 2026-12-16, pair a0388bd6), so its bundle leaves those summaries
   out (type-limit), and their callers infer [:any [:no-summary <name>]]"
  [builder]
  (let [slash (last-index-of builder 47)
        dot (last-index-of builder 46)
        stem (if (and (> dot slash) (> dot (inc slash))) (subs builder 0 dot) builder)
        names (str stem ".names")]
    (and (exists? names)
         (let [t (slurp names) k "\tprogram/leg!stext"]
           (or (>= (find-str t (str k "\n") 0) 0)
               (and (>= (count t) (count k)) (= (subs t (- (count t) (count k))) k)))))))

(defn type-limit
  "the longest type text the builder's bundle carries: nil (any) for a builder whose install holds a long text
   (builder-long-texts?), else 10,216 B, the largest STRING_LEAF kernel string_intern makes (string.vs)"
  [builder]
  (if (builder-long-texts? builder) nil 10216))

(defn builder-templates?
  "does the builder's boot read the bundle's tag 9? its .names sidecar (the builder's path with its extension
   replaced) lists the function program/iltmpl"
  [builder]
  (let [slash (last-index-of builder 47)
        dot (last-index-of builder 46)
        stem (if (and (> dot slash) (> dot (inc slash))) (subs builder 0 dot) builder)
        names (str stem ".names")]
    (and (exists? names)
         (let [t (slurp names) k "\tprogram/iltmpl"]
           ;; a line ends with k: k before a newline, or k at the end of the text
           (or (>= (find-str t (str k "\n") 0) 0)
               (and (>= (count t) (count k)) (= (subs t (- (count t) (count k))) k)))))))

(defn builder-types?
  "does the builder's boot read the bundle's tag 11 (THE TYPE TABLE, U1 §2.6)? its .names sidecar lists the function
   vs.analyzer/ty-install! (the sidecar spells a corpus function `<ns>/<name>`, as `vs.analyzer/ses-load-now?`)"
  [builder]
  (let [slash (last-index-of builder 47)
        dot (last-index-of builder 46)
        stem (if (and (> dot slash) (> dot (inc slash))) (subs builder 0 dot) builder)
        names (str stem ".names")]
    (and (exists? names)
         (let [t (slurp names) k "\tvs.analyzer/ty-install!"]
           (or (>= (find-str t (str k "\n") 0) 0)
               (and (>= (count t) (count k)) (= (subs t (- (count t) (count k))) k)))))))

(defn bundle-path
  "<cache>/bundle-<key>[-t][-y].vsrb: the install bundle for exactly the fresh set (-t: it carries tag 9; -y: tag 11,
   the type table — a builder whose boot does not read tag 11 gets none, as ses_install refuses an unknown tag)"
  ([cache key templates?] (bundle-path cache key templates? false))
  ([cache key templates? types?]
   (join cache (str "bundle-" key (if templates? "-t" "") (if types? "-y" "") ".vsrb"))))

;; ── the harvest's request stream ─────────────────────────────────────────────────────────────────────────────────

(defn request
  "one request as THE SESSION reads it: `<op> <id> <n>\\n` and the n payload bytes"
  [op rid payload]
  (str op " " rid " " (count payload) "\n" payload))

(defn harvest-requests
  "[stream-bytes mapping requests] for the harvest of files [[base forms-text-bytes logical] …]: `inst bundle.vsrb` (id
   1), per file `eval` of its ns form and `load` of its base name (the load's id maps its records:
   `<id>=<logical>:<base>`), then `dump`; requests the [op id] of each, in order. The re-presented stale forms
   session-start.py would send between inst and the first file are none: every stale file is harvested (its closure is
   added to the specs) and a harvested file is never re-presented"
  [files]
  (loop [fs files rid 2 out [(request "inst" 1 "bundle.vsrb")] mapping [] reqs [["inst" 1]]]
    (if (empty? fs)
      [(b/join-bytes (conj out (request "dump" rid ""))) mapping (conj reqs ["dump" rid])]
      (let [[base ns logical] (first fs)]
        (recur (rest fs) (+ rid 2)
               (conj out (request "eval" rid ns) (request "load" (inc rid) base))
               (conj mapping (str (inc rid) "=" logical ":" base))
               (conj reqs ["eval" rid] ["load" (inc rid)]))))))

(defn run-requests
  "{:stream :mapping :reqs :insts} of a program's harvest (vs.main.run): steps in load order, [:inst bundle-file],
   [:eval text], [:load file] (nothing of it is written) or [:file base ns-form logical], each file an `eval` of its ns form and
   a `load`; then `emit` and `dump`. :insts the
   requests that install past the first load (records write's `--inst=`). A session that is given its requests in parts: `before`
   is what this function said of the parts before (nil for the first), whose requests these follow, and only the last? part ends
   with `emit` and `dump`; the answer is of all parts so far, but :stream, which is this one's"
  ([steps] (run-requests steps nil true))
  ([steps before last?]
  (loop [ss steps rid (inc (count (:reqs before))) out [] mapping (or (:mapping before) []) reqs (or (:reqs before) []) insts (or (:insts before) [])]
    (if (empty? ss)
      (if last?
        {:stream (b/join-bytes (conj out (request "emit" rid "") (request "dump" (inc rid) ""))) :mapping mapping
         :reqs (conj reqs ["emit" rid] ["dump" (inc rid)]) :insts insts}
        {:stream (b/join-bytes out) :mapping mapping :reqs reqs :insts insts})
      (let [[op base ns logical] (first ss)]
        (if (= op :inst)
          (recur (rest ss) (inc rid) (conj out (request "inst" rid base)) mapping (conj reqs ["inst" rid]) (if (seq mapping) (conj insts rid) insts))
          (if (or (= op :eval) (= op :load))
            (recur (rest ss) (inc rid) (conj out (request (name op) rid base)) mapping (conj reqs [(name op) rid]) insts)
            (recur (rest ss) (+ rid 2) (conj out (request "eval" rid ns) (request "load" (inc rid) base))
                   (conj mapping (str (inc rid) "=" logical ":" base)) (conj reqs ["eval" rid] ["load" (inc rid)]) insts))))))))

(defn- ascii-lstrip "bytes.lstrip(): t past its leading ASCII whitespace" [t]
  (let [n (count t)
        i (loop [i 0] (if (and (< i n) (let [c (vs.core/rt-str-byte-at t i)] (or (= c 32) (<= 9 c 13)))) (recur (inc i)) i))]
    (subs t i)))

(defn present-plan
  "session-start.py present_plan: [[source-rel [form bytes …]] …] — each stale file's top-level forms (records.py
   split_forms, file order) for re-presentation, but the ones defining a drop-hc name (builtin: a set; the built-in core
   serves them). A form's name is its head after the def word and any metadata, qualified by the file's ns (the first
   `(ns ` form's name) unless it holds a slash"
  [vsdir stale-files builtin]
  (mapv (fn [src]
          (let [forms (split-forms (slurp (join vsdir src)))
                nsf (some (fn [f] (let [x (ascii-lstrip f)] (when (starts? x "(ns ") x))) forms)
                ns (when nsf
                     (let [ws? (fn [c] (or (= c 32) (<= 9 c 13)))   ; a bytes regex's \s: ASCII whitespace
                           b (loop [i 3] (if (and (< i (count nsf)) (ws? (vs.core/rt-str-byte-at nsf i))) (recur (inc i)) i))
                           e (loop [i b] (if (and (< i (count nsf)) (let [c (vs.core/rt-str-byte-at nsf i)] (not (or (ws? c) (= c 41))))) (recur (inc i)) i))]
                       (when (> e b) (subs nsf b e))))]
            [src (vec (remove (fn [f]
                                (let [h (def-head (ascii-lstrip f))]
                                  (and h (contains? builtin (if (has-byte? h 47 0) h (if ns (str ns "/" h) h))))))
                              forms))]))
        stale-files))

;; ── base64, byte by byte (the net family's :b64 text: bytes cross the bridge exact) ──────────────────────────────

(def ^:private b64-chars "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")

(defn b64-encode
  "the padded base64 text of the bytes of s"
  [s]
  (let [n (count s)]
    (if (= n 0)
      ""
      (let [out (b/leaf (* 4 (quot (+ n 2) 3)))
            g (fn [i] (vs.core/rt-str-byte-at s i))
            d (fn [v] (vs.core/rt-str-byte-at b64-chars (bit-and v 63)))]
        (when (nil? @b/byte-state) (b/init-bytes!))
        (loop [i 0 p 0]
          (if (>= i n)
            out
            (let [k (- n i)
                  v (+ (* (g i) 65536) (* (if (> k 1) (g (+ i 1)) 0) 256) (if (> k 2) (g (+ i 2)) 0))
                  p (b/put8 out p (d (bit-shift-right v 18)))
                  p (b/put8 out p (d (bit-shift-right v 12)))
                  p (b/put8 out p (if (> k 1) (d (bit-shift-right v 6)) 61))
                  p (b/put8 out p (if (> k 2) (d v) 61))]
              (recur (+ i 3) p))))))))

(defn- b64-val [c]
  (cond (<= 65 c 90) (- c 65) (<= 97 c 122) (- c 71) (<= 48 c 57) (+ c 4) (= c 43) 62 (= c 47) 63 :else -1))

(defn b64-decode
  "the bytes the base64 text s spells (padding and characters outside the alphabet skipped)"
  [s]
  (let [e (count s)
        k (loop [i 0 k 0] (if (< i e) (recur (inc i) (if (>= (b64-val (vs.core/rt-str-byte-at s i)) 0) (inc k) k)) k))
        n (quot (* k 6) 8)]
    (if (= n 0)
      ""
      (let [out (b/leaf n)]
        (when (nil? @b/byte-state) (b/init-bytes!))
        (loop [i 0 acc 0 bits 0 p 0]
          (if (>= i e)
            out
            (let [v (b64-val (vs.core/rt-str-byte-at s i))]
              (if (< v 0)
                (recur (inc i) acc bits p)
                (let [acc (+ (* (bit-and acc 65535) 64) v) bits (+ bits 6)]
                  (if (>= bits 8)
                    (recur (inc i) acc (- bits 8) (b/put8 out p (bit-and (bit-shift-right acc (- bits 8)) 255)))
                    (recur (inc i) acc bits p)))))))))))

;; emit ends on its D row as dump does. MEASURED before (2026-12-19 12:15 PM ET, THE INCREMENTAL RUN's harvest of
;; usermanager's first 61 libraries): the session answered `D 124 231 …` to `emit 124` and exited 0, and answer-rows read
;; the emit unanswered (`unanswered requests: ["emit" 124]`), so the harvest was refused and the run compiled whole
(def ^:private term-tags {"stat" "S" "inst" "IE" "eval" "D" "load" "D" "quit" "D" "dump" "D" "emit" "D" "part" "D"})

(defn- terminal?
  "does row end request [op rid]? (session-start.py Session.request: its first byte one of the op's terminal tags, its
   second space-separated field the id)"
  [row op rid]
  (and (> (count row) 0)
       (has-byte? (get term-tags op) (vs.core/rt-str-byte-at row 0) 0)
       (let [f (split-on row 32)] (and (> (count f) 1) (= (second f) (str rid))))))

(defn term-tags-of
  "the tags that end a request of op: session-start.py's table; an op it does not name ends on its E row (boot.vs: an
   unknown op answers `E <id> 0 …`) unless it is one of THE SESSION's other D-ending ops (emit)"
  [op]
  (or (get term-tags op) (if (= op "emit") "D" "E")))

(defn terminal-row?
  "does row end request [op rid] (by term-tags-of)?"
  [row op rid]
  (and (> (count row) 0)
       (has-byte? (term-tags-of op) (vs.core/rt-str-byte-at row 0) 0)
       (let [f (split-on row 32)] (and (> (count f) 1) (= (second f) (str rid))))))

(defn answer-rows
  "a session's stdout cut into each request's rows, as session-start.py's Session.request reads them from the stream
   (a line each, its newline dropped; a request's rows run through the first row that ends it): {:rows [[row …] …]}, and
   :missing [op rid] for the first request the output ends before answering"
  [out reqs]
  (let [lines (text-lines out) n (count lines)]
    (loop [i 0 rs reqs acc []]
      (if (empty? rs)
        {:rows acc}
        (let [[op rid] (first rs)
              j (loop [j i] (cond (>= j n) -1 (terminal? (nth lines j) op rid) j :else (recur (inc j))))]
          (if (< j 0)
            {:rows acc :missing [op rid] :rest (subvec lines (min i n))}
            (recur (inc j) (rest rs) (conj acc (subvec lines i (inc j))))))))))

(defn rm-tree!
  "removes directory p and everything under it (shutil.rmtree, errors ignored)"
  [p]
  (doseq [x (list-dir p)]
    (let [q (join p x)] (if (dir? q) (rm-tree! q) (wasi/path-unlink-file q))))
  (wasi/path-remove-directory p)
  nil)

(defn e-rows "the rows of a session's output that are E rows" [rows] (vec (filter (fn [r] (starts? r "E ")) rows)))

;; ── JSON as Python's json.dumps writes it (ensure_ascii) ─────────────────────────────────────────────────────────

(defn- u4 [v] (str "\\u" (hex2 (quot v 256)) (hex2 (rem v 256))))

(defn json-str
  "a byte string as a JSON string: its UTF-8 decoded, every character past ASCII \\uXXXX (a surrogate pair past
   U+FFFF), the controls as json.dumps escapes them"
  [s]
  (let [n (count s)]
    (loop [i 0 out ["\""]]
      (if (>= i n)
        (b/join-bytes (conj out "\""))
        (let [c (vs.core/rt-str-byte-at s i)]
          (cond
            (= c 34) (recur (inc i) (conj out "\\\""))
            (= c 92) (recur (inc i) (conj out "\\\\"))
            (= c 10) (recur (inc i) (conj out "\\n"))
            (= c 13) (recur (inc i) (conj out "\\r"))
            (= c 9) (recur (inc i) (conj out "\\t"))
            (= c 8) (recur (inc i) (conj out "\\b"))
            (= c 12) (recur (inc i) (conj out "\\f"))
            (< c 32) (recur (inc i) (conj out (u4 c)))
            (< c 128) (recur (inc i) (conj out (subs s i (inc i))))
            :else (let [[v k] (utf8-at s i)
                        v (if (or (= k 1) (< v 128)) 65533 v)]
                    (recur (+ i k)
                           (conj out (if (> v 65535)
                                       (let [w (- v 65536)] (str (u4 (+ 55296 (quot w 1024))) (u4 (+ 56320 (rem w 1024)))))
                                       (u4 v)))))))))))

(defn seconds
  "milliseconds as Python prints round(seconds, 3): the shortest decimal, at least one fractional digit"
  [ms]
  (let [f (str (+ 1000 (rem ms 1000)))
        f (loop [f (subs f 1)] (if (and (> (count f) 1) (= (subs f (dec (count f))) "0")) (recur (subs f 0 (dec (count f)))) f))]
    (str (quot ms 1000) "." f)))

(defn json
  "v as json.dumps(v, indent=indent) writes it (indent nil: one line, `, ` and `: `). An object is [:object k v …] in
   its key order, an array a vector, [:seconds ms] a float of seconds; strings, integers, booleans and nil as they are"
  [v indent level]
  (let [nl (fn [lv] (if indent (apply str "\n" (repeat (* indent lv) " ")) ""))
        sep (if indent "," ", ")]
    (cond
      (nil? v) "null"
      (true? v) "true"
      (false? v) "false"
      (string? v) (json-str v)
      (number? v) (str v)
      (and (vector? v) (= (first v) :seconds)) (seconds (second v))
      (and (vector? v) (= (first v) :object))
      (let [kvs (partition 2 (rest v))]
        (if (empty? kvs)
          "{}"
          (str "{" (apply str (interpose sep (map (fn [[k x]] (str (nl (inc level)) (json-str k) ": " (json x indent (inc level)))) kvs)))
               (nl level) "}")))
      (vector? v)
      (if (empty? v)
        "[]"
        (str "[" (apply str (interpose sep (map (fn [x] (str (nl (inc level)) (json x indent (inc level)))) v))) (nl level) "]"))
      :else (json-str (str v)))))
