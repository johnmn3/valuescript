(ns vs.toolchain.serving
  "vs.toolchain.serving — THE SERVING TABLE (model-migration D6-107, narrowed per D6-110) in the language:
   toolchain/serving-table.py re-encoded, its output byte for byte. The corpus record defs the pair can be asked to
   serve by name, as `name<TAB>params<TAB>results<TAB>sig` rows sorted by name, derived from the records tree alone;
   bake.vs `serving-rows` turns each into a stub member of the link's template. The admission rules, the eve and
   kernel-port exclusions and the head-only sig classification are serving-table.py's header; this file decides
   nothing new.

   The Python reads its text as UTF-8; this file reads bytes. They agree byte for byte while the syntax the scan keys on
   is ASCII (every delimiter, `&`, `def`, the record lines' keys): its whitespace is ASCII's (Python's `\\s` also takes
   U+0085, U+00A0 and the U+2000 spaces, which no def head carries), a byte >= 0x80 is a word byte to the `&` test
   (Python's `\\w` holds of letters, not of punctuation like U+2014), and a record's head is its first 2048 code
   points, counted by UTF-8 lead bytes."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.records :as r]))

(b/init-bytes!)

(defn- c-at [s i] (.charCodeAt s i))

(defn- ws? "Python's `\\s` over ASCII (str.isspace: \\t-\\r, \\x1c-\\x1f, space)" [c] (or (<= 9 c 13) (<= 28 c 32)))
(defn- skip-c? "_skip_ws's ' \\t\\r\\n,'" [c] (or (= c 32) (= c 9) (= c 13) (= c 10) (= c 44)))
(defn- atom-stop? "_form_end's atom stops: ' \\t\\r\\n,()[]{}\";'" [c]
  (or (skip-c? c) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125) (= c 34) (= c 59)))
(defn- word? "`\\w` (bytes >= 0x80 taken as letters)" [c]
  (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122) (= c 95) (>= c 128)))

(defn- strip "str.strip() over ASCII whitespace" [s]
  (let [n (vs.core/byte-count s)
        a (loop [i 0] (if (and (< i n) (ws? (c-at s i))) (recur (inc i)) i))
        e (loop [e n] (if (and (> e a) (ws? (c-at s (dec e)))) (recur (dec e)) e))]
    (vs.core/byte-subs s a e)))

;; ── a module's first function type (fn_type) ─────────────────────────────────────────────────────────────────────

(defn- uleb "[value next] of the unsigned LEB128 at byte i of s" [s i]
  (loop [i i v 0 m 1]
    (let [x (c-at s i) v (+ v (* (bit-and x 127) m))]
      (if (< x 128) [v (inc i)] (recur (inc i) v (* m 128))))))

(defn fn-type
  "[params results] of the first defined function of the wasm module bytes s (counts), or nil"
  [s]
  (when (and (>= (vs.core/byte-count s) 8) (= (vs.core/byte-subs s 0 4) (b/join-bytes [(b/byte-str 0) "asm"])))
    ;; the first section of each id (secs.setdefault(sid, []).append …, [0])
    (let [n (vs.core/byte-count s)
          secs (loop [i 8 m {}]
                 (if (>= i n)
                   m
                   (let [sid (c-at s i) [size j] (uleb s (inc i))]
                     (recur (+ j size) (if (contains? m sid) m (assoc m sid j))))))]
      (when (and (contains? secs 1) (contains? secs 3))
        (let [[nt j] (uleb s (get secs 1))
              types (loop [k 0 j j out []]
                      (cond (>= k nt) out
                            (not= (c-at s j) 0x60) nil
                            :else (let [[np j] (uleb s (inc j)) j (+ j np) [nr j] (uleb s j)]
                                    (recur (inc k) (+ j nr) (conj out [np nr])))))
              [nf j] (uleb s (get secs 3))]
          (when (and types (> nf 0))
            (nth types (first (uleb s j)))))))))

;; ── a source's defn heads (file_sigs: _skip_ws, _form_end, _has_rest) ───────────────────────────────────────────

(defn- skip-ws [t i]
  (let [n (vs.core/byte-count t)]
    (loop [i i]
      (cond (>= i n) i
            (skip-c? (c-at t i)) (recur (inc i))
            (= (c-at t i) 59) (recur (loop [i i] (if (and (< i n) (not= (c-at t i) 10)) (recur (inc i)) i)))
            :else i))))

(defn- form-end
  "the end (exclusive) of the form at i — strings escape-aware, brackets nested, comments skipped inside one"
  [t i]
  (let [n (vs.core/byte-count t) ch (c-at t i)]
    (cond
      (= ch 34) (loop [j (inc i)] (cond (>= j n) n (= (c-at t j) 92) (recur (+ j 2)) (= (c-at t j) 34) (inc j) :else (recur (inc j))))
      (or (= ch 40) (= ch 91) (= ch 123))
      (loop [d 0 j i]
        (if (>= j n)
          n
          (let [c (c-at t j)]
            (cond (= c 34) (recur d (form-end t j))
                  (= c 59) (recur d (loop [j j] (if (and (< j n) (not= (c-at t j) 10)) (recur (inc j)) j)))
                  (or (= c 40) (= c 91) (= c 123)) (recur (inc d) (inc j))
                  (or (= c 41) (= c 93) (= c 125)) (if (= d 1) (inc j) (recur (dec d) (inc j)))
                  :else (recur d (inc j))))))
      :else (loop [j i] (if (and (< j n) (not (atom-stop? (c-at t j)))) (recur (inc j)) j)))))

(defn- has-rest?
  "`(?<![\\w&])&(?![\\w&])` over t[i:j]: an `&` with no word byte or `&` beside it inside the span"
  [t i j]
  (loop [k i]
    (cond (>= k j) false
          (and (= (c-at t k) 38)
               (or (= k i) (let [p (c-at t (dec k))] (not (or (word? p) (= p 38)))))
               (or (= (inc k) j) (let [x (c-at t (inc k))] (not (or (word? x) (= x 38))))))
          true
          :else (recur (inc k)))))

(defn- head-match
  "the match of `\\(defn?-?\\s+([^\\s\\[\\]{}()]+)` at the `(` at i: [name end], or nil"
  [t i]
  (let [n (vs.core/byte-count t)]
    (when (and (<= (+ i 4) n) (= (vs.core/byte-subs t (inc i) (+ i 4)) "def"))
      (let [j (+ i 4)
            j (if (and (< j n) (= (c-at t j) 110)) (inc j) j)
            j (if (and (< j n) (= (c-at t j) 45)) (inc j) j)
            k (loop [k j] (if (and (< k n) (ws? (c-at t k))) (recur (inc k)) k))]
        (when (> k j)
          (let [e (loop [e k] (if (and (< e n)
                                       (let [c (c-at t e)]
                                         (not (or (ws? c) (= c 91) (= c 93) (= c 123) (= c 125) (= c 40) (= c 41)))))
                                (recur (inc e)) e))]
            (when (> e k) [(vs.core/byte-subs t k e) e])))))))

(defn- head-sig
  "the sig of the defn whose name ends at m: `m` a multi-arity head, `r` one arglist with a bare `&`, `-` otherwise"
  [t m]
  (let [n (vs.core/byte-count t)
        i (skip-ws t m)
        i (if (and (< i n) (= (c-at t i) 34)) (skip-ws t (form-end t i)) i)
        i (if (and (< i n) (= (c-at t i) 123)) (skip-ws t (form-end t i)) i)]
    (cond
      (and (< i n) (= (c-at t i) 91)) (if (has-rest? t i (form-end t i)) "r" "-")
      (and (< i n) (= (c-at t i) 40))
      (loop [i i clauses 0 rest false]
        (if (and (< i n) (= (c-at t i) 40))
          (let [j (form-end t i) k (skip-ws t (inc i))
                rest (or rest (and (< k n) (= (c-at t k) 91) (has-rest? t k (form-end t k))))]
            (recur (skip-ws t j) (inc clauses) rest))
          (if (> clauses 1) "m" (if rest "r" "-"))))
      :else "-")))

(defn file-sigs
  "{def tail name: sig} for every defn head in one source text (a later head of a name wins, as the dict's update)"
  [t]
  (loop [i 0 out {}]
    (let [p (r/find-bytes t "(" i)]
      (if (< p 0)
        out
        (if-let [[nm e] (head-match t p)]
          (recur e (assoc out nm (head-sig t e)))
          (recur (inc p) out))))))

;; ── a record's head lines (name, source, module kind) ───────────────────────────────────────────────────────────

(defn- head-2048 "the bytes of s's first 2048 code points (UTF-8 lead bytes counted)" [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 k 0]
      (cond (>= i n) s
            (let [c (c-at s i)] (or (< c 128) (>= c 192))) (if (= k 2048) (vs.core/byte-subs s 0 i) (recur (inc i) (inc k)))
            :else (recur (inc i) k)))))

(defn- kind-of "re.search(r'kind=(\\d+)', line): the digits after the first `kind=` that has any, as a number; nil" [l]
  (loop [from 0]
    (let [p (r/find-bytes l "kind=" from)]
      (when (>= p 0)
        (let [e (loop [e (+ p 5)] (if (and (< e (vs.core/byte-count l)) (<= 48 (c-at l e) 57)) (recur (inc e)) e))]
          (if (> e (+ p 5)) (r/to-int (vs.core/byte-subs l (+ p 5) e)) (recur (inc p))))))))

(defn- head-fields "[name source kind] of a record's head text (each line read as the Python's loop reads it)" [h]
  (reduce (fn [[nm src kd] l0]
            (let [l (if (and (> (vs.core/byte-count l0) 0) (= (c-at l0 (dec (vs.core/byte-count l0))) 13)) (vs.core/byte-subs l0 0 (dec (vs.core/byte-count l0))) l0)]
              (cond (r/starts? l "name ") [(strip (vs.core/byte-subs l 5)) src kd]
                    (r/starts? l "source ") [nm (strip (vs.core/byte-subs l 7)) kd]
                    ;; the def's own module names its kind; an eager def's metadata module (kind=0) follows it
                    (and (r/starts? l "module ") (not (r/starts? l "module meta "))) [nm src (let [k (kind-of l)] (if (nil? k) kd k))]
                    :else [nm src kd])))
          [nil nil nil]
          (r/text-lines h)))

(defn- file? [p] (and (r/exists? p) (not (r/dir? p))))

(defn rows
  "the serving table's rows of the records tree under vs-dir (<vs-dir>/records, toolchain/serving-names.txt,
   toolchain/eve-closure.txt), sorted, each its line `name<TAB>params<TAB>results<TAB>sig`; throws {:records/exit 1}
   naming the admitted names no record serves"
  [vs-dir]
  (let [admitted (set (filter (fn [l] (and (> (vs.core/byte-count l) 0) (not= (c-at l 0) 35)))
                              (map strip (r/text-lines (r/read-bytes (str vs-dir "/toolchain/serving-names.txt"))))))
        evesrc (set (filter (fn [l] (> (vs.core/byte-count l) 0)) (map strip (r/text-lines (r/read-bytes (str vs-dir "/toolchain/eve-closure.txt"))))))
        root (str vs-dir "/records")
        sigs (atom {})
        sigs-of (fn [src]
                  (or (get @sigs src)
                      (let [t (r/read-bytes (str vs-dir "/" src)) m (if (nil? t) {} (file-sigs t))]
                        (swap! sigs assoc src m)
                        m)))
        out (reduce
             (fn [acc ns]
               (let [nsdir (str root "/" ns)]
                 (if (or (r/starts? ns "vs.kernel.wasm.") (not (r/dir? nsdir)))
                   acc
                   (reduce
                    (fn [acc d]
                      (let [dd (str nsdir "/" d) rec (str dd "/record") fnw (str dd "/fn.wasm")]
                        (if-not (and (file? rec) (file? fnw))
                          acc
                          (let [[nm src kd] (head-fields (head-2048 (r/read-bytes rec)))]
                            (if (or (nil? nm) (= nm "") (not= kd 1) (contains? evesrc src))
                              acc
                              (let [t (fn-type (r/read-bytes fnw))]
                                (if (or (nil? t) (not= (second t) 1))
                                  acc
                                  (let [[params results] t
                                        sl (r/index-of-byte nm 47 0)
                                        tail (if (< sl 0) nm (vs.core/byte-subs nm (inc sl)))
                                        sig (if (and src (not= src "")) (get (sigs-of src) tail "-") "-")
                                        in? (contains? admitted nm)]
                                    (if (or (and (not in?) (= sig "-")) (and (= params 0) (not in?)))
                                      acc
                                      (conj acc [nm params results sig]))))))))))
                    acc
                    (r/sort-strs (or (r/list-dir nsdir) []))))))
             []
             (r/sort-strs (or (r/list-dir root) [])))
        have (set (map first out))
        missing (r/sort-strs (vec (remove (fn [x] (contains? have x)) admitted)))]
    (when (seq missing)
      (r/die 1 (str "serving-table: serving-names.txt names defs with no records member: " (b/join-bytes (interpose " " missing)))))
    ;; rows.sort(): by name first — a row's line sorts as its name does, the tab (9) under every byte a name holds
    (r/sort-strs (mapv (fn [[nm p q s]] (r/cat* nm "\t" (str p) "\t" (str q) "\t" s)) out))))

(defn table
  "serving-table.py <vs-dir> <out>: the rows written to out, one per line, tab-separated; prints
   `SERVING-TABLE: <n> rows` and answers 0"
  [vs-dir out]
  (let [rs (rows vs-dir)]
    (r/write-bytes! out (b/join-bytes (mapcat (fn [l] [l "\n"]) rs)))
    (println (str "SERVING-TABLE: " (count rs) " rows"))
    0))
