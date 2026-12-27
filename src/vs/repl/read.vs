(ns vs.repl.read
  "vs.repl.read — what may reach the reader. The compiler's reader TRAPS (a wasm trap: nothing in the instance can
   catch it, so the session would end) on some malformed input — `sim-fixes` D2c, not landed. MEASURED on the
   landed artifact (one process per input, vs/repl/REPL-DECISIONS.md E6): an unclosed or mismatched delimiter, a
   stray closer, an unterminated string, `#=`, `#inst`, `#:ns{…}`, a map literal with an odd number of forms, a
   lone `\\`, a lone `:` all trap; `#uuid`, `#?`, `##Inf`, `#{…}`, `#(…)`, `#\"…\"`, `#'x`, `#_`, `^meta`, named
   characters, `::kw`, ratios and the quote prefixes read.

   `check` walks the source's SHAPE — delimiters, strings, characters, comments, the dispatch forms, a map's form
   count — and answers nil when the reader can be trusted with it, else the read error to print. It reads no value:
   it only decides. When D2c lands it stays as a cheap first line." {:vs/lang true})

(defn- ws? [b] (or (= b 32) (= b 9) (= b 10) (= b 13) (= b 44) (= b 12)))
(defn- delim? [b] (or (ws? b) (= b 40) (= b 41) (= b 91) (= b 93) (= b 123) (= b 125) (= b 34) (= b 59)))
(defn- letter? [b] (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122))))
(defn- alnum? [b] (or (letter? b) (and (>= b 48) (<= b 57))))

(defn- fail [msg] (throw (ex-info msg {:vs.repl/read-error true})))

(defn- b-at [s i] (.charCodeAt s i))

(defn- skip-ws
  "past whitespace, commas and ; comments"
  [s i]
  (let [n (count s)]
    (loop [i i]
      (cond (>= i n) i
            (ws? (b-at s i)) (recur (inc i))
            (= 59 (b-at s i)) (recur (loop [j i] (if (and (< j n) (not= 10 (b-at s j))) (recur (inc j)) j)))
            :else i))))

(defn- utf8-len [b] (cond (< b 0x80) 1 (< b 0xE0) 2 (< b 0xF0) 3 :else 4))

(defn- scan-string
  "past the closing quote of a string whose opening quote is at i"
  [s i]
  (let [n (count s)]
    (loop [j (inc i)]
      (cond (>= j n) (fail "EOF while reading string")
            (= 92 (b-at s j)) (recur (+ j 2))
            (= 34 (b-at s j)) (inc j)
            :else (recur (inc j))))))

(defn- scan-token
  "past a symbol / number / keyword token starting at i"
  [s i]
  (let [n (count s)
        j (loop [j i] (if (and (< j n) (not (delim? (b-at s j)))) (recur (inc j)) j))
        t (subs s i j)]
    (if (or (= t ":") (= t "::")) (fail (str "Invalid token: " t)) j)))

(defn- scan-char
  "past a character literal whose backslash is at i"
  [s i]
  (let [n (count s)]
    (if (>= (inc i) n)
      (fail "EOF while reading character")
      (let [b (b-at s (inc i)) j (+ i 1 (utf8-len b))]
        (if (letter? b)
          (loop [k j] (if (and (< k n) (alnum? (b-at s k))) (recur (inc k)) k))
          j)))))

(declare scan-form)

(defn- scan-seq
  "past the closer of a sequence whose items start at i -> [next-index counted-forms]"
  [s i closer]
  (let [n (count s)]
    (loop [i i cnt 0]
      (let [i (skip-ws s i)]
        (if (>= i n)
          (fail (str "EOF while reading, expected " (char closer)))
          (let [b (b-at s i)]
            (cond (= b closer) [(inc i) cnt]
                  (or (= b 41) (= b 93) (= b 125)) (fail (str "Unmatched delimiter: " (char b)))
                  :else (let [[j counts?] (scan-form s i)] (recur j (if counts? (inc cnt) cnt))))))))))

(defn- scan-coll [s i closer map?]
  (let [[j cnt] (scan-seq s i closer)]
    (if (and map? (odd? cnt)) (fail "Map literal must contain an even number of forms") j)))

(defn- scan-next
  "the form after a prefix (quote, deref, meta …) at i; it must exist"
  [s i]
  (let [i (skip-ws s i)]
    (if (>= i (count s)) (fail "EOF while reading") (nth (scan-form s i) 0))))

(defn scan-form
  "one form at i (whitespace already skipped) -> [next-index counts?] (a #_ discard does not count)"
  [s i]
  (let [n (count s) b (b-at s i)]
    (cond
      (= b 40) [(scan-coll s (inc i) 41 false) true]
      (= b 91) [(scan-coll s (inc i) 93 false) true]
      (= b 123) [(scan-coll s (inc i) 125 true) true]
      (or (= b 41) (= b 93) (= b 125)) (fail (str "Unmatched delimiter: " (char b)))
      (= b 34) [(scan-string s i) true]
      (= b 92) [(scan-char s i) true]
      (or (= b 39) (= b 96) (= b 64)) [(scan-next s (inc i)) true]
      (= b 126) [(scan-next s (if (and (< (inc i) n) (= 64 (b-at s (inc i)))) (+ i 2) (inc i))) true]
      (= b 94) [(scan-next s (scan-next s (inc i))) true]
      (= b 35)
      (if (>= (inc i) n)
        (fail "EOF after #")
        (let [c (b-at s (inc i))]
          (cond
            (= c 123) [(scan-coll s (+ i 2) 125 false) true]
            (= c 40) [(scan-coll s (+ i 2) 41 false) true]
            (= c 34) [(scan-string s (inc i)) true]
            (= c 39) [(scan-next s (+ i 2)) true]
            (= c 95) [(scan-next s (+ i 2)) false]
            (= c 94) [(scan-next s (scan-next s (+ i 2))) true]
            (= c 35) [(scan-token s (+ i 2)) true]
            (= c 33) [(loop [j i] (if (and (< j n) (not= 10 (b-at s j))) (recur (inc j)) j)) false]
            (= c 63) (let [k (if (and (< (+ i 2) n) (= 64 (b-at s (+ i 2)))) (+ i 3) (+ i 2))]
                       (if (and (< k n) (= 40 (b-at s k)))
                         [(scan-coll s (inc k) 41 false) true]
                         (fail "reader conditional body must be a list")))
            ;; a tagged literal: its tag, then its form
            (letter? c) [(scan-next s (scan-token s (inc i))) true]
            ;; a namespaced map: `#:ns{…}`, `#::{…}`, `#::alias{…}`
            (= c 58) (let [k (loop [j (+ i 2)] (if (and (< j n) (not (delim? (b-at s j)))) (recur (inc j)) j))]
                       (if (and (< k n) (= 123 (b-at s k)))
                         [(scan-coll s (inc k) 125 true) true]
                         (fail "Namespaced map must specify a map")))
            :else (fail (str "Unsupported reader macro #" (char c) " (#= is not read by this REPL)")))))
      :else [(scan-token s i) true])))

(defn check
  "nil when every form of s can be handed to the reader, else the read error"
  [s]
  (try
    (let [n (count s)]
      (loop [i 0]
        (let [i (skip-ws s i)]
          (if (>= i n) nil (recur (nth (scan-form s i) 0))))))
    (catch Exception e (ex-message e))))
