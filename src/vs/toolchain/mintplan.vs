(ns vs.toolchain.mintplan
  "vs.toolchain.mintplan — the records mint's planner (toolchain/pmint2.py's plan2, pmint.py's analyze_file and
   blanked_file), in the language: a serial session's dump read into each file's definitions and their kind-1/2
   dependency rows; the transitive in-file reach (a fixpoint: self edges dropped, forward edges settled); the
   contiguous k-partition of a file's definitions minimizing the predicted (max, sum) wall over candidate boundaries; the
   beam search over per-file task counts scored by the LPT makespan; and the plan, printed and written as pmint2.py
   writes them, byte for byte (docs/build-as-library.md §8).

   A union of reach sets is counted by a depth-first walk that stops at a definition already counted: a definition one
   walk reached has its whole reach inside that walk's, so the counts equal pmint2.py's bitset unions without a bitset.
   Every per-definition table is an int or object array (vs/toolchain/README.md, \"Memory\": nothing a tool allocates
   is reclaimed); a double array is read in the hot loops and written only where a value changes (a double `aset` is
   ~4 µs here, an int one ~2.8, a fn call ~2: MEASURED over 3M-iteration loops, 2026-11-23). A `vs.` namespace keeps
   the host legs (`.indexOf` at one argument, no java.io.File), so a from-index search and the file tests are written
   here over the program runtime's file arms (wasi/path-*). Solution code (rule 16): no other host interop."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.text :as text]
            [vs.file :as file]))

(defn- fail [msg] (println (str "pmint2: " msg)) (System/exit 1))

;; ── growable arrays ──────────────────────────────────────────────────────────────────────────────────────────────

(defn buf "an empty growable array" [] (let [st (make-array 2)] (aset st 0 (make-array 64)) (aset st 1 0) st))

(defn buf-n [st] (aget st 1))

(defn buf-get [st i] (aget (aget st 0) i))

(defn buf-add!
  "appends x; the buffer"
  [st x]
  (let [a (aget st 0) n (aget st 1)]
    (if (< n (alength a))
      (aset a n x)
      (let [a2 (make-array (* 2 (alength a)))]
        (loop [i 0] (when (< i n) (aset a2 i (aget a i)) (recur (inc i))))
        (aset a2 n x)
        (aset st 0 a2)))
    (aset st 1 (inc n))
    st))

(defn buf-str
  "the buffer's strings joined into one byte string"
  [st]
  (let [a (aget st 0) n (aget st 1)
        total (loop [i 0 t 0] (if (< i n) (recur (inc i) (+ t (vs.core/byte-count (aget a i)))) t))]
    (if (= total 0)
      ""
      (let [out (b/leaf total)]
        (loop [i 0 p 0] (when (< i n) (recur (inc i) (b/put-str out p (aget a i)))))
        out))))

(defn- buf-vec [st] (let [n (buf-n st)] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v (buf-get st i))) (persistent! v)))))

;; ── numbers, as Python prints them ───────────────────────────────────────────────────────────────────────────────

(defn- integral? "t (0 <= t < 2^63) holds no fraction" [t] (let [f (long t)] (and (not (< f t)) (not (> f t)))))

(defn py-fixed
  "format(x, '.<d>f') for a finite x below 1e15: the exact binary value rounded at d decimals, a tie to even (Python's
   dtoa mode 3). x = m / 2^k exactly (doubling a double is exact); m * 10^d / 2^k in integers gives the digits and the
   remainder that decides the rounding"
  [x d]
  (cond
    (> x 1.0e300) "inf"
    (< x 0) (str "-" (py-fixed (- 0 x) d))
    (>= x 1.0e15) (fail (str "py-fixed: " x " is past the exact range"))
    :else
    (let [k (loop [t x k 0] (if (or (integral? t) (> k 61)) k (recur (* t 2) (inc k))))
          zeros (fn [q] (let [ds (str q)
                              ds (loop [s ds] (if (<= (count s) d) (recur (str "0" s)) s))]
                          (if (= d 0) ds (str (subs ds 0 (- (count ds) d)) "." (subs ds (- (count ds) d))))))]
      (if (> k 61)
        (zeros 0)                                   ;; below 2^-61 * 2^53: rounds to zero at any d <= 2, never a tie
        (let [m (long (loop [t x j 0] (if (< j k) (recur (* t 2) (inc j)) t)))
              p10 (loop [j 0 v 1] (if (< j d) (recur (inc j) (* v 10)) v))
              p2 (loop [j 0 v 1] (if (< j k) (recur (inc j) (* v 2)) v))
              num (* m p10)
              q (quot num p2)
              r (- num (* q p2))
              up (cond (> (* 2 r) p2) true
                       (< (* 2 r) p2) false
                       :else (not= (* 2 (quot q 2)) q))]
          (zeros (if up (inc q) q)))))))

(defn py-round
  "round(x, d) as Python rounds a float: the decimal py-fixed writes, read back (its digits over 10^d: one correctly
   rounded division, as Python's strtod of the same digits)"
  [x d]
  (let [s (py-fixed x d)
        neg (= (.charCodeAt s 0) 45)
        nn (loop [i (if neg 1 0) v 0.0]
             (if (< i (count s))
               (let [c (.charCodeAt s i)] (if (= c 46) (recur (inc i) v) (recur (inc i) (+ (* v 10) (- c 48)))))
               v))
        p10 (loop [k 0 v 1.0] (if (< k d) (recur (inc k) (* v 10)) v))
        r (/ nn p10)]
    (if neg (- 0 r) r)))

(defn py-repr
  "repr(x) of a finite float: the shortest round-trip digits (the runtime's own), placed as Python places them —
   exponent form when the decimal point sits at or below -4 or above 16, else positional with at least one decimal"
  [x]
  (if (< x 0)
    (str "-" (py-repr (- 0 x)))
    (let [s (str x)
          n (count s)
          epos (let [i (.indexOf s "E") i (if (< i 0) (.indexOf s "e") i)] (if (< i 0) n i))   ;; (str 1e21) "1.0E21" (the marked model wrote "1e+21")
          ex (if (< epos n)
               (let [sg (.charCodeAt s (inc epos)) st (if (or (= sg 43) (= sg 45)) (+ epos 2) (inc epos))
                     v (loop [i st v 0] (if (< i n) (recur (inc i) (+ (* v 10) (- (.charCodeAt s i) 48))) v))]
                 (if (= sg 45) (- 0 v) v))
               0)
          mant (subs s 0 epos)
          dot (let [i (.indexOf mant ".")] (if (< i 0) (count mant) i))
          all (str (subs mant 0 dot) (if (< dot (count mant)) (subs mant (inc dot)) ""))
          z (loop [i 0] (if (and (< i (count all)) (= (.charCodeAt all i) 48)) (recur (inc i)) i))
          t (loop [i (count all)] (if (and (> i z) (= (.charCodeAt all (dec i)) 48)) (recur (dec i)) i))
          dg (subs all z t)
          decpt (+ (- dot z) ex)]
      (cond
        (= (count dg) 0) "0.0"
        (or (<= decpt -4) (> decpt 16))
        (let [e (dec decpt) ae (if (< e 0) (- 0 e) e)]
          (str (subs dg 0 1) (if (> (count dg) 1) (str "." (subs dg 1)) "") "e" (if (< e 0) "-" "+") (if (< ae 10) "0" "") ae))
        (<= decpt 0) (str "0." (apply str (repeat (- 0 decpt) "0")) dg)
        (>= decpt (count dg)) (str dg (apply str (repeat (- decpt (count dg)) "0")) ".0")
        :else (str (subs dg 0 decpt) "." (subs dg decpt))))))

(defn parse-float
  "a decimal float as Python's float() reads it (the runtime's correctly rounded parse)"
  [s]
  (let [v (parse-double s)] (when (nil? v) (fail (str "not a float: " s))) v))

;; ── strings and files, the language's own (a `vs.` namespace keeps the host legs: `.indexOf` at one argument only,
;; no java.io.File) ─────────────────────────────────────────────────────────────────────────────────────────────

(defn index-of
  "the first position at or after from where x occurs in s, or -1 (bytes): the host's one-argument indexOf over a
   window that doubles from 128 bytes, so a short search reads (and allocates) little"
  [s x from]
  (let [n (vs.core/byte-count s) m (vs.core/byte-count x)]
    (loop [i from w 128]
      (if (> (+ i m) n)
        -1
        (let [e (min n (+ i w m)) k (or (vs.core/byte-index-of (vs.core/byte-subs s i e) x) -1)]
          (cond (>= k 0) (+ i k)
                (>= e n) -1
                :else (recur (+ i w) (* 2 w))))))))

(defn starts-with? "s holds x at 0" [s x] (and (>= (vs.core/byte-count s) (vs.core/byte-count x)) (= (vs.core/byte-subs s 0 (vs.core/byte-count x)) x)))

(defn restamp-skip?
  "THE RE-STAMP's skip (vs build --land, toolchain/vs-build.vs restamp!): `check` is the records check's output, `pair16`
   the installed pair's first 16 hex -> true only when the check reads stale 0 · doubled 0 AND its RECORDS-CHECK line
   names `pair16` as the builder of record (the first minter: ` · minter <pair16> `)."
  [check pair16]
  ;; i and e are BYTE offsets (index-of is the byte search); the slice is byte-subs: under unit N a user namespace's
  ;; subs/count are the char rows (vs.core/char-subs, char-count) and the check text carries the 2-byte `·` separators —
  ;; MEASURED (pair 060057e1d8f42afd, the landing 32 re-stamp): `(subs check i e)` threw StringIndexOutOfBoundsException
  ;; "begin 116, end 281, length 274" (274 chars, 281+ bytes) right after the dev image step
  (let [i (index-of check "RECORDS-CHECK: " 0)
        line (if (< i 0) "" (let [e (index-of check "\n" i)] (vs.core/byte-subs check i (if (< e 0) (vs.core/byte-count check) e))))]
    (and (> (count pair16) 0)
         (>= (index-of line "stale 0 · doubled 0" 0) 0)
         (>= (index-of line (str " · minter " pair16 " ") 0) 0))))

(defn land-records-commit
  "THE LANDING'S OWN RECORDS (vs build --land): the kernel ports and the harvest write records into the tree, and the
   dev image that follows is keyed by HEAD:records, so it refuses a dirty records tree. `porcelain` is
   `git status --porcelain -- records` over `tree` -> nil when it names no path, else {:paths <rows> :argvs [<add>
   <commit>]}: the two git commands that make HEAD:records the records the landing wrote (the commit limited to
   records/, through the hooks). MEASURED before (2026-12-13 3:41 AM ET, land-next 91b281e7219): the kernel port
   re-encoded vs.kernel.wasm.program-runtime (KERNEL-ENCODE-PARITY 3256/3256, 3258 records written), the link,
   speed gate and install passed, then `dev image: refused — the records tree has uncommitted changes` and --land
   exited 1 — a landing whose kernel port re-encodes could never pass its own dev image."
  [tree porcelain]
  (let [n (vs.core/byte-count porcelain)   ;; index-of is the byte search: count in bytes, as the other readers here
        rows (loop [p 0 k 0]
               (if (>= p n)
                 k
                 (let [i (index-of porcelain "\n" p) e (if (< i 0) n i)]
                   (recur (inc e) (if (> (- e p) 3) (inc k) k)))))]
    (when (> rows 0)
      {:paths rows
       :argvs [["git" "-C" tree "add" "-A" "--" "records"]
               ["git" "-C" tree "commit" "-q" "-m"
                (str "records: the landing's own kernel ports and harvest (" rows " paths), committed by vs build --land before its dev image")
                "--" "records"]]})))

(defn- stat [p] (wasi/path-filestat p))

(defn exists? "p names a file or a directory" [p] (not (number? (stat p))))

(defn dir? "p names a directory (path_filestat_get's filetype 3)" [p] (let [r (stat p)] (and (not (number? r)) (= (.charCodeAt r 16) 3))))

(defn file-size
  "p's size in bytes (path_filestat_get's u64 @32), 0 when p is no file"
  [p]
  (let [r (stat p)]
    (if (number? r) 0 (loop [i 7 v 0] (if (< i 0) v (recur (dec i) (+ (* v 256) (.charCodeAt r (+ 32 i)))))))))

(defn mkdir! "creates directory p (an existing one is left as it is); nil" [p] (wasi/path-create-directory p) nil)

(defn delete!
  "removes the file or the empty directory p; nil"
  [p] (if (dir? p) (wasi/path-remove-directory p) (wasi/path-unlink-file p)) nil)

;; ── JSON, as Python's json.dump writes it (ensure_ascii, `, ` and `: `) ─────────────────────────────────────────

(def ^:private hexd "0123456789abcdef")

(defn json-str
  "a byte string (Python's latin-1 text: one character per byte) as json.dump quotes it"
  [s]
  (let [n (vs.core/byte-count s)
        plain? (loop [i 0] (if (< i n) (let [c (.charCodeAt s i)] (if (or (< c 32) (> c 126) (= c 34) (= c 92)) false (recur (inc i)))) true))]
    (if plain?
      (str "\"" s "\"")
      (let [out (buf)]
        (buf-add! out "\"")
        (loop [i 0]
          (when (< i n)
            (let [c (.charCodeAt s i)]
              (buf-add! out (cond (= c 34) "\\\"" (= c 92) "\\\\" (= c 10) "\\n" (= c 13) "\\r" (= c 9) "\\t"
                                  (= c 8) "\\b" (= c 12) "\\f"
                                  (or (< c 32) (> c 126))
                                  (str "\\u00" (subs hexd (bit-shift-right c 4) (inc (bit-shift-right c 4)))
                                       (subs hexd (bit-and c 15) (inc (bit-and c 15))))
                                  :else (vs.core/byte-subs s i (inc i)))))
            (recur (inc i))))
        (buf-add! out "\"")
        (buf-str out)))))

;; ── JSON in: the few files the planner reads (floats included) ───────────────────────────────────────────────────

(defn- json-number [s p] (parse-float (vs.core/byte-subs s p (b/json-skip s p))))

(defn json-field-str [s p k] (let [at (b/json-field-at s p k)] (when (nil? at) (fail (str "no key " k))) (b/json-str s at)))

;; ── text ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- parse-int
  "the integer over [p, e): an optional `-`, then digits"
  [s p e]
  (let [neg (and (< p e) (= (.charCodeAt s p) 45))]
    (loop [q (if neg (inc p) p) v 0]
      (if (< q e) (recur (inc q) (+ (* v 10) (- (.charCodeAt s q) 48))) (if neg (- 0 v) v)))))

(defn- field-starts
  "the starts of fields 0..7 of the line [p, e) split on single spaces, at most 7 splits (Python's split(' ', 7));
   an int-array of 9: start k at k, the line end at 8 (a missing field starts at the end)"
  [s p e out]
  (aset out 0 p)
  (loop [q p k 1]
    (if (and (< k 8) (< q e))
      (if (= (.charCodeAt s q) 32) (do (aset out k (inc q)) (recur (inc q) (inc k))) (recur (inc q) k))
      (loop [k k] (when (< k 8) (aset out k (inc e)) (recur (inc k))))))
  (aset out 8 e)
  out)

(defn- fend "the end of field k" [fs k] (if (< k 7) (dec (aget fs (inc k))) (aget fs 8)))

(defn- fint [s fs k] (parse-int s (aget fs k) (fend fs k)))

(defn- fstr [s fs k] (vs.core/byte-subs s (aget fs k) (fend fs k)))

;; ── names: an open-addressed table, name -> its LAST position (a dict's assignment) ──────────────────────────────

(defn- hash-str [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 h n] (if (< i n) (recur (inc i) (bit-and (+ (* h 31) (.charCodeAt s i)) 16777215)) h))))

(defn name-table
  "names: an object array of n strings -> [slots mask names]"
  [names n]
  (let [size (loop [z 16] (if (< z (* 2 n)) (recur (* 2 z)) z))
        mask (dec size)
        slots (int-array size)]
    (loop [i 0]
      (when (< i n)
        (let [k (aget names i)]
          (loop [j (bit-and (hash-str k) mask)]
            (let [v (aget slots j)]
              (cond (= v 0) (aset slots j (inc i))
                    (= (aget names (dec v)) k) (aset slots j (inc i))
                    :else (recur (bit-and (inc j) mask))))))
        (recur (inc i))))
    [slots mask names]))

(defn name-pos
  "the last position of k, or -1"
  [[slots mask names] k]
  (loop [j (bit-and (hash-str k) mask)]
    (let [v (aget slots j)]
      (cond (= v 0) -1
            (= (aget names (dec v)) k) (dec v)
            :else (recur (bit-and (inc j) mask))))))

;; ── a sorted, de-duplicated name list (Python's sorted(set(...))) ──────────────────────────────────────────────

(defn- sorted-unique
  "the strings of object array a (n of them) sorted by byte order, each once -> an object array and its count"
  [a n]
  (if (= n 0)
    [a 0]
    (let [o (b/sort-indices (fn [i j] (< (b/cmp-bytes (aget a i) (aget a j)) 0)) n)
          out (make-array n)]
      (loop [k 0 m 0 prev nil]
        (if (< k n)
          (let [x (aget a (aget o k))]
            (if (and (> m 0) (= x prev)) (recur (inc k) m prev) (do (aset out m x) (recur (inc k) (inc m) x))))
          [out m])))))

;; ── the source's top-level forms (records.py split_forms) ──────────────────────────────────────────────────────

(defn alnum?
  "Python's chr(c).isalnum() for a byte (latin-1)"
  [c]
  (or (and (>= c 48) (<= c 57)) (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122))
      (= c 170) (= c 178) (= c 179) (= c 181) (= c 185) (= c 186) (= c 188) (= c 189) (= c 190)
      (and (>= c 192) (<= c 214)) (and (>= c 216) (<= c 246)) (>= c 248)))

(defn space?
  "Python's chr(c).isspace() for a byte (latin-1)"
  [c]
  (or (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 32)) (= c 133) (= c 160)))

(defn split-forms
  "every top-level form's [start end) by records.py split_forms' rules (comments, strings, chars, brackets) -> a
   buffer of starts and a buffer of ends; an end past the source is clamped, as a Python slice is"
  [t]
  (let [n (vs.core/byte-count t) ss (buf) es (buf)
        emit (fn [st i] (buf-add! ss st) (buf-add! es (if (> i n) n i)))]
    (loop [i 0 depth 0 start -1]
      (if (< i n)
        (let [c (.charCodeAt t i)]
          (cond
            (= c 59) (recur (loop [i i] (if (and (< i n) (not= (.charCodeAt t i) 10)) (recur (inc i)) i)) depth start)
            (= c 34)
            (let [st (if (< start 0) i start)
                  i (loop [i (inc i)] (if (and (< i n) (not= (.charCodeAt t i) 34)) (recur (if (= (.charCodeAt t i) 92) (+ i 2) (inc i))) i))
                  i (inc i)]
              (if (= depth 0) (do (emit st i) (recur i depth -1)) (recur i depth st)))
            (= c 92)
            (let [st (if (< start 0) i start)
                  i (loop [i (+ i 2)] (if (and (< i n) (alnum? (.charCodeAt t i))) (recur (inc i)) i))]
              (if (= depth 0) (do (emit st i) (recur i depth -1)) (recur i depth st)))
            (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (inc depth) (if (< start 0) i start))
            (or (= c 41) (= c 93) (= c 125))
            (let [d (dec depth)]
              (if (and (= d 0) (>= start 0)) (do (emit start (inc i)) (recur (inc i) d -1)) (recur (inc i) d start)))
            (or (space? c) (= c 44))
            (if (and (= depth 0) (>= start 0)) (do (emit start i) (recur (inc i) depth -1)) (recur (inc i) depth start))
            :else (recur (inc i) depth (if (< start 0) i start))))
        (when (>= start 0) (emit start n))))
    [ss es]))

;; ── a serial session's dump -> the file's definitions (pmint.py analyze_file over records.py units_of) ─────────

(defn- row-tag?
  "a row records.py parse_rows keeps: one tag letter of VCNTDKYEISRJA, then a space"
  [s p e]
  (and (< (inc p) e) (= (.charCodeAt s (inc p)) 32)
       (let [c (.charCodeAt s p)]
         (or (= c 86) (= c 67) (= c 78) (= c 84) (= c 68) (= c 75) (= c 89) (= c 69) (= c 73) (= c 83) (= c 82)
             (= c 74) (= c 65)))))

(defn analyze-file
  "the file's definitions from its reference session dir (the source copy and ses.out): the K rows of request 1's
   window and the C rows of request 1 naming a K row, their spans, their Y rows split kind 1/2 and other, sorted and
   de-duplicated; the top-level forms classified; the declare's injection point -> a map"
  [dir logical base]
  (let [src (file/read-file (str dir "/" base))
        out (file/read-file (str dir "/ses.out"))
        _ (when (>= (.indexOf out "\r") 0) (fail (str dir "/ses.out holds a carriage return (Python reads it as a line end)")))
        nout (vs.core/byte-count out)
        fs (int-array 9)
        ;; the rows, in order
        ytag (buf) ka (buf) kb (buf) kc (buf) kd (buf) kn (buf)
        dr (buf) de (buf) cr (buf) cn (buf)
        _ (loop [p 0]
            (when (< p nout)
              (let [e (let [i (index-of out "\n" p)] (if (< i 0) nout i))]
                (when (row-tag? out p e)
                  (let [c (.charCodeAt out p)]
                    (field-starts out p e fs)
                    (cond
                      (= c 89) (do (buf-add! ytag (buf-n kn)) (buf-add! ka (fint out fs 1)) (buf-add! kb (fint out fs 2))
                                   (buf-add! kc -1) (buf-add! kd -1) (buf-add! kn (fstr out fs 7)))
                      (= c 75) (do (buf-add! ytag -1) (buf-add! ka (fint out fs 1)) (buf-add! kb (fint out fs 2))
                                   (buf-add! kc (fint out fs 3)) (buf-add! kd (fint out fs 4)) (buf-add! kn (fstr out fs 7)))
                      (= c 68) (do (buf-add! dr (fint out fs 1)) (buf-add! de (fint out fs 6)))
                      (= c 67) (do (buf-add! cr (fint out fs 1)) (buf-add! cn (fint out fs 4))))))
                (recur (inc e)))))
        nrow (buf-n kn)
        maxr0 (loop [i 0 m 0] (if (< i nrow) (recur (inc i) (if (> (buf-get ka i) m) (buf-get ka i) m)) m))
        maxr0 (loop [i 0 m maxr0] (if (< i (buf-n cn)) (recur (inc i) (if (> (buf-get cn i) m) (buf-get cn i) m)) m))
        ;; ys: r0 -> its pending Y rows (a chain through ynext); a K row pops them
        pend (int-array (+ maxr0 1)) ynext (int-array (+ nrow 1))
        _ (loop [r 0] (when (<= r maxr0) (aset pend r -1) (recur (inc r))))
        ;; kinfo: r0 -> slot (insertion order); a repeated r0 overwrites its slot
        kslot (int-array (+ maxr0 1))
        _ (loop [r 0] (when (<= r maxr0) (aset kslot r -1) (recur (inc r))))
        sr0 (buf) srow (buf) sdeps (buf)
        _ (loop [i 0]
            (when (< i nrow)
              (let [r0 (buf-get ka i)]
                (if (>= (buf-get ytag i) 0)
                  (do (aset ynext i (aget pend r0)) (aset pend r0 i))
                  (let [deps (aget pend r0) k (aget kslot r0)]
                    (aset pend r0 -1)
                    (if (< k 0)
                      (do (aset kslot r0 (buf-n sr0)) (buf-add! sr0 r0) (buf-add! srow i) (buf-add! sdeps deps))
                      (do (aset (aget srow 0) k i) (aset (aget sdeps 0) k deps))))))
              (recur (inc i))))
        ;; request 1's window: the D rows' ends in request order
        nd (buf-n dr)
        rids (let [o (b/sort-indices (fn [i j] (< (buf-get dr i) (buf-get dr j))) nd)] o)
        [lo hi] (loop [k 0 prev 0 found nil]
                  (if (< k nd)
                    (let [i (aget rids k) rid (buf-get dr i)
                          ;; a repeated rid keeps its last end (a dict's assignment), at its sorted place
                          last (loop [j (inc k) e (buf-get de i)]
                                 (if (and (< j nd) (= (buf-get dr (aget rids j)) rid)) (recur (inc j) (buf-get de (aget rids j))) [j e]))]
                      (recur (first last) (second last) (if (= rid 1) [prev (second last)] found)))
                    (if (nil? found) (fail (str dir ": no request 1 in ses.out (no D row)")) found)))
        units (buf)
        _ (loop [k 0]
            (when (< k (buf-n sr0))
              (let [r0 (buf-get sr0 k)] (when (and (<= lo r0) (< r0 hi)) (buf-add! units k)))
              (recur (inc k))))
        _ (loop [i 0]
            (when (< i (buf-n cr))
              (when (= (buf-get cr i) 1)
                (let [r0 (buf-get cn i)] (when (and (>= r0 0) (<= r0 maxr0) (>= (aget kslot r0) 0)) (buf-add! units (aget kslot r0)))))
              (recur (inc i))))
        nu (buf-n units)
        order (b/sort-indices (fn [i j] (< (buf-get kc (buf-get srow (buf-get units i))) (buf-get kc (buf-get srow (buf-get units j))))) nu)
        names (make-array (max 1 nu)) ss (int-array (max 1 nu)) es (int-array (max 1 nu))
        d12o (int-array (+ nu 1)) d12 (buf) d0o (int-array (+ nu 1)) d0 (buf)
        tmp12 (make-array (+ nrow 1)) tmp0 (make-array (+ nrow 1))
        _ (loop [q 0]
            (when (< q nu)
              (let [k (buf-get units (aget order q)) row (buf-get srow k)]
                (aset names q (buf-get kn row)) (aset ss q (buf-get kc row)) (aset es q (buf-get kd row))
                (let [[c12 c0] (loop [y (buf-get sdeps k) c12 0 c0 0]
                                 (if (< y 0)
                                   [c12 c0]
                                   (let [kind (buf-get kb y)]
                                     (if (or (= kind 1) (= kind 2))
                                       (do (aset tmp12 c12 (buf-get kn y)) (recur (aget ynext y) (inc c12) c0))
                                       (do (aset tmp0 c0 (buf-get kn y)) (recur (aget ynext y) c12 (inc c0)))))))
                      [u12 m12] (sorted-unique tmp12 c12)
                      [u0 m0] (sorted-unique tmp0 c0)]
                  (loop [j 0] (when (< j m12) (buf-add! d12 (aget u12 j)) (recur (inc j))))
                  (aset d12o (inc q) (buf-n d12))
                  (loop [j 0] (when (< j m0) (buf-add! d0 (aget u0 j)) (recur (inc j))))
                  (aset d0o (inc q) (buf-n d0))))
              (recur (inc q))))
        ;; the forms, located as pmint.py locates them (each text searched from the previous form's end)
        [fss fes] (split-forms src)
        nf (buf-n fss)
        fs-s (int-array (max 1 nf)) fs-e (int-array (max 1 nf)) fkind (make-array (max 1 nf)) fname (make-array (max 1 nf))
        spans (name-table (let [a (make-array (max 1 nu))] (loop [q 0] (when (< q nu) (aset a q (str (aget ss q) ":" (aget es q))) (recur (inc q)))) a) nu)
        _ (loop [k 0 pos 0]
            (when (< k nf)
              (let [st (buf-get fss k) en (buf-get fes k)
                    text (vs.core/byte-subs src st en)
                    i (index-of src text pos)
                    j (+ i (vs.core/byte-count text))
                    q (name-pos spans (str i ":" j))]
                (aset fs-s k i) (aset fs-e k j)
                (cond (>= q 0) (do (aset fkind k "def") (aset fname k (aget names q)))
                      (starts-with? text "(ns ") (aset fkind k "ns")
                      (starts-with? text "(declare") (aset fkind k "declare")
                      :else (aset fkind k "other"))
                (recur (inc k) j))))
        nsk (loop [k 0] (cond (= k nf) (fail (str dir "/" base ": no ns form")) (= (aget fkind k) "ns") k :else (recur (inc k))))
        ns-s (aget fs-s nsk) ns-e (aget fs-e nsk)
        nxt (loop [k 0 m (vs.core/byte-count src)] (if (< k nf) (recur (inc k) (if (and (> (aget fs-s k) ns-s) (< (aget fs-s k) m)) (aget fs-s k) m)) m))
        gap (or (vs.core/byte-index-of (vs.core/byte-subs src ns-e (if (< nxt ns-e) ns-e nxt)) "\n\n") -1)]
    {:source logical :base base :stem (if (and (>= (count base) 3) (= (subs base (- (count base) 3)) ".vs")) (subs base 0 (- (count base) 3)) base)
     :dir dir :src src :n nu :names names :s ss :e es :d12o d12o :d12 d12 :d0o d0o :d0 d0
     :nf nf :fs fs-s :fe fs-e :fkind fkind :fname fname :ns-end ns-e :inject-at (if (>= gap 0) (+ ns-e gap 1) -1)
     :nbytes (vs.core/byte-count src)}))

;; ── a worker's input file (pmint.py blanked_file) ────────────────────────────────────────────────────────────────

(defn- utf8-of-latin1
  "a latin-1 text's UTF-8 bytes (Python's str.encode() of a name records.py read as latin-1)"
  [s]
  (let [n (vs.core/byte-count s)]
    (if (loop [i 0] (if (< i n) (if (> (.charCodeAt s i) 127) false (recur (inc i))) true))
      s
      (do (b/init-bytes!)
          (let [out (buf)]
            (loop [i 0]
              (when (< i n)
                (let [c (.charCodeAt s i)]
                  (if (> c 127)
                    (do (buf-add! out (b/byte-str (bit-or 192 (bit-shift-right c 6)))) (buf-add! out (b/byte-str (bit-or 128 (bit-and c 63)))))
                    (buf-add! out (vs.core/byte-subs s i (inc i)))))
                (recur (inc i))))
            (buf-str out))))))

(defn blanked-file
  "the worker's input: the source with every def form whose name keep? refuses replaced by as many newlines as it
   held, and `(declare <every def's name>)` written at the injection point when a form was blanked -> [bytes blanked]"
  [fi keep?]
  (let [src (:src fi) nf (:nf fi) fs (:fs fi) fe (:fe fi) fkind (:fkind fi) fname (:fname fi)
        out (buf)
        ia (:inject-at fi)
        nblank (loop [k 0 c 0] (if (< k nf) (recur (inc k) (if (and (= (aget fkind k) "def") (not (keep? (aget fname k)))) (inc c) c)) c))
        decl (when (and (> nblank 0) (>= ia 0))
               (let [names (:names fi) n (:n fi) parts (buf)]
                 (buf-add! parts "(declare ")
                 (loop [q 0]
                   (when (< q n)
                     (let [nm (aget names q) sl (.indexOf nm "/")]
                       (when (> q 0) (buf-add! parts " "))
                       (buf-add! parts (if (>= sl 0) (vs.core/byte-subs nm (inc sl)) nm)))
                     (recur (inc q))))
                 (buf-add! parts ")")
                 (utf8-of-latin1 (buf-str parts))))]
    ;; the cuts in source order: the declare at ia (an empty span) before a cut that starts there
    (loop [k 0 cur 0 done-decl (nil? decl)]
      (let [ks (if (< k nf) (aget fs k) (vs.core/byte-count src))
            cut? (and (< k nf) (= (aget fkind k) "def") (not (keep? (aget fname k))))]
        (cond
          (and (not done-decl) (<= ia ks) (or cut? (>= k nf) (< ia ks)))
          (do (buf-add! out (vs.core/byte-subs src cur ia)) (buf-add! out decl) (recur k ia true))
          (>= k nf) (buf-add! out (vs.core/byte-subs src cur))
          cut? (let [seg (vs.core/byte-subs src (aget fs k) (aget fe k))
                     nl (loop [i 0 c 0] (if (< i (vs.core/byte-count seg)) (recur (inc i) (if (= (.charCodeAt seg i) 10) (inc c) c)) c))]
                 (buf-add! out (vs.core/byte-subs src cur (aget fs k)))
                 (buf-add! out (apply str (repeat nl "\n")))
                 (recur (inc k) (aget fe k) done-decl))
          :else (recur (inc k) cur done-decl))))
    [(buf-str out) nblank]))

(defn load-in-txt "a whole-file session's requests (pmint.py load_in_txt)" [base]
  (str "load 1 " (vs.core/byte-count base) "\n" base "dump 2 0\n"))

;; ── the in-file dependency graph ─────────────────────────────────────────────────────────────────────────────────

(defn graph
  "the file's in-file kind-1/2 graph as pmint2.py builds it: deps12 by name (a repeated name's LAST definition's rows),
   restricted to the file's names -> {:n :idx (position -> its name's last position) :off :to (CSR successors, the
   position itself dropped: reaches' self edge)} and the union-find roots for components"
  [fi]
  (let [n (:n fi) names (:names fi) tab (name-table names n)
        idx (int-array (max 1 n))
        _ (loop [i 0] (when (< i n) (aset idx i (name-pos tab (aget names i))) (recur (inc i))))
        d12o (:d12o fi) d12 (:d12 fi)
        off (int-array (+ n 1)) to (buf) uto (buf) uoff (int-array (+ n 1))]
    (loop [i 0]
      (when (< i n)
        (let [j (aget idx i)]
          (loop [k (aget d12o j)]
            (when (< k (aget d12o (inc j)))
              (let [t (name-pos tab (buf-get d12 k))]
                (when (and (>= t 0) (not= t i)) (buf-add! to t)))
              (recur (inc k))))
          (aset off (inc i) (buf-n to))
          ;; the union edges: name -> each in-file dep (self included: a no-op), by unique name
          (loop [k (aget d12o j)]
            (when (< k (aget d12o (inc j)))
              (let [t (name-pos tab (buf-get d12 k))] (when (>= t 0) (buf-add! uto t)))
              (recur (inc k))))
          (aset uoff (inc i) (buf-n uto)))
        (recur (inc i))))
    (let [toa (int-array (max 1 (buf-n to))) utoa (int-array (max 1 (buf-n uto)))]
      (loop [k 0] (when (< k (buf-n to)) (aset toa k (buf-get to k)) (recur (inc k))))
      (loop [k 0] (when (< k (buf-n uto)) (aset utoa k (buf-get uto k)) (recur (inc k))))
      {:n n :idx idx :off off :to toa :uoff uoff :uto utoa})))

(defn- uf-find [parent x]
  (loop [x x]
    (let [p (aget parent x)]
      (if (= p x) x (let [g (aget parent p)] (aset parent x g) (recur g))))))

(defn components
  "the union-find over the names and their in-file deps -> [roots per position, the number of components, the giant's
   size] (pmint2.py components: Counter over the names, a repeated name counted each time)"
  [g]
  (let [n (:n g) idx (:idx g) uoff (:uoff g) uto (:uto g)
        parent (int-array (max 1 n))]
    (loop [i 0] (when (< i n) (aset parent i i) (recur (inc i))))
    (loop [i 0]
      (when (< i n)
        (let [a (aget idx i)]
          (loop [k (aget uoff i)]
            (when (< k (aget uoff (inc i)))
              (let [ra (uf-find parent a) rb (uf-find parent (aget uto k))]
                (when (not= ra rb) (aset parent ra rb)))
              (recur (inc k)))))
        (recur (inc i))))
    (let [roots (int-array (max 1 n)) cnt (int-array (max 1 n))]
      (loop [i 0] (when (< i n) (let [r (uf-find parent (aget idx i))] (aset roots i r) (aset cnt r (inc (aget cnt r)))) (recur (inc i))))
      (let [[nc giant] (loop [r 0 nc 0 gm 0] (if (< r n) (recur (inc r) (if (> (aget cnt r) 0) (inc nc) nc) (if (> (aget cnt r) gm) (aget cnt r) gm)) [nc gm]))]
        [roots nc giant]))))

(defn- walk!
  "adds position i's reach to the walk stamped st (seen: an int-array of stamps), counting each position it adds in
   cnt (an int-array of one); nil. Loops return scalars only: a vector a node would cost kilobytes here"
  [off to seen st stack cnt i]
  (when (not= (aget seen i) st)
    (aset seen i st)
    (aset stack 0 i)
    (aset cnt 0 (inc (aget cnt 0)))
    (loop [sp 1]
      (when (> sp 0)
        (let [x (aget stack (dec sp)) e (aget off (inc x))]
          (recur (loop [k (aget off x) sp (dec sp)]
                   (if (< k e)
                     (let [y (aget to k)]
                       (if (= (aget seen y) st)
                         (recur (inc k) sp)
                         (do (aset seen y st) (aset stack sp y) (aset cnt 0 (inc (aget cnt 0))) (recur (inc k) (inc sp)))))
                     sp))))))))

(defn scratch-for "a walk's tables over n positions: [seen stack stamp count]" [n]
  [(int-array (max 1 n)) (int-array (max 1 n)) (int-array 1) (int-array 1)])

(defn- next-stamp! [sc] (let [st (inc (aget (nth sc 2) 0))] (aset (nth sc 2) 0 st) (aset (nth sc 3) 0 0) st))

(defn set-size
  "|the union of the reach of positions [lo, hi)| (pmint2.py setsize)"
  [g sc lo hi]
  (let [st (next-stamp! sc) off (:off g) to (:to g) seen (nth sc 0) stack (nth sc 1) cnt (nth sc 3)]
    (loop [i lo] (when (< i hi) (walk! off to seen st stack cnt i) (recur (inc i))))
    (aget cnt 0)))

;; ── the partition (pmint2.py plan_file, cand_costs, dp_partition) ─────────────────────────────────────────────────

(defn plan-file
  "the file's candidate boundaries, its range sizes and the DP over them for k = 1 .. min(kmax, max(1, n // 8)) ->
   {:dp [[max sum] per k] :parts [[[lo hi] …] per k] :comps :giant}"
  [fi g rate parse-s boot-s kmax]
  (let [n (:n fi)
        [roots nc giant] (components g)
        mark (int-array (+ n 1))
        stride (max 1 (quot n 160))
        _ (loop [i 0] (when (< i n) (aset mark i 1) (recur (+ i stride))))
        _ (aset mark 0 1)
        _ (loop [i 0 prev -1] (when (< i n) (let [r (aget roots i)] (when (not= r prev) (aset mark i 1)) (recur (inc i) r))))
        cand (let [bb (buf)] (loop [i 0] (when (< i n) (when (= (aget mark i) 1) (buf-add! bb i)) (recur (inc i)))) bb)
        m (buf-n cand)
        ca (int-array (+ m 1))
        _ (loop [k 0] (when (< k m) (aset ca k (buf-get cand k)) (recur (inc k))))
        _ (aset ca m n)                              ;; cand[b] if b < m else n
        w (inc m)
        cnt (int-array (* m w))                     ;; |union of reach over [cand a, cand b)| at a*w+b
        sc (scratch-for n)
        off (:off g) to (:to g) seen (nth sc 0) stack (nth sc 1) cell (nth sc 3)
        _ (loop [a 0]
            (when (< a m)
              (let [st (next-stamp! sc)]
                (loop [bb (inc a) i (aget ca a)]
                  (when (<= bb m)
                    (let [hi (aget ca bb)]
                      (loop [i i] (when (< i hi) (walk! off to seen st stack cell i) (recur (inc i))))
                      (aset cnt (+ (* a w) bb) (aget cell 0))
                      (recur (inc bb) hi)))))
              (recur (inc a))))
        bp (+ boot-s parse-s)
        kk (min kmax (max 1 (quot n 8)))
        ;; the layers: (max, sum, argmin a) per b — layer 0 is [0, b)
        lmx (make-array kk) lsm (make-array kk) larg (make-array kk)
        inf ##Inf]
    (let [mx0 (double-array w) sm0 (double-array w) ag0 (int-array w)]
      (loop [bb 0] (when (<= bb m) (aset ag0 bb -1) (recur (inc bb))))
      (aset mx0 0 inf) (aset sm0 0 inf)
      (loop [bb 1] (when (<= bb m) (let [c (+ bp (* rate (aget cnt bb)))] (aset mx0 bb c) (aset sm0 bb c) (aset ag0 bb 0)) (recur (inc bb))))
      (aset lmx 0 mx0) (aset lsm 0 sm0) (aset larg 0 ag0))
    (loop [p 1]
      (when (< p kk)
        (let [pmx (aget lmx (dec p)) psm (aget lsm (dec p))
              mx (double-array w) sm (double-array w) ag (int-array w)]
          (aset mx 0 inf) (aset sm 0 inf) (aset ag 0 -1)
          (loop [bb 1]
            (when (<= bb m)
              (let [[bm bs ba]
                    (loop [a 1 bm inf bs inf ba -1]
                      (if (< a bb)
                        (let [am (aget pmx a)]
                          (if (< am inf)
                            (let [c (+ bp (* rate (aget cnt (+ (* a w) bb))))
                                  vm (if (< am c) c am)
                                  vs (+ (aget psm a) c)]
                              (if (or (< vm bm) (and (not (> vm bm)) (< vs bs)))
                                (recur (inc a) vm vs a)
                                (recur (inc a) bm bs ba)))
                            (recur (inc a) bm bs ba)))
                        [bm bs ba]))]
                (aset mx bb bm) (aset sm bb bs) (aset ag bb ba))
              (recur (inc bb))))
          (aset lmx p mx) (aset lsm p sm) (aset larg p ag))
        (recur (inc p))))
    (let [neg (fn [x len] (if (< x 0) (+ x len) x))      ;; Python's negative index (an unreachable layer's -1)
          dps (buf) parts (buf)]
      (loop [k 1]
        (when (<= k kk)
          (if (= k 1)
            (let [c (+ bp (* rate (aget cnt m)))]
              (buf-add! dps [c c]) (buf-add! parts [[0 n]]))
            (let [top-m (aget (aget lmx (dec k)) m) top-s (aget (aget lsm (dec k)) m)
                  ps (loop [li (dec k) bb m out ()]
                       (if (< li 0)
                         (vec out)
                         (let [a (aget (aget larg li) (neg bb w))
                               lo (if (< a m) (aget ca (neg a (inc m))) n)
                               hi (if (< bb m) (aget ca (neg bb (inc m))) n)]
                           (recur (dec li) a (cons [lo hi] out)))))]
              (buf-add! dps [top-m top-s]) (buf-add! parts ps)))
          (recur (inc k))))
      {:dp (buf-vec dps) :parts (buf-vec parts) :comps nc :giant giant :kk kk})))

(defn lpt-makespan
  "the longest-processing-time list schedule's makespan of the task walls on jobs workers (pmint2.py lpt_makespan)"
  [secs jobs]
  (let [v (vec secs) o (b/sort-indices (fn [i j] (> (nth v i) (nth v j))) (count v))
        loads (make-array jobs)]
    (loop [i 0] (when (< i jobs) (aset loads i 0.0) (recur (inc i))))
    (loop [k 0]
      (when (< k (count v))
        (let [s (nth v (aget o k))
              i (loop [j 1 bi 0] (if (< j jobs) (recur (inc j) (if (< (aget loads j) (aget loads bi)) j bi)) bi))]
          (aset loads i (+ (aget loads i) s)))
        (recur (inc k))))
    (loop [j 1 m (aget loads 0)] (if (< j jobs) (recur (inc j) (if (> (aget loads j) m) (aget loads j) m)) m))))

;; ── plan2 (pmint2.py do_plan2) ──────────────────────────────────────────────────────────────────────────────────

(defn- base-of [s] (let [i (.lastIndexOf s "/")] (if (< i 0) s (vs.core/byte-subs s (inc i)))))   ;; a byte index, a byte cut (UN §2.6)

(defn list-dir
  "the names in directory d, in byte order (Python's sorted(os.listdir(d)))"
  [d]
  (let [pre (if (= (.charCodeAt d (dec (vs.core/byte-count d))) 47) d (str d "/")) np (vs.core/byte-count pre)
        v (vec (keep (fn [p] (when (and (> (vs.core/byte-count p) np) (starts-with? p pre) (< (index-of p "/" np) 0)) (vs.core/byte-subs p np)))
                     (rest (file-seq d))))]
    (b/sort-strings v)))

(defn serial-walls
  "<work>/serial-rows.json -> [[file wall] …] in file order (a repeated file: the dict's last wall)"
  [work]
  (let [s (file/read-file (str work "/serial-rows.json"))]
    (mapv (fn [p] [(json-field-str s p "file")
                   (let [at (b/json-field-at s p "wall")] (when (nil? at) (fail "a serial row without wall")) (json-number s at))])
          (b/json-array-positions s 0))))

(defn- lookup [pairs k] (loop [i (dec (count pairs))] (cond (< i 0) nil (= (first (nth pairs i)) k) (second (nth pairs i)) :else (recur (dec i)))))

(defn reference-files
  "the reference dumps under <work>/serial, analyzed, in stem order"
  [work]
  (mapv (fn [stem]
          (let [d (str work "/serial/" stem)
                meta (file/read-file (str d "/meta.json"))]
            (analyze-file d (json-field-str meta 0 "logical") (json-field-str meta 0 "base"))))
        (list-dir (str work "/serial"))))

(defn- json-list [items] (str "[" (apply str (interpose ", " items)) "]"))

(defn- def-json [fi q]
  (let [d12o (:d12o fi) d12 (:d12 fi) d0o (:d0o fi) d0 (:d0 fi)
        names (fn [o bb] (json-list (map (fn [k] (json-str (buf-get bb k))) (range (aget o q) (aget o (inc q))))))]
    (str "{\"name\": " (json-str (aget (:names fi) q)) ", \"s\": " (aget (:s fi) q) ", \"e\": " (aget (:e fi) q)
         ", \"deps12\": " (names d12o d12) ", \"deps0\": " (names d0o d0) "}")))

(defn- form-json [fi k]
  (str "{\"s\": " (aget (:fs fi) k) ", \"e\": " (aget (:fe fi) k) ", \"kind\": " (json-str (aget (:fkind fi) k))
       ", \"name\": " (let [nm (aget (:fname fi) k)] (if (nil? nm) "null" (json-str nm))) "}"))

(defn plan2
  "the plan over the reference dumps: per file its definitions, the DP's (max, sum) for each task count, the beam's
   choice of task counts by LPT makespan on `jobs`, the tasks; the PLAN2 lines printed and the plan written to outp as
   pmint2.py's json.dump writes it. parse-s-of: a file's stem -> its parse probe's wall (seconds)"
  [work jobs outp rate-factor parse-s-of]
  (let [boot-s 0.42
        fis (reference-files work)
        rows (serial-walls work)
        per (mapv (fn [fi]
                    (let [n (:n fi)
                          swall (let [w (lookup rows (:source fi))] (when (nil? w) (fail (str "no serial row for " (:source fi)))) w)
                          ps (parse-s-of (:stem fi))
                          d (- swall ps)
                          rate (/ (* rate-factor (if (> d 0.0) d 0.0)) (max 1 n))
                          g (graph fi)
                          pf (plan-file fi g rate ps boot-s 10)
                          sc (scratch-for n)
                          bp (+ boot-s ps)
                          sizes (mapv (fn [parts] (mapv (fn [[lo hi]] (set-size g sc lo hi)) parts)) (:parts pf))
                          costs (mapv (fn [sz] (mapv (fn [z] (+ bp (* rate z))) sz)) sizes)]
                      (println (str "PLAN2 " (:source fi) ": " n " defs · serial " (py-fixed swall 1) "s · parse "
                                    (py-fixed ps 1) "s · rate " (py-fixed (* rate 1000) 1) " ms/def · components "
                                    (:comps pf) " (giant " (:giant pf) ")"))
                      (loop [k 1]
                        (when (<= k (:kk pf))
                          (let [[mx sm] (nth (:dp pf) (dec k))]
                            (println (str "PLAN2   k=" k ": pred max " (py-fixed mx 1) "s · sum " (py-fixed sm 1) "s")))
                          (recur (inc k))))
                      {:fi fi :rate rate :parse-s ps :pf pf :sizes sizes :costs costs}))
                  fis)
        nfile (count per)
        preds-for (fn [state] (vec (mapcat (fn [i] (nth (:costs (nth per i)) (dec (nth state i)))) (range nfile))))
        ms-of (fn [state] (lpt-makespan (preds-for state) jobs))
        start (vec (repeat nfile 1))
        [best-ms best]
        (loop [beam [[(ms-of start) start]] seen #{start} best-ms (ms-of start) best start]
          (let [[nxt seen]
                (reduce (fn [[nxt seen] [_ state]]
                          (if (>= (reduce + 0 state) 44)
                            [nxt seen]
                            (reduce (fn [[nxt seen] i]
                                      (if (<= (inc (nth state i)) (:kk (:pf (nth per i))))
                                        (let [ns (assoc state i (inc (nth state i)))]
                                          (if (contains? seen ns) [nxt seen] [(conj nxt [(ms-of ns) ns]) (conj seen ns)]))
                                        [nxt seen]))
                                    [nxt seen] (range nfile))))
                        [[] seen] beam)]
            (if (empty? nxt)
              [best-ms best]
              (let [lt (fn [[ma sa] [mb sb]]
                         (or (< ma mb)
                             (and (not (> ma mb))
                                  (loop [i 0] (cond (= i (count sa)) false (< (nth sa i) (nth sb i)) true (> (nth sa i) (nth sb i)) false :else (recur (inc i)))))))
                    o (b/sort-indices (fn [i j] (lt (nth nxt i) (nth nxt j))) (count nxt))
                    beam (mapv (fn [k] (nth nxt (aget o k))) (range (min 10 (count nxt))))]
                (if (< (first (first beam)) (- best-ms 0.25))
                  (recur beam seen (first (first beam)) (second (first beam)))
                  [best-ms best])))))
        sel (reduce (fn [acc i]
                      (let [k (base-of (:source (:fi (nth per i)))) v (nth best i)
                            j (loop [j 0] (cond (= j (count acc)) -1 (= (first (nth acc j)) k) j :else (recur (inc j))))]
                        (if (< j 0) (conj acc [k v]) (assoc acc j [k v]))))
                    [] (range nfile))
        _ (println (str "PLAN2 selection: k per file {" (apply str (interpose ", " (map (fn [[k v]] (str (text/quote-str k) ": " v)) sel)))
                        "} · predicted makespan " (py-fixed best-ms 1) "s"))
        out (buf)
        tot (loop [i 0 owned 0 compiled 0]
              (if (< i nfile)
                (let [pi (nth per i) fi (:fi pi) rate (:rate pi) parse-s (:parse-s pi) pf (:pf pi) sizes (:sizes pi) costs (:costs pi)
                      k (nth best i)
                      parts (nth (:parts pf) (dec k)) sz (nth sizes (dec k)) cs (nth costs (dec k))
                      o (reduce + 0 (map (fn [[lo hi]] (- hi lo)) parts))
                      c (reduce + 0 sz)]
                  (buf-add! out (str (if (> i 0) ", " "") "{\"source\": " (json-str (:source fi)) ", \"base\": " (json-str (:base fi))
                                     ", \"stem\": " (json-str (:stem fi)) ", \"defs\": ["))
                  (loop [q 0] (when (< q (:n fi)) (buf-add! out (str (if (> q 0) ", " "") (def-json fi q))) (recur (inc q))))
                  (buf-add! out "], \"forms\": [")
                  (loop [q 0] (when (< q (:nf fi)) (buf-add! out (str (if (> q 0) ", " "") (form-json fi q))) (recur (inc q))))
                  (buf-add! out (str "], \"ns_end\": " (:ns-end fi) ", \"inject_at\": " (if (< (:inject-at fi) 0) "null" (:inject-at fi))
                                     ", \"nbytes\": " (:nbytes fi) ", \"rate\": " (py-repr rate) ", \"parse_s\": " (py-repr parse-s)
                                     ", \"tasks\": ["))
                  (loop [t 0]
                    (when (< t (count parts))
                      (let [[lo hi] (nth parts t)]
                        (buf-add! out (str (if (> t 0) ", " "") "{\"owned\": "
                                           (json-list (map (fn [q] (json-str (aget (:names fi) q))) (range lo hi)))
                                           ", \"set_size\": " (nth sz t) ", \"pred_s\": " (py-repr (py-round (nth cs t) 2)) "}")))
                      (recur (inc t))))
                  (buf-add! out "]}")
                  (println (str "PLAN2 " (:source fi) ": k=" k " · owned " o " · compiled " c))
                  (recur (inc i) (+ owned o) (+ compiled c)))
                [owned compiled]))
        [owned compiled] tot]
    (println (str "PLAN2 PROOF: owned sets sum to " owned " defs, pairwise disjoint by construction (contiguous ranges "
                  "tile each file's source order); total compiled " compiled " (" (py-fixed (/ (double compiled) (max 1 owned)) 2)
                  "x); predicted makespan " (py-fixed best-ms 1) "s on " jobs " jobs"))
    (file/write-file outp (str "{\"files\": [" (buf-str out) "], \"jobs\": " jobs ", \"boot_s\": 0.42, \"totals\": {\"owned\": "
                               owned ", \"compiled\": " compiled ", \"pred_makespan_s\": " (py-repr (py-round best-ms 1)) "}}"))
    per))

;; ── run2's tasks (pmint2.py do_run2, up to its sessions) ────────────────────────────────────────────────────────

(defn closure-names
  "the names of the in-file kind-1/2 closure of the seed names, in source order (pmint2.py closure_of, sorted by each
   name's last position)"
  [fi g sc seeds]
  (let [n (:n fi) names (:names fi) tab (name-table names n)
        st (next-stamp! sc) off (:off g) to (:to g) seen (nth sc 0) stack (nth sc 1) cell (nth sc 3)]
    (doseq [nm seeds] (let [q (name-pos tab nm)] (when (< q 0) (fail (str "task name " nm " is no definition of " (:source fi)))) (walk! off to seen st stack cell q)))
    (let [out (buf)] (loop [i 0] (when (< i n) (when (= (aget seen i) st) (buf-add! out (aget names i))) (recur (inc i)))) out)))

(defn run2-tasks
  "the plan's tasks over the reference dumps: each task's closure checked against the plan's set_size, its worker input
   written to <work>/par2/f<fi>t<ti>/ses/ (the blanked source, in.txt); the tasks in LPT order (longest predicted first,
   stable) -> [[tag source owned-count closure-count dir stem] …]. Prints run2's `RUN2:` line"
  [work planp jobs]
  (let [fis (reference-files work)
        s (file/read-file planp)
        fat (b/json-field-at s 0 "files")
        fps (b/json-array-positions s fat)
        tasks (buf)]
    (mkdir! (str work "/par2"))
    (loop [f 0]
      (when (< f (count fps))
        (let [fp (nth fps f)
              src (json-field-str s fp "source")
              fi (or (some (fn [x] (when (= (:source x) src) x)) fis) (fail (str "the plan's " src " has no reference dump")))
              g (graph fi) sc (scratch-for (:n fi))
              tps (b/json-array-positions s (b/json-field-at s fp "tasks"))]
          (loop [t 0]
            (when (< t (count tps))
              (let [tp (nth tps t)
                    owned (mapv (fn [p] (b/json-str s p)) (b/json-array-positions s (b/json-field-at s tp "owned")))
                    size (b/json-read s (b/json-field-at s tp "set_size"))
                    pred (json-number s (b/json-field-at s tp "pred_s"))
                    cset (closure-names fi g sc owned)
                    _ (when (not= (buf-n cset) size)
                        (fail (str "AssertionError: (" (text/quote-str src) ", " (buf-n cset) ", " size ")")))
                    tab (name-table (aget cset 0) (buf-n cset))
                    tag (str "f" f "t" t)
                    d (str work "/par2/" tag) sdir (str d "/ses")]
                (mkdir! d) (mkdir! sdir)
                (file/write-file (str sdir "/" (:base fi)) (first (blanked-file fi (fn [nm] (>= (name-pos tab nm) 0)))))
                (file/write-file (str sdir "/in.txt") (load-in-txt (:base fi)))
                (buf-add! tasks [pred tag src (count owned) (buf-n cset) sdir (:stem fi) owned (buf-vec cset) (:base fi)]))
              (recur (inc t))))
          (recur (inc f)))))
    (let [v (buf-vec tasks)
          o (b/sort-indices (fn [i j] (> (first (nth v i)) (first (nth v j)))) (count v))
          ordered (mapv (fn [k] (subvec (nth v (aget o k)) 1)) (range (count v)))]
      (println (str "RUN2: " (count v) " tasks over " (count fps) " files · jobs " jobs " · compiled "
                    (reduce + 0 (map (fn [t] (nth t 3)) ordered)) " defs"))
      ordered)))
