(ns vs.bench.splits-equal
  "splits-equal <list-file> — the typed rewrites against the code they replaced, over every file the list names (one
   path a line): vs.toolchain.session/split-forms and vs.toolchain.mintplan/split-forms against their previous bodies
   (copied below from the commit before), vs.toolchain.sha256/hex against (apply str) over its pairs, and
   vs.toolchain.bytes/join-bytes over a vector against the reduce it had. Prints `EQUAL <what> <n> <differing>` and
   each one's wall in ms. Run as the records tool is."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sha256 :as h]
            [vs.toolchain.session :as s]
            [vs.toolchain.mintplan :as mp]))

(defn- now [] (System/currentTimeMillis))

;; ── the previous bodies ──
(defn- find-str [t sub p] (if (>= p (count t)) -1 (let [r (vs.core/rt-str-find t sub p)] (if (nil? r) -1 r))))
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

(defn- old-session-split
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
            (or (py-space? c) (= c 44)) (if (and (= depth 0) (>= start 0))
                                          (recur (inc i) depth -1 (conj out (subs t start i)))
                                          (recur (inc i) depth start out))
            :else (recur (inc i) depth (if (< start 0) i start) out)))))))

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

(defn- old-session-split-text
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

(defn- old-mint-split
  "every top-level form's [start end) by records.py split_forms' rules (comments, strings, chars, brackets) -> a
   buffer of starts and a buffer of ends; an end past the source is clamped, as a Python slice is"
  [t]
  (let [n (count t) ss (mp/buf) es (mp/buf)
        emit (fn [st i] (mp/buf-add! ss st) (mp/buf-add! es (if (> i n) n i)))]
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
                  i (loop [i (+ i 2)] (if (and (< i n) (mp/alnum? (.charCodeAt t i))) (recur (inc i)) i))]
              (if (= depth 0) (do (emit st i) (recur i depth -1)) (recur i depth st)))
            (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (inc depth) (if (< start 0) i start))
            (or (= c 41) (= c 93) (= c 125))
            (let [d (dec depth)]
              (if (and (= d 0) (>= start 0)) (do (emit start (inc i)) (recur (inc i) d -1)) (recur (inc i) d start)))
            (or (mp/space? c) (= c 44))
            (if (and (= depth 0) (>= start 0)) (do (emit start i) (recur (inc i) depth -1)) (recur (inc i) depth start))
            :else (recur (inc i) depth (if (< start 0) i start))))
        (when (>= start 0) (emit start n))))
    [ss es]))

(def ^:private hexd "0123456789abcdef")
(defn- old-hex [x] (let [d (vs.core/rt-crypto-sha256 x) d (if (binary? d) (vs.core/rt-bin-str d) d)]
                     (apply str (map (fn [i] (let [c (bit-and (.charCodeAt d i) 255)] (str (subs hexd (quot c 16) (inc (quot c 16))) (subs hexd (rem c 16) (inc (rem c 16)))))) (range 32)))))
(defn- old-join [parts] (let [n (reduce (fn [a s] (+ a (count s))) 0 parts) out (b/leaf n)] (reduce (fn [p s] (b/put-str out p s)) 0 parts) out))
(defn- bufv [bf] (mapv (fn [i] (mp/buf-get bf i)) (range (mp/buf-n bf))))

(defn- run []
  (b/init-bytes!)
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        texts (vec (keep (fn [p] (let [r (wasi/path-read p)] (when-not (number? r) r))) paths))
        bytes (reduce + 0 (map count texts))
        cmp (fn [what f g]
              (let [t0 (now) a (mapv f texts) t1 (now) c (mapv g texts) t2 (now)
                    bad (count (filter false? (map = a c)))]
                (println (str "EQUAL " what " " (count texts) " " bad " · new " (- t1 t0) " ms · old " (- t2 t1) " ms"))))]
    (println (str "FILES " (count texts) " " bytes " bytes"))
    (cmp "session/split-forms" s/split-forms old-session-split)
    (cmp "session/split-forms-text" s/split-forms-text old-session-split-text)
    (cmp "mintplan/split-forms" (fn [t] (let [[ss es] (mp/split-forms t)] [(bufv ss) (bufv es)])) (fn [t] (let [[ss es] (old-mint-split t)] [(bufv ss) (bufv es)])))
    (cmp "sha256/hex" h/hex old-hex)
    (cmp "bytes/join-bytes" (fn [t] (b/join-bytes [t "/" (subs t 0 (min 40 (count t))) ""])) (fn [t] (old-join [t "/" (subs t 0 (min 40 (count t))) ""])))
    0))

(System/exit (run))
