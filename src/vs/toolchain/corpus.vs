(ns vs.toolchain.corpus
  "vs.toolchain.corpus — the thirteen corpus files THE LINK's tools read from a worktree (`<repo>/vs/src/vs/…`), as
   bytes: a source is its UTF-8 bytes (`slurp`), and a character past ASCII is read back from them where a rule needs
   it. Also the in-place sort and search over arrays the tools' lookups ride on (a persistent set costs ~25 KB an
   entry on the compiled path; vs/toolchain/README.md, \"Memory\").")

(def files
  "[namespace path] of every corpus file, the path relative to the worktree"
  [["vs.reader" "vs/src/vs/reader.vs"] ["vs.ir" "vs/src/vs/ir.vs"] ["vs.analyzer-scope" "vs/src/vs/analyzer_scope.vs"]
   ["vs.macros" "vs/src/vs/macros.vs"] ["vs.analyzer" "vs/src/vs/analyzer.vs"] ["vs.core" "vs/src/vs/core.vs"]
   ["vs.jit.wasm-numtype" "vs/src/vs/jit/wasm_numtype.vs"] ["vs.jit.wasm-builder" "vs/src/vs/jit/wasm_builder.vs"]
   ["vs.jit-wasm" "vs/src/vs/jit_wasm.vs"] ["vs.jit.runtime-abi" "vs/src/vs/jit/runtime_abi.vs"]
   ["vs.compiler-utils" "vs/src/vs/compiler_utils.vs"] ["vs.wasm.backend" "vs/src/vs/wasm/backend.vs"]
   ["vs.wasm.encode" "vs/src/vs/wasm/encode.vs"]
   ["vs.toolchain.sha256" "vs/src/vs/toolchain/sha256.vs"] ["vs.meter.schedule" "vs/src/vs/meter/schedule.vs"]
   ["vs.cost.axioms" "vs/src/vs/cost/axioms.vs"] ["vs.cost.infer" "vs/src/vs/cost/infer.vs"]
   ["vs.toolchain.meter" "vs/src/vs/toolchain/meter.vs"]])

(defn read-file
  "the bytes of corpus file path under repo, or nil when it cannot be read"
  [repo path]
  (try (slurp (str repo "/" path)) (catch Exception e nil)))

;; ── characters ──────────────────────────────────────────────────────────────────────────────────────────

(defn- cont? [c] (and (>= c 0x80) (< c 0xc0)))

(defn code-point-at
  "the code point of the UTF-8 sequence starting at byte i of s"
  [s i]
  (let [c (.charCodeAt s i) n (vs.core/byte-count s)
        b (fn [k] (if (< (+ i k) n) (bit-and (.charCodeAt s (+ i k)) 63) 0))]
    (cond (< c 0x80) c
          (< c 0xe0) (+ (* (bit-and c 31) 64) (b 1))
          (< c 0xf0) (+ (* (bit-and c 15) 4096) (* (b 1) 64) (b 2))
          :else (+ (* (bit-and c 7) 262144) (* (b 1) 4096) (* (b 2) 64) (b 3)))))

(defn code-point-before
  "the code point of the UTF-8 sequence that ends just before byte i of s (i > 0)"
  [s i]
  (loop [j (- i 1)] (if (and (> j 0) (cont? (.charCodeAt s j))) (recur (- j 1)) (code-point-at s j))))

(defn word-char?
  "whether code point c is a word character (a letter, a digit or `_`). Past ASCII: the Latin-1 and General
   Punctuation / arrows / mathematical / technical / shapes ranges' symbols are not, every other code point is
   (the corpus's neighbours of a number are § × → ≥ ′ – ≤ ≠ ± · … № − ≈ ≡ ⇒ ↔, none a word character, and ³, one)"
  [c]
  (cond (< c 0x80) (or (and (>= c 48) (<= c 57)) (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (= c 95))
        (< c 0xc0) (or (= c 0xaa) (= c 0xb2) (= c 0xb3) (= c 0xb5) (= c 0xb9) (= c 0xba) (= c 0xbc) (= c 0xbd) (= c 0xbe))
        (or (= c 0xd7) (= c 0xf7)) false
        (and (>= c 0x2000) (<= c 0x206f)) false
        (or (= c 0x2116) (= c 0x2122)) false
        (and (>= c 0x2190) (<= c 0x2bff)) false
        (and (>= c 0x3000) (<= c 0x303f)) false
        :else true))

(defn- digit? [c] (and (>= c 48) (<= c 57)))

(defn reduce-integers
  "folds (g acc value) over the integer literals of the source s — every match of `(?<![\\w.\\-])-?\\d+(?![\\w.])`, in
   order — whose value is in [0, 2^31); a negative literal or a larger one is passed over"
  [s g init]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 acc init]
      (if (< i n)
        (let [c (.charCodeAt s i)]
          (if (or (digit? c) (and (= c 45) (< (+ i 1) n) (digit? (.charCodeAt s (+ i 1)))))
            (let [neg (= c 45) a (if neg (+ i 1) i)
                  e (loop [j a] (if (and (< j n) (digit? (.charCodeAt s j))) (recur (+ j 1)) j))
                  before (if (= i 0) 32 (code-point-before s i))
                  after (if (= e n) 32 (code-point-at s e))
                  ok (and (not (word-char? before)) (not= before 46) (not= before 45)
                          (not (word-char? after)) (not= after 46))
                  z (loop [j a] (if (and (< j (- e 1)) (= (.charCodeAt s j) 48)) (recur (+ j 1)) j))   ; past leading zeros
                  v (if (or neg (not ok) (> (- e z) 10)) -1
                        (loop [j z v 0] (if (< j e) (recur (+ j 1) (+ (* v 10) (- (.charCodeAt s j) 48))) v)))]
              (recur e (if (and (>= v 0) (< v 2147483648)) (g acc v) acc)))
            (recur (+ i 1) acc)))
        acc))))

;; ── the forms of a source: member-src.py's top_forms, dropdel.py's tokens ───────────────────────────────

(defn- space-len
  "the byte length of the whitespace character (Python's str.isspace) at i of s, whose first byte is c, or 0"
  [s i c]
  (do
    (cond (< c 0x80) (if (or (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 32))) 1 0)
          (< c 0xc2) 0
          :else (let [cp (code-point-at s i)]
                  (if (or (= cp 0x85) (= cp 0xa0) (= cp 0x1680) (and (>= cp 0x2000) (<= cp 0x200a))
                          (= cp 0x2028) (= cp 0x2029) (= cp 0x202f) (= cp 0x205f) (= cp 0x3000))
                    (if (< cp 0x800) 2 3)
                    0)))))

(defn- splits-token?
  "dropdel.py's TOKEN_SPLIT outside whitespace: , ( ) [ ] { } \" @ ^ ` ~"
  [c]
  (or (= c 44) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125) (= c 34) (= c 64) (= c 94) (= c 96) (= c 126)))

(defn- ends-char-literal?
  "member-src.py's DELIM: ( ) [ ] { } \" ; space tab CR LF ,"
  [c]
  (or (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125) (= c 34) (= c 59) (= c 32) (= c 9) (= c 13) (= c 10) (= c 44)))

(defn- string-end
  "the offset past the string whose opening quote is at i (a backslash escapes the next byte; an unterminated string
   runs to the end)"
  [s i n]
  (loop [j (+ i 1)]
    (cond (>= j n) n
          (= (.charCodeAt s j) 34) (+ j 1)
          (= (.charCodeAt s j) 92) (recur (+ j 2))
          :else (recur (+ j 1)))))

(defn- char-literal-end
  "the offset past the character literal whose backslash is at i"
  [s i n]
  (loop [j (min n (+ i 2))] (if (and (< j n) (not (ends-char-literal? (.charCodeAt s j)))) (recur (+ j 1)) j)))

(def ^:private def-heads #{"def" "defn" "defn-" "defmacro" "defonce" "deftype" "defrecord" "defprotocol" "defmulti"})

(defn- head-step
  "head_and_name over one more token t, k tokens in: the name (a string), -1 (the form defines nothing), or the next k"
  [t k]
  (cond (= k 0) (if (contains? def-heads t) 1 -1)
        (= 94 (.charCodeAt t 0)) k
        :else t))

(defn- form-name
  "the name the top-level form opening at i defines, or nil (member-src.py's head_and_name over the form's normalized
   text: its tokens split at whitespace, `(` and `)` each a token of its own; the first a defining head; the name the
   first token after it that does not start with `^`). Outside strings and character literals, commas are whitespace
   and `;` comments are dropped"
  [s i n]
  (loop [p (+ i 1) depth 1 pe 0 ts -1 k 0]
    (if (or (>= p n) (= depth 0))                            ; the form's (or the source's) end: its last token
      (if (>= ts 0) (let [r (head-step (vs.core/byte-subs s ts p) k)] (if (string? r) r nil)) nil)
      (let [c (.charCodeAt s p) w (space-len s p c) in (< p pe)]
        (cond
          (or (> w 0) (and (not in) (or (= c 44) (= c 59))))
          (let [r (if (>= ts 0) (head-step (vs.core/byte-subs s ts p) k) k)
                q (if (and (not in) (= c 59))
                    (loop [j p] (if (and (< j n) (not= (.charCodeAt s j) 10)) (recur (+ j 1)) j))
                    (+ p (max w 1)))]
            (cond (string? r) r (< r 0) nil :else (recur q depth pe -1 r)))
          (or (= c 40) (= c 41))
          (let [r (if (>= ts 0) (head-step (vs.core/byte-subs s ts p) k) k)
                r (if (string? r) r (if (< r 0) r (head-step (vs.core/byte-subs s p (+ p 1)) r)))]
            (cond (string? r) r (< r 0) nil
                  :else (recur (+ p 1) (cond in depth (= c 40) (+ depth 1) :else (- depth 1)) pe -1 r)))
          :else
          (recur (+ p 1)
                 (cond in depth (or (= c 91) (= c 123)) (+ depth 1) (or (= c 93) (= c 125)) (- depth 1) :else depth)
                 (cond in pe (= c 34) (string-end s p n) (= c 92) (char-literal-end s p n) :else pe)
                 (if (< ts 0) p ts)
                 k))))))

(defn scan-forms
  "one pass over the source s (member-src.py's top_forms): folds (g acc token) over every code token of its top-level
   lists — split at whitespace and , ( ) [ ] { } \" @ ^ ` ~; `;` comments dropped; strings kept, their contents
   tokens too; leading ' and # stripped; empty tokens dropped (dropdel.py's corpus_tokens) — when g is not nil, and
   collects the name every defining form defines (`form-name`) -> [acc names]. g takes the token as its range of s:
   (g acc start end)"
  [s g init]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 depth 0 pe 0 ts -1 acc init names []]
      (let [c (if (< i n) (.charCodeAt s i) -1)
            w (if (< i n) (space-len s i c) 0)
            cut (and (>= ts 0) (or (>= i n) (> w 0) (splits-token? c) (and (>= i pe) (= c 59))))
            acc (if (and cut g)
                  (let [a (loop [a ts] (if (and (< a i) (or (= (.charCodeAt s a) 39) (= (.charCodeAt s a) 35))) (recur (+ a 1)) a))]
                    (if (< a i) (g acc a i) acc))
                  acc)
            ts (if cut -1 ts)]
        (cond
          (>= i n) [acc names]
          (< i pe)                                           ; a string's or a character literal's bytes: tokens only
          (cond (> w 0) (recur (+ i w) depth pe ts acc names)
                (splits-token? c) (recur (+ i 1) depth pe ts acc names)
                :else (recur (+ i 1) depth pe (if (< ts 0) i ts) acc names))
          (= c 59) (recur (loop [j i] (if (and (< j n) (not= (.charCodeAt s j) 10)) (recur (+ j 1)) j)) depth pe ts acc names)
          (and (= c 92) (> depth 0)) (recur i depth (char-literal-end s i n) ts acc names)
          (= c 34) (let [e (string-end s i n)]
                     (if (> depth 0) (recur i depth e ts acc names) (recur e depth pe ts acc names)))
          (> w 0) (recur (+ i w) depth pe ts acc names)
          (= c 44) (recur (+ i 1) depth pe ts acc names)
          (and (= depth 0) (not= c 40)) (recur (+ i 1) depth pe ts acc names)
          (or (= c 40) (= c 91) (= c 123))
          (let [names (if (and (= depth 0) (= c 40)) (let [nm (form-name s i n)] (if (nil? nm) names (conj names nm))) names)]
            (recur (+ i 1) (+ depth 1) pe ts acc names))
          (or (= c 41) (= c 93) (= c 125)) (recur (+ i 1) (- depth 1) pe ts acc names)
          (splits-token? c) (recur (+ i 1) depth pe ts acc names)   ; @ ^ ` ~
          :else (recur (+ i 1) depth pe (if (< ts 0) i ts) acc names))))))

;; ── arrays: in-place sort, search ───────────────────────────────────────────────────────────────────────

(defn- sift! [a lt root n]
  (loop [r root]
    (let [c (+ (* 2 r) 1)]
      (when (< c n)
        (let [c (if (and (< (+ c 1) n) (lt (aget a c) (aget a (+ c 1)))) (+ c 1) c)]
          (when (lt (aget a r) (aget a c))
            (let [t (aget a r)] (aset a r (aget a c)) (aset a c t))
            (recur c)))))))

(defn sort!
  "sorts the first n slots of array a in place by lt (a heap sort: nothing allocated) -> a"
  [a n lt]
  (loop [i (- (quot n 2) 1)] (when (>= i 0) (sift! a lt i n) (recur (- i 1))))
  (loop [e (- n 1)]
    (when (> e 0)
      (let [t (aget a 0)] (aset a 0 (aget a e)) (aset a e t))
      (sift! a lt 0 e)
      (recur (- e 1))))
  a)

(defn search
  "the slot of x in the first n slots of array a, sorted by lt, or -1"
  [a n x lt]
  (loop [lo 0 hi n]
    (if (< lo hi)
      (let [mid (quot (+ lo hi) 2) y (aget a mid)]
        (cond (lt y x) (recur (+ mid 1) hi)
              (lt x y) (recur lo mid)
              :else mid))
      -1)))

(defn int< [a b] (< a b))

;; ── an index of strings: a hash over int arrays ────────────────────────────────────────────────────────

(defn- hash-range [s a b]
  (loop [i a h 0] (if (< i b) (recur (+ i 1) (int (+ (* h 31) (.charCodeAt s i)))) h)))

(defn- same-range? [k s a b]
  (and (= (vs.core/byte-count k) (- b a))
       (loop [i 0] (cond (= i (- b a)) true (= (.charCodeAt k i) (.charCodeAt s (+ a i))) (recur (+ i 1)) :else false))))

(defn index
  "an index over the n strings of array keys: a string -> its LAST position in keys (a dict's last write). A lookup
   hashes the string's bytes once"
  [keys n]
  (let [size (loop [z 16] (if (< z (* 2 n)) (recur (* z 2)) z)) mask (- size 1) slots (int-array size)]
    (loop [i 0]
      (when (< i n)
        (let [k (aget keys i)]
          (loop [h (bit-and (hash-range k 0 (vs.core/byte-count k)) mask)]
            (let [j (aget slots h)]
              (cond (= j 0) (aset slots h (+ i 1))
                    (same-range? (aget keys (- j 1)) k 0 (vs.core/byte-count k)) (aset slots h (+ i 1))
                    :else (recur (bit-and (+ h 1) mask))))))
        (recur (+ i 1))))
    {:keys keys :slots slots :mask mask}))

(defn find-range
  "the position the index holds for the bytes [a, b) of s, or -1"
  [ix s a b]
  (let [slots (:slots ix) keys (:keys ix) mask (:mask ix)]
    (loop [h (bit-and (hash-range s a b) mask)]
      (let [j (aget slots h)]
        (cond (= j 0) -1
              (same-range? (aget keys (- j 1)) s a b) (- j 1)
              :else (recur (bit-and (+ h 1) mask)))))))

(defn find-str "the position the index holds for string k, or -1" [ix k] (find-range ix k 0 (vs.core/byte-count k)))

(defn positions
  "the positions an index holds (each key's last), in no order -> a vector"
  [ix]
  (let [slots (:slots ix)]
    (loop [h 0 out []] (if (< h (alength slots)) (recur (+ h 1) (if (= 0 (aget slots h)) out (conj out (- (aget slots h) 1)))) out))))

(defn str<
  "whether string a sorts before b, byte by byte (UTF-8's byte order is its code points' order: Python's sort)"
  [a b]
  (let [na (vs.core/byte-count a) nb (vs.core/byte-count b)]
    (loop [i 0]
      (cond (= i na) (< i nb)
            (= i nb) false
            :else (let [x (.charCodeAt a i) y (.charCodeAt b i)]
                    (cond (< x y) true (> x y) false :else (recur (+ i 1))))))))

(defn sorted-strings
  "the strings of a collection sorted, each once -> [an array, the count]"
  [xs]
  (let [v (vec xs) n (count v) a (make-array (max n 1))]
    (loop [i 0] (when (< i n) (aset a i (nth v i)) (recur (+ i 1))))
    (sort! a n str<)
    [a (loop [j 0 u 0] (cond (= j n) u
                             (and (> u 0) (= (aget a j) (aget a (- u 1)))) (recur (+ j 1) u)
                             :else (do (aset a u (aget a j)) (recur (+ j 1) (+ u 1)))))]))

(defn sorted-vec "the strings of a collection sorted, each once, as a vector" [xs]
  (let [[a n] (sorted-strings xs)] (loop [i 0 out []] (if (< i n) (recur (+ i 1) (conj out (aget a i))) out))))
