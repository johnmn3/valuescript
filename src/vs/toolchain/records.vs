(ns vs.toolchain.records
  "vs.toolchain.records — THE RECORDS TOOL in the language (docs/build-as-library.md change list item 8, §8 its ledger):
   the verbs of toolchain/records.py ported one at a time, each held byte-identical to the Python's output on this tree
   before the next, as a library a build program calls in-process and as the tool toolchain/records.vs. The layout,
   the provenance rule and every verb's contract are records.py's header (its docstring); this file re-encodes them
   and decides nothing new.

   Ported, each byte-identical to records.py on this tree (docs/build-as-library.md §8): `check` (THE PROVENANCE
   RULE), `write` (a session's dump into the layout: units_of, the canonical form, the stmt spans, the divergence
   mark), `stamps`, `linkstream` (THE BUILDER LINK's stream), `evestream` (eve's records as one run), `bundle` (THE
   INSTALL's input), `family` and `verify`. Not ported: `stream`, `closure`/`keepset`, `restream`, `seal`, `stats`,
   `census`, `layout`, `minter`. Each verb prints its report lines to *out* and answers its exit code; a refusal throws
   ex-info {:records/exit 1} whose message is records.py's SystemExit text.

   Paths are absolute: the root, the out dir, and `vs-dir` — the ValueScript tree a record's `source` is read against
   (records.py's VSDIR). Names are byte strings and are only ever joined by vs.toolchain.bytes/join-bytes: a record's
   name may begin with the byte 0x01 (a rest arm's `\\x01va<ns>/<name>`), which `str` does not carry as a piece
   (merge2.vs stream-bytes)." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sha256 :as h]
            [vs.toolchain.session :as ses]
            [vs.toolchain.wasm :as wasm]))

(b/init-bytes!)

(defn- joined
  "the byte strings of vector v, one after another, in one leaf: read by index, no seq is made of them"
  [v]
  (let [k (count v)
        out (b/leaf (loop [i 0 n 0] (if (< i k) (recur (inc i) (+ n (count (nth v i)))) n)))]
    (loop [i 0 p 0] (if (< i k) (recur (inc i) (b/put-str out p (nth v i))) out))))

(defn- joined-lines "the byte strings of vector v, a newline after each, in one leaf" [v]
  (let [k (count v)
        out (b/leaf (loop [i 0 n k] (if (< i k) (recur (inc i) (+ n (count (nth v i)))) n)))]
    (loop [i 0 p 0] (if (< i k) (recur (inc i) (b/put-str out (b/put-str out p (nth v i)) "\n")) out))))

(defn- memo1 [f] (let [a (atom {})] (fn [x] (let [m @a] (if (contains? m x) (get m x) (let [v (f x)] (swap! a assoc x v) v))))))

(defn cat*
  "the byte strings one after another. Up to six are written straight into the leaf: MEASURED before (2026-12-27, the write of a
   first launch's 717 definitions), each call made a list of its strings and folded it twice"
  ([] (b/leaf 0))
  ([xa] (joined [xa]))
  ([xa xb] (let [out (b/leaf (+ (count xa) (count xb)))] (b/put-str out (b/put-str out 0 xa) xb) out))
  ([xa xb xc] (let [out (b/leaf (+ (count xa) (+ (count xb) (count xc))))] (b/put-str out (b/put-str out (b/put-str out 0 xa) xb) xc) out))
  ([xa xb xc xd]
   (let [out (b/leaf (+ (+ (count xa) (count xb)) (+ (count xc) (count xd))))]
     (b/put-str out (b/put-str out (b/put-str out (b/put-str out 0 xa) xb) xc) xd) out))
  ([xa xb xc xd xe]
   (let [out (b/leaf (+ (+ (+ (count xa) (count xb)) (+ (count xc) (count xd))) (count xe)))]
     (b/put-str out (b/put-str out (b/put-str out (b/put-str out (b/put-str out 0 xa) xb) xc) xd) xe) out))
  ([xa xb xc xd xe xf]
   (let [out (b/leaf (+ (+ (+ (count xa) (count xb)) (+ (count xc) (count xd))) (+ (count xe) (count xf))))]
     (b/put-str out (b/put-str out (b/put-str out (b/put-str out (b/put-str out (b/put-str out 0 xa) xb) xc) xd) xe) xf) out))
  ([xa xb xc xd xe xf & more] (joined (into [xa xb xc xd xe xf] more))))

(def ^:private trace? (some? (System/getenv "VS_RECORDS_TRACE")))
(def ^:private t0 (System/currentTimeMillis))
(defn- trace "a phase's elapsed milliseconds on stderr, under VS_RECORDS_TRACE" [msg]
  (when trace? (binding [*out* *err*] (println (str "RECORDS-TRACE " (- (System/currentTimeMillis) t0) " ms " msg)))))

(def ^:private prof (atom {}))
(def ^:private plast (atom 0))
(defn- pm "under VS_RECORDS_TRACE: the milliseconds since the last mark, added to label k (a phase profile)" [k]
  (when trace? (let [t (System/currentTimeMillis)] (swap! prof update k (fn [v] (+ (or v 0) (- t @plast)))) (reset! plast t))))
(defn- pm-report [] (when trace? (binding [*out* *err*] (doseq [[k v] (sort-by (fn [[_ v]] (- v)) @prof)] (println (str "RECORDS-PROF " k " " v " ms"))))))

(defn die [code msg] (throw (ex-info msg {:records/exit code})))

;; ── paths and the file system (one wasi arm each; a failure is the errno as a number) ─────────────────────────────

(def vs-dir (atom "/"))
(defn join-path [a x] (cat* a "/" x))

(defn- say
  "println of a byte string: a string whose FIRST byte is 0x01 (a rest arm's `\\x01va<ns>/<name>`) loses that byte in
   print (MEASURED 2026-11-24: (println s) wrote `va-x` for `\\x01va-x`; a 0x01 past the first byte, a leading 0x02 and
   bytes >= 0x80 print as they are), so its first byte goes out as the char"
  [s]
  (if (and (> (count s) 0) (= (.charCodeAt s 0) 1)) (do (print (char 1)) (println (subs s 1))) (println s)))

(defn read-bytes "the file's bytes, or nil" [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))
(defn- stat-type "3 a directory, 4 a regular file, … — nil when it cannot be stat'ed" [p]
  (let [r (wasi/path-filestat p)] (if (number? r) nil (.charCodeAt r 16))))
(defn exists? [p] (not (nil? (stat-type p))))
(defn dir? [p] (= 3 (stat-type p)))

(defn- u64-at [s k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn list-dir
  "the names in the directory p (without . and ..) in the directory's own order (os.listdir's), or nil"
  [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (if (= cookie 0) nil acc)
        (let [n (count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (subs r (+ k 24) (+ k 24 nl))]
                                (recur (+ k 24 nl) (if (or (= nm ".") (= nm "..")) acc (conj acc nm)) (u64-at r k)))))))]
          (if (or (< n 16384) (nil? c)) acc (recur c acc)))))))

(defn mkdirs! [p]
  (when-not (dir? p)
    (let [i (loop [i (dec (count p))] (cond (<= i 0) 0 (= (.charCodeAt p i) 47) i :else (recur (dec i))))]
      (when (> i 0) (mkdirs! (subs p 0 i)))
      (wasi/path-create-directory p))))

(defn write-bytes! [p s]
  (let [e (wasi/path-write p s 0)] (when-not (= e 0) (die 1 (cat* "records: cannot write " p " (errno " (str e) ")")))))

;; ── bytes: lines, fields, prefixes ──────────────────────────────────────────────────────────────────────────────

(defn find-bytes "the first byte index at or after `from` where x occurs in s, or -1" [s x from]
  (if (>= from (count s)) -1 (let [i (str/index-of s x from)] (if (nil? i) -1 i))))

(defn- split-at-byte
  "every segment of s between bytes c (Python's s.split(c): empty segments kept, the trailing one too)"
  [s c]
  (let [sep (b/byte-str c) n (count s)]
    (loop [st 0 out []]
      (let [i (find-bytes s sep st)]
        (if (< i 0) (conj out (subs s st n)) (recur (inc i) (conj out (subs s st i))))))))

(defn lines [s] (split-at-byte s 10))

(defn text-lines
  "a text file's lines as Python iterates them, newline stripped (a final newline ends the last line); [] for nil"
  [s]
  (if (nil? s) [] (let [ls (lines s)] (if (= (peek ls) "") (pop ls) ls))))
(defn fields [l] (split-at-byte l 32))

(defn starts? [s p] (let [n (count p)] (and (>= (count s) n) (= (subs s 0 n) p))))
(defn ends? [s x] (let [n (count s) k (count x)] (and (>= n k) (= (subs s (- n k)) x))))

(defn index-of-byte [s c from] (find-bytes s (b/byte-str c) from))
(defn- last-index-of-byte [s c] (loop [i (dec (count s))] (cond (< i 0) -1 (= (.charCodeAt s i) c) i :else (recur (dec i)))))

(defn- after-colon "s after its first `:` (str.split(':', 1)[1])" [s] (subs s (inc (index-of-byte s 58 0))))

(defn- pre16 [s] (subs s 0 (min 16 (count s))))

(defn sha [s] (h/hex s))

(defn sort-strs
  "the byte strings of v in byte order: the runtime's native sort when every string's first byte is printable (MEASURED
   2026-11-24: 55 ms against vs.toolchain.bytes/sort-strings' 2,337 ms for 15,000 names; `compare` refuses a string
   that begins with 0x01, a rest arm's name — those go through sort-strings)"
  [v]
  (if (every? (fn [x] (or (= (count x) 0) (>= (.charCodeAt x 0) 32))) v) (vec (sort v)) (b/sort-strings v)))

(defn- parse-int [s] (loop [i 0 v 0] (if (< i (count s)) (recur (inc i) (+ (* v 10) (- (.charCodeAt s i) 48))) v)))

;; ── names and paths (records.py esc / unesc / split_name / def_dir) ─────────────────────────────────────────────

(def ^:private hexd "0123456789abcdef")

(def ^:private pct
  ;; "%xx" of each byte, built once (an escape is one aget, not three subs and a join)
  (let [a (make-array 256)]
    (dotimes [c 256] (aset a c (cat* "%" (subs hexd (quot c 16) (inc (quot c 16))) (subs hexd (rem c 16) (inc (rem c 16))))))
    a))

(defn esc
  "records.py esc: each byte outside [a-z0-9._-] (and a leading `.`) as %xx. A name with nothing to escape is returned
   as it is, and an escaped one is joined from its runs (MEASURED 2026-11-24: the per-byte join cost 0.2 ms a name —
   stamps' 80,301 dependency lines spent 22 s in it)"
  [s]
  (let [n (count s)]
    (loop [i 0 st 0 parts nil]
      (if (>= i n)
        (if (nil? parts) s (b/join-bytes (conj parts (subs s st n))))
        (let [c (.charCodeAt s i)]
          (if (and (or (<= 97 c 122) (<= 48 c 57) (= c 46) (= c 95) (= c 45)) (not (and (= i 0) (= c 46))))
            (recur (inc i) st parts)
            ;; a byte >= 0x80 is a Latin-1 code point to records.py, which escapes its UTF-8 encoding (two bytes)
            (recur (inc i) (inc i) (if (< c 128)
                                     (conj (conj (or parts []) (subs s st i)) (aget pct c))
                                     (conj (conj (conj (or parts []) (subs s st i)) (aget pct (+ 0xc0 (quot c 64)))) (aget pct (+ 0x80 (rem c 64))))))))))))

(defn- hexv [c] (cond (<= 48 c 57) (- c 48) (<= 97 c 102) (- c 87) :else -1))

(defn- utf8-latin1
  "records.py unesc's `.encode('latin1').decode('utf-8')`: a two-byte UTF-8 sequence of a code point below 256 as its
   one byte (the inverse of esc's UTF-8 escape); any other byte as it is"
  [s]
  (let [n (count s)]
    (if (loop [i 0] (cond (>= i n) true (>= (.charCodeAt s i) 0xc2) false :else (recur (inc i))))
      s
      (b/join-bytes (loop [i 0 out []]
                      (if (>= i n) out
                          (let [c (.charCodeAt s i)]
                            (if (and (or (= c 0xc2) (= c 0xc3)) (< (inc i) n) (<= 0x80 (.charCodeAt s (inc i)) 0xbf))
                              (recur (+ i 2) (conj out (b/byte-str (+ (* 64 (- c 0xc0)) (- (.charCodeAt s (inc i)) 0x80)))))
                              (recur (inc i) (conj out (b/byte-str c)))))))))))

(defn unesc
  "records.py unesc: each %xx (lowercase hex) as its byte; a name without `%` is returned as it is, an escaped one
   joined from its runs"
  [s]
  (let [n (count s) i (find-bytes s "%" 0)]
    (if (< i 0)
      s
      (loop [p 0 i i parts []]
        (if (< i 0)
          (utf8-latin1 (b/join-bytes (conj parts (subs s p n))))
          (if (and (< (+ i 2) n) (>= (hexv (.charCodeAt s (inc i))) 0) (>= (hexv (.charCodeAt s (+ i 2))) 0))
            (recur (+ i 3) (find-bytes s "%" (+ i 3))
                   (conj parts (subs s p i) (b/byte-str (+ (* 16 (hexv (.charCodeAt s (inc i)))) (hexv (.charCodeAt s (+ i 2)))))))
            (recur p (find-bytes s "%" (inc i)) parts)))))))

(defn- split-name [nm]
  (let [i (if (and (> (count nm) 0) (= (.charCodeAt nm 0) 47)) -1 (index-of-byte nm 47 1))]
    (if (> i 0) [(subs nm 0 i) (subs nm (inc i))] ["_" nm])))

(defn def-rel "a definition's directory under the root: <esc ns>/<esc name>" [nm]
  (let [[ns n] (split-name nm)] (cat* (esc ns) "/" (esc n))))

;; ── the record file (records.py read_record, record_digest, parse_minter) ───────────────────────────────────────

(def ^:private provenance ["layout " "load " "minter " "of " "order "])

(defn- provenance-cuts
  "the [start end) ranges record_digest leaves out: each line that starts with a provenance prefix, with the newline
   that joins it to the line before (the first line: itself alone — record-digest then drops the newline the cut
   leaves first), by byte search"
  [raw]
  (let [n (count raw)
        first-cut (when (some (fn [k] (starts? raw k)) provenance)
                    (let [e (find-bytes raw "\n" 0)] [0 (if (< e 0) n e)]))]
    (reduce (fn [cuts k]
              (let [pat (cat* "\n" k)]
                (loop [p 0 cuts cuts]
                  (let [i (find-bytes raw pat p)]
                    (if (< i 0) cuts
                        (let [e (find-bytes raw "\n" (inc i)) e (if (< e 0) n e)]
                          (recur e (conj cuts [i e]))))))))
            (if first-cut [first-cut] []) provenance)))

(defn record-digest
  "sha256 of a `record` file's bytes with its provenance lines left out (the stamps' and seals' digest)"
  [raw]
  (let [cuts (provenance-cuts raw)]
    (if (empty? cuts)
      (sha raw)
      (let [cuts (b/sort-by-index (fn [x y] (< (first x) (first y))) cuts)
            [parts p] (reduce (fn [[parts p] [s e]] [(if (> s p) (conj parts (subs raw p s)) parts) (if (> e p) e p)]) [[] 0] cuts)]
        (let [out (b/join-bytes (conj parts (subs raw p)))]
          (sha (if (and (= (first (first cuts)) 0) (> (count out) 0)) (subs out 1) out)))))))

(defn- parse-minter
  "[primary cutoffs diverged] from a record's minter line, nil without one"
  [ls]
  (when-let [l (first (filter (fn [l] (starts? l "minter ")) ls))]
    (let [f (fields l)
          lst (fn [kv k] (filterv (fn [x] (> (count x) 0)) (split-at-byte (subs kv (count k)) 44)))]
      (reduce (fn [[p cut dv] kv]
                (cond (starts? kv "cutoff=") [p (lst kv "cutoff=") dv]
                      (starts? kv "diverged=") [p cut (lst kv "diverged=")]
                      :else [p cut dv]))
              [(nth f 1) [] []] (drop 2 f)))))

(def ^:private int-keys #{"kind" "capc" "argc" "arity" "rest"})

(defn- unq
  "a quoted leaf's bytes: `\\xNN` a byte, `\\c` the byte c"
  [s]
  (let [n (dec (count s))]
    (if (< (find-bytes s "\\" 0) 0)
      (subs s 1 n)
      ;; the bytes between escapes are copied as one run each (r: the run's start), not one 1-byte piece per byte:
      ;; MEASURED (2026-11-28, the native front's eve-stream mint, CP33e): unq under leaf-table was the mint's most
      ;; sampled site, a quarter of eve's leaves carrying an escape
      (b/join-bytes
       (loop [i 1 r 1 out []]
         (cond (>= i n) (if (< r n) (conj out (subs s r n)) out)
               (= (.charCodeAt s i) 92)
               (let [out (if (< r i) (conj out (subs s r i)) out)]
                 (if (= (.charCodeAt s (inc i)) 120)
                   (recur (+ i 4) (+ i 4) (conj out (b/byte-str (+ (* 16 (hexv (.charCodeAt s (+ i 2)))) (hexv (.charCodeAt s (+ i 3)))))))
                   (recur (+ i 2) (+ i 2) (conj out (subs s (inc i) (+ i 2))))))
               :else (recur (inc i) r out)))))))

(defn- field1 "the second space-separated field of a line" [l]
  (let [i (index-of-byte l 32 0)]
    (if (< i 0) nil (let [j (index-of-byte l 32 (inc i))] (subs l (inc i) (if (< j 0) (count l) j))))))

(defn- field1-range
  "the [a b) range of a line's second field, a just past the first field's space
   (field1 as offsets: no line string, no second subs)"
  [raw a e]
  (let [j (find-bytes raw " " a)]
    [a (if (or (< j 0) (> j e)) e j)]))

(defn- parse-module-at
  "the module line at [p e) in raw -> parse-module's map, its fields walked by offsets:
   role = field 1, file = field 2, the sha and size fields stepped over unsliced, the kv
   pairs from field 5 (never a vector of field strings)"
  [raw p e]
  (loop [pos p k 0 acc {}]
    (if (> pos e)
      acc
      (let [fe0 (find-bytes raw " " pos)
            fe (if (or (< fe0 0) (> fe0 e)) e fe0)
            acc (cond
                  (= k 1) (assoc acc "role" (subs raw pos fe))
                  (= k 2) (assoc acc "file" (subs raw pos fe))
                  (>= k 5) (let [eq (find-bytes raw "=" pos)]
                             (if (and (>= eq 0) (< eq fe))
                               (let [kk (subs raw pos eq)
                                     vv (subs raw (inc eq) fe)]
                                 (assoc acc kk (if (contains? int-keys kk) (parse-int vv) vv)))
                               acc))
                  :else acc)]
        (recur (inc fe) (inc k) acc)))))

(defn- at? "does s hold the bytes x at p" [s p x]
  (let [k (count x)] (and (<= (+ p k) (count s)) (loop [j 0] (cond (= j k) true (= (.charCodeAt s (+ p j)) (.charCodeAt x j)) (recur (inc j)) :else false)))))

(defn- line-end [raw p n] (let [e (find-bytes raw "\n" p)] (if (< e 0) n e)))

(defn- leaf-table
  "the leaf lines of raw in [a z) -> [roles in first-appearance order, {role [leaf bytes …]}] (records.py's
   r['leaves'], a dict in insertion order)"
  [raw a z]
  ;; a role's leaves are one run of lines (record-text writes them module by module): the map takes each run once
  (let [flush (fn [roles by role run] (if (nil? role) [roles by]
                                          (let [v (get by role)] [(if v roles (conj roles role)) (assoc by role (if v (into v run) run))])))]
    (loop [p a roles [] by {} role nil run []]
      (if (>= p z)
        (flush roles by role run)
        (let [e (line-end raw p z)]
          (if (at? raw p "leaf ")
            (let [i (index-of-byte raw 32 (+ p 5)) q (index-of-byte raw 32 (inc i))
                  ro (subs raw (+ p 5) i) lb (unq (subs raw (inc q) e))]
              (if (= ro role)
                (recur (inc e) roles by role (conj run lb))
                (let [[roles by] (flush roles by role run)] (recur (inc e) roles by ro [lb]))))
            (recur (inc e) roles by role run)))))))

(defn type-line "TYPES AS FACTS (U1 §2.6): a definition's summary as its record line, syntax version 1" [text]
  (cat* "type 1 " text))

(defn- record-type
  "the text of a record's `type 1` line at or after byte from, or nil: the line is written after the leaf and inline
   lines (record-text), so the search starts past the leaves; a later syntax version (`type 2 …`) reads as no line"
  [raw from]
  (let [i (find-bytes raw "\ntype 1 " from)]
    (when (>= i 0)
      (let [s (+ i 8) e (find-bytes raw "\n" s)]
        (subs raw s (if (< e 0) (count raw) e))))))

(defn- head-line
  "the value of a record's head line k, one a tree of vs run alone has (record-text: ahead of the modules), or nil. `load `
   is what the session that compiled the record did with its form: 0 nothing, 1 ran it, 2 held its value; `of ` the form a
   body with no span of its own came from, `sha256:<its text's digest>`"
  [raw k]
  (let [m (find-bytes raw "\nmodule " 0) i (find-bytes raw (cat* "\n" k) 0)]
    (when (and (>= i 0) (or (< m 0) (< i m))) (let [a (+ i 1 (count k))] (subs raw a (line-end raw a (count raw)))))))

(defn read-record
  "a record file's text -> {:name :source :span :link :layout :order :mods [{…}] :raw}, and :type when it has a `type 1`
   line (record-type) — parsed as OFFSETS into raw (docs/binary-native.md §5.2, B2): one walk records each scalar field's
   byte range and each module line's range, and steps over the leaf lines (more than half of a record's lines); a field
   is then cut from its range once, and a module's map is built field by field from its line's range (parse-module-at).
   Never a string a line, never a map a leaf: the leaves are parsed when first asked for ((leaves-of r role), once a
   record). MEASURED 2026-11-26, on that day's tree of 17,610 records, before the type line: 20,076 ms -> 10,007 ms"
  [raw]
  (let [n (count raw) lt (atom nil)
        sl (fn [r] (if (nil? r) nil (subs raw (nth r 0) (nth r 1))))]
    (loop [p 0 name nil source nil span nil order nil link nil layout nil mods [] l0 -1 l1 -1]
      (if (>= p n)
        (let [r {:name (sl name) :source (sl source) :span (sl span)
                 :order (if (nil? order) nil (parse-int (sl order)))
                 :link (sl link) :layout (sl layout)
                 :mods (mapv (fn [pr] (parse-module-at raw (nth pr 0) (nth pr 1))) mods)
                 :raw raw :lrange [l0 l1] :lt lt}
              ty (record-type raw (if (< l1 0) 0 l1))
              ld (head-line raw "load ") of (head-line raw "of ")
              r (if (some? ld) (assoc r :load (parse-int ld)) r)
              r (if (some? of) (assoc r :of of) r)]
          (if (some? ty) (assoc r :type ty) r))
        (let [e (line-end raw p n) c (.charCodeAt raw p)]
          (cond
            ;; leaf
            (and (= c 108) (< (+ p 4) n)
                 (= (.charCodeAt raw (+ p 1)) 101) (= (.charCodeAt raw (+ p 2)) 97)
                 (= (.charCodeAt raw (+ p 3)) 102) (= (.charCodeAt raw (+ p 4)) 32))
            (recur (inc e) name source span order link layout mods (if (< l0 0) p l0) e)
            ;; module
            (and (= c 109) (< (+ p 6) n)
                 (= (.charCodeAt raw (+ p 1)) 111) (= (.charCodeAt raw (+ p 2)) 100)
                 (= (.charCodeAt raw (+ p 3)) 117) (= (.charCodeAt raw (+ p 4)) 108)
                 (= (.charCodeAt raw (+ p 5)) 101) (= (.charCodeAt raw (+ p 6)) 32))
            (recur (inc e) name source span order link layout (conj mods [p e]) l0 l1)
            ;; name
            (and (= c 110) (< (+ p 4) n)
                 (= (.charCodeAt raw (+ p 1)) 97) (= (.charCodeAt raw (+ p 2)) 109)
                 (= (.charCodeAt raw (+ p 3)) 101) (= (.charCodeAt raw (+ p 4)) 32))
            (recur (inc e) [(+ p 5) e] source span order link layout mods l0 l1)
            ;; bare name
            (and (= c 110) (= (- e p) 4)
                 (= (.charCodeAt raw (+ p 1)) 97) (= (.charCodeAt raw (+ p 2)) 109)
                 (= (.charCodeAt raw (+ p 3)) 101))
            (recur (inc e) [p p] source span order link layout mods l0 l1)
            ;; source
            (and (= c 115) (< (+ p 6) n)
                 (= (.charCodeAt raw (+ p 1)) 111) (= (.charCodeAt raw (+ p 2)) 117)
                 (= (.charCodeAt raw (+ p 3)) 114) (= (.charCodeAt raw (+ p 4)) 99)
                 (= (.charCodeAt raw (+ p 5)) 101) (= (.charCodeAt raw (+ p 6)) 32))
            (recur (inc e) name (field1-range raw (+ p 7) e) span order link layout mods l0 l1)
            ;; span
            (and (= c 115) (< (+ p 4) n)
                 (= (.charCodeAt raw (+ p 1)) 112) (= (.charCodeAt raw (+ p 2)) 97)
                 (= (.charCodeAt raw (+ p 3)) 110) (= (.charCodeAt raw (+ p 4)) 32))
            (recur (inc e) name source (field1-range raw (+ p 5) e) order link layout mods l0 l1)
            ;; order
            (and (= c 111) (< (+ p 5) n)
                 (= (.charCodeAt raw (+ p 1)) 114) (= (.charCodeAt raw (+ p 2)) 100)
                 (= (.charCodeAt raw (+ p 3)) 101) (= (.charCodeAt raw (+ p 4)) 114)
                 (= (.charCodeAt raw (+ p 5)) 32))
            (recur (inc e) name source span (field1-range raw (+ p 6) e) link layout mods l0 l1)
            ;; link (the first wins, as the old parse's (or link ...))
            (and (= c 108) (< (+ p 4) n)
                 (= (.charCodeAt raw (+ p 1)) 105) (= (.charCodeAt raw (+ p 2)) 110)
                 (= (.charCodeAt raw (+ p 3)) 107) (= (.charCodeAt raw (+ p 4)) 32))
            (recur (inc e) name source span order (or link (field1-range raw (+ p 5) e)) layout mods l0 l1)
            ;; layout
            (and (= c 108) (< (+ p 6) n)
                 (= (.charCodeAt raw (+ p 1)) 97) (= (.charCodeAt raw (+ p 2)) 121)
                 (= (.charCodeAt raw (+ p 3)) 111) (= (.charCodeAt raw (+ p 4)) 117)
                 (= (.charCodeAt raw (+ p 5)) 116) (= (.charCodeAt raw (+ p 6)) 32))
            (recur (inc e) name source span order link [(+ p 7) e] mods l0 l1)
            ;; bare layout
            (and (= c 108) (= (- e p) 6)
                 (= (.charCodeAt raw (+ p 1)) 97) (= (.charCodeAt raw (+ p 2)) 121)
                 (= (.charCodeAt raw (+ p 3)) 111) (= (.charCodeAt raw (+ p 4)) 117)
                 (= (.charCodeAt raw (+ p 5)) 116))
            (recur (inc e) name source span order link [p p] mods l0 l1)
            :else (recur (inc e) name source span order link layout mods l0 l1)))))))

(defn- read-head
  "a record's head lines -> {:name :source :span :order}, and :of where it has one, read up to its first `module` or `leaf` line (record-text and
   kernel-records write the head first; write's home-of reads every record of the tree for these four)"
  [raw]
  (let [n (count raw)]
    (loop [p 0 h {:name nil :source nil :span nil :order nil}]
      (if (>= p n) h
          (let [e (line-end raw p n) c (.charCodeAt raw p)]
            (cond (or (and (= c 109) (at? raw p "module ")) (and (= c 108) (at? raw p "leaf "))) h
                  (or (= c 110) (= c 115) (= c 111))
                  (let [l (subs raw p e)]
                    (cond (starts? l "name ") (recur (inc e) (assoc h :name (subs l 5)))
                          (starts? l "source ") (recur (inc e) (assoc h :source (field1 l)))
                          (starts? l "span ") (recur (inc e) (assoc h :span (field1 l)))
                          (starts? l "order ") (recur (inc e) (assoc h :order (parse-int (field1 l))))
                          (starts? l "of ") (recur (inc e) (assoc h :of (field1 l)))
                          (= l "name") (recur (inc e) (assoc h :name ""))
                          :else (recur (inc e) h)))
                  :else (recur (inc e) h)))))))

(defn leaf-roles+ "the record's leaf table (parsed once)" [r]
  (let [a (:lt r)]
    (or @a (let [[l0 l1] (:lrange r) v (if (< l0 0) [[] {}] (leaf-table (:raw r) l0 l1))] (reset! a v) v))))

(defn leaves-of "a module's leaves (by its role), in the record's order, as bytes" [r role]
  (get (second (leaf-roles+ r)) role []))

(defn all-defs
  "[[relpath dir raw] …] — every definition directory holding a `record`, namespaces then names in byte order"
  [root]
  (reduce (fn [out ns]
            (let [nd (join-path root ns)]
              (if (or (starts? ns ".") (not (dir? nd)))
                out
                (reduce (fn [out n]
                          (let [d (join-path nd n) raw (read-bytes (join-path d "record"))]
                            (if (nil? raw) out (conj out [(cat* ns "/" n) d raw]))))
                        (do (trace (str "list " ns)) out) (sort-strs (or (list-dir nd) []))))))
          [] (sort-strs (or (list-dir root) []))))

;; ── the source's forms (records.py split_forms: THE SESSION's ses_scan rules, simplified) ────────────────────────

(def ^:private alnum-extra
  ;; the bytes >= 0x80 Python's chr(c).isalnum() accepts (records.py reads a source's bytes as Latin-1 code points)
  #{170 178 179 181 185 186 188 189 190})

(defn- alnum? [c]
  (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122) (contains? alnum-extra c)
      (and (>= c 192) (not= c 215) (not= c 247))))

(defn- space? [c] (or (<= 9 c 13) (<= 28 c 32) (= c 133) (= c 160)))

(def ^:private specials [";" "\"" "\\" "(" "[" "{" ")" "]" "}"])

(defn- nxt-at
  "the next position at or after i of specials[k] (n for none), by the cache nxt: each entry the answer to the last ask,
   reused while it is at or after i (positions only move forward)"
  [t n nxt k i]
  (let [c (aget nxt k)]
    (if (>= c i) c (let [v (find-bytes t (nth specials k) i) v (if (< v 0) n v)] (aset nxt k v) v))))

(defn- next-special
  "inside a form (depth not 0, a start set) only the bytes in `specials` change the scan: the first at or after i"
  [t n nxt i]
  (loop [k 0 best n]
    (if (= k 9) best (let [c (nxt-at t n nxt k i)] (recur (inc k) (if (< c best) c best))))))

(defn- string-end
  "Python's `while i < n and t[i] != '\"': i += 2 if t[i] == '\\' else 1` from p, by byte search: where it stops"
  [t n nxt p]
  (loop [p p]
    (if (>= p n)
      p
      (let [q (nxt-at t n nxt 1 p) b (nxt-at t n nxt 2 p)]
        (if (< b q) (recur (+ b 2)) q)))))

(defn strip
  "s without the leading and trailing bytes Python's str.strip() takes as whitespace (Latin-1 code points)"
  [s]
  (let [n (count s)
        a (loop [i 0] (if (and (< i n) (space? (.charCodeAt s i))) (recur (inc i)) i))
        e (loop [e n] (if (and (> e a) (space? (.charCodeAt s (dec e)))) (recur (dec e)) e))]
    (subs s a e)))

(defn name-lines
  "a names (or sources) file's text as records.py reads it: each line stripped, empty lines dropped"
  [t]
  (filterv (fn [x] (> (count x) 0)) (map strip (text-lines t))))

(defn split-forms
  "the top-level form spans of a source as [[start end] …] (records.py split_forms, byte for byte: inside a form the
   scan jumps from one special byte to the next; toolchain/attach-sourcemap.vs finds a record's form by it)"
  [t]
  (let [n (count t) nxt (int-array 9)]
    (loop [k 0] (when (< k 9) (aset nxt k -1) (recur (inc k))))
    (loop [i 0 depth 0 start -1 out []]
      (let [i (if (and (not= depth 0) (>= start 0) (< i n)) (next-special t n nxt i) i)]
        (if (>= i n)
          (if (>= start 0) (conj out [start n]) out)
          (let [c (.charCodeAt t i)]
            (cond
              (= c 0x3b) (recur (let [j (find-bytes t "\n" i)] (if (< j 0) n j)) depth start out)
              (= c 0x22)
              (let [s (if (< start 0) i start)
                    e (inc (string-end t n nxt (inc i)))]
                (if (= depth 0) (recur e depth -1 (conj out [s (min e n)])) (recur e depth s out)))
              (= c 0x5c)
              (let [s (if (< start 0) i start)
                    e (loop [i (+ i 2)] (if (and (< i n) (alnum? (.charCodeAt t i))) (recur (inc i)) i))]
                (if (= depth 0) (recur e depth -1 (conj out [s (min e n)])) (recur e depth s out)))
              (or (= c 0x28) (= c 0x5b) (= c 0x7b)) (recur (inc i) (inc depth) (if (< start 0) i start) out)
              (or (= c 0x29) (= c 0x5d) (= c 0x7d))
              (let [d (dec depth)]
                (if (and (= d 0) (>= start 0)) (recur (inc i) d -1 (conj out [start (inc i)])) (recur (inc i) d start out)))
              (or (space? c) (= c 0x2c))
              (if (and (= depth 0) (>= start 0)) (recur (inc i) depth -1 (conj out [start i])) (recur (inc i) depth start out))
              :else (recur (inc i) depth (if (< start 0) i start) out))))))))

(def ^:private form-index (atom {}))

(defn- source-entry
  "[{form digest: its LAST index} {form digest: its bytes}] of the source at its repo-relative path (records.py's
   `{sha(f): i …}` and `{sha(x): x …}`), nil when the file is gone"
  [src]
  (let [path (join-path @vs-dir src) c @form-index]
    (if (contains? c path)
      (get c path)
      (let [t (read-bytes path)
            v (when t (reduce (fn [[m sp] [i [s e]]] (let [x (subs t s e) d (sha x)] [(assoc m d i) (assoc sp d x)]))
                              [{} {}] (map-indexed vector (split-forms t))))]
        (swap! form-index assoc path v)
        v))))

(defn- source-forms [src] (first (source-entry src)))

(defn- source-span
  "the definition's source text by its span digest, found in its source file (records.py source_span), or nil"
  [r]
  (get (second (source-entry (:source r))) (after-colon (:span r))))

;; ── the instruction walk (wasmlite's $lk_rewrite _step: a memarg is two LEBs) ───────────────────────────────────

(def ^:private op-class
  ;; each opcode's immediates for the walk, looked up once: 0 none, 1 one LEB, 2 two LEBs (a memarg, as wasmlite's
  ;; _step reads it; call_indirect), 9 the general rule (wasm/instr-end)
  (let [a (int-array 256)]
    (dotimes [i 256]
      (aset a i (cond (or (<= i 0x01) (= i 0x05) (= i 0x0b) (= i 0x0f) (= i 0x1a) (= i 0x1b) (= i 0xd1) (= i 0x0a) (= i 0x19) (<= 0x45 i 0xc4)) 0
                      (or (= i 0x0c) (= i 0x0d) (= i 0x07) (= i 0x18) (= i 0x08) (= i 0x09) (<= 0x20 i 0x26) (= i 0x41) (= i 0x42)
                          (= i 0x10) (= i 0x12) (= i 0xd2)) 1
                      (or (<= 0x28 i 0x3e) (= i 0x11) (= i 0x13)) 2
                      :else 9)))
    a))

(defn- step [s p]
  (let [op (.charCodeAt s p) c (aget op-class op)]
    (cond (= c 0) (inc p)
          (= c 1) (wasm/leb-end s (inc p))
          (= c 2) (wasm/leb-end s (wasm/leb-end s (inc p)))
          :else (let [q (wasm/instr-end s p)]
                  (when (< q 0) (die 1 (cat* "records: an opcode THE LINK walk does not carry at " (str p) ": " (str op))))
                  q))))

(defn- sections "[[id payload-start payload-end] …]" [s]
  (when-not (and (>= (count s) 8) (= (subs s 0 4) "\u0000asm")) (die 1 "records: not a wasm module"))
  (let [n (count s)]
    (loop [p 8 out []]
      (if (>= p n) out
          (let [sz (wasm/uleb s (inc p)) q (wasm/leb-end s (inc p))]
            (recur (+ q sz) (conj out [(.charCodeAt s p) q (+ q sz)])))))))

(defn- each-body
  "(f acc body-instructions-start body-end) over the code section's bodies [a e)"
  [s a e f acc]
  (let [cnt (wasm/uleb s a)]
    (loop [k 0 p (wasm/leb-end s a) acc acc]
      (if (= k cnt) acc
          (let [sz (wasm/uleb s p) bs (wasm/leb-end s p) be (+ bs sz)
                nl (wasm/uleb s bs)
                is (loop [j 0 q (wasm/leb-end s bs)] (if (< j nl) (recur (inc j) (inc (wasm/leb-end s q))) q))]
            (recur (inc k) be (f acc bs is be)))))))

(defn- mem-offsets
  "the set of `offset=` immediates of every load / store / atomic access (atomic.fence has none) in a module"
  [s acc]
  ;; the walk is step's, inlined: a LEB is skipped by a loop in place and the opcode table is read from a local, not a
  ;; call and a var a byte (MEASURED 2026-11-25, records.wasm on this box: a call 1.5 us, a def'd array's aget 0.25 us
  ;; over a local's, a set's contains? 1.3 us; the walk was :r-offs 23.1 s of check's 79 s over 18,913 modules). An
  ;; offset below 512 is seen once through a local mark array; the set is asked only on a first sight
  (if (= (count s) 0)
    acc
    (let [oc op-class seen (int-array 512)]
      (reduce (fn [acc [id a e]]
                (if (not= id 10) acc
                    (each-body s a e
                               (fn [acc _ is be]
                                 (loop [p is acc acc]
                                   (if (>= p be) acc
                                       (let [op (.charCodeAt s p)]
                                         (cond (and (>= op 0x28) (<= op 0x3e))
                                               (let [q (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))
                                                     o (loop [q q r 0 m 1] (let [c (.charCodeAt s q)] (if (< c 128) (+ r (* c m)) (recur (inc q) (+ r (* (- c 128) m)) (* m 128)))))
                                                     q (loop [q q] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))]
                                                 (recur q (if (< o 512)
                                                            (if (= (aget seen o) 1) acc (do (aset seen o 1) (if (contains? acc o) acc (conj acc o))))
                                                            (if (contains? acc o) acc (conj acc o)))))
                                               (= op 0xfe)
                                               (let [q (step s p) sub (wasm/uleb s (inc p)) r (wasm/leb-end s (inc p))]
                                                 (if (= sub 3) (recur q acc)
                                                     (let [o (wasm/uleb s (wasm/leb-end s r))] (recur q (if (contains? acc o) acc (conj acc o))))))
                                               :else
                                               (let [c (aget oc op)]
                                                 (recur (cond (= c 0) (inc p)
                                                              (= c 1) (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))
                                                              (= c 2) (let [q (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))]
                                                                        (loop [q q] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q)))))
                                                              :else (step s p))
                                                        acc)))))))
                               acc)))
              acc (sections s)))))

(def ^:private layout-value #{0 4 8 12 16 20 24 28 36 40 44 48 52 328 332 336})
(def ^:private layout-collection #{256 325 32 328 332 336})

(defn- layout-family [offs]
  (let [fam (filterv some? [(when (some layout-value offs) "value") (when (some layout-collection offs) "collection")])
        other (b/sort-ints (filterv (fn [o] (and (not (contains? layout-value o)) (not (contains? layout-collection o)))) (vec offs)))]
    (cat* (b/join-bytes (interpose " " (if (empty? fam) ["none"] fam)))
          (if (empty? other) "" (cat* " other=" (b/join-bytes (interpose "," (map str other))))))))

;; ── check: THE PROVENANCE RULE ──────────────────────────────────────────────────────────────────────────────────

(def kernel-links #{"kernel" "kernel-context"})

(defn- resolve-dep
  "a dependency's text -> the one definition (by relpath membership in `have`) a stamp names, or nil"
  [have text]
  (let [qual (>= (index-of-byte text 47 1) 0)
        cand (if qual text (cat* "vs.core/" text))]
    (when (have (def-rel cand)) cand)))

(defn- cached [st k key f]
  (let [c (get st k) m @c]
    (if (contains? m key) (get m key) (let [v (f)] (swap! c assoc key v) v))))

(defn- digest-of "a definition's record_digest, by its name (memoized in st)" [st nm]
  (cached st :rd nm (fn [] (record-digest ((:raw st) (def-rel nm))))))

(defn- macro-deps
  "the vs.macros definitions a vs.macros definition's `deps` name (resolve-dep), in its lines' order (memoized)"
  [st nm]
  (cached st :md nm
          (fn [] (filterv (fn [d] (and d (starts? d "vs.macros/")))
                          (map (fn [l] (resolve-dep (:have st) l))
                               (text-lines (read-bytes (join-path (join-path (:root st) (def-rel nm)) "deps"))))))))

(defn- new-stamp-state [root have raws] {:root root :have have :raw raws :rd (atom {}) :md (atom {})})

(defn- stamp-digest
  "the 12 hex digits a `built/` stamp of dep carries: its record_digest, and for a vs.macros definition the digest of
   its closure within vs.macros (records.py stamp_digest, THE MACRO EDGE)"
  [st memo dep]
  (let [m @memo]
    (if (contains? m dep)
      (get m dep)
      (let [have (:have st)
            v (cond (not (have (def-rel dep))) nil
                    (not (starts? dep "vs.macros/")) (subs (digest-of st dep) 0 12)
                    :else
                    (let [seen (loop [seen #{dep} todo [dep]]
                                 (if (empty? todo) seen
                                     (let [[seen todo] (reduce (fn [[seen todo] d]
                                                                 (if (contains? seen d) [seen todo] [(conj seen d) (conj todo d)]))
                                                               [seen (pop todo)] (macro-deps st (peek todo)))]
                                       (recur seen todo))))]
                      (subs (sha (b/join-bytes (mapcat (fn [n] [n " " (digest-of st n) "\n"]) (sort-strs (vec seen))))) 0 12)))]
        (swap! memo assoc dep v)
        v))))

(defn- kernel-starts
  "{defn name: [start …]} of every `(wasm/defn[-] <name>` in a port's bytes (records.py's regex)"
  [src]
  (let [n (count src) pat "(wasm/defn"]
    (loop [i 0 idx {}]
      (let [j (if (< i n) (find-bytes src pat i) -1)]
        (if (< j 0) idx
            (let [k (+ j 10) k (if (and (< k n) (= (.charCodeAt src k) 45)) (inc k) k)]
              (if (and (< k n) (= (.charCodeAt src k) 32))
                (let [e (loop [e (inc k)] (let [c (if (< e n) (.charCodeAt src e) -1)]
                                            (if (and (>= c 0) (not (or (<= 9 c 13) (= c 32) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125))))
                                              (recur (inc e)) e)))]
                  (if (> e (inc k))
                    (recur e (update idx (subs src (inc k) e) (fn [v] (conj (or v []) j))))
                    (recur (inc j) idx)))
                (recur (inc j) idx))))))))

(def ^:private kstarts (atom {}))

(defn- kernel-span-ok? [r]
  (let [path (join-path @vs-dir (:source r)) c @kstarts
        e (if (contains? c path) (get c path)
              (let [t (read-bytes path) v (when t [t (kernel-starts t)])] (swap! kstarts assoc path v) v))]
    (if (nil? e) false
        (let [[t idx] e want (after-colon (:span r))
              n (parse-int (nth (fields (first (filter (fn [l] (starts? l "span ")) (:lines r)))) 2))
              nm (subs (:name r) (inc (index-of-byte (:name r) 47 0)))]
          (boolean (some (fn [i] (= (sha (subs t i (min (count t) (+ i n)))) want)) (get idx nm [])))))))

(defn- kernel-port-ok? [r]
  (let [l (first (filter (fn [l] (starts? l "port ")) (:lines r)))]
    (if (nil? l) false
        (let [t (read-bytes (join-path @vs-dir (:source r)))]
          (and (some? t) (= (sha t) (after-colon (nth (fields l) 1))))))))

(defn- kernel-context-ok? [d r]
  (let [t (read-bytes (join-path d "context"))] (and (some? t) (= (sha t) (after-colon (:span r))))))

(defn- kernel-sources-bad [r]
  (reduce (fn [bad l]
            (if (starts? l "roster-source ")
              (let [f (filterv (fn [x] (> (count x) 0)) (fields l)) t (read-bytes (join-path @vs-dir (nth f 1)))]
                (if (and t (= (sha t) (after-colon (nth f 2)))) bad (conj bad (nth f 1))))
              bad))
          [] (:lines r)))

(defn- pair-key "an unordered pair of builders as one key" [x y] (if (< (b/cmp-bytes x y) 0) [x y] [y x]))

(defn- minter-line "[the record's first `minter ` line] (records.py parse_minter's line), or []" [raw]
  (let [i (if (starts? raw "minter ") 0 (let [j (find-bytes raw "\nminter " 0)] (if (< j 0) -1 (inc j))))]
    (if (< i 0) [] [(subs raw i (line-end raw i (count raw)))])))

(defn leaf-clos
  "the lifted closures the record's leaf lines name (records.py's `\"(clo-[0-9a-f]{16})\"$` on each `leaf ` line), in
   line order"
  [r]
  (let [raw (:raw r) [a z] (:lrange r)]
    (if (< a 0) []
        (loop [p a out []]
          (let [i (find-bytes raw "\"clo-" p)]
            (if (or (< i 0) (>= i z))
              out
              (let [e (+ i 22)
                    ok (and (<= (inc e) (count raw)) (= (.charCodeAt raw (dec e)) 34)
                            (or (= e (count raw)) (= (.charCodeAt raw e) 10))
                            (loop [k (+ i 5)] (cond (>= k (dec e)) true
                                                    (let [c (.charCodeAt raw k)] (or (<= 48 c 57) (<= 97 c 102))) (recur (inc k))
                                                    :else false))
                            (let [ls (inc (last-index-of-byte (subs raw 0 i) 10))] (at? raw ls "leaf ")))]
                (recur (inc i) (if ok (conj out (subs raw (inc i) (dec e))) out)))))))))

(defn- leaf-clo
  "the lifted closure a leaf line names (records.py's `\"(clo-[0-9a-f]{16})\"$`), or nil"
  [l]
  (let [n (count l)]
    (when (and (>= n 23) (= (.charCodeAt l (dec n)) 34) (= (.charCodeAt l (- n 22)) 34) (= (subs l (- n 21) (- n 17)) "clo-")
               (every? (fn [i] (let [c (.charCodeAt l i)] (or (<= 48 c 57) (<= 97 c 102)))) (range (- n 17) (dec n))))
      (subs l (- n 21) (dec n)))))

(defn- check*
  "records.py cmd_check: the provenance rule over the tree at root, its report printed -> 1 when a record is stale or
   doubled, else 0; quiet (records.py quiet=True): nothing printed -> the set of the stale records' names"
  [vsdir root bor-arg quiet]
  (reset! vs-dir vsdir)
  (reset! plast (System/currentTimeMillis))
  (let [entries (all-defs root)
        have (set (map first entries))
        raws (into {} (map (fn [[rel _ raw]] [rel raw]) entries))
        st (new-stamp-state root have raws)
        memo (atom {})
        _ (trace (str "all-defs " (count entries)))
        ;; a record's lines only for a kernel-port record (its rules read them); the others are read by position
        defs (mapv (fn [[rel d raw]] (let [r (read-record raw)] [d (if (contains? kernel-links (:link r)) (assoc r :lines (lines raw)) r)])) entries)
        _ (trace "parsed")
        _ (pm :c-parse)
        cur (reduce (fn [m [_ r]] (assoc m (:name r) (stamp-digest st memo (:name r)))) {} defs)
        _ (pm :c-cur)
        ;; the per-definition rules, in records.py's order
        acc (reduce
             (fn [acc [d r]]
               (let [n (:name r) kern (contains? kernel-links (:link r))
                     why (fn [acc w] (update acc :why conj [n w]))
                     acc (if (and (some? (:span r)) (not kern))
                           (cond (not (exists? (join-path @vs-dir (:source r)))) (why acc (cat* "its source " (:source r) " is gone"))
                                 (not (contains? (source-forms (:source r)) (after-colon (:span r))))
                                 (why acc "its span matches no form of the current source")
                                 :else acc)
                           acc)]
                 (if kern
                   (let [acc (if (not= (:layout r) "kernel") (why acc "a kernel-port record without `layout kernel`") acc)
                         acc (if (and (= (:link r) "kernel") (not (kernel-span-ok? r))) (why acc "its span matches no defn of the current port") acc)
                         ctx (= (:link r) "kernel-context")
                         acc (if (and ctx (not (kernel-context-ok? d r))) (why acc "its context is not the text its span digest names") acc)
                         acc (if (and ctx (not (kernel-port-ok? r)))
                               (why acc (cat* "its port " (:source r) " changed since its records were written (every body is written in the"
                                              " port's whole index space): re-encode the port"))
                               acc)
                         acc (if ctx (reduce (fn [acc p] (why acc (cat* "its roster source " p " changed since its records were written"))) acc (kernel-sources-bad r)) acc)
                         m (or (parse-minter (minter-line (:raw r))) ["unknown" [] []])
                         acc (if (not= (count (first m)) 64) (why acc (cat* "kernel minter " (first m) " is no builder sha256")) acc)]
                     (update-in acc [:kmint (first m)] (fn [c] (inc (or c 0)))))
                   (let [lay (:layout r)
                         acc (if (nil? lay)
                               (update acc :untagged conj n)
                               (let [offs (reduce (fn [o m] (mem-offsets (or (read-bytes (join-path d (get m "file"))) "") o)) #{} (:mods r))
                                     now (layout-family offs)
                                     acc (if (not= now lay) (why acc (cat* "layout tag \"" lay "\" but its modules bake \"" now "\"")) acc)]
                                 (reduce (fn [acc f] (if (starts? f "other=") (update acc :unpriced conj [n f]) (update-in acc [:fams f] (fn [c] (inc (or c 0))))))
                                         acc (fields now))))
                         m (or (parse-minter (minter-line (:raw r))) ["unknown" [] []])]
                     (update acc :minted conj [n m (:source r)])))))
             {:why [] :untagged [] :unpriced [] :fams {} :kmint {} :minted []}
             (map-indexed (fn [i x] (when (= 0 (rem i 1000)) (trace (str "rules " i))) x) defs))
        _ (trace "rules done")
        _ (pm :c-rules)
        minted (:minted acc)
        ;; the evidence: cutoff pairs per source file, divergence pairs anywhere (the first record that shows each)
        ;; THE BUILDER OF RECORD is the builder the most records name — their minter or a cutoff, each the evidence that
        ;; builder reproduces the record byte for byte — not the most minters. MEASURED 2026-12-12 12:45 AM ET (main
        ;; 1a649fd6b56, pair 95a011effe3a3f6b): a harvest keeps a byte-equal record's old minter and adds a cutoff, so
        ;; a shipped builder whose emitter changed by design (THE VECTOR LITERAL IN ONE CALL, fa36717496f: the
        ;; literal of vs.jit-wasm/ir-node-shapes now one vs.core/rt-vec-lit call) never became the most minters
        ;; however many records it reproduced, and its 1,064 re-emitted records read "diverged from the builder of
        ;; record" for good: every lane harvest of jit_wasm.vs stale. Counted by naming, the builder that every record
        ;; names is the builder of record; on main the count still answers fcd4192b (9,933 records name it).
        [size cutf div div-order]
        (reduce (fn [[size cutf div dord] [n [p cut dv] src]]
                  (let [size (reduce (fn [size b] (if (not= b "unknown") (assoc size b (inc (get size b 0))) size))
                                     size (distinct (cons p cut)))
                        ms (vec (cons p cut))
                        cutf (reduce (fn [cutf [i j]] (if (not= (nth ms i) (nth ms j)) (conj cutf [src (pair-key (nth ms i) (nth ms j))]) cutf))
                                     cutf (for [i (range (count ms)) j (range (inc i) (count ms))] [i j]))
                        [div dord] (reduce (fn [[div dord] x] (let [k (pair-key p x)] (if (contains? div k) [div dord] [(assoc div k n) (conj dord k)])))
                                           [div dord] dv)]
                    [size cutf div dord]))
                [{} #{} {} []] minted)
        sizes (sort-strs (vec (keys size)))
        bor (or bor-arg (when (seq sizes) (reduce (fn [best x] (if (> (get size x) (get size best)) x best)) (first sizes) (rest sizes))))
        bor-s (or bor "None")
        [why nbor equiv]
        (reduce (fn [[why nbor equiv] [n [p cut _] src]]
                  (cond (or (= p bor) (some (fn [c] (= c bor)) cut)) [why (inc nbor) equiv]
                        (= p "unknown") [(conj why [n "minter unknown"]) nbor equiv]
                        :else
                        (let [pair (pair-key p bor-s)]
                          (cond (contains? div pair)
                                [(conj why [n (cat* "minted by " (pre16 p) ", which diverged from the tree's builder of record " (pre16 bor-s)
                                                    " (shown by " (get div pair) ": same span and dependencies, different output) — re-mint it with"
                                                    " the builder of record")]) nbor equiv]
                                (not (contains? cutf [src pair]))
                                [(conj why [n (cat* "minted by " (pre16 p) ", unverified: no record of " src " shows it reproducing the output of the"
                                                    " tree's builder of record " (pre16 bor-s) " (a copied or fresh-root record)")]) nbor equiv]
                                :else [why (inc nbor) (conj equiv p)]))))
                [(:why acc) 0 #{}]
                (b/sort-by-index (fn [x y] (< (b/cmp-bytes (first x) (first y)) 0)) minted))
        ;; A LIFTED CLOSURE NAMED IS A LIFTED CLOSURE CARRIED
        [carried named named-order]
        (reduce (fn [[carried named nord] [_ r]]
                  (let [carried (if (starts? (:name r) "clo-") (conj carried (:name r)) carried)]
                    ;; a `module clo-…` line is a module whose role is the closure; a leaf line ending in a closure's
                    ;; quoted name is found by searching the record's leaf lines for `"clo-`, not line by line
                    (let [carried (reduce (fn [c m] (let [ro (get m "role")] (if (starts? ro "clo-") (conj c ro) c))) carried (:mods r))]
                      (reduce (fn [[carried named nord] c]
                                (if (contains? named c) [carried named nord] [carried (assoc named c (:name r)) (conj nord c)]))
                              [carried named nord] (leaf-clos r)))))
                [#{} {} []] defs)
        why (reduce (fn [why c] (if (contains? carried c) why
                                    (conj why [(get named c) (cat* "names the lifted closure " c ", which no record carries (a re-mint of its carrier's source"
                                                                   " alone dropped it): re-mint the closure's sources together")])))
                    why (sort-strs named-order))
        _ (pm :c-evidence+closures)
        members (vec (cons bor-s (sort-strs (vec equiv))))
        ;; the stamps: each built/<dep>@<digest12> against the dependency's current record
        [stale doubled]
        (reduce (fn [[stale doubled] [d r]]
                  (let [bd (join-path d "built") fs (if (dir? bd) (list-dir bd) nil) n (:name r)]
                    (if (nil? fs) [stale doubled]
                        (let [[seen sord] (reduce (fn [[seen sord] f]
                                                    (let [i (last-index-of-byte f 64) dep (unesc (subs f 0 i)) dig (subs f (inc i))]
                                                      (if (contains? seen dep) [(update seen dep conj dig) sord] [(assoc seen dep [dig]) (conj sord dep)])))
                                                  [{} []] fs)]
                          (reduce (fn [[stale doubled] dep]
                                    (let [digs (get seen dep)]
                                      (cond (> (count digs) 1) [stale (conj doubled [n dep])]
                                            (and (contains? cur dep) (not= (first digs) (get cur dep))) [(conj stale [n dep]) doubled]
                                            (not (contains? cur dep)) [(conj stale [n (cat* dep " (deleted)")]) doubled]
                                            :else [stale doubled])))
                                  [stale doubled] sord)))))
                [[] []] defs)
        why (reduce (fn [why [n f]] (conj why [n (cat* "bakes an immediate of no current layout family (" f ")")])) why (:unpriced acc))
        why (reduce (fn [why n] (conj why [n "no layout line (back-fill: records.py layout <root>)"])) why (:untagged acc))
        kmint (:kmint acc)
        fams (:fams acc)
        _ (pm :c-stamps)
        _ (pm-report)]
    (if quiet
      (set (map first (concat stale why)))
      (do
    (doseq [[n dep] stale] (println (cat* "RECORDS-STALE " n " built against an older " dep)))
    (doseq [[n w] why] (println (cat* "RECORDS-STALE " n ": " w)))
    (doseq [[n dep] doubled] (println (cat* "RECORDS-DOUBLED " n " stamps two versions of " dep " (a merge: recompile)")))
    (when (seq kmint)
      (println (cat* "RECORDS-CHECK-KERNEL: " (str (reduce + (vals kmint))) " kernel-port records · layout kernel · minter "
                     (b/join-bytes (interpose " " (map (fn [m] (cat* (pre16 m) " " (str (get kmint m)))) (sort-strs (vec (keys kmint)))))))))
    (let [nstale (count (set (map first (concat stale why))))]
      (println (cat* "RECORDS-CHECK: definitions " (str (count cur)) " · stale " (str nstale) " · doubled " (str (count doubled)) " · layout "
                     (b/join-bytes (interpose " " (map (fn [k] (cat* k " " (str (get fams k 0)))) ["value" "collection" "none"])))
                     " · untagged " (str (count (:untagged acc))) " · unpriced " (str (count (:unpriced acc)))
                     " · minter " (pre16 bor-s) " " (str nbor)
                     (if (> (count members) 1)
                       (cat* " (shown equivalent per file: " (b/join-bytes (interpose " " (map pre16 (filter (fn [x] (not= x bor-s)) members)))) ")")
                       "")
                     (if (seq div)
                       (cat* " · diverged "
                             (b/join-bytes (interpose " " (map (fn [[x y]] (cat* (pre16 x) "/" (pre16 y)))
                                                               (b/sort-by-index (fn [p q] (let [c (b/cmp-bytes (first p) (first q))]
                                                                                            (if (= c 0) (< (b/cmp-bytes (second p) (second q)) 0) (< c 0))))
                                                                                (vec (keys div)))))))
                       "")))
      (if (or (> nstale 0) (seq doubled)) 1 0))))))

(defn check
  "records.py check: the provenance rule over the tree at root -> 1 when a record is stale or doubled, else 0"
  [vsdir root bor-arg]
  (check* vsdir root bor-arg false))

;; ── stamps: the final pass ──────────────────────────────────────────────────────────────────────────────────────

(defn- stamp-all*
  "the built/ stamps of the named definitions. have: is there a record at a relative path; raws: its text"
  [root have raws names]
  (let [st (new-stamp-state root have raws)
        memo (atom {})]
    (doseq [nm names]
      (let [d (join-path root (def-rel nm)) bd (join-path d "built")
            deps (text-lines (read-bytes (join-path d "deps")))
            want (reduce (fn [w l] (let [dep (resolve-dep have l) dig (when dep (stamp-digest st memo dep))]
                                     (if dig (conj w (cat* (esc dep) "@" dig)) w)))
                         #{} deps)
            hv (or (when (dir? bd) (list-dir bd)) [])
            hs (set hv)
            depset (set deps)]
        (doseq [f hv]
          (when-not (contains? want f)
            (let [dep (unesc (subs f 0 (last-index-of-byte f 64)))]
              (when-not (and (exists? (join-path d "deps")) (contains? depset dep) (not (have (def-rel dep))))
                (wasi/path-unlink-file (join-path bd f))))))
        (when (seq want) (mkdirs! bd))
        (doseq [f (sort-strs (vec want))]
          (when-not (contains? hs f) (write-bytes! (join-path bd f) "")))
        (when (and (dir? bd) (empty? (list-dir bd))) (wasi/path-remove-directory bd))))
    nil))

(defn- entries-by-rel [entries] (into {} (map (fn [[rel _ raw]] [rel raw]) entries)))

(defn stamp-some
  "the named definitions' built/ stamps against the tree's current records, as stamp-all, the records read being theirs
   and those they depend on alone -> nil"
  [vsdir root names]
  (reset! vs-dir vsdir)
  (let [text (memo1 (fn [rel] (read-bytes (join-path (join-path root rel) "record"))))]
    (stamp-all* root (fn [rel] (some? (text rel))) text names)))

(defn stamp-all
  "records.py stamp_all(root, names): the named definitions' built/ stamps against the tree's current records, nothing
   printed -> nil"
  [vsdir root names]
  (reset! vs-dir vsdir)
  (let [m (entries-by-rel (all-defs root))] (stamp-all* root m m names)))

(defn stamps
  "records.py stamps: every definition's built/ stamps against the whole tree's current records — one empty file
   <esc dep>@<digest12> per dependency that has a record here; a stamp superseded by a new one goes, a stamp whose
   dependency's record is gone stays (a tombstone check reports) -> 0"
  [vsdir root]
  (reset! vs-dir vsdir)
  (let [entries (all-defs root)
        names (mapv (fn [[_ _ raw]] (:name (read-record raw))) entries)]
    (let [m (entries-by-rel entries)] (stamp-all* root m m names))
    (let [n (reduce (fn [n [_ d _]] (let [bd (join-path d "built")] (+ n (if (dir? bd) (count (list-dir bd)) 0)))) 0 entries)]
      (println (cat* "RECORDS-STAMPS: " (str n) " stamps over " (str (count names)) " definitions")))
    0))

(defn stamp-read
  "stamps, nothing printed -> the records it read, each once: [[relpath dir record] …] (all-defs' order, read-record's maps), for
   program-run. A stamp is no part of a record, so they are the records as they stand"
  [vsdir root]
  (reset! vs-dir vsdir)
  (let [defs (mapv (fn [[rel d raw]] [rel d (read-record raw)]) (all-defs root))
        m (into {} (map (fn [[rel _ r]] [rel (:raw r)]) defs))]
    (stamp-all* root m m (mapv (fn [[_ _ r]] (:name r)) defs))
    defs))

;; ── family: the records a layout family's change re-emits ───────────────────────────────────────────────────────

(defn family
  "records.py family: every record whose `layout` line names the family fam, one a line, in byte order; the count on
   stderr -> 0"
  [root fam]
  (let [out (sort-strs (vec (keep (fn [[_ _ raw]] (let [r (read-record raw)]
                                                        (when (some (fn [f] (= f fam)) (fields (or (:layout r) ""))) (:name r))))
                                       (all-defs root))))]
    (doseq [n out] (say n))
    (binding [*out* *err*] (println (cat* "RECORDS-FAMILY " fam ": " (str (count out)) " records")))
    0))

;; ── the session form of a canonical module (records.py session_form, without its sites) ─────────────────────────

(def ^:private placeholder 0x40000000)

(defn- enc-s5 [v]
  (cat* (b/byte-str (+ 128 (bit-and v 127))) (b/byte-str (+ 128 (bit-and (quot v 128) 127)))
        (b/byte-str (+ 128 (bit-and (quot v 16384) 127))) (b/byte-str (+ 128 (bit-and (quot v 2097152) 127)))
        (b/byte-str (bit-and (quot v 268435456) 7))))

(defn- import-entry-end
  "the offset after the import entry at p, and whether it is module `l`'s global"
  [s p]
  (let [ml (wasm/uleb s p) p1 (+ (wasm/leb-end s p) ml) mod (subs s (wasm/leb-end s p) p1)
        fl (wasm/uleb s p1) p2 (+ (wasm/leb-end s p1) fl)
        k (.charCodeAt s p2) p (inc p2)
        e (case k
            0 (wasm/leb-end s p)
            1 (let [fl (.charCodeAt s (inc p)) q (wasm/leb-end s (+ p 2))] (if (odd? fl) (wasm/leb-end s q) q))
            2 (let [fl (.charCodeAt s p) q (wasm/leb-end s (inc p))] (if (odd? fl) (wasm/leb-end s q) q))
            3 (+ p 2)
            4 (wasm/leb-end s (inc p))
            (die 1 (cat* "records: import kind " (str k))))]
    [e (and (= mod "l") (= k 3))]))

(defn- import-scan
  "the import section s (its payload) -> [the offset after its last entry, its function imports that are `h`'s c0, c1 or c2, by
   function index, or nil]; it ends at a global"
  [s]
  (let [cnt (wasm/uleb s 0)]
    (loop [k 0 p (wasm/leb-end s 0) fi 0 hc nil]
      (if (= k cnt) [p hc]
          (let [ml (wasm/uleb s p) p1 (+ (wasm/leb-end s p) ml) fl (wasm/uleb s p1) f (wasm/leb-end s p1) p2 (+ f fl) kind (.charCodeAt s p2)]
            (cond (= kind 0) (recur (inc k) (wasm/leb-end s (inc p2)) (inc fi)
                                    (if (and (= ml 1) (= fl 2) (= (.charCodeAt s (dec p1)) 104) (= (.charCodeAt s f) 99) (<= 48 (.charCodeAt s (inc f)) 50))
                                      (conj (or hc []) fi) hc))
                  (= kind 3) (die 1 "records: a record module importing a global")
                  :else (recur (inc k) (first (import-entry-end s p)) fi hc)))))))

(defn- session-form
  "canonical bytes and its leaf count -> [the session's form, the sites]: leaf k's `global.get k` as a 5-byte
   `i32.const` placeholder(k), the leaf imports dropped; sites[k] the offsets of leaf k's 5-byte immediates in the form"
  [s nleaf]
  (if (= (count s) 0)
    ["" []]   ; records.py: an empty module has no sites, so its leaves are not written
    (let [[parts sites _]
          (reduce
           (fn [[parts sites at] [id a e]]
             (let [[pay rel]
                   (cond
                     (= id 2)
                     (let [cnt (wasm/uleb s a)
                           keep (loop [k 0 p (wasm/leb-end s a) out []]
                                  (if (= k cnt) out
                                      (let [[q leaf?] (import-entry-end s p)] (recur (inc k) q (if leaf? out (conj out (subs s p q)))))))]
                       [(b/join-bytes (cons (b/uleb (count keep)) keep)) []])
                     (= id 10)
                     ;; each body: [its bytes, [[leaf k, the offset of its immediate in the body's bytes] …]]
                     (let [bodies (each-body s a e
                                             (fn [out bs is be]
                                               ;; cut only at a leaf's global.get: the bytes between are copied
                                               ;; as one run (MEASURED 2026-11-24: a piece an instruction was
                                               ;; most of linkstream's 130 s)
                                               (let [[pieces rel]
                                                     (loop [p is cut bs base 0 pieces [] rel []]
                                                       (if (>= p be) [(conj pieces (subs s cut be)) rel]
                                                           (let [q (step s p)]
                                                             (if (= (.charCodeAt s p) 0x23)
                                                               (let [g (wasm/uleb s (inc p)) off (+ base (- p cut))]
                                                                 (recur q q (+ off 6) (conj pieces (subs s cut p) "A" (enc-s5 (+ placeholder (* 8 g)))) (conj rel [g (inc off)])))
                                                               (recur q cut base pieces rel)))))
                                                     nb (b/join-bytes pieces)]
                                                 (conj out [nb rel])))
                                             [])
                           cnt (b/uleb (count bodies))
                           [rel _] (reduce (fn [[rel o] [nb br]]
                                             (let [hdr (b/uleb-len (count nb))]
                                               [(into rel (map (fn [[g x]] [g (+ o hdr x)]) br)) (+ o hdr (count nb))]))
                                           [[] (count cnt)] bodies)]
                       [(b/join-bytes (cons cnt (mapcat (fn [[nb _]] [(b/uleb (count nb)) nb]) bodies))) rel])
                     :else [(subs s a e) []])
                   start (+ at 1 (b/uleb-len (count pay)))]
               [(conj parts (cat* (b/byte-str id) (b/uleb (count pay)) pay))
                (reduce (fn [sites [g o]] (update sites g conj (+ start o))) sites rel)
                (+ start (count pay))]))
           [["\u0000asm\u0001\u0000\u0000\u0000"] (vec (repeat nleaf [])) 8]
           (sections s))]
      [(b/join-bytes parts) sites])))

;; THE SESSION FORM, ONCE A STREAM: served-stream's `records` runs evestream, then bundle over the same records, and each
;; read every module file and ran session-form on it again. MEASURED (2026-11-28, the native front's eve-stream mint on
;; CP33e): the two passes over 13,076 modules ran past 3 min 45 s and never finished inside a compile, where the same
;; mint by Python took ~25 s. While the memo is a map (served/records sets it for the stream it mints and clears it
;; after) a module's [form sites] is computed once, keyed by its file; any other caller computes it as before.
(def sform-memo (atom nil))

(defn- session-form-of
  "[session form, sites] of the canonical module file `f` in definition directory `d`, with nleaf leaves"
  [d f nleaf]
  (let [p (join-path d f)
        mm @sform-memo
        k (when mm (cat* p " " (str nleaf)))
        hit (when mm (get mm k))]
    (or hit
        (let [canon (or (read-bytes p) (die 1 (cat* "records: cannot read " d "/" f)))
              v (session-form canon nleaf)]
          (when mm (swap! sform-memo assoc k v))
          v))))

(defn present "a module key's value when it is there and non-empty (Python's truthiness of m.get(k))" [m k]
  (let [v (get m k)] (when (and (some? v) (not= v "") (not= v 0)) v)))

(defn- mod-name [m r]
  (cond (present m "cid") (get m "cid")
        (present m "fname") (unesc (get m "fname"))
        (contains? #{1 2 3 4} (get m "kind")) (:name r)
        :else ""))

;; ── bundle: THE INSTALL's input ─────────────────────────────────────────────────────────────────────────────────

(defn- contains-bytes? "does s hold the bytes x anywhere" [s x] (>= (find-bytes s x 0) 0))

(defn- order-visit [deps [state out] n]
  (if (contains? state n)
    [state out]   ; done, or on the path (a cycle: its first member goes first)
    (let [[state out] (reduce (fn [acc x] (if (contains? deps x) (order-visit deps acc x) acc))
                              [(assoc state n 1) out] (sort-strs (vec (get deps n []))))]
      [(assoc state n 2) (conj out n)])))

(defn- order-defs
  "deps first (the cache entries then hold every dependency installed before them), ties by name"
  [root names]
  (let [deps (reduce (fn [m n] (assoc m n (text-lines (read-bytes (join-path (join-path root (def-rel n)) "deps"))))) {} names)]
    (second (reduce (fn [acc n] (order-visit deps acc n)) [{} []] (sort-strs (vec names))))))

(defn- template-names
  "THE TEMPLATE INPUT: the definitions some record of the tree inlines (its `inline` lines). MEASURED before (2026-12-31, usermanager
   after an edit): every line of its records was made to look for these, 1.4 s of the launch"
  [root]
  (reduce (fn [t [_ _ raw]]
            (let [n (.-length raw) from (fn [p] (let [i (if (< p n) (find-bytes raw "\ninline " p) -1)] (if (< i 0) -1 (inc i))))]
              (loop [t t i (if (starts? raw "inline ") 0 (from 0))]
                (if (< i 0) t (let [e (find-bytes raw "\n" i) e (if (< e 0) n e)] (recur (conj t (.slice raw (+ i 7) e)) (from e)))))))
          #{} (all-defs root)))

(defn- declare-store?
  "a `(declare x)`'s value module in a record that also carries x's fn: its frame stores nil under the name
   (`(vs.core/rt-def-set! \"x\" nil)`, the analyzer's literal init for a declared def — exactly two value leaves, the
   name and the store). THE INSTALL loads every fn record before the forms (the loader's publication first), so that
   store would run after the fn's publication and leave the name's root nil — a call through the declared var then
   misses the name (MEASURED 2026-12-06 in a session over the cohost stream: (cohost.shim/dot \"x\" identity) threw
   cohost.shim/dot, as did cohost.adapter/cap, 94 install traps). In source order the defn follows the declare, so
   the fn is what the name holds: the store is left out of the bundle."
  [r m]
  (and (= (get m "kind") 2)
       (let [lv (leaves-of r (get m "role"))]
         (and (= (count lv) 2) (= (second lv) "vs.core/rt-def-set!")))
       ;; a fn module after it (the defn follows the declare; a later value def still wins)
       (some (fn [x] (contains? #{1 3 5} (get x "kind"))) (rest (drop-while (fn [x] (not (identical? x m))) (:mods r))))))

(defn- entry-name
  "the name a definition's cache entry is installed under (tag 8; boot.vs ses_install keys it \" sd <name>\" and bumps
   \" sg <name>\"): the name THE SESSION's load looks it up by — ses_hit's key, ses_defhead's symbol in the form's
   namespace — when the span is a def form of a bare symbol (vs.toolchain.session/def-head), else the record's name.
   A record is named by its form's FIRST ROOT, which is not the def when stage 3 hoists a helper ahead of it: `(defn f
   [n] (reduce + (map sq (range n))))` is the record p/reduce__zhcap. MEASURED before (2026-12-08, a 5-form program's
   records installed into `session exec lazy`): its entry went in as \" sd p/reduce__zhcap\", the load asked for
   \" sd p/f\", and f recompiled every session (1.2 s of the run's 1.3 s compile) while sq and add3 answered C rows"
  [r span]
  (let [h (ses/def-head span)
        [ns _] (split-name (:name r))]
    (if (and h (> (count h) 0) (< (index-of-byte h 47 0) 0) (not= ns "_")) (cat* ns "/" h) (:name r))))

(defn type-table
  "[[name text] …]: every record of the tree at root with a type line, by name in byte order (all-defs' order)"
  [root]
  (into [] (keep (fn [[_ _ raw]] (let [r (read-record raw)] (when (some? (:type r)) [(:name r) (:type r)])))) (all-defs root)))

(defn- install-entries
  "one definition's part of an install bundle (bundle), its entries numbered form -> {:parts :nrec :nleaf :ent :tpl :lf}, or
   nil for a drop-hc record that is not kept; tset: the names whose entry is a template (tag 9). form nil: its number stands
   as :form among the parts, and what each form's compile did with it as [load] (def-entry's holes)"
  [root tset keep-drophc loads form n]
  (let [d (join-path root (def-rel n))
        raw (or (read-bytes (join-path d "record")) (die 1 (cat* "records: no record for " n)))
        r (read-record raw)]
    (when-not (and (= (:link r) "drop-hc") (not keep-drophc))
      (let [mods (mapv (fn [m] (let [lv (leaves-of r (get m "role"))
                                     [mod sites] (session-form-of d (get m "file") (count lv))]
                                 [m mod lv sites]))
                       (remove (fn [m] (declare-store? r m)) (:mods r)))
            lf (when keep-drophc
                 (keep (fn [[m mod _ _]] (when (and (contains? #{1 5} (get m "kind")) (not (contains-bytes? mod "invoke.d0")))
                                           (let [x (mod-name m r)] (if (= x "") (:name r) x)))) mods))
            parts (reduce (fn [parts [m mod lv sites]]
                            (let [nm (mod-name m r)
                                  out (loop [i 0 out [(b/uleb (get m "kind")) (b/uleb (count nm)) nm (b/uleb (count lv))]]
                                        (if (= i (count lv))
                                          out
                                          (let [leaf (nth lv i) ss (nth sites i)]
                                            (recur (inc i) (reduce (fn [out s] (conj out (b/uleb s))) (conj out (b/uleb (count leaf)) leaf (b/uleb (count ss))) ss)))))
                                  out (conj out (b/uleb (count mod)) mod)
                                  out (if (present m "arity") (conj out (b/uleb 10) (b/uleb (+ (get m "arity") (if (present m "rest") 0x10000 0)))) out)
                                  load? (and loads (contains? #{0 2} (get m "kind")))
                                  parts (conj parts (b/uleb 1) (if form (b/uleb form) :form) (b/join-bytes (if load? (conj out (b/uleb 12)) out)))]
                              (if load? (conj parts (if form (b/uleb (or (:load r) 0)) [(or (:load r) 0)])) parts)))
                          [] mods)
            parts (reduce (fn [parts [m _ _ _]]
                            (if (present m "cid")
                              (let [c (get m "cid")] (into parts [(b/uleb 2) (b/uleb (count c)) c (b/uleb (get m "capc")) (b/uleb (get m "argc"))]))
                              parts))
                          parts mods)
            ;; every record with a span is a cache entry, its deps its `deps` file's lines — none when it has
            ;; none: a late body (`order 1000000`, no Y rows, so no deps file) is an entry with no dependencies
            ;; (records.py cmd_bundle: installed with no entry, the session recompiled it in every harvest)
            dtext (read-bytes (join-path d "deps"))
            span (when (some? (:span r)) (source-span r))
            deps (if (some? dtext) (text-lines dtext) [])
            nm (when (some? span) (entry-name r span))
            tpl? (and (some? span) (contains? tset (:name r)))]
        {:parts (if (nil? span)
                  parts
                  (into (into parts (concat [(b/uleb 8) (b/uleb (count nm)) nm (b/uleb (count span)) span (b/uleb (count mods)) (b/uleb (count deps))]
                                            (mapcat (fn [x] [(b/uleb (count x)) x]) deps)))
                        (if tpl? [(b/uleb 9) (b/uleb (count nm)) nm] [])))
         :nrec (count mods) :nleaf (reduce + 0 (map (fn [[_ _ lv _]] (count lv)) mods)) :ent (if (nil? span) 0 1) :tpl (if tpl? 1 0) :lf lf}))))

(defn- link-flavored! [lf]
  (when (seq lf)
    (die 1 (cat* "RECORDS-BUNDLE: " (str (count lf)) " link-flavored fn modules (first " (first lf) ") — re-mint their sources with "
                 "toolchain/eve-mint (loader flavor: invoke.d0-d3)"))))

(defn- type-entries [tt]
  (mapcat (fn [[nm t]] [(b/uleb 11) (b/uleb (count nm)) nm (b/uleb (count t)) t]) tt))

(defn bundle
  "records.py bundle: THE INSTALL's input (boot.vs ses_install, \"VSRB\" 1) for the named definitions, deps first
   (or in the given order: keep-order); templates: tag 9 after each entry the tree inlines, or those of the set it is; keep-drophc: a library's
   drop-hc records too, and a link-flavored fn module refused -> 0; types: THE TYPE TABLE (U1 §2.6), one tag 11
   entry per record of the tree with a type line, after the install entries — every record, not only the installed
   ones, so a summary never depends on which records a session installed; type-limit: only texts of at most that many
   bytes (ses/type-limit: a builder whose install cannot hold a longer one); loads: tag 12 after each record that is
   no fn, what its own compile did with the form (its `load ` line), so the install does the same and runs no other;
   base: the first entry's form number (0)"
  [vsdir root outp outp-label names {:keys [templates keep-order keep-drophc types type-limit loads base]}]
  (reset! vs-dir vsdir)
  (let [tset (cond (set? templates) templates templates (template-names root) :else #{})
        es (vec (keep (fn [[form n]] (install-entries root tset keep-drophc loads form n))
                      (map-indexed (fn [i n] [(+ (or base 0) i) n]) (if keep-order names (order-defs root names)))))
        sum (fn [k] (reduce + 0 (map k es)))]
    (link-flavored! (vec (mapcat :lf es)))
    (let [tt (if types (filterv (fn [[_ t]] (ses/type-fits? t type-limit)) (type-table root)) [])
          out (b/join-bytes (concat ["VSRB" (b/byte-str 1)] (mapcat :parts es) (type-entries tt) [(b/uleb 0)]))]
      (write-bytes! outp out)
      (println (cat* "RECORDS-BUNDLE: " outp-label " " (str (count out)) " B · records " (str (sum :nrec)) " · leaves " (str (sum :nleaf))
                     " · entries " (str (sum :ent)) (if templates (cat* " · templates " (str (sum :tpl))) "")
                     (if types (cat* " · types " (str (count tt))) "")))
      0)))

;; ── linkstream: THE BUILDER LINK's stream from the tree alone ───────────────────────────────────────────────────

(defn- clo-leaves [lv] (filterv (fn [x] (starts? x "clo-")) lv))

(defn- leaf-values "a record's leaves, role by role in the order the roles first appear (Python's dict order)" [r]
  (let [[roles by] (leaf-roles+ r)]
    (mapcat (fn [role] (get by role)) roles)))

(defn- stream-entry
  "a stream record entry (tag 1) of module m of record r, form `form`, with its session-form bytes mod"
  [form m r mod lv]
  (let [nm (mod-name m r)]
    (b/join-bytes (concat [(b/uleb 1) (b/uleb form) (b/uleb (get m "kind")) (b/uleb (count nm)) nm (b/uleb (count lv))]
                          (mapcat (fn [g leaf] [(b/uleb (+ placeholder (* 8 g))) (b/uleb (count leaf)) leaf]) (range) lv)
                          [(b/uleb (count mod))]))))

(defn- closures-entry [clos]
  (b/join-bytes (concat [(b/uleb 2) (b/uleb (count clos))]
                        (mapcat (fn [[cid a c]] [(b/uleb (count cid)) cid (b/uleb a) (b/uleb c)]) clos)
                        [(b/uleb 0)])))

(defn- record-modules "[[m mod lv] …] of a record: each module's session form and leaves" [d r]
  (mapv (fn [m] (let [lv (leaves-of r (get m "role"))]
                  [m (first (session-form-of d (get m "file") (count lv))) lv]))
        (:mods r)))

(defn- clo-cid? "a lifted closure's content address: `clo-` and 16 hex digits" [x]
  (and (= (count x) 20) (starts? x "clo-")
       (every? (fn [i] (let [c (.charCodeAt x i)] (or (<= 48 c 57) (<= 97 c 102)))) (range 4 20))))

(defn typed-stream-entry
  "THE LINK's input (vs.toolchain.stream tag 12): definition nm's `typed <k> <sig> <export>` lines, read from its record
   text raw, as `12 · namelen · name · n · (k · siglen · sig · explen · export)*` after the record's own entries; nil when
   it has none. THE LINK binds a typed-call by its callee's name and signature to the instance this names (U2 §2.2 (c);
   C, out/u2.md 2026-12-12 3:45 AM ET). A typed line not of three fields throws"
  [nm raw]
  (let [n (count raw)
        rows (loop [p 0 out []]
               (if (>= p n)
                 out
                 (let [e (line-end raw p n)]
                   (recur (inc e)
                          (if (at? raw p "typed ")
                            (let [l (subs raw (+ p 6) e) i (index-of-byte l 32 0) j (if (< i 0) -1 (index-of-byte l 32 (inc i)))]
                              (when (or (< i 1) (<= j (inc i)) (>= (index-of-byte l 32 (inc j)) 0) (= (inc j) (count l)))
                                (die 1 (cat* "records: a typed line not of three fields in " nm ": typed " l)))
                              (conj out [(subs l 0 i) (subs l (inc i) j) (subs l (inc j) (count l))]))
                            out)))))]
    (when (seq rows)
      (b/join-bytes (concat [(b/uleb 12) (b/uleb (count nm)) nm (b/uleb (count rows))]
                            (mapcat (fn [[k s x]] [(b/uleb (parse-int k)) (b/uleb (count s)) s (b/uleb (count x)) x]) rows))))))

(def ^:private corpus-order
  ["src/vs/reader.vs" "src/vs/ir.vs" "src/vs/analyzer_scope.vs" "src/vs/macros.vs" "src/vs/analyzer.vs" "src/vs/core.vs"
   "src/vs/jit/wasm_numtype.vs" "src/vs/jit/wasm_builder.vs" "src/vs/jit_wasm.vs" "src/vs/jit/runtime_abi.vs"
   "src/vs/compiler_utils.vs" "src/vs/wasm/backend.vs" "src/vs/wasm/encode.vs"
   "src/vs/toolchain/sha256.vs" "src/vs/meter/schedule.vs" "src/vs/cost/axioms.vs" "src/vs/cost/infer.vs"
   "src/vs/toolchain/meter.vs"])   ;; U7 step 5: the analyzer's claim hook calls vs.cost.infer; step 9: vs.jit-wasm/def-meter! calls vs.toolchain.meter

(defn cohost-order
  "toolchain/cohost-closure.txt: the cohost family, corpus after src/vs's files (K6: the default core's own records)"
  []
  (let [b (read-bytes (join-path @vs-dir "toolchain/cohost-closure.txt"))] (if b (name-lines b) [])))

(defn eve-order []
  (name-lines (or (read-bytes (join-path @vs-dir "toolchain/eve-closure.txt")) (die 1 "records: no toolchain/eve-closure.txt"))))

(defn served-order
  "THE SERVED CLOSURE: what a program links from records, never compiled — eve's list, then the cohost family's
   (cohost-order), each source once. Each list keeps its own minter (eve-mint over each list); the served stream reads
   both. K6: every program composes cohost.core (THE DEFAULT CORE), and with the family off this order THE SESSION
   compiled it from source on every compile — MEASURED before (usermanager, 2026-12-08 ~7:50 PM ET): 690 cohost.core,
   52 vacohost.core and 32 cohost.hosts.vs forms of the session's 1,873 (its load: 4 min 18 s)"
  []
  (let [e (eve-order)] (into e (remove (set e) (cohost-order)))))

;; K6: the eve family's java layer the cohost family's records reach — cohost.hosts.vs/adapter calls
;; java.lang.Double/parseDouble, java.lang.Long/parseLong, java.lang.Math/ceil·floor·sqrt, java.util.Arrays/sort and
;; vs.interop's -slurp, -spit and instance-of? (their deps, closed: + StrictMath) — with the namespaces their `ns` forms
;; require (Number, Character, Iterator, NoSuchElementException, AbstractCollection, Random). THE SESSION's dev image links
;; them before the family, in eve-closure.txt's order; the eve family's own mint keeps minting them (never the cohost
;; list's: one minter a source). MEASURED before (the K6 dev image's `:redef` link, seal, 2026-12-08 3:01 AM ET):
;; `RUN-TRIP form 1009 java.lang.Double/parseDouble` — the dev stream left the eve family out whole, so the family's
;; init named a def no linked record defines
(def ^:private cohost-java
  #{"src/vs/interop.vs" "src/java/util/NoSuchElementException.vs" "src/java/util/Iterator.vs"
    "src/java/util/AbstractCollection.vs" "src/java/util/Random.vs" "src/java/util/Arrays.vs" "src/java/lang/Character.vs"
    "src/java/lang/Number.vs" "src/java/lang/Double.vs" "src/java/lang/Long.vs" "src/java/lang/StrictMath.vs"
    "src/java/lang/Math.vs"})

(defn- linkstream*
  "records.py linkstream: the builder link's stream from the tree at root into the directory outd (printed as
   outd-label) — the corpus, and with cohost? the cohost family after it -> 0; a stale record or a source outside the
   corpus throws"
  [vsdir root outd outd-label cohost?]
  (reset! vs-dir vsdir)
  (let [outd outd
        _ (mkdirs! outd)
        entries (all-defs root)
        [by-src src-order kern prov]
        (reduce (fn [[by so kern prov] [_ d raw]]
                  (let [r (read-record raw) s (:source r)]
                    (if (contains? kernel-links (:link r))
                      [by so (assoc kern s (inc (get kern s 0))) prov]
                      [(update by s (fn [v] (conj (or v []) [d (assoc r :raw raw)]))) (if (contains? by s) so (conj so s)) kern
                       (reduce (fn [prov m] (let [c (present m "cid")] (if (and c (or (not (contains? prov c)) (= (:name r) c))) (assoc prov c [d r]) prov))) prov (:mods r))])))
                [{} [] {} {}] entries)]
    (when (seq kern)
      (println (cat* "RECORDS-LINKSTREAM: " (str (reduce + (vals kern))) " kernel-port records left to the bake ("
                     (b/join-bytes (interpose ", " (sort-strs (vec (keys kern))))) ")")))
    (let [jv (if cohost? (filterv (fn [s] (contains? cohost-java s)) (eve-order)) [])
          fam (if cohost? (into jv (cohost-order)) [])
          srcs (into corpus-order fam)
          by-src (reduce dissoc by-src (if cohost? (filterv (fn [s] (not (contains? cohost-java s))) (eve-order))
                                          (into (eve-order) (cohost-order))))
          corpus (set srcs)
          unknown (sort-strs (filterv (fn [s] (not (contains? corpus s))) (vec (keys by-src))))]
      (when (seq unknown)
        (die 1 (cat* "linkstream: records from sources outside the corpus: ["
                     (b/join-bytes (interpose ", " (map (fn [s] (cat* "'" s "'")) unknown))) "]")))
      ;; K6: the cohost family is minted as a program (eve-mint), and a lifted closure is one content-addressed record whose
      ;; source is its first minter — for 26 the cohost runs name, an eve source the builder stream leaves out (MEASURED
      ;; 2026-12-07 over the landing's all.rec: clo-413984bb1c0f2815, cohost.adapter/installed's defonce thunk, carried by
      ;; eve's data.cljc; the seal stopped at `RUN-TRIP form 106 clo-413984bb1c0f2815`). As evestream links a subset's,
      ;; every closure a cohost record names and no linked record carries is linked from its carrier, transitively, at
      ;; the head of the first cohost run, so the link reads it as program-minted. Only a closure's address is a want: a
      ;; corpus leaf may be the bare string "clo-" (jit_wasm.vs names it).
      (let [head (first (filterv (fn [s] (seq (get by-src s))) fam))
            have (set (for [[_ defs] by-src [_ r] defs m (:mods r) :when (present m "cid")] (get m "cid")))
            want (vec (for [s fam [_ r] (get by-src s) x (leaf-values r) :when (clo-cid? x)] x))
            extra (loop [want want have have extra []]
                    (if (empty? want) extra
                        (let [cid (peek want) want (pop want)]
                          (cond (contains? have cid) (recur want have extra)
                                (not (contains? prov cid)) (die 1 (cat* "linkstream: no closure record carries " cid))
                                :else
                                (let [[d r] (get prov cid)
                                      [want have extra] (reduce (fn [[want have extra] [m mod lv]]
                                                                  (if (not= (get m "cid") cid) [want have extra]
                                                                      [(into want (filterv clo-cid? lv)) (conj have cid) (conj extra [m mod lv r])]))
                                                                [want have extra] (record-modules d r))]
                                  (recur want have extra))))))]
      (when (and (seq extra) (nil? head)) (die 1 "linkstream: closures to link and no cohost run to carry them"))
      (when (seq extra)
        (println (cat* "RECORDS-LINKSTREAM-EXTRAS: " (str (count extra)) " closures the cohost runs name, linked from their carriers at the head of " head)))
      (let [[parts k ndefs unmatched]
            (reduce
             (fn [[parts k ndefs unmatched] src]
               (let [defs (get by-src src)]
                 (if (empty? defs) [parts k ndefs unmatched]
                     (let [order (or (source-forms src) (die 1 (cat* "records: cannot read " src)))
                           dig (fn [r] (when (:span r) (after-colon (:span r))))
                           before? (fn [[_ x] [_ y]]
                                     (let [ix (get order (dig x)) iy (get order (dig y))]
                                       (cond (and ix iy) (or (< ix iy) (and (= ix iy) (< (b/cmp-bytes (:name x) (:name y)) 0)))
                                             ix true
                                             iy false
                                             :else (< (b/cmp-bytes (:name x) (:name y)) 0))))
                           defs (b/sort-by-index before? defs)
                           ex (if (= src head) extra [])
                           [rec0 k clos0]
                           (reduce (fn [[rec k clos] [form [m mod lv r]]]
                                     (write-bytes! (cat* outd "/m" (str k) ".wasm") mod)
                                     [(conj rec (stream-entry form m r mod lv)) (inc k) (conj clos [(get m "cid") (get m "capc") (get m "argc")])])
                                   [[] k []] (map-indexed vector ex))
                           [rec k clos unmatched]
                           (reduce
                            (fn [[rec k clos unmatched] [form [d r]]]
                              (let [unmatched (if (contains? order (dig r)) unmatched (conj unmatched (:name r)))
                                    [rec k clos unmatched]
                                    (reduce
                                     (fn [[rec k clos unmatched] m]
                                       (let [canon (or (read-bytes (join-path d (get m "file"))) (die 1 (cat* "records: cannot read " d "/" (get m "file"))))
                                             mod (first (session-form canon (count (leaves-of r (get m "role")))))
                                             lv (leaves-of r (get m "role"))
                                             nm (mod-name m r)]
                                         (write-bytes! (cat* outd "/m" (str k) ".wasm") mod)
                                         [(conj rec (b/join-bytes
                                                     (concat [(b/uleb 1) (b/uleb form) (b/uleb (get m "kind")) (b/uleb (count nm)) nm (b/uleb (count lv))]
                                                             (mapcat (fn [g leaf] [(b/uleb (+ placeholder (* 8 g))) (b/uleb (count leaf)) leaf]) (range) lv)
                                                             [(b/uleb (count mod))])))
                                          (inc k)
                                          (if (present m "cid") (conj clos [(get m "cid") (get m "capc") (get m "argc")]) clos)
                                          unmatched]))
                                     [rec k clos unmatched] (:mods r))
                                    ;; THE TYPED ENTRY (U2 §2.2 (c)): the record's typed lines after its modules, a tag-12 entry
                                    te (typed-stream-entry (:name r) (:raw r))]
                                [(if (some? te) (conj rec te) rec) k clos unmatched]))
                            [rec0 k clos0 unmatched] (map-indexed (fn [i x] [(+ (count ex) i) x]) defs))
                           tail (b/join-bytes (concat [(b/uleb 2) (b/uleb (count clos))]
                                                      (mapcat (fn [[cid a c]] [(b/uleb (count cid)) cid (b/uleb a) (b/uleb c)]) clos)
                                                      [(b/uleb 0)]))]
                       [(conj (into parts rec) tail) k (+ ndefs (count ex) (count defs)) unmatched]))))
             [[] 0 0 []] srcs)
            allrec (b/join-bytes parts)]
        (write-bytes! (cat* outd "/all.rec") allrec)
        (println (cat* "RECORDS-LINKSTREAM: " outd-label " · runs " (str (count by-src)) " · " (str ndefs) " definitions · " (str k)
                       " modules · all.rec " (str (count allrec)) " B"))
        (when (seq unmatched)
          (doseq [n unmatched] (println (cat* "RECORDS-LINKSTREAM-STALE " n " (span matches no form of the current source)")))
          (die 1 (cat* "linkstream: " (str (count unmatched)) " stale records — re-mint their files before linking")))
        0)))))

;; K6 (2026-12-08): the cohost family is minted as a PROGRAM (eve-mint) — its bare core names, called and read as values,
;; mean THE LINK's order for a program. The `:redef` dev image serves that: its sites resolve a program's way (boot.vs
;; $lk_dres, the site's program-run flag) and a value read takes the loaded twin `lookup-value/L`, whose fn value the
;; chain's service arm applies by the program order (fn-fi over the dense region). A `:direct` pair has neither (no dense
;; region: operator, 2026-11-09), and its value arms keep the COMPILER's meaning of a bare name, which the corpus shares
;; leaf for leaf — MEASURED (the K6 builder link with the family in, seal round 1, 2026-12-07 11:22 PM ET): cohost.shim's
;; `(swap! stubs conj f)` over a set read `conj` through the pair's ground row `accconj` and trapped `unreachable`. So the
;; pair links the corpus alone (linkstream-pair) and THE SESSION's dev image the corpus and the family (linkstream).
(defn linkstream
  "records.py linkstream: THE SESSION's dev image's stream — the corpus and the cohost family — from the tree at root into
   the directory outd (printed as outd-label) -> 0; a stale record or a source outside the corpus throws"
  [vsdir root outd outd-label]
  (linkstream* vsdir root outd outd-label true))

(defn linkstream-pair
  "the builder pair's stream: the corpus alone (the cohost family is THE SESSION's, linkstream above) -> 0"
  [vsdir root outd outd-label]
  (linkstream* vsdir root outd outd-label false))

;; ── evestream: eve's vendored records as one run ───────────────────────────────────────────────────────────────

(defn- keyword-leaf?
  "is leaf x the keyword k, named with its colon: byte 2, then k. The byte is asked for by its number: a string literal has no
   escape for it that VS's reader and the JVM's read alike. MEASURED before (2026-12-28, usermanager): fact-flags compared
   with \"\\x02:macro\", nine characters on VS; of 5,506 stored definitions none said it is a macro, and usermanager.main
   edited stopped at compojure's let-routes, `Unable to resolve symbol: wrap`"
  [k x]
  (and (= (count x) (inc (count k))) (= (.charCodeAt x 0) 2) (= (subs x 1) k)))

(defn- macro-leaf? "the :macro keyword as a leaf: with its mark (keyword-leaf?) or `:macro`" [x]
  (or (= x ":macro") (keyword-leaf? ":macro" x)))

(defn- rest-arm? "a rest arm's name: `\\x01va<ns>/<name>`" [nm]
  (and (>= (count nm) 3) (= (.charCodeAt nm 0) 1) (= (subs nm 1 3) "va")))

;; ── THE RUN LIST: what the native engine starts a program from ──────────────────────────────────────────────

(defn object-lines
  "the lines aot/vs-aot.c --records needs of a definition to build its objects and no more (run-lines' path and sha256): rel its
   directory under the records root, raw its record"
  [rel raw]
  (loop [p (find-bytes raw "\nmodule " 0) out []]
    (if (< p 0)
      out
      (let [e (line-end raw (inc p) (count raw)) f (fields (subs raw (inc p) e))]
        (recur (find-bytes raw "\nmodule " e) (conj out (cat* (cat* rel "/" (nth f 2) " ") (after-colon (nth f 3)) " -\n")))))))

(defn run-lines
  "a definition's lines of a run list (aot/vs-aot.c --records), one a module in the record's order: `<path> <sha256>
   <kind> <arity> <captures> <name>`, the path of its canonical module under the records root, rel its definition's
   directory there. kind 0 a statement and 2 a value definition; 1 a function, 3 one its program redefines, 4 and 5
   those with a rest parameter; arity its row count (64 + its parameters, a closure's captures among them; | 65536 a rest
   parameter), a statement's its form (0 here: the list's composer numbers them). -> [[named-late? function? name line] …]"
  [rel r]
  (let [raw (:raw r)
        ;; its `module` lines found by their first word (the record's own first line is none): the leaf lines after them are most of
        ;; it, and no list of those is made
        shas (loop [p (find-bytes raw "\nmodule " 0) m {}]
               (if (< p 0) m
                   (let [e (line-end raw (inc p) (count raw)) f (fields (subs raw (inc p) e))]
                     (recur (find-bytes raw "\nmodule " e) (assoc m (nth f 1) (after-colon (nth f 3)))))))
        late (and (= (:order r) 1000000) (not (starts? (:name r) "clo-")))]
    (mapv (fn [m]
            (let [k (get m "kind") fn? (not (contains? #{0 2} k)) rest? (some? (present m "rest"))
                  nm (let [n (mod-name m r)] (if (= n "") (:name r) n))
                  ar (when fn? (or (present m "arity") (+ 64 (or (get m "argc") 0))))]
              [late fn? nm (cat* rel "/" (get m "file") " " (get shas (get m "role")) " " (str (if (and (= k 1) rest?) 5 k)) " "
                          (str (if fn? (if rest? (bit-or ar 65536) ar) 0)) " " (str (if (present m "cid") (or (get m "capc") 0) 0)) " " nm)]))
          (:mods r))))

(defn- fns-first
  "a form's lines with its functions' ahead of its statements': a statement may read a function of its own form as a value
   ((defmulti m f) reads m--vs-dispatch, a defrecord's shape its T--vs-mat), and a linked program holds every function
   before its first statement. A form that defines one name twice (at one arity) keeps its order. MEASURED before (2026-12-27): the
   first read of a record as a map stopped `RUN-TRIP form 30 cmp.lib/Pt--vs-mat`"
  [ls]
  (let [fs (filterv second ls)
        ns (mapv (fn [l] (str (nth (fields (nth l 3)) 3) " " (nth l 2))) (remove (fn [l] (starts? (nth l 2) "clo-")) fs))]
    (if (= (count ns) (count (set ns))) (into fs (remove second ls)) (vec ls))))

(defn- source-lines
  "a served source's lines, runs of [form lines]: the functions its session framed after the file's forms first (`order
   1000000`, a form of it names each and none is said to), then each form's (fns-first)"
  [runs]
  (let [late (filter first (mapcat second runs))
        ls (mapcat (fn [part] (fns-first (remove first (mapcat second part)))) (partition-by first runs))]
    (map (fn [l] (nth l 3)) (concat late ls))))

(defn- note-closures!
  "evestream's mk: module k (m, its leaves lv) of the record r of src is a lifted closure when it has a cid (:have; :clos,
   n its place among them, when own?: r is the record a selection takes it from)"
  [mk src r form k m lv n own?]
  (when-let [cid (present m "cid")]
    (swap! mk update-in [:have src] (fn [v] (conj (or v []) cid)))
    (when own?
      (swap! mk update :clos (fn [v] (conj (or v []) {:cid cid :form form :k k :n n :name (:name r) :want (clo-leaves lv)
                                                    :run (distinct (keep (fn [[_ _ _ l]] (when (ends? l (cat* " " cid)) l)) (run-lines (def-rel (:name r)) r)))}))))))

(defn evestream
  "records.py evestream: eve's vendored records as ONE run, a program link's run 0 (p.rec + m<k>.wasm, names, macros,
   forms in outd): the closure's sources (toolchain/eve-closure.txt) in closure order, or the subset srcs (a vector,
   in closure order) with every lifted closure it names and does not carry linked ahead from its carrier -> 0.
   mk: nil, or an atom for THE WHOLE CLOSURE's stream that selections are cut from (served.vs, THE INDEX): its forms are
   numbered from the count of its lifted closures, so what a selection links ahead has numbers below them; its modules
   are the bundle's alone (served.vs `mods`); and mk takes :base that number, :srcs a row a source, :clos a row a lifted closure"
  [vsdir root outd outd-label srcs mk]
  (reset! vs-dir vsdir)
  (let [closure (served-order)
        cset (set closure)
        subset? (boolean (seq srcs))   ; records.py: `srcs or EVE_ORDER` — an empty list is the whole closure
        srcs (if subset? srcs closure)
        sset (set srcs)]
    (when (some (fn [x] (not (contains? cset x))) srcs) (die 1 "evestream: a source outside the closure list"))
    (mkdirs! outd)
    (let [[by-src prov]
          (reduce (fn [[by prov] [_ d raw]]
                    (let [r (assoc (read-record raw) :raw raw) src (:source r) kern (contains? kernel-links (:link r))
                          prov (if (and (contains? cset src) (not kern))
                                 (reduce (fn [prov m] (let [c (present m "cid")] (if (and c (or (not (contains? prov c)) (= (:name r) c))) (assoc prov c [d r]) prov))) prov (:mods r))
                                 prov)
                          by (if (and (contains? sset src) (not kern)) (update by src (fn [v] (conj (or v []) [d r]))) by)]
                      [by prov]))
                  [{} {}] (all-defs root))
          missing (filterv (fn [x] (not (contains? by-src x))) srcs)
          _ (when (seq missing)
              (die 1 (cat* "evestream: no records for " (str (count missing)) " closure sources (first " (first missing) ") — eve-mint them")))
          base (if mk (count prov) 0)
          extra (if (not subset?)
                  []
                  (let [have (set (for [src srcs [_ r] (get by-src src) m (:mods r) :when (present m "cid")] (get m "cid")))
                        want (vec (for [src srcs [_ r] (get by-src src) x (clo-leaves (leaf-values r))] x))]
                    (loop [want want have have extra []]
                      (if (empty? want) extra
                          (let [cid (peek want) want (pop want)]
                            (cond (contains? have cid) (recur want have extra)
                                  (not (contains? prov cid)) (die 1 (cat* "evestream: no closure record carries " cid))
                                  :else
                                  (let [[d r] (get prov cid)
                                        [want have extra] (reduce (fn [[want have extra] [m mod lv]]
                                                                    (if (not= (get m "cid") cid) [want have extra]
                                                                        [(into want (clo-leaves lv)) (conj have cid) (conj extra [m mod lv r])]))
                                                                  [want have extra] (record-modules d r))]
                                    (recur want have extra))))))))
          [parts k form clos]
          (reduce (fn [[parts k form clos] [m mod lv r]]
                    (write-bytes! (cat* outd "/m" (str k) ".wasm") mod)
                    [(conj parts (stream-entry form m r mod lv)) (inc k) (inc form) (conj clos [(get m "cid") (get m "capc") (get m "argc")])])
                  [[] 0 base []] extra)
          run (atom (vec (distinct (mapcat (fn [[m _ _ r]] (let [c (get m "cid")] (keep (fn [[_ _ _ l]] (when (ends? l (cat* " " c)) l)) (run-lines (def-rel (:name r)) r)))) extra))))
          run-src (atom [])
          [parts k form clos unmatched names macros]
          (reduce
           (fn [acc src]
             (let [order (or (source-forms src) (die 1 (cat* "records: cannot read " src)))
                   dig (fn [r] (when (:span r) (after-colon (:span r))))
                   lifted? (fn [r] (and (nil? (:span r)) (starts? (:name r) "clo-")))
                   rank (fn [r] (let [i (get order (dig r))] (cond (some? i) 0 (lifted? r) -1 :else 1)))
                   before? (fn [[_ x] [_ y]]
                             (let [rx (rank x) ry (rank y)]
                               (cond (not= rx ry) (< rx ry)
                                     (and (= rx 0) (not= (get order (dig x)) (get order (dig y)))) (< (get order (dig x)) (get order (dig y)))
                                     (and (= rx 0) (not= (or (:order x) 0) (or (:order y) 0))) (< (or (:order x) 0) (or (:order y) 0))
                                     :else (< (b/cmp-bytes (:name x) (:name y)) 0))))]
               (swap! run into (source-lines @run-src))
               (reset! run-src [])
               (when mk (let [[_ k form clos _ _ _] acc] (swap! mk update :srcs (fn [v] (conj (or v []) {:src src :form form :k k :clo (count clos) :run (count @run)}))))
                          ;; the closures named, in the order `extra` above asks for them
                          (swap! mk assoc-in [:want src] (vec (for [[_ r] (get by-src src) x (clo-leaves (leaf-values r))] x))))
               (reduce
                (fn [[parts k form clos unmatched names macros] [d r]]
                  (swap! run-src conj [(get order (dig r)) (run-lines (def-rel (:name r)) r)])
                  (let [unmatched (if (or (contains? order (dig r)) (lifted? r)) unmatched (conj unmatched (:name r)))
                        [parts k clos mac]
                        (reduce (fn [[parts k clos mac] [m mod lv]]
                                  (when-not mk (write-bytes! (cat* outd "/m" (str k) ".wasm") mod))
                                  (when mk (note-closures! mk src r form k m lv (count clos) (= (:name r) (:name (second (get prov (get m "cid")))))))
                                  [(conj parts (stream-entry form m r mod lv)) (inc k)
                                   (if (present m "cid") (conj clos [(get m "cid") (get m "capc") (get m "argc")]) clos)
                                   (or mac (some macro-leaf? lv))])
                                [parts k clos false] (record-modules d r))
                        ;; THE TYPED ENTRY (U2 §2.2 (c)): the record's typed lines after its modules, as linkstream writes them
                        te (typed-stream-entry (:name r) (:raw r))
                        parts (if (some? te) (conj parts te) parts)
                        nm (:name r)
                        macros (if (and mac (not (contains-bytes? nm "/__form")))
                                 (let [v (if (rest-arm? nm) (subs nm 3) nm)
                                       v (if (and (starts? v "va") (dir? (join-path root (esc (first (split-name (subs v 2))))))) (subs v 2) v)]
                                   (when mk (swap! mk update-in [:macros src] (fn [o] (conj (or o []) v))))
                                   (if (some (fn [x] (= x v)) macros) macros (conj macros v)))
                                 macros)]
                    [parts k (inc form) clos unmatched (conj names nm) macros]))
                acc (b/sort-by-index before? (get by-src src)))))
           ;; the names begin with the extras' own records, one form each as p.rec numbers them: the bundle (eve.vsrb, THE
           ;; SESSION's install) is made from the names, and an extra left out of them was never installed — every form
           ;; of the subset naming it missed it by name (MEASURED 2026-12-06: cohost.adapter/installed's defonce thunk
           ;; clo-413984bb1c0f2815, carried by eve's data.cljc, so no adapter, no h-* capability, cohost.core/get trapping)
           [parts k form clos [] (mapv (fn [[_ _ _ r]] (:name r)) extra) []] srcs)
          rec (b/join-bytes (conj parts (closures-entry clos)))]
      (when (seq unmatched)
        (doseq [n (take 20 unmatched)] (println (cat* "RECORDS-EVESTREAM-STALE " n " (span matches no form of the current source)")))
        (die 1 (cat* "evestream: " (str (count unmatched)) " stale records — re-mint their files (toolchain/eve-mint)")))
      (write-bytes! (cat* outd "/p.rec") rec)
      ;; THE RUN LIST of the served sources: what a program started from its records takes that the ready-made core lacks
      (write-bytes! (cat* outd "/run") (b/join-bytes (mapcat (fn [l] [l "\n"]) (into @run (source-lines @run-src)))))
      (write-bytes! (cat* outd "/names") (b/join-bytes (mapcat (fn [n] [n "\n"]) names)))
      (write-bytes! (cat* outd "/macros") (b/join-bytes (mapcat (fn [n] [n "\n"]) macros)))
      (write-bytes! (cat* outd "/forms") (cat* (str form) "\n"))
      (when mk (swap! mk assoc :base base :k k :form form :clo (count clos)))
      (println (cat* "RECORDS-EVESTREAM: " outd-label " · sources " (str (count srcs)) " · " (str (- form base)) " definitions · " (str k) " modules · "
                     "closures " (str (count clos)) " · macros " (str (count macros)) " · p.rec " (str (count rec)) " B"))
      0)))

;; ── write: THE SESSION's records into the layout ────────────────────────────────────────────────────────────────

(def ^:private big 1073741824)   ; records.py's 1 << 30: a unit with no request sorts after every request

(defn va-name "\\x01va + nm (a rest arm's record name)" [nm] (cat* (b/byte-str 1) "va" nm))
(defn- va? "a name that begins \\x01va" [nm] (and (>= (count nm) 3) (= (.charCodeAt nm 0) 1) (= (subs nm 1 3) "va")))
(defn- clo? [nm] (and (some? nm) (starts? nm "clo-")))

(defn unit-cost-lines
  "U7 §3 step 6: the `cost` lines the record named nm takes from the minting session's rows (costs: a name -> its
   lines, under the name the analyzer noted the definition by). A rest arm's record takes its definition's: the arm is
   the definition's code, its span the definition's, its certificate the definition's. The arm is named `\\x01va<q>`, or
   `va<q>` where the 0x01 byte is lost (a variadic macro's record: records/vaeve.host/locking holds the macro's meta
   modules and no eve.host/locking record exists); either takes q's lines when none are noted under its own name.
   MEASURED 2026-12-15 on 4fcc07a6a26 (#16's re-minted tree): gate 22 read 91 rest arms ABSENT (76 `\\x01va`, 15 `va`)
   and none in the tree carried a certificate, while their definitions' records did (eve.core/assoc): the rows were
   noted under q and the unit took the rows of its own name only"
  [costs nm]
  (when (some? nm)
    (or (get costs nm)
        (when (va? nm) (get costs (subs nm 3)))
        (when (starts? nm "va") (get costs (subs nm 2))))))

(defn unit-facts!
  "the facts a unit takes from the minting session's rows by its name — its type line (U1 §2.6, tys), its certificate's
   `cost` lines (U7 §3 step 6, costs: unit-cost-lines) and its typed / typed-call lines (U2, xs) — onto the unit atom u
   -> u. facts: {:tys :costs :xs} as units-of reads them. EVERY UNIT TAKES THEM, wherever the write frames it: units-of's
   per-request units and units-every's definitions sent home alike"
  [u facts]
  (let [nm (:name @u)]
    (swap! u assoc :type (get (:tys facts) nm) :cost (unit-cost-lines (:costs facts) nm)
           :typed (get (get (:xs facts) nm) :lines []))
    u))

(defn home-unit
  "A DEFINITION FRAMED BY REACH GOES HOME (units-every): the unit of the definition nm in its home source src, its record
   indices ix, the request tgt, written after its form's own definitions (`order 1000000`) — and its name's facts, as
   every unit (unit-facts!). MEASURED before (2026-12-15, gate 22 on 4fcc07a6a26, #16's re-minted tree): the unit was
   built bare, after units-of had given every other unit its facts, so all 87 definitions eve's mint sent home wrote no
   `cost` line and read ABSENT — 85 named (eve.mem/-load-i32 and seven more of eve.mem's methods, 47 protocols'
   `--vs-fn`, eve.flat.chunk/col-min, ->Ctx, Ctx--vs-new …) and 2 rest arms (`\\x01va` vs.interop/construct, invoke),
   every one `order 1000000`; the same definitions re-analyzed in a session on the same image all certify (u7-probe v2,
   out/u7-probe2.txt, 0 THREW)"
  [nm ix src tgt facts]
  (unit-facts! (atom {:name nm :r0 (reduce min ix) :nr (count ix) :idxs (b/sort-ints (vec (set ix))) :s nil :e nil
                      :deps nil :source src :req tgt :seq 1000000 :inline []})
               facts))

(defn to-int "Python's int() of a decimal field (a leading `-` too)" [s]
  (if (and (> (count s) 0) (= (.charCodeAt s 0) 45)) (- (parse-int (subs s 1))) (parse-int s)))

(defn py-text
  "a Latin-1 decoded str as Python's text mode writes it (UTF-8): each byte >= 0x80 as its two UTF-8 bytes — records.py
   reads names Latin-1 and writes `deps`, `pos` and stdout as UTF-8 text"
  [s]
  (let [n (count s)]
    (if (loop [i 0] (cond (>= i n) true (>= (.charCodeAt s i) 128) false :else (recur (inc i))))
      s
      (b/join-bytes (map (fn [i] (let [c (.charCodeAt s i)]
                                   (if (< c 128) (b/byte-str c)
                                       (cat* (b/byte-str (+ 0xc0 (quot c 64))) (b/byte-str (+ 0x80 (rem c 64)))))))
                         (range n))))))

(defn split-max
  "s.split(chr(c), n): at most n splits, the rest in the last field"
  [s c n]
  (let [sep (b/byte-str c) len (count s)]
    (loop [st 0 k 0 out []]
      (let [i (if (< k n) (find-bytes s sep st) -1)]
        (if (< i 0) (conj out (subs s st len)) (recur (inc i) (inc k) (conj out (subs s st i))))))))


;; THE TYPED ENTRY (type-system unit 2, step 4; docs/type-system/U2-unboxing.md §2.2 (c)): a definition's typed instances
;; and the typed calls it makes are record lines `typed <k> <param-ids,…>'>'<result-id> <export>` and `typed-call
;; <callee ns/name> <sig>`, after the `inline` lines, inside record-digest: a changed signature is a changed record. The
;; session's `X` row carries each: `X <first record> 0 0 0 0 0 <ns/name> <line>`.
(defn typed-row-entry
  "an X row's text <ns/name> <line> -> [name line], or nil"
  [t]
  (let [i (index-of-byte t 32 0)] (if (< i 1) nil [(subs t 0 i) (subs t (inc i) (count t))])))
(defn typed-lines
  "a record's text -> its typed and typed-call lines, whole, in order (the records check and unit 7 read them)"
  [raw]
  (let [n (count raw)]
    (loop [p 0 out []]
      (if (>= p n)
        out
        (let [e (line-end raw p n)]
          (recur (inc e) (if (or (at? raw p "typed ") (at? raw p "typed-call ")) (conj out (subs raw p e)) out)))))))

(defn cost-callees
  "a definition's `cost` lines -> the callees its `cost callee <qualified> <resource> <lf>` lines name, in order (U7
   §2.6: a caller's bound is computed from these callees' bounds, so each is a dependency, as a typed-call's callee is)"
  [ls]
  (reduce (fn [out l]
            (if (starts? l "cost callee ")
              (let [i (index-of-byte l 32 12)] (conj out (if (< i 0) (subs l 12 (count l)) (subs l 12 i))))
              out))
          [] ls))

(defn typed-call-callees
  "a definition's typed / typed-call lines -> the callees its typed-call lines name, in order"
  [ls]
  (reduce (fn [out l]
            (if (starts? l "typed-call ")
              (let [i (index-of-byte l 32 11)] (conj out (if (< i 0) (subs l 11 (count l)) (subs l 11 i))))
              out))
          [] ls))

(def ^:private row-tags #{"V" "C" "N" "T" "D" "K" "Y" "E" "I" "S" "R" "J" "A" "X" "F" "Z"})

(defn type-row-entry
  "an F row's line (THE SESSION's `F <id> 0 0 0 0 0 <name> <text>`) -> [name text], or nil for any other line"
  [l]
  (let [f (split-max l 32 7)]
    (when (and (= (count f) 8) (= (first f) "F"))
      (let [x (nth f 7) i (index-of-byte x 32 0)]
        (when (> i 0) [(subs x 0 i) (subs x (inc i))])))))

(defn- parse-rows "records.py parse_rows: a session's rows, each split at its first seven spaces" [t]
  ;; a row of another letter is not split: half of a launch's are (L)
  (reduce (fn [out l] (if (and (> (count l) 1) (= (.charCodeAt l 1) 32) (contains? row-tags (subs l 0 1))) (conj out (split-max l 32 7)) out))
          [] (text-lines t)))

(defn parse-prec
  "records.py parse_prec: a session's p.rec -> [[{:form :kind :name :leaves [[address bytes] …]} …] [[cid capc argc] …]]; a record
   that names lifted closures has those leaves under :clos (closure-owners asks each record of a session for them)"
  [b]
  (let [n (count b)]
    (loop [p 0 recs [] clos []]
      (if (>= p n)
        [recs clos]
        (let [t (wasm/uleb b p) p (wasm/leb-end b p)]
          (cond
            (= t 0) (recur p recs clos)
            (= t 1)
            (let [form (wasm/uleb b p) p (wasm/leb-end b p) kind (wasm/uleb b p) p (wasm/leb-end b p) nl (wasm/uleb b p) p (wasm/leb-end b p) name (subs b p (+ p nl)) p (+ p nl) lc (wasm/uleb b p) p (wasm/leb-end b p)
                  [lv cl p] (loop [k 0 p p lv [] cl nil]
                              (if (= k lc) [lv cl p]
                                  (let [a (wasm/uleb b p) p (wasm/leb-end b p) ll (wasm/uleb b p) p (wasm/leb-end b p) t (subs b p (+ p ll))]
                                    (recur (inc k) (+ p ll) (conj lv [a t]) (if (and (> ll 4) (= 99 (.charCodeAt b p)) (starts? t "clo-")) (conj (or cl []) t) cl)))))
                  ml (wasm/uleb b p) p (wasm/leb-end b p) r {:form form :kind kind :name name :leaves lv :modlen ml}]
              (recur p (conj recs (if cl (assoc r :clos cl) r)) clos))
            (= t 2)
            (let [cnt (wasm/uleb b p) p (wasm/leb-end b p)
                  [clos p] (loop [k 0 p p clos clos]
                             (if (= k cnt) [clos p]
                                 (let [l (wasm/uleb b p) p (wasm/leb-end b p) cid (subs b p (+ p l)) p (+ p l) a (wasm/uleb b p) p (wasm/leb-end b p) c (wasm/uleb b p) p (wasm/leb-end b p)]
                                   (recur (inc k) p (conj clos [cid a c])))))]
              (recur p recs clos))
            :else (die 1 (cat* "p.rec: tag " (str t) " at " (str p)))))))))

;; an ordered map (Python's dict order): the keys in first-insertion order, a value replaced in place
(defn- om [] {:k [] :m {}})
(defn- om-put [o k v] (if (contains? (:m o) k) (assoc o :m (assoc (:m o) k v)) {:k (conj (:k o) k) :m (assoc (:m o) k v)}))
(defn- om-get ([o k] (get (:m o) k)) ([o k d] (get (:m o) k d)))
(defn- om-has? [o k] (contains? (:m o) k))
(defn- om-entries [o] (map (fn [k] [k (get (:m o) k)]) (:k o)))
(defn- om-add "append x to the vector at k (setdefault(k, []).append(x))" [o k x] (om-put o k (conj (om-get o k []) x)))

(defn- skip-meta
  "the byte after the metadata at k, where t has a `^`: a map to its closing brace (a string's braces not counted), or
   a keyword or symbol to the first space"
  [t k]
  (let [n (count t)]
    (if (and (< (inc k) n) (= (.charCodeAt t (inc k)) 123))
      (loop [i (inc k) depth 0 in-str false]
        (if (>= i n) n
            (let [c (.charCodeAt t i)]
              (cond
                in-str (if (= c 92) (recur (+ i 2) depth true) (recur (inc i) depth (not= c 34)))
                (= c 34) (recur (inc i) depth true)
                (= c 123) (recur (inc i) (inc depth) false)
                (= c 125) (if (= depth 1) (inc i) (recur (inc i) (dec depth) false))
                :else (recur (inc i) depth false)))))
      (loop [i (inc k)] (if (and (< i n) (> (.charCodeAt t i) 32)) (recur (inc i)) i)))))

(defn ns-of
  "the first `(ns` form's name, or nil. Metadata before the name is not the name: `(ns ^:no-doc a.b …)`,
   `(ns ^{:author \"x\"} a.b …)`. MEASURED before (2026-12-22 ET): the statements of usermanager's two `^:no-doc` files,
   next/jdbc/default_options.clj and sql_logging.clj, were all named `^:no-doc/__form<n>`, one file's over the other's"
  [t]
  (let [n (count t)
        ws? (fn [c] (or (= c 32) (<= 9 c 13)))
        stop? (fn [c] (or (ws? c) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125)))]
    (loop [from 0]
      (let [i (find-bytes t "(ns" from)]
        (if (< i 0) nil
            (let [j (+ i 3)]
              (if (and (< j n) (ws? (.charCodeAt t j)))
                (let [k (loop [k j]
                          (if (>= k n) k
                              (let [c (.charCodeAt t k)]
                                (cond
                                  (ws? c) (recur (inc k))
                                  (= c 94) (recur (skip-meta t k))
                                  :else k))))
                      e (loop [e k] (if (and (< e n) (not (stop? (.charCodeAt t e)))) (recur (inc e)) e))]
                  (if (> e k) (subs t k e) (recur (inc i))))
                (recur (inc i)))))))))

(defn- basename-noext "os.path.splitext(os.path.basename(p))[0]" [p]
  (let [b (subs p (inc (last-index-of-byte p 47)))
        d (last-index-of-byte b 46)]
    (if (> d 0) (subs b 0 d) b)))

(defn- basename [p] (subs p (inc (last-index-of-byte p 47))))

(defn form-texts
  "records.py's `for f in split_forms(t): p = t.find(f, p) …`: each form's text and the place str.find gives it"
  [t]
  (loop [fs (split-forms t) p 0 out []]
    (if (empty? fs) out
        (let [[s e] (first fs) f (subs t s e) q (find-bytes t f p) q (if (< q 0) -1 q)]
          (recur (rest fs) (+ q (count f)) (conj out [f q]))))))

(defn- bisect-right "the number of entries of the sorted int vector v at or below x" [v x]
  (loop [lo 0 hi (count v)]
    (if (< lo hi) (let [mid (quot (+ lo hi) 2)] (if (< x (nth v mid)) (recur lo mid) (recur (inc mid) hi))) lo)))

(defn- tuple< "Python's tuple < over vectors of ints" [a b]
  (loop [i 0] (cond (>= i (count a)) (< i (count b)) (>= i (count b)) false
                    (< (nth a i) (nth b i)) true (> (nth a i) (nth b i)) false :else (recur (inc i)))))

(defn- idxs-of "a unit's record indices (u.get('idxs') or range(r0, r0 + nr))" [u]
  (let [m @u x (:idxs m)] (if (seq x) x (vec (range (:r0 m) (+ (:r0 m) (:nr m)))))))

(defn- req-int [u] (let [r (:req @u)] (if (number? r) r big)))

(defn- units-every
  "units_of's `every` tail (`write --forms`): a definition framed by reach goes home (home-unit, with its name's facts);
   a closure is its own record"
  [result recs kinfo reqsrc rows facts]
  (let [rec (fn [i] (nth recs i))
        in-req? (fn [rid] (and (some? rid) (om-has? reqsrc rid)))
        vreqs (reduce (fn [m f] (if (and (= (first f) "V") (starts? (nth f 7) "#'"))
                                  (let [k (subs (nth f 7) 2)] (assoc m k (conj (get m k #{}) (to-int (nth f 1))))) m))
                      {} rows)
        all-units (fn [result] (for [[src us] (om-entries result) u us] [src u]))
        wh0 (reduce (fn [o [_ u]] (let [rq (req-int u)] (reduce (fn [o i] (om-put o i rq)) o (idxs-of u)))) (om) (all-units result))
        form2req (reduce (fn [m [r0 k]] (if (and (in-req? (:req k)) (not (contains? m (:form (rec r0))))) (assoc m (:form (rec r0)) (:req k)) m))
                         {} (om-entries kinfo))
        ns-src (reduce (fn [m [_ [src _]]]
                         (if (some (fn [v] (= v src)) (vals m)) m
                             (let [t (read-bytes (join-path @vs-dir src)) nsn (when t (ns-of t))]
                               (if nsn (assoc m nsn src) m))))
                       {} (om-entries reqsrc))
        names-in (reduce (fn [m [j rq]] (reduce (fn [m [_ t]] (assoc m t (conj (get m t #{}) rq))) m (:leaves (rec j)))) {} (om-entries wh0))
        first-name (reduce (fn [m [j rq]]
                             (reduce (fn [m [_ t]]
                                       (if (and (>= (index-of-byte t 47 1) 0) (not (clo? t)) (or (not (contains? m t)) (< rq (get m t)))) (assoc m t rq) m))
                                     m (:leaves (rec j))))
                           {} (om-entries wh0))
        home-req (fn [nm ix]
                   (let [bare (if (va? nm) (subs nm 3) nm)
                         sl (index-of-byte bare 47 0)
                         src (when (>= sl 0) (get ns-src (subs bare 0 sl)))]
                     (if (some? src)
                       (let [mine (b/sort-ints (vec (keep (fn [[rid [s2 _]]] (when (= s2 src) rid)) (om-entries reqsrc))))]
                         (or (some (fn [i] (let [r (get form2req (:form (rec i)))] (when (and (some? r) (= (first (om-get reqsrc r)) src)) r))) ix)
                             (some (fn [r] (when (or (contains? (get vreqs nm #{}) r) (contains? (get names-in nm #{}) r)) r)) mine)
                             (first mine)))
                       (if (contains? vreqs nm) (reduce max (vec (get vreqs nm))) (get first-name nm)))))
        ;; A DEFINITION FRAMED BY REACH GOES HOME
        moved-out (atom (om))
        mo-add! (fn [nm ix] (swap! moved-out (fn [o] (om-put o nm (into (om-get o nm []) ix)))))
        result
        (reduce
         (fn [result src]
           (om-put result src
                   (reduce
                    (fn [keep-units u]
                      (let [nm (:name @u)]
                        (if (or (:held @u) (nil? nm) (= nm "") (clo? nm) (contains-bytes? nm "/__form"))
                          (conj keep-units u)
                          (let [idxs (idxs-of u) own #{nm (va-name nm)} ureq (:req @u)
                                [stay go] (reduce (fn [[stay go] i]
                                                    (let [n2 (:name (rec i))]
                                                      (if (and (contains? #{1 3 4} (:kind (rec i))) (not (clo? n2)) (not (contains? own n2))
                                                               (>= (index-of-byte n2 47 1) 0) (not (contains? (get vreqs n2 #{}) ureq)))
                                                        [stay (om-add go n2 i)]
                                                        [(conj stay i) go])))
                                                  [[] (om)] idxs)]
                            (doseq [[n2 ix] (om-entries go)] (mo-add! n2 ix))
                            (if (and (seq (:k go)) (not (some (fn [i] (not (clo? (:name (rec i))))) stay)))
                              (do (mo-add! (first (:k go)) stay) keep-units)
                              (do (when (seq (:k go)) (swap! u assoc :idxs stay :r0 (first stay) :nr (count stay)))
                                  ;; ONLY A FN DEFINITION IS FRAMED BY REACH (records.py: `own is None or recs[own]['kind'] in (1, 3,
                                  ;; 4)`): a value def no V row names — a defprotocol's `<P>--vs-t--<m>` table, a deftype's
                                  ;; `--vs-shape` — was analyzed where its form's request emitted it and stays there. MEASURED
                                  ;; before (the landing lane, 2026-11-28, CP33c's eve-mint dump): the port moved
                                  ;; eve.obj.impl/IEveObj--vs-t--obj-parts (kind 2) to impl.cljc form 10, ahead of its
                                  ;; protocol's atom def, and every vs.thread program tripped at load (`RUN-TRIP form 6353 …
                                  ;; #object[fn]`); records.py over the same dump kept it at its defprotocol
                                  (if (and (number? ureq) (not (contains? (get vreqs nm #{}) ureq))
                                           (let [own (some (fn [i] (when (= (:name (rec i)) nm) i)) (idxs-of u))]
                                             (or (nil? own) (contains? #{1 3 4} (:kind (rec own))))))
                                    (let [tgt (home-req nm (idxs-of u))]
                                      (if (and (some? tgt) (in-req? tgt) (not= tgt ureq))
                                        (do (mo-add! nm (idxs-of u)) keep-units)
                                        (conj keep-units u)))
                                    (conj keep-units u))))))))
                    [] (om-get result src))))
         result (:k result))
        result
        (reduce
         (fn [result nm]
           (let [ix (om-get @moved-out nm)
                 tgt (home-req nm ix)
                 tgt (if (or (nil? tgt) (not (in-req? tgt))) (reduce min (map (fn [i] (om-get wh0 i big)) ix)) tgt)]
             (if (not (in-req? tgt))
               result
               (let [src (first (om-get reqsrc tgt))
                     ex (some (fn [u] (when (= (:name @u) nm) u)) (om-get result src []))]
                 (if (some? ex)
                   (let [s (b/sort-ints (vec (set (into (idxs-of ex) ix))))] (swap! ex assoc :idxs s :r0 (first s) :nr (count s)) result)
                   (om-put result src (conj (om-get result src []) (home-unit nm ix src tgt facts))))))))
         result (sort-strs (:k @moved-out)))
        ;; A CLOSURE IS ITS OWN RECORD
        where (reduce (fn [o [src u]] (let [rq (req-int u)] (reduce (fn [o i] (om-put o i [rq src])) o (idxs-of u)))) (om) (all-units result))
        [by-def by-clo]
        (reduce (fn [[by-def by-clo] [j [rq src]]]
                  (let [jn (:name (rec j))]
                    (reduce (fn [[by-def by-clo] [_ t]]
                              (cond (not (starts? t "clo-")) [by-def by-clo]
                                    (= t jn) [by-def by-clo]
                                    (clo? jn) [by-def (assoc by-clo t (conj (get by-clo t #{}) jn))]
                                    (or (not (contains? by-def t)) (< rq (first (get by-def t)))) [(assoc by-def t [rq src]) by-clo]
                                    :else [by-def by-clo]))
                            [by-def by-clo] (:leaves (rec j)))))
                [{} {}] (om-entries where))
        named (atom {})
        namer (fn namer [t depth]
                (cond (contains? @named t) (get @named t)
                      (contains? by-def t) (do (swap! named assoc t (get by-def t)) (get by-def t))
                      (> depth 12) nil
                      :else (let [best (reduce (fn [best c] (let [h (namer c (inc depth))]
                                                              (if (and (some? h) (or (nil? best) (< (first h) (first best)))) h best)))
                                               nil (sort-strs (vec (get by-clo t #{}))))]
                              (when (some? best) (swap! named assoc t best))
                              best)))
        pool (reduce (fn [pool [src u]]
                       (if (:held @u) pool
                           (let [idxs (idxs-of u) clo (filterv (fn [i] (clo? (:name (rec i)))) idxs)]
                             (if (empty? clo) pool
                                 (let [pool (reduce (fn [pool i]
                                                      (let [nm (:name (rec i)) rq (req-int u)
                                                            hm (or (namer nm 0) [rq src])
                                                            key [(first hm) i]]
                                                        (if (or (not (contains? pool nm)) (tuple< key (first (get pool nm))))
                                                          (assoc pool nm [key (second hm) i (if (not= (first hm) big) (first hm) (:req @u))])
                                                          pool)))
                                                    pool clo)
                                       rest (filterv (fn [i] (not (clo? (:name (rec i))))) idxs)]
                                   (if (seq rest) (swap! u assoc :idxs rest :r0 (first rest) :nr (count rest)) (swap! u assoc :drop true))
                                   pool)))))
                     {} (all-units result))
        result (reduce (fn [o src] (om-put o src (filterv (fn [u] (not (:drop @u))) (om-get o src)))) result (:k result))]
    (reduce (fn [result nm]
              (let [[_ src i rid] (get pool nm)]
                (om-put result src (conj (om-get result src [])
                                         (atom {:name nm :r0 i :nr 1 :idxs [i] :s nil :e nil :deps nil :source src :req rid :seq 0 :inline []})))))
            result (sort-strs (vec (keys pool))))))

(defn va-late-definer
  "the request a rest arm `\\x01va<ns>/<name>` (nm) is a LATE body of, by the V row its var printed as `#'va<ns>/<name>`
   (vdef: a V row's text past `#'` -> its request), or nil: only a request other than rid, the one whose records hold
   the arm. In its own request the arm is no late body: it stays in its form's group, with the metadata records its def
   wrote before it (a defmacro's `:macro`), as main's walk keeps it. MEASURED before (2026-12-21, pair
   d3831ba2b7643aee): eve.host's `(defcore)` writes ~55 defmacros in one form; their V rows print `#'vaeve.host/double`
   …, so each rest arm was cut from its form here and written as a record of its fn alone, and the forms' metadata
   records fell to `eve.host/__form2`, where each overwrote the last (vswap!'s stood). A program on eve's served stream
   then read `eve.host/double`'s var without `:macro`, compiled `(double x)` as a call, and stopped `RUN-TRIP form …
   eve.host/double` (host smoke's fetch_on_miss on wasmtime and Node, through eve.net.codec)"
  [vdef nm rid]
  (let [d (get vdef (subs nm 1))]
    (when (and (some? d) (not= d rid)) d)))

(defn other-file-definer
  "the request a fn record nm is a LATE body of, when request rid only called for it: rid's source defines nothing in nm's
   namespace, and the first request to name nm (firstleaf) is of a source that does. nssrc: a namespace -> the sources
   whose V rows define in it; src-of: a request -> its source. nil: no such request, and nm stays in rid.
   A body carries the number of its form in the file that defined it, and a protocol's method fn has no V row to say
   which file that is (its form prints the protocol). Left in rid, it joined rid's form of the same number. MEASURED
   before (2026-12-22 ET, usermanager, pair f5e58ef8e00f64db): next.jdbc.protocols/unwrap, form 8 of protocols.clj, was
   written as a record of default_options.clj with the modules of that file's form 8, `(extend-protocol p/Preparable …)`,
   so installing unwrap extended a protocol not made yet: `RUN-TRIP form 10294 throw … swap: not an atom`. 13 of the
   tree's 3,751 definitions were filed under the wrong source, 9 with another form's modules"
  [nssrc firstleaf src-of nm rid]
  (let [n (if (va? nm) (subs nm 3) nm)
        i (index-of-byte n 47 1)
        home (when (> i 0) (get nssrc (subs n 0 i)))
        f (get firstleaf nm)]
    (when (and (some? home) (some? f) (not (contains? home (src-of rid))) (contains? home (src-of f))) f)))

(defn follows-late?
  "does record r, of the same form number as the definition cur written just before it, go with cur? In its own request
   (late? false) yes. cur a body of another request: only a closure, or a record that names cur first — its var's
   metadata, `(declare x)`'s `:declared` — since the next form of this request may have cur's number.
   MEASURED before (2026-12-23, eve's mint by pair cfceda763b7e7369; closures alone, c3c84c56a2d): 72 of the 182
   records that held a declare's `:declared` lost it to records of their own, and 11 of eve's records diverged"
  [cur late? r]
  (or (not late?) (clo? (:name r)) (= cur (second (first (:leaves r))))))

(defn cap-name?
  "nm names what the compiler keeps a function's value under ahead of a loop it fused: `<ns>/<x>__zhcap`, and
   `<ns>/zhcap_c_<x>` where the form has x with its namespace (analyzer.vs zh-cap-sym-name), as every name of the default
   core is read. The first form of a file that needs one makes it, whichever that is. MEASURED before (2026-12-30,
   test/hosts/run-edit): the second kind was known nowhere here, so a function's `deps` lines stood in its helper's record"
  [nm]
  (or (ends? nm "__zhcap") (>= (find-bytes nm "/zhcap_c_" 0) 0)))

(defn helper-name? "nm names something the compiler put ahead of a form's definition (`<x>__zh…`, cap-name?), not the definition" [nm]
  (or (>= (find-bytes nm "__zh" 0) 0) (cap-name? nm)))

(defn lifted-cap?
  "nm is a helper a top-level statement lifted out (cap-name?), not a definition of its own: the session sent no
   certificate for it (costs: name -> its `cost ` lines), so it names no record, and the statement is `__form<n>`.
   MEASURED before (2026-12-23, pair 149fe813939a249f): java.io.PipedInputStream's `(i/register-class! …)` was recorded
   as `reduce__zhcap`, a definition to gate 22, which found no `cost v1` line: absent 1 of 17,334"
  [nm costs]
  (and (some? nm) (cap-name? nm) (not (contains? costs nm))))

(defn- unit-head
  "the name a K row's unit goes by in a `--load` write: the definition its span [s e) of text t is of. The session names the
   row by the form's first root, which is a helper stage 3 hoisted ahead of the definition when there is one (`<x>__zh…`):
   entry-name's rule. MEASURED before (2026-12-27, `(defn fr …)` calling a private function through an inlined `resp`): the
   record of the hoisted fd__zhcap had fr's `inline` and `deps` lines and its docstring, fr's own had none, so after an edit
   of resp fr was held as unchanged and answered with the old resp inlined in it"
  [t {:keys [name s e]}]
  (let [h (when (and (some? t) (< s e) (helper-name? name)) (ses/def-head (subs t s e)))]
    (if (and h (> (count h) 0) (< (index-of-byte h 47 0) 0)) (cat* (first (split-name name)) "/" h) name)))

(defn closure-owners
  "how the record a lifted closure's record is of is found, over a session's recs ({:form :name :clos}, in order; win: a
   record's request, in-req?: is a request one of this write's): (f i) -> the index of a record that names record i's
   closure, or nil. load?: the first in its request and of its form's number, else the last before it in a request of this
   write and of its form's number, else the first in its own, else the first of the session. MEASURED before (2026-12-27,
   usermanager): the text of one closure of instaparse.abnf/abnf-transformer and of the one in instaparse.core/parser that
   pops its bindings is also an installed record's (cohost.core's), so both closures had no request and stood alone as units
   with no name and no form: RECORDS-UNPLACED. The closures a session still holds after its last file it writes in a request
   of their own (`emit`), which is no file's; one can name another there. MEASURED before (2026-12-30): `(println (binding
   [*x* 2] *x*))`, whose closure that pops the bindings is cohost.core's too, got no record of it and the program stopped,
   `RUN-TRIP form 5 clo-349b958877a0a9fb`"
  [recs win in-req? load?]
  (let [mine? (fn [w] (and (some? w) (in-req? w)))
        at (reduce (fn [m [i r]]
                     (let [w (when load? (win i)) f (:form r)
                           add (fn [m k] (if (contains? m k) m (assoc m k i)))]
                       (reduce (fn [m t]
                                 (if (not= t (:name r))
                                   (let [m (add m t) m (if load? (add m [w f t]) m)] (if (mine? w) (assoc m [f t] (conj (get m [f t] []) i)) m))
                                   m))
                               m (:clos r))))
                   {} (keep-indexed (fn [i r] (when (:clos r) [i r])) recs))]
    (fn [i] (let [r (nth recs i) t (:name r) f (:form r) w (when load? (win i)) here (get at [w f t])]
              (or (when (mine? w) here) (last (take-while (fn [j] (< j i)) (get at [f t]))) here (get at t))))))

(defn- units-of
  "records.py units_of: the definitions a session's dump holds, by its rows -> [units recs clos], units an ordered map
   source -> [unit atom …]. insts: the requests, past the first mapped one, that installed records too (`write --inst=`):
   what they brought is no unit of a file, as what the first install brought is none.
   load? (`write --load`): a definition its request framed no K row for (a declare, a def inside a `do`) joins a unit of its
   name in the same form only, a body emitted in a later request too (it carries the number of the form that defined it): each
   form of a file has its own records. MEASURED before (2026-12-27, usermanager): `(declare
   combinators->str)` stood in the record of the (defn combinators->str …) after it, so 13 forms of 11 files had none; and the
   28 functions camel-snake-kebab.core's `(defconversion …)`s define were records of the `(declare …)` before them: a
   defconversion edited, no caller of what it defines was known to be"
  [sdir rows reqsrc every insts load? theirs prec]
  (let [[recs clos] (or prec (parse-prec (or (read-bytes (join-path sdir "p.rec")) (die 1 (cat* "records: no " sdir "/p.rec")))))
        rec (fn [i] (nth recs i))
        named-kind? (fn [r] (contains? #{1 2 3 4} (:kind r)))
        in-req? (fn [rid] (om-has? reqsrc rid))
        texts (atom {})
        text-of (fn [rid] (if (contains? @texts rid) (get @texts rid)
                              (let [t (read-bytes (join-path sdir (second (om-get reqsrc rid))))] (swap! texts assoc rid t) t)))
        p1 (reduce (fn [st f]
                     (let [tag (first f)]
                       (cond
                         (= tag "Y") (let [r0 (to-int (nth f 1))] (assoc st :ys (assoc (:ys st) r0 (conj (get (:ys st) r0 []) [(nth f 7) (to-int (nth f 2))]))))
                         (= tag "J") (let [r0 (to-int (nth f 1))] (assoc st :js (assoc (:js st) r0 (conj (get (:js st) r0 []) (nth f 7)))))
                         ;; THE TYPED ENTRY (type-system unit 2): a named def's typed / typed-call lines; a later form of the
                         ;; same name replaces them
                         (= tag "X") (let [r0 (to-int (nth f 1)) e (typed-row-entry (nth f 7))]
                                       (if (nil? e)
                                         st
                                         (let [nm (nth e 0) o (get (:xs st) nm)]
                                           (assoc st :xs (assoc (:xs st) nm (if (and (some? o) (= (:r0 o) r0))
                                                                              (assoc o :lines (conj (:lines o) (nth e 1)))
                                                                              {:r0 r0 :lines [(nth e 1)]}))))))
                         (= tag "K") (let [r0 (to-int (nth f 1)) nr (to-int (nth f 2)) s (to-int (nth f 3)) e (to-int (nth f 4))]
                                       (assoc st :kinfo (om-put (:kinfo st) r0 {:name (nth f 7) :r0 r0 :nr nr :s s :e e :deps (get (:ys st) r0 [])})
                                              :ys (dissoc (:ys st) r0)))
                         (= tag "D") (let [e (to-int (nth f 6))] (assoc st :req-end (assoc (:req-end st) (to-int (nth f 1)) e) :end e))
                         ;; an install has no D row: its I row counts the records it brought, after those before it. MEASURED
                         ;; before (2026-12-27): a file installed between two loaded ones counted as the later one's, its two
                         ;; functions were refused (`its home … is not mapped in this write`) and the program was linked whole
                         (and load? (= tag "I")) (let [e (+ (:end st) (to-int (nth f 2)))] (assoc st :req-end (assoc (:req-end st) (to-int (nth f 1)) e) :end e))
                         (= tag "C") (let [rid (to-int (nth f 1))] (assoc st :cby (assoc (:cby st) rid (conj (get (:cby st) rid []) [(to-int (nth f 4)) (to-int (nth f 3)) (nth f 7)]))))
                         ;; TYPES AS FACTS (U1 §2.6): F <id> 0 0 0 0 0 <name> <text> — the name is field 7 up to its first space
                         (and (= tag "F") (= (count f) 8))
                         ;; and a certificate line (U7 §2.6, §3 step 6): a `cost ` text; a `cost v1 ` head starts the name's lines
                         ;; afresh, so a later form of the name replaces them
                         (let [x (nth f 7) i (index-of-byte x 32 0)]
                           (if (> i 0)
                             (let [nm (subs x 0 i) t (subs x (inc i))]
                               (if (starts? t "cost ")
                                 (assoc st :costs (assoc (:costs st) nm (conj (if (starts? t "cost v1 ") [] (get (:costs st) nm [])) t)))
                                 (assoc st :tys (assoc (:tys st) nm t))))
                             st))
                         :else st)))
                   {:ys {} :js {} :xs {} :kinfo (om) :req-end {} :end 0 :cby {} :tys {} :costs {}} rows)
        js (:js p1) cby (:cby p1) facts {:tys (:tys p1) :costs (:costs p1) :xs (:xs p1)}   ;; each unit's by its name (unit-facts!)
        ;; starts: [[rid lo hi] …] in rid order
        starts (loop [ks (b/sort-ints (vec (keys (:req-end p1)))) prev 0 out []]
                 (if (empty? ks) out
                     (let [rid (first ks) hi (get (:req-end p1) rid)] (recur (rest ks) hi (conj out [rid prev hi])))))
        start-of (into {} (map (fn [[rid lo hi]] [rid [lo hi]]) starts))
        kinfo (reduce (fn [o [r0 k]]
                        (let [req (some (fn [[rid lo hi]] (when (and (<= lo r0) (< r0 hi)) rid)) starts)]
                          (om-put o r0 (assoc k :req req :name (if (and load? (in-req? req)) (unit-head (text-of req) k) (:name k))))))
                      (om) (om-entries (:kinfo p1)))
        vdef (reduce (fn [m f] (if (and (= (first f) "V") (starts? (nth f 7) "#'")) (assoc m (subs (nth f 7) 2) (to-int (nth f 1))) m)) {} rows)
        vdef (if load? (reduce (fn [m [_ k]] (if (or (nil? (:req k)) (contains? m (:name k))) m (assoc m (:name k) (:req k)))) vdef (om-entries kinfo)) vdef)
        ;; a definition taken as it stands is its file's too. MEASURED before (2026-12-31, a `(declare …)` of nine, four of them
        ;; taken so): the declare's records of those four were one unit under the first one's name, not four, so the write was
        ;; refused as one that loses records and the program was compiled whole
        vdef (if load? (reduce (fn [m [rid cs]] (reduce (fn [m [_ _ nm]] (if (contains? m nm) m (assoc m nm rid))) m cs)) vdef cby) vdef)
        src-of (fn [rid] (first (om-get reqsrc rid)))
        nssrc (reduce (fn [m [nm rid]]
                        (let [i (index-of-byte nm 47 1)]
                          (if (and (> i 0) (in-req? rid)) (let [k (subs nm 0 i)] (assoc m k (conj (get m k #{}) (src-of rid)))) m)))
                      {} vdef)
        firstleaf (reduce (fn [m [rid lo hi]]
                            (if (not (in-req? rid)) m
                                (reduce (fn [m i]
                                          (reduce (fn [m [_ t]]
                                                    (if (and (or (>= (index-of-byte t 47 1) 0) (starts? t "clo-")) (not (contains? m t))) (assoc m t rid) m))
                                                  m (:leaves (rec i))))
                                        m (range lo hi))))
                          {} starts)
        ;; a definition of a file that stands (theirs), its source loaded between two files of this write for what a compile
        ;; asks of it (vs.main.plan/needs): what the session made of it then is no late body of the first form that names it.
        ;; MEASURED before (2026-12-28, usermanager in three sessions): selmer.parser/render-file and three more, loaded for
        ;; usermanager.controllers.user, `its home ... is not mapped in this write`; no program started from those records
        firstleaf (reduce dissoc firstleaf theirs)
        ;; THE INSTALLED BUNDLE STANDS: in a whole-file write (THE SESSION's harvest) a record the session held before
        ;; its first mapped request ran is the bundle's `inst` — no request of this write framed it, so it is no late
        ;; body and its closures are no orphans, whoever names it. MEASURED 2026-12-07 (079c6429145, a harvest of
        ;; analyzer.vs + core.vs over pair 919a8118a56dc79c): firstleaf gave an installed definition a definer the moment
        ;; a recompiled form named it as a leaf, so 34 installed vs.core definitions were written again as late bodies
        ;; (`order 1000000`; four lost their `deps` and stamps), and prog-h-fold-slices' five closures — prog-h-fold-site
        ;; holds the same cids, and the recompiled prog-h-c9-vsum names it — went out as five spanless `_/clo-…`
        ;; records of core.vs, which linkstream refused (`5 stale records`). `--forms` (eve's mint) is not changed
        first-mapped (if every 0
                         (or (reduce (fn [m [rid lo hi]] (if (and (in-req? rid) (or (nil? m) (< lo m))) lo m)) nil starts) 0))
        kcov (atom (into (reduce (fn [s [r0 k]] (into s (range r0 (+ r0 (:nr k))))) #{} (om-entries kinfo))
                         (concat (range first-mapped)
                                 (mapcat (fn [[rid lo hi]] (when (contains? insts rid) (range lo hi))) starts))))
        walked (atom #{}) late (atom {}) orphan (atom []) cur-dr (atom nil) cur-form (atom nil) cur-late (atom false)
        late-add! (fn [dr x] (swap! late (fn [m] (assoc m dr (conj (get m dr []) (atom x))))))]
    ;; the walk: the records no K row covers go by their names
    (doseq [[rid lo hi] starts]
      (loop [i lo cur nil]
        (when (< i hi)
          (if (contains? @kcov i)
            (recur (inc i) nil)
            (let [r (rec i) nm (:name r)]
              (cond
                (and (named-kind? r) (not (clo? nm)))
                (let [dr (get vdef nm)
                      dr (if (and (nil? dr) (va? nm)) (get vdef (subs nm 3)) dr)
                      dr (if (and (nil? dr) (va? nm)) (va-late-definer vdef nm rid) dr)
                      dr (if (and (nil? dr) (not (in-req? rid))) (get firstleaf nm) dr)
                      dr (if (and (nil? dr) (in-req? rid)) (other-file-definer nssrc firstleaf src-of nm rid) dr)
                      cur (when (and (some? dr) (in-req? dr)) nm)]
                  (when cur
                    (late-add! dr [cur [i] nil (when load? (:form r))]) (swap! kcov conj i) (swap! walked conj i) (reset! cur-dr dr) (reset! cur-form (:form r))
                    (reset! cur-late (and (in-req? rid) (not= dr rid))))
                  (recur (inc i) cur))
                (and (some? cur) (= (:form r) @cur-form) (follows-late? cur @cur-late r))
                (do (swap! (peek (get @late @cur-dr)) (fn [x] (assoc x 1 (conj (nth x 1) i))))
                    (swap! kcov conj i) (swap! walked conj i) (recur (inc i) cur))
                :else
                (do (when (and (clo? nm) (not (contains? @kcov i))) (swap! orphan conj i))
                    (recur (inc i) nil))))))))
    (let [wlo (b/sort-by-index (fn [x y] (tuple< x y)) (mapv (fn [[rid lo _]] [lo rid]) starts))
          wlo-lo (mapv first wlo)
          win (fn [i] (let [j (dec (bisect-right wlo-lo i))] (when (>= j 0) (second (nth wlo j)))))
          owner-of (closure-owners recs win in-req? load?)
          py-or (fn [& xs] (some (fn [x] (when (and (some? x) (not= x 0)) x)) xs))
          home (fn home [i depth]
                 (let [r (rec i) nm (:name r)
                       dr (when (and (named-kind? r) (not (clo? nm)) (> (count nm) 0))
                            (py-or (get vdef nm) (when (va? nm) (get vdef (subs nm 3))) (when (va? nm) (get vdef (subs nm 1))) (get firstleaf nm)))]
                   (cond (and (some? dr) (in-req? dr)) dr
                         (and (clo? nm) (< depth 12) (some? (owner-of i))) (home (owner-of i) (inc depth))
                         :else (let [w (win i)] (when (and (some? w) (in-req? w)) w)))))]
      (doseq [i @orphan]
        (let [h (home i 0)]
          (when (some? h) (late-add! h [(:name (rec i)) [i] nil]) (swap! kcov conj i) (swap! walked conj i))))
      (let [moved (reduce (fn [moved [r0 k]]
                            (let [dr (get vdef (:name k))]
                              (if (and (some? (:req k)) (in-req? (:req k)) (some? dr) (in-req? dr) (not= dr (:req k)))
                                (do (late-add! dr [(:name k) (vec (range r0 (+ r0 (:nr k)))) (:deps k)]) (conj moved r0))
                                moved)))
                          #{} (om-entries kinfo))
            sorted-req (b/sort-by-index (fn [x y] (< (first x) (first y))) (vec (om-entries reqsrc)))
            latest (reduce (fn [o [rid [src _]]] (om-put o src rid)) (om) sorted-req)
            targets (if every (mapv (fn [[rid [src _]]] [rid src]) sorted-req) (mapv (fn [[src rid]] [rid src]) (om-entries latest)))
            walked @walked
            result
            (reduce
             (fn [result [rid src]]
               (let [[lo hi] (get start-of rid)
                     [units covered]
                     (reduce (fn [[units covered] [r0 k]]
                               (if (and (<= lo r0) (< r0 hi))
                                 [(if (contains? moved r0) units (conj units (atom (assoc k :source src)))) (into covered (range r0 (+ r0 (:nr k))))]
                                 [units covered]))
                             [[] #{}] (om-entries kinfo))
                     [units covered]
                     (reduce (fn [[units covered] [r0 nr nm]]
                               (let [covered (into covered (range r0 (+ r0 nr)))]
                                 (if (not (om-has? kinfo r0))
                                   [(conj units (atom {:name nm :r0 r0 :nr nr :s nil :e nil :deps nil :source src :req rid :held true})) covered]
                                   [(conj units (atom (assoc (om-get kinfo r0) :source src))) covered])))
                             [units covered] (get cby rid []))
                     groups (reduce (fn [g i] (if (or (contains? covered i) (contains? walked i)) g (assoc g (:form (rec i)) (conj (get g (:form (rec i)) []) i))))
                                    {} (range lo hi))
                     units (reduce (fn [units form]
                                     (let [idxs (get groups form)
                                           named (filterv (fn [i] (let [nm (:name (rec i))] (and (named-kind? (rec i)) (not (clo? nm)) (not (lifted-cap? nm (:costs facts)))))) idxs)]
                                       (conj units (atom {:name (when (seq named) (:name (rec (first named)))) :r0 (first idxs) :nr (count idxs) :idxs idxs
                                                          :s nil :e nil :deps nil :source src :req rid}))))
                                   units (b/sort-ints (vec (keys groups))))
                     units (reduce (fn [units la]
                                     (let [[nm idx dps form] @la
                                           u (some (fn [u] (when (and (= (:name @u) nm) (or (nil? form) (empty? (idxs-of u)) (= form (:form (rec (first (idxs-of u))))))) u)) units)]
                                       (if (nil? u)
                                         (if (seq idx)
                                           (conj units (atom {:name nm :r0 (first idx) :nr (count idx) :idxs idx :s nil :e nil :deps dps :source src :req rid}))
                                           units)
                                         (do (swap! u assoc :idxs (into (idxs-of u) idx))
                                             (when (seq dps) (swap! u assoc :deps (into (or (:deps @u) []) dps)))
                                             units))))
                                   units (get @late rid []))
                     ;; THE ORDER IN ITS FORM
                     grp (reduce (fn [o u]
                                   (swap! u assoc :inline (get js (:r0 @u) []))
                                   (unit-facts! u facts)
                                   (let [first-i (first (idxs-of u))
                                         key (if (and (<= lo first-i) (< first-i hi)) [:own (:form (rec first-i))] [:late])]
                                     (om-add o key [first-i u])))
                                 (om) units)]
                 (doseq [[key us] (om-entries grp)]
                   (let [us (if (= (first key) :own)
                              (b/sort-by-index (fn [x y] (< (first x) (first y))) us)
                              (b/sort-by-index (fn [x y] (< (b/cmp-bytes (or (:name @(second x)) "") (or (:name @(second y)) "")) 0)) us))]
                     (doseq [[rank [_ u]] (map-indexed vector us)]
                       (swap! u assoc :seq (if (= (first key) :own) rank 1000000)))))
                 (om-put result src (into (om-get result src []) units))))
             (om) targets)]
        [(if every (units-every result recs kinfo reqsrc rows facts) result) recs clos]))))

;; ── the canonical form, the record text, the marks (records.py canonical / record_text / pos_map / rel_pos) ─────

(defn- sec-bytes [id pay] (cat* (b/byte-str id) (b/uleb (count pay)) pay))

(defn- body-parts
  "the code section [a e)'s bodies as [[locals-prefix-start instructions-start body-end] …]"
  [s a e]
  (each-body s a e (fn [acc bs is be] (conj acc [bs is be])) []))

(defn- import-list
  "the import section [a e)'s entries as [[module field kind entry-bytes] …]"
  [s a]
  (let [cnt (wasm/uleb s a)]
    (loop [k 0 p (wasm/leb-end s a) out []]
      (if (= k cnt) out
          (let [ml (wasm/uleb s p) p1 (+ (wasm/leb-end s p) ml) mod (subs s (wasm/leb-end s p) p1)
                fl (wasm/uleb s p1) p2 (+ (wasm/leb-end s p1) fl) fld (subs s (wasm/leb-end s p1) p2)
                [q _] (import-entry-end s p)]
            (recur (inc k) q (conj out [mod fld (.charCodeAt s p2) (subs s p q)])))))))

(defn- calls-to?
  "records.py calls_to: does any body `call` / `return_call` a function import named in names (\"<module>.<field>\")"
  [s names]
  (if (= (count s) 0)
    false
    (let [secs (sections s)
          imps (reduce (fn [imps [id a _]] (if (= id 2) (mapv (fn [[m f _ _]] (cat* m "." f)) (filterv (fn [x] (= (nth x 2) 0)) (import-list s a))) imps)) [] secs)
          want (set (keep (fn [[i f]] (when (contains? names f) i)) (map-indexed vector imps)))]
      (if (empty? want)
        false
        (boolean (some (fn [[id a e]]
                         (when (= id 10)
                           (some (fn [[_ is be]]
                                   (loop [p is]
                                     (if (>= p be) nil
                                         (let [op (.charCodeAt s p) q (step s p)]
                                           (if (and (or (= op 0x10) (= op 0x12)) (contains? want (wasm/uleb s (inc p)))) true (recur q))))))
                                 (body-parts s a e))))
                       secs))))))

(defn- canonical
  "records.py canonical: a session's module (leaves as i32.const <address>) and its leaves [[address bytes] …] ->
   [canonical bytes, the leaf order [address …], the vs.pos payload or nil, the module's memory offsets (mem-offsets:
   a leaf rewrite moves no memarg, so the one walk serves both), what it calls, does it call `h`'s c0, c1 or c2]"
  [s leaves]
  (let [addr-idx (reduce (fn [m [k [a _]]] (if (contains? m a) (die 1 (cat* "records: a leaf address twice in one record: " (str a))) (assoc m a k)))
                         {} (map-indexed vector leaves))
        names (mapv second leaves)
        _ (when (not= (count (set names)) (count names)) (die 1 "records: two leaves of one record share name bytes — their imports cannot be told apart"))
        walked (atom [[] #{} #{} #{} 0]) pos (atom nil) hc (atom nil)
        out (reduce
             (fn [out [id a e]]
               (cond
                 (and (or (= id 6) (= id 11))) (die 1 (cat* "records: a record module with a global or data section (section " (str id) ")"))
                 (and (= id 0) (let [nl (wasm/uleb s a) q (wasm/leb-end s a)] (= (subs s q (+ q nl)) "vs.pos")))
                 (let [nl (wasm/uleb s a) q (wasm/leb-end s a)] (reset! pos (subs s (+ q nl) e)) out)
                 (= id 10)
                 ;; cut only at a leaf site: the bytes between are one run (MEASURED 2026-11-24: a piece an
                 ;; instruction was 35.6 s of a 1,362-unit write)
                 (let [w (each-body s a e
                                    (fn [[bodies seen offs calls i64] bs is be]
                                      (loop [p is cut bs parts [] seen seen offs offs calls calls i64 i64]
                                        (if (>= p be)
                                          (let [nb (if (= cut bs) (subs s cut be) (joined (conj parts (subs s cut be))))]
                                            [(conj bodies (b/uleb (count nb)) nb) seen offs calls i64])
                                          (let [op (.charCodeAt s p) k (aget op-class op) q (if (= k 0) (inc p) (if (= k 1) (wasm/leb-end s (inc p)) (step s p)))]
                                            (cond
                                              (= k 0) (recur q cut parts seen offs calls i64)
                                              (= op 0x41)
                                              (let [v (wasm/sleb s (inc p)) k (get addr-idx v)]
                                                (if (some? k)
                                                  (recur q q (conj parts (subs s cut p) "#" (b/uleb k)) (if (contains? seen v) seen (conj seen v)) offs calls i64)
                                                  (recur q cut parts seen offs calls i64)))
                                              (= op 0x42) (recur q cut parts seen offs calls (if (contains? addr-idx (wasm/sleb s (inc p))) (inc i64) i64))
                                              (or (= op 0x10) (= op 0x12))
                                              (let [x (wasm/uleb s (inc p))] (recur q cut parts seen offs (if (contains? calls x) calls (conj calls x)) i64))
                                              (= k 1) (recur q cut parts seen offs calls i64)
                                              (and (>= op 0x28) (<= op 0x3e))
                                              (let [o (wasm/uleb s (wasm/leb-end s (inc p)))] (recur q cut parts seen (if (contains? offs o) offs (conj offs o)) calls i64))
                                              (= op 0xfe)
                                              (let [x (wasm/uleb s (inc p)) r (wasm/leb-end s (inc p)) o (if (= x 3) nil (wasm/uleb s (wasm/leb-end s r)))]
                                                (recur q cut parts seen (if (or (nil? o) (contains? offs o)) offs (conj offs o)) calls i64))
                                              :else (recur q cut parts seen offs calls i64))))))
                                    @walked)
                       bodies (nth w 0)]
                   (reset! walked (assoc w 0 []))
                   (conj out [id (cat* (b/uleb (quot (count bodies) 2)) (joined bodies))]))
                 :else (conj out [id (subs s a e)])))
             [] (sections s))
        [_ seen offs calls i64] @walked]
    (when (> i64 0) (die 1 (cat* "records: " (str i64) " leaf sites are i64.const — the canonical form carries i32 leaves only")))
    (when (some (fn [[a _]] (not (contains? seen a))) leaves) (die 1 "records: leaves the stream names that no i32.const holds"))
    (let [order (mapv first leaves)
          out (mapv (fn [[id pay]]
                      (if (= id 2)
                        (let [[end h] (import-scan pay) from (wasm/leb-end pay 0)]
                          (reset! hc h)
                          ;; the entries stand as they are, the leaves' after them
                          [id (joined (reduce (fn [v lb] (conj v (b/byte-str 1) "l" (b/uleb (count lb)) lb (b/byte-str 3) "\u007f\u0000"))
                                              [(b/uleb (+ (wasm/uleb pay 0) (count order))) (subs pay from end)] names))])
                        [id pay]))
                    out)]
      (when (and (seq order) (not (some (fn [[id _]] (= id 2)) out))) (die 1 "records: leaves but no import section"))
      [(joined (reduce (fn [v [id pay]] (conj v (b/byte-str id) (b/uleb (count pay)) pay)) ["\u0000asm\u0001\u0000\u0000\u0000"] out)) order @pos offs calls
       (boolean (some (fn [i] (contains? calls i)) @hc))])))

(defn- pos-map
  "records.py pos_map: a vs.pos mark's raw offset -> `b<body>+<offset in the canonical body>` · `c+<n>` · `e+<n>`"
  [s leaves]
  (let [addrs (into {} (map-indexed (fn [k [a _]] [a k]) leaves))
        code (some (fn [[id a e]] (when (= id 10) [a e])) (sections s))
        sites (if (nil? code) []
                  (let [[a e] code]
                    (reduce (fn [sites [bi [bs is be]]]
                              ;; records.py keeps a mark per instruction; between leaf sites raw and canonical
                              ;; offsets move together, so the instruction that starts each run serves the same
                              ;; answer (a site's own start, the instruction after it, the body's start and end)
                              (let [pre (- is bs)
                                    [sites new] (loop [p is sites (conj sites [is bi pre]) new pre]
                                                  (if (>= p be) [sites new]
                                                      (let [op (.charCodeAt s p) q (step s p)]
                                                        (if (and (= op 0x41) (contains? addrs (wasm/sleb s (inc p))))
                                                          (let [n2 (+ new 1 (b/uleb-len (get addrs (wasm/sleb s (inc p)))))]
                                                            (recur q (conj (conj sites [p bi new]) [q bi n2]) n2))
                                                          (recur q sites (+ new (- q p)))))))]
                                (conj sites [be bi new])))
                            [] (map-indexed vector (body-parts s a e)))))
        ks (mapv first sites)]
    (fn [off]
      (cond (or (nil? code) (< off (first code))) (cat* "c+" (str off))
            (>= off (second code)) (cat* "e+" (str (- off (second code))))
            :else (let [j (dec (bisect-right ks off))]
                    (if (< j 0) (cat* "c+" (str off))
                        (let [[a bi new] (nth sites j)] (cat* "b" (str bi) "+" (str (+ new (- off a)))))))))))

(defn- rstrip-py "str.rstrip(): trailing whitespace off (Latin-1 code points)" [s]
  (let [e (loop [e (count s)] (if (and (> e 0) (space? (.charCodeAt s (dec e)))) (recur (dec e)) e))] (subs s 0 e)))

(defn- rel-pos
  "records.py rel_pos: the vs.pos marks as text, lines relative to the form's first line, offsets by at; nil without"
  [b form-line at]
  (when (some? b)
    (let [ver (wasm/uleb b 0) p (wasm/leb-end b 0) nf (wasm/uleb b p) p (wasm/leb-end b p)
          p (loop [k 0 p p] (if (= k nf) p (recur (inc k) (+ (wasm/leb-end b p) (wasm/uleb b p)))))
          n (wasm/uleb b p) p (wasm/leb-end b p)]
      (loop [k 0 p p ls [(cat* "vs-pos " (str ver) " relative")]]
        (if (= k n)
          (joined-lines ls)
          (let [off (wasm/uleb b p) p (wasm/leb-end b p) fl (wasm/uleb b p) p (wasm/leb-end b p)
                ln (wasm/uleb b p) p (wasm/leb-end b p) col (wasm/uleb b p) p (wasm/leb-end b p)
                eln (wasm/uleb b p) p (wasm/leb-end b p) ecol (wasm/uleb b p) p (wasm/leb-end b p)
                l (wasm/uleb b p) p (wasm/leb-end b p) mac (subs b p (+ p l))
                back (if (and (= fl 2) form-line) (dec form-line) 0)]
            (recur (inc k) (+ p l)
                   (conj ls (rstrip-py (cat* (cat* (if at (at off) (str off)) " " (str fl) " " (str (- ln back)) " ")
                                             (cat* (str col) " " (str (- eln back)) " " (str ecol) " ") mac))))))))))

(defn- qbytes
  "records.py qbytes: a leaf's bytes quoted; what stands between two bytes that need an escape is taken as one run"
  [s]
  (let [n (count s)]
    (loop [i 0 st 0 parts nil]
      (if (>= i n)
        (if (nil? parts) (cat* "\"" s "\"") (joined (conj parts (subs s st n) "\"")))
        (let [c (.charCodeAt s i)]
          (if (and (>= c 32) (< c 127) (not= c 0x22) (not= c 0x5c))
            (recur (inc i) st parts)
            (recur (inc i) (inc i) (conj (or parts ["\""]) (subs s st i)
                                         (if (or (= c 0x22) (= c 0x5c)) (cat* "\\" (b/byte-str c)) (cat* "\\x" (wasm/hex2 c)))))))))))

(defn- roles [recs idxs]
  (first (reduce (fn [[out seen] i]
                   (let [r (nth recs i) nm (:name r)
                         role (if (clo? nm) nm
                                  (case (:kind r) 1 "fn" 3 "fn" 4 "fn" 2 "value" 0 "meta" (die 1 (cat* "records: kind " (str (:kind r))))))]
                     (if (contains? seen role)
                       (let [k (inc (get seen role))] [(conj out (cat* role "." (str k))) (assoc seen role k)])
                       [(conj out role) (assoc seen role 0)])))
                 [[] {}] idxs)))

;; overflow: THE OVERFLOW MODE the session compiled under, \"throw\" or nil (type-system unit N; UN-one-number-system.md
;; §2.4a; `write --overflow=throw`). A throw record carries the line `overflow throw` — a line of the record, not a
;; provenance line, so its digest differs from the default mode's record of the same source (vs.toolchain.session
;; record-digest, partition-set); a default record carries no such line and is byte for byte what it was.
(defn- record-text [name source span mods drop-hc inline seq tc type overflow load of]   ;; tc: [typed-lines cost-lines]
  (let [[typed cost] tc
        offs (reduce (fn [acc m] (into acc (:offs m))) #{} mods)
        add (fn [v l] (if (nil? l) v (conj v l)))
        v (-> ["vs-record 1" (cat* "name " name) (cat* "source " source)]
              (add (when (some? span) (cat* "span sha256:" (sha span) " " (str (count span)))))
              (add (when (and (some? seq) (not= seq 0)) (cat* "order " (str seq))))
              (add (when (some? of) (cat* "of sha256:" of)))
              (add (when (some? load) (cat* "load " (str load)))))   ;; `write --load` alone (vs run's trees)
        v (reduce (fn [v m]
                    (conj v (cat* (cat* "module " (:role m) " " (:role m) ".wasm sha256:" (sha (:canon m)))
                                  (cat* " " (str (count (:canon m))) " kind=" (str (:kind m)))
                                  (if (:cid m) (cat* " cid=" (:cid m) " capc=" (str (:capc m)) " argc=" (str (:argc m))) "")
                                  (if (and (:arity m) (not= (:arity m) 0)) (cat* " arity=" (str (:arity m))) "")
                                  (if (:rest m) " rest=1" "")
                                  (if (:fname m) (cat* " fname=" (:fname m)) ""))))
                  v mods)
        v (reduce (fn [v m]
                    (let [ls (:leaves m) n (count ls) head (cat* "leaf " (:role m) " ")]
                      (loop [k 0 v v] (if (< k n) (recur (inc k) (conj v (cat* head (str k) " " (qbytes (nth ls k))))) v))))
                  v mods)
        v (reduce (fn [v t] (conj v (cat* "inline " t))) v (sort-strs (vec (set inline))))
        v (add v (when (some? type) (type-line type)))   ;; inside record-digest: not a provenance line (U1 §2.6)
        ;; THE TYPED ENTRY (U2): typed / typed-call lines, sorted and deduplicated, as the inline lines
        v (into v (sort-strs (vec (set typed))))
        v (add v (when drop-hc "link drop-hc   # a module calls the interop imports h.c0-2: a pair link keeps the template's member"))
        ;; THE RECORD CERTIFICATE (U7 §2.6, §3 step 6): the `cost` lines in the certificate's own order, after the
        ;; `link` line and before `layout` — inside record-digest (not provenance): a caller's bound is computed from
        ;; its callees', so a changed bound moves the caller's stamp
        v (into v cost)
        v (add v (when (= overflow "throw") "overflow throw"))]
    (joined-lines (conj v (cat* "layout " (layout-family offs))))))

(defn- with-minter
  "records.py with_minter: rec with its minter line — a re-mint whose digest equals the old record's keeps the old
   minter and adds this builder as a cutoff"
  [rec old minter]
  (let [minter (if (and (some? minter) (not= minter "")) minter "unknown")
        ;; a text without an empty line or a minter line stands as it is
        rec (if (and (ends? rec "\n") (not (starts? rec "\n")) (not (starts? rec "minter ")) (not (contains-bytes? rec "\n\n")) (not (contains-bytes? rec "\nminter ")))
              rec
              (joined-lines (filterv (fn [l] (and (> (count l) 0) (not (starts? l "minter ")))) (lines rec))))]
    (if (and (some? old) (= (record-digest old) (record-digest rec)))
      (let [[p cut] (or (parse-minter (lines old)) ["unknown" []])
            cut (if (and (not= minter p) (not (some (fn [x] (= x minter)) cut)) (not= minter "unknown")) (conj cut minter) cut)]
        (cat* rec "minter " p (if (seq cut) (cat* " cutoff=" (b/join-bytes (interpose "," cut))) "") "\n"))
      (cat* rec "minter " minter "\n"))))

(defn carry-provenance!
  "records.py carry_provenance: a definition directory just replaced by a parallel mint's copy — its minter line merged
   with the old record's (the early cutoff across the merge)"
  [d old]
  (let [rp (join-path d "record") raw (read-bytes rp) m (parse-minter (lines raw))
        new (with-minter raw old (when m (first m)))]
    (when (not= new raw) (write-bytes! rp new))))

(defn rm-tree! [p]
  (if (dir? p)
    (do (doseq [f (or (list-dir p) [])] (rm-tree! (join-path p f))) (wasi/path-remove-directory p))
    (wasi/path-unlink-file p)))


(defn- newlines-before
  "srcbytes[:s].count(b'\\n'), by the request's newline offsets (computed once a request)"
  [ctx k t s]
  (let [c (:nl ctx)
        v (or (get @c k)
              (let [v (loop [p 0 out []] (let [i (find-bytes t "\n" p)] (if (< i 0) out (recur (inc i) (conj out i)))))]
                (swap! c assoc k v) v))]
    (bisect-right v (dec s))))

(defn- forms-quiet? "`write --forms` writes no pos (records.py FORMS_WRITE, unless RECORDS_FORMS_POS=1)" [ctx]
  (and (:forms ctx) (not= (System/getenv "RECORDS_FORMS_POS") "1")))

(defn- write-unit
  "records.py write_unit -> [name changed?]; with (:text ctx) nothing is written: the record's text"
  [ctx root u recs clos sdir srcbytes]
  (let [_ (pm :w-other)
        m0 @u
        idxs (idxs-of u)
        span (when (and (some? (:s m0)) (some? srcbytes)) (subs srcbytes (:s m0) (:e m0)))
        form-line (when (some? span) (inc (newlines-before ctx (:req m0) srcbytes (:s m0))))
        raws (mapv (fn [i] (or (read-bytes (cat* sdir "/m" (str i) ".wasm")) (die 1 (cat* "records: cannot read " sdir "/m" (str i) ".wasm")))) idxs)
        ;; ONE COPY OF A CLOSURE
        ;; each module's canonical form, once (records.py computes a closure's twice: for the dedupe and the record)
        cans (mapv (fn [i raw] (when (> (count raw) 0) (canonical raw (:leaves (nth recs i))))) idxs raws)
        keep (first (reduce (fn [[keep seen] [i raw c]]
                              (let [r (nth recs i)]
                                (if (and (clo? (:name r)) (> (count raw) 0))
                                  (let [[canon order _] c
                                        lb (into {} (:leaves r))
                                        k [(:name r) (sha canon) (mapv (fn [a] (get lb a)) order)]]
                                    (if (contains? seen k) [keep seen] [(conj keep [i raw c]) (conj seen k)]))
                                  [(conj keep [i raw c]) seen])))
                            [[] #{}] (mapv vector idxs raws cans)))
        _ (pm :w-raws+dedupe)
        idxs (mapv first keep) raws (mapv second keep) cans (mapv (fn [x] (nth x 2)) keep)
        name (or (:name m0) (cat* "_top/" (subs (sha (b/join-bytes raws)) 0 12)))
        ;; records.py calls_to, answered from the canonical walk's call targets (no second walk)
        drop-hc (boolean (some (fn [c] (nth c 5)) (filterv some? cans)))
        _ (pm :w-calls-to)
        cidinfo (:cidinfo ctx)
        [mods poss]
        (reduce (fn [[mods poss] [role i raw c]]
                  (let [r (nth recs i)]
                    (if (= (count raw) 0)
                      [(conj mods {:role role :kind (:kind r) :canon "" :leaves [] :offs #{}}) poss]
                      (let [[canon order pos offs] c
                            lb (into {} (:leaves r))
                            m {:role role :kind (:kind r) :canon canon :leaves (mapv (fn [a] (get lb a)) order) :offs offs}
                            m (if (and (clo? (:name r)) (contains? cidinfo (:name r)))
                                (let [[a x] (get cidinfo (:name r))] (assoc m :cid (:name r) :capc a :argc x)) m)
                            ar (get (:arity ctx) i)
                            m (if (and (contains? #{1 3 4} (:kind r)) (some? ar))
                                (let [m (assoc m :arity (bit-and ar 0xffff))]
                                  (if (and (not= 0 (bit-and ar 0x10000)) (not (va? (:name r))) (not (contains? (:vanames ctx) (va-name (:name r)))))
                                    (assoc m :rest true) m))
                                m)
                            m (if (and (contains? #{1 2 3 4} (:kind r)) (not (:cid m)) (> (count (:name r)) 0) (not= (:name r) name))
                                (assoc m :fname (esc (:name r))) m)]
                        [(conj mods m) (conj poss [role (when (and (some? pos) (not (forms-quiet? ctx))) (rel-pos pos form-line (pos-map raw (:leaves r))))])]))))
                [[] []] (mapv vector (roles recs idxs) idxs raws cans))
        d (join-path root (def-rel name))
        _ (pm :w-canonical+pos)
        role-set (set (map :role mods))
        rt (record-text name (:source m0) span mods drop-hc (or (:inline m0) []) (:seq m0) [(or (:typed m0) []) (or (:cost m0) [])] (:type m0)
                        (:overflow ctx) (when (:load ctx) (or (:load m0) 0)) (:of m0))]
   (if (:text ctx)
    rt
    (do
    ((:touch ctx) d)
    (when (dir? d)
      (doseq [f (or (list-dir d) [])]
        (when (or (ends? f ".wasm") (ends? f ".cwasm"))
          (when-not (contains? role-set (subs f 0 (last-index-of-byte f 46))) (wasi/path-unlink-file (join-path d f))))))
    (mkdirs! d)
    (let [rp (join-path d "record")
          old (read-bytes rp)
          _ (pm :w-dir)
          rec (with-minter rt old (:minter ctx))
          _ (pm :w-with-minter)
          changed (or (nil? old) (not= (record-digest old) (record-digest rec)))]
      (when (not= old rec) (write-bytes! rp rec))
      (doseq [m mods]
        (let [wp (join-path d (cat* (:role m) ".wasm"))]
          (when (not= (read-bytes wp) (:canon m)) (write-bytes! wp (:canon m)))))
      (when-let [f (:wrote ctx)] (f (def-rel name) rec))
      (pm :w-write)
      ;; THE TYPED ENTRY (U2 §2.2 (c)): every callee a typed-call line names is a dependency, so the caller's built/ stamp
      ;; covers the callee's record — whose typed lines and span (its summary's source) sit inside its digest — and the
      ;; records check marks the caller stale when the callee changes, as an inline line's template does
      (let [dp (join-path d "deps")
            tcs (into (typed-call-callees (or (:typed m0) [])) (cost-callees (or (:cost m0) [])))]
        (if (or (some? (:deps m0)) (seq tcs))
          (write-bytes! dp (py-text (b/join-bytes (mapcat (fn [n] [n "\n"]) (sort-strs (vec (into (set (map first (or (:deps m0) []))) tcs)))))))
          (when (exists? dp) (wasi/path-unlink-file dp))))
      (let [pt (if (forms-quiet? ctx)
                 ""
                 (b/join-bytes (mapcat (fn [[role p]] (when (some? p) [(cat* "== " role "\n") p])) poss)))
            pp (join-path d "pos")]
        (cond (> (count pt) 0) (write-bytes! pp (py-text pt))
              (and (:forms ctx) (exists? pp)) (wasi/path-unlink-file pp)))
      [name changed])))))

;; ── the statements' spans (records.py stmt_form_spans / stmt_named) ─────────────────────────────────────────────

(def ^:private compiler-corpus (set corpus-order))

(defn- short-name "name.rsplit('/', 1)[-1]" [nm] (subs nm (inc (last-index-of-byte nm 47))))

(defn- form-number "the j of the first `_f<j>_` in a request file's name, or nil" [sf]
  (let [n (count sf)]
    (loop [from 0]
      (let [i (find-bytes sf "_f" from)]
        (if (< i 0) nil
            (let [e (loop [e (+ i 2)] (if (and (< e n) (<= 48 (.charCodeAt sf e) 57)) (recur (inc e)) e))]
              (if (and (> e (+ i 2)) (< e n) (= (.charCodeAt sf e) 95)) (parse-int (subs sf (+ i 2) e)) (recur (inc i)))))))))

(defn request-units
  "the units one request framed, [[first-record form name seq] …] -> {first-record [statement-number seq]}: every unit's
   rank by its first record, across the request's forms, and a number for each unit without a name — j, the request's own,
   for the first, then j + 1,000,000 a unit. A late body (seq 1000000) and a closure's own unit keep their seq; a request
   of one form keeps every seq it has.
   A request holds several forms when a reader conditional's `(do …)` does (THE TOP-LEVEL FORM splices them), and they
   share its span, so their records run in `order`, then by name. MEASURED before (2026-12-23, eve's mint by pair
   cfceda763b7e7369): each unit without a name was `__form<j>`, the last one's record over the others' — in 34 requests
   of the first group 90 forms' records were overwritten, print-method registrations and EveVector's type registrations
   among them — and seq counted within one form, so a statement (0) sorted before the block's own defs (1)"
  [j us]
  (let [us (b/sort-by-index (fn [x y] (< (first x) (first y))) (vec us))
        many (> (count (set (map second us))) 1)]
    (loop [us us k 0 m 0 out {}]
      (if (empty? us)
        out
        (let [[r0 _ nm sq] (first us)
              fixed (or (= sq 1000000) (clo? nm))
              unnamed (nil? nm)]
          (recur (rest us) (if fixed k (inc k)) (if unnamed (inc m) m)
                 (assoc out r0 [(when (and unnamed (some? j)) (+ j (* m 1000000)))
                                (if (or fixed (not many)) sq k)])))))))

(defn- stmt-form-spans! [ctx src us recs reqsrc reqbytes]
  (when-not (contains? compiler-corpus src)
    (let [by-req (reduce (fn [o u] (let [m @u] (if (:held m) o (update o (:req m) (fn [v] (conj (or v []) [(:r0 m) (:form (nth recs (:r0 m))) (:name m) (:seq m)]))))))
                         {} us)
          facts (into {} (map (fn [[rid v]] [rid (request-units (form-number (second (or (om-get reqsrc rid) [nil ""]))) v)]) by-req))
          mine (vec (keep (fn [[rid [s2 _]]] (when (and (= s2 src) (contains? reqbytes rid)) rid)) (om-entries reqsrc)))
          whole (set (map (fn [rid] (sha (get reqbytes rid))) mine))]
      (doseq [u us]
        (let [m @u [stmt sq] (get (get facts (:req m)) (:r0 m))]
          (when (some? sq) (swap! u assoc :seq sq))
          (cond
            (and (some? (:s m)) (not (:held m)))
            (let [rb (get reqbytes (:req m))]
              (when (and (some? rb) (not (contains? whole (sha (subs rb (:s m) (:e m))))))
                (let [short (when (:name m) (short-name (:name m)))
                      short (when (and (some? short) (> (count short) 0)) short)
                      n (- (:e m) (:s m))
                      prev (when (number? (:req m)) (dec (:req m)))
                      cands (if (and (some? prev) (contains? reqbytes prev) (= (count (get reqbytes prev)) n) short (contains-bytes? (get reqbytes prev) short))
                              [prev]
                              (filterv (fn [rid] (and (= (count (get reqbytes rid)) n) short (contains-bytes? (get reqbytes rid) short))) mine))]
                  (when (= (count cands) 1)
                    (swap! u assoc :req (first cands) :s 0 :e n :source (first (om-get reqsrc (first cands))))))))
            (:held m) nil
            :else
            (let [rb (get reqbytes (:req m))]
              (when (some? rb)
                (let [sf (second (or (om-get reqsrc (:req m)) [nil ""]))
                      j (form-number sf)]
                  (when-not (and (nil? (:name m)) (nil? j))
                    (when (nil? (:name m))
                      (swap! u assoc :name (cat* (get @(:stmt-ns ctx) src (basename-noext src)) "/__form" (str stmt))))
                    (swap! u assoc :s 0 :e (count rb))))))))))))

(defn- form-holding
  "the index of the span ([[start end] …], a file's forms as split-forms cuts them) a unit of [s e) ends in, or nil. The
   reader's form may be more than one of them: `#vs/dialect \"clj\"` is cut in two, and its unit is the last one's, the
   others' texts being forms that made no code. MEASURED before (2026-12-27): the unit had to start in the span it ends
   in, so a file that opens with its dialect had a unit at no form and its program was never started from its records"
  [spans s e]
  (loop [lo 0 hi (count spans)]
    (if (< lo hi)
      (let [mid (quot (+ lo hi) 2)] (if (< (first (nth spans mid)) e) (recur (inc mid) hi) (recur lo mid)))
      (when (and (> lo 0) (<= s e) (<= e (second (nth spans (dec lo))))) (dec lo)))))

(defn form-units
  "the units one file's load framed, each at its reader form -> {first-record [form seq statement start end]}.
   spans: [[start end] …], the file's top-level forms; zrows: [[first-record records start end] …], the session's Z rows,
   where each form it compiled stands (boot.vs ses_unit; an expansion's form stands at its reader form's end); us:
   [[first-record name start end] …], a K row's unit with its span, any other with nils. A unit no row places is left out.
   A form has more records than one unit when it is a `do`, a macro call or a defn (its Var's store is a unit of its
   own): seq is the unit's rank among them, and an unnamed one's number is j, then j + 1,000,000 a unit (request-units).
   MEASURED before (2026-12-26, dev image 32cd4035276eca52): the form was read off the unit's root number less one
   offset, though a defn has two roots and a `do` one a form of its own — of usermanager's statements 1,701 had no
   record, and in a file of ten forms `(note :one)`'s record carried the span of the `do` after it, so an edited
   statement would have stood as fresh"
  [spans zrows us]
  (let [zs (vec zrows)
        los (mapv first zs)
        z-of (fn [r0] (let [k (dec (bisect-right los r0))]
                        (when (>= k 0) (let [z (nth zs k)] (when (< r0 (+ (first z) (second z))) z)))))
        placed (keep (fn [[r0 nm s e]]
                       (let [[s e] (if (some? s) [s e] (let [z (z-of r0)] (if z [(nth z 2) (nth z 3)] [nil nil])))
                             j (when (some? s) (form-holding spans s e))]
                         (when (some? j) [j r0 nm])))
                     us)
        by-form (reduce (fn [m [j r0 nm]] (assoc m j (conj (get m j []) [r0 nm]))) {} placed)]
    (reduce (fn [out [j v]]
              (loop [v (b/sort-by-index (fn [x y] (< (first x) (first y))) v) k 0 m 0 out out]
                (if (empty? v)
                  out
                  (let [[r0 nm] (first v) un (nil? nm) [s e] (nth spans j)]
                    (recur (rest v) (inc k) (if un (inc m) m)
                           (assoc out r0 [j k (when un (+ j (* m 1000000))) s e]))))))
            {} (sort-by first (vec by-form)))))

(defn root-places
  "where each definition's root stands -> {[request root] [nil nil start end]}, a row as form-units reads one. us:
   [[request [root …] start end] …], a unit with the roots of its records and its span, or nil for none. A rest arm beside fixed
   ones is a unit of its own with no span, of its definition's root. In a file in the compiler's own mode a defn's records follow
   its rows, which count none of them, so no row says where the arm stands. MEASURED before (2026-12-27): `(defn jn ([] 0)
   ([a & more] …))` in such a file, a program's or vs/interop.vs, left the arm at no form, and every program that loads the
   file was linked whole"
  [us]
  (reduce (fn [m [req roots s e]] (if (nil? s) m (reduce (fn [m r] (assoc m [req r] [nil nil s e])) m roots))) {} us))

(defn- req-ranges "each request's records -> {request [first past-last]} (the D rows: units-of's starts)" [rows]
  (first (reduce (fn [[m prev] [rid hi]] [(assoc m rid [prev hi]) hi]) [{} 0]
                 (b/sort-by-index (fn [x y] (< (first x) (first y)))
                                  (vec (keep (fn [f] (when (= (first f) "D") [(to-int (nth f 1)) (to-int (nth f 6))])) rows))))))

(defn- free-name
  "`<ns>/__form<j + k × 1,000,000>`, k from the number's own on: the first that used (an atom, a set of names) does not hold,
   which then holds it"
  [used nsn n]
  (let [nm (first (remove (fn [x] (contains? @used x)) (map (fn [k] (cat* nsn "/__form" (str (+ n (* k 1000000))))) (range))))]
    (swap! used conj nm)
    nm))

(defn free-rank "the k-th (from 0) of the ranks a form's units have that the set taken does not hold" [taken k]
  (loop [n 0 k k] (cond (contains? taken n) (recur (inc n) k) (= k 0) n :else (recur (inc n) (dec k)))))

(defn- stmt-named! [src us recs reqbytes zrows used taken]
  ;; used: the names no unit may take, an atom, in a `--load` write (it places the units that name themselves too, for
  ;; named-twice!); nil in any other. taken: ranks-held, or nil
  (when-not (contains? compiler-corpus src)
    (let [late? (fn [m] (or (= (:seq m) 1000000) (clo? (or (:name m) ""))))
          mine (filterv (fn [u] (let [m @u] (and (not (:held m)) (not (late? m))))) us)
          srcbytes (some (fn [u] (get reqbytes (:req @u))) us)]
      (when (and (or used (seq (filterv (fn [u] (nil? (:s @u))) mine))) (some? srcbytes))
        (let [spans (mapv (fn [[f s]] [s (+ s (count f))]) (form-texts srcbytes))
              nsn (or (ns-of srcbytes) (basename-noext src))
              ;; a definition emitted after its form's records (a defn inside a `do`: its body is held) stands in no row; its
              ;; root is its form's own. MEASURED before (2026-12-27): `(do (defn twice …) …)` left twice at no form
              by-root (reduce (fn [m z] (assoc m (:form (nth recs (first z))) z)) {} zrows)
              roots (delay (root-places (map (fn [u] [(:req @u) (map (fn [i] (:form (nth recs i))) (idxs-of u)) (:s @u) (:e @u)]) mine)))
              held-in (fn [r0 req] (when-not (some (fn [z] (and (<= (first z) r0) (< r0 (+ (first z) (second z))))) zrows)
                                     (let [root (:form (nth recs r0))] (or (get by-root root) (get @roots [req root])))))
              at (form-units spans zrows (mapv (fn [u] (let [m @u z (when (and (nil? (:s m)) (:name m)) (held-in (:r0 m) (:req m)))]
                                                         [(:r0 m) (:name m) (if z (nth z 2) (:s m)) (if z (nth z 3) (:e m))])) mine))
              many (reduce (fn [m [_ v]] (assoc m (first v) (inc (get m (first v) 0)))) {} at)
              ;; a late body has no span of its own, and its form all the same: named-twice! asks which of a name's units is the last
              _ (when used
                  (doseq [u us]
                    (let [m @u z (when (and (= (:seq m) 1000000) (:name m) (not (:held m)) (not (clo? (:name m)))) (get by-root (:form (nth recs (:r0 m)))))
                          j (when z (form-holding spans (nth z 2) (nth z 3)))]
                      (when j (swap! u assoc :j j :nsn nsn)))))
              lost (atom [])]
          (doseq [u mine]
            (let [m @u v (get at (:r0 m))]
              (if (nil? v)
                (when (nil? (:s m)) (swap! lost conj (if (:name m) (py-text (:name m)) (str "record " (:r0 m)))))
                (let [[j k stmt s e] v]
                  (when (> (+ (get many j) (count (get taken j))) 1) (swap! u assoc :seq (free-rank (get taken j) k)))
                  (swap! u assoc :j j :nsn nsn)
                  (when (nil? (:s m)) (swap! u assoc :s s :e e))
                  (when (nil? (:name m)) (swap! u assoc :name (free-name (or used (atom #{})) nsn stmt)))))))
          (when (seq @lost)
            (println (cat* "RECORDS-UNPLACED " (py-text src) ": " (str (count @lost)) " units stand at no form the session named, "
                           (str/join ", " @lost) " — the records do not hold the whole file"))))))))

(defn- kept-forms
  "{name form}: the records of a file that stand (kept) and the place of each one's form in texts, a late body's aside"
  [kept home-of texts]
  (if (empty? kept)
    {}
    (let [at (reduce (fn [m [j t]] (assoc m (cat* "sha256:" (sha t)) j)) {} (map-indexed vector texts))]
      (reduce (fn [m n] (let [j (when-not (clo? n) (get at (second (get home-of n))))] (if j (assoc m n j) m))) {} kept))))

(defn- named-twice!
  "a name the file defines more than once has a record a definition: the last keeps the name, an earlier one is its
   form's (`<ns>/__form<j>`, a number no other record has), its modules still named by the definition (record-text's
   fname). `write --load` alone: a tree of vs run holds a whole program. MEASURED before (2026-12-27): the later unit's
   record overwrote the earlier's, and a program that calls f between two (defn f …) ran the last. A definition whose
   record stands is one of them, at its form (kept-at: {name form}), the session having taken it as it is or not asked for it. MEASURED before (2026-12-31, nine lines, `(declare e)` over
   `(defn e …)`, another function edited): the declare's unit was the only one of that name, so it took p/e, the write was refused
   as one that loses p/e, and the program was compiled whole at every edit"
  [us used kept-at]
  (let [mine (b/sort-by-index (fn [x y] (< (:r0 @x) (:r0 @y))) (filterv (fn [u] (some? (:j @u))) us))
        lasts (reduce (fn [o u] (assoc o (:name @u) (:r0 @u))) {} mine)]
    (doseq [u mine]
      (let [m @u]
        (when (or (not= (:r0 m) (get lasts (:name m))) (< (:j m) (get kept-at (:name m) -1)))
          (swap! u assoc :name (free-name used (:nsn m) (:j m))))))))

(defn- load-facts!
  "in a `--load` write, each unit's :load — what the session did with its form, the Z row its first record stands in says —
   and, of a late body (no span of its own), :of, the digest of the form it came from: its record carries its form's
   number (recs' :form), as that form's own records do"
  [us zrows recs spans texts]
  (let [los (mapv first zrows)
        by-form (reduce (fn [m z] (assoc m (:form (nth recs (first z))) z)) {} zrows)]
    (doseq [u us]
      (let [m @u k (dec (bisect-right los (:r0 m)))]
        (when-not (:held m)
          (let [z (when (>= k 0) (let [z (nth zrows k)] (when (< (:r0 m) (+ (first z) (second z))) z)))]
            (if z
              (swap! u assoc :load (nth z 4))
              (when (nil? (:s m))
                (let [z (get by-form (:form (nth recs (first (idxs-of u)))))
                      j (when z (form-holding spans (nth z 2) (nth z 3)))]
                  (when (some? j) (swap! u assoc :of (sha (nth texts j)))))))))))))

(defn- kept-records
  "in a `--load` write, the names of src's records that stand though this write makes none of them: those of a form of the
   file as it is now (texts) that the session did not compile. have: every record's name -> [source span order of]. Where it
   held the form's definition as installed it answered a C row for that one name (held: those records' names) and ran the
   form's statement again, which has a Z row: the form's other records stand but for the statement's own
   (`<ns>/__form<n>`), unless a definition of the form was compiled. MEASURED before (2026-12-27): the deletion pass took
   the other units of such a form and its late bodies, a defmulti's dispatch function among them, and, the Z row read as a
   compile, the private function ring.util.response/file-response captures and a function's rest arm: another function of
   its file edited, the launch ended in `Wrong number of args (2) passed to a fn`"
  [src us have spans texts zrows held]
  (let [compiled (set (keep (fn [u] (let [m @u] (when (and (not (:held m)) (some? (:s m)) (< (:s m) (:e m))) (form-holding spans (:s m) (:e m))))) us))
        made (into compiled (keep (fn [z] (form-holding spans (nth z 2) (nth z 3))) zrows))
        digests (fn [without] (set (keep-indexed (fn [j t] (when-not (contains? without j) (cat* "sha256:" (sha t)))) texts)))
        still (digests made)
        ran (into #{} (comp (keep (fn [n] (let [[_ span _ of] (get have n)] (or span of)))) (filter (digests compiled))) held)
        stands? (fn [nm d] (or (contains? still d) (and (contains? ran d) (< (find-bytes nm "/__form" 0) 0))))]
    (into (set held) (keep (fn [[nm [s span _ of]]] (when (and (= s src) (stands? nm (or span of "-"))) nm))) have)))

(defn said-of
  "a closure's record text, its file and the form it comes from those given"
  [raw source digest]
  (b/join-bytes (interpose "\n" (map (fn [l] (cond (starts? l "source ") (cat* "source " source)
                                                  (starts? l "of ") (cat* "of sha256:" digest)
                                                  :else l))
                                     (lines raw)))))

(defn- stands-first?
  "of two files whose functions have one closure, does its record say a and not b: the one whose name sorts first, whichever
   session compiled which file and whichever was written first. MEASURED before (2026-12-28, usermanager): the last write's
   was said, so two sessions' records differed from one's in 12 closures by that alone"
  [a b]
  (and (not= a b) (= a (first (sort-strs [a b])))))

(defn- code-of
  "a closure's record without the lines that say which file it is of, and by whom it was written: its code and what it asks for"
  [raw]
  (filterv (fn [l] (not (or (= l "") (some (fn [w] (starts? l w)) ["source " "order " "of " "minter "])))) (lines raw)))

(defn- closure-files
  "in a `--load` write, {closure the file of units its record says} (stands-first?)"
  [units]
  (reduce (fn [m [src us]]
            (reduce (fn [m u] (let [{nm :name held :held} @u]
                                (if (and (not held) (clo? nm) (or (not (contains? m nm)) (stands-first? src (get m nm)))) (assoc m nm src) m)))
                    m us))
          {} (om-entries units)))

(defn- still-named
  "in a `--load` write, of the closures' records its sources no longer make (doomed: names), those a record that stays
   names: {closure [source form-digest]}, the file and form of that record, of several the one that stands-first?
   (gone: the directories that go)"
  [root doomed gone]
  (loop [work (vec (for [[rel _ raw] (all-defs root) :when (not (contains? gone rel))
                         :let [r (read-record raw)] c (leaf-clos r) :when (contains? doomed c)]
                     [c (:source r) (after-colon (or (:span r) (:of r) "sha256:-"))]))
         out {}]
    (if (empty? work)
      out
      (let [[c src dig] (peek work) work (pop work)]
        (if (and (contains? out c) (not (stands-first? src (first (get out c)))))
          (recur work out)
          (recur (into work (map (fn [x] [x src dig]) (filter (fn [x] (contains? doomed x))
                                                              (leaf-clos (read-record (read-bytes (join-path (join-path root (def-rel c)) "record")))))))
                 (assoc out c [src dig])))))))

(defn- no-code
  "in a `--load` write, the digests of src's forms the session framed no record for, and no record of the tree is of: an ns
   form, a comment, a macro call that expands to nothing. A form that framed one and has none kept is not among them"
  [src us have spans texts zrows]
  (let [made (into (set (keep (fn [z] (when (> (second z) 0) (form-holding spans (nth z 2) (nth z 3)))) zrows))
                   (keep (fn [u] (let [m @u] (when (some? (:s m)) (form-holding spans (:s m) (:e m))))) us))
        had (set (keep (fn [[_ [s span _ of]]] (when (= s src) (or span of))) have))]
    (distinct (keep-indexed (fn [j t] (let [d (sha t)] (when-not (or (contains? made j) (contains? had (cat* "sha256:" d))) d))) texts))))

(defn with-closures
  "names with the lifted closures their records name put ahead of them, and those these name, but the ones in have (a set).
   clos: a record's name -> the closures it names that have a record (a map, or a function). Two files whose functions have
   one closure have one record of it, which says one file (its name is its content), so what stands without that file
   needs it by name. MEASURED before (2026-12-27, usermanager, 123 such closures): ring.util.response edited, the bundle
   of the files before it held instaparse.auto-flatten-seq and not its closure, whose record says clojure.core.reducers, a
   later file; a macro of the harvest called it: `E 24 14 2 … clo-24587ab4ace2f64d`, the harvest refused"
  [names have clos]
  (loop [work (vec names) have (into have names) extra ()]
    (if (empty? work)
      (into (vec extra) names)
      (let [cs (vec (distinct (remove have (clos (peek work)))))]
        (recur (into (pop work) cs) (into have cs) (into extra cs))))))

(defn- own-records
  "a file's records (rs: [[relpath record] …]) placed at its forms -> {:own [[[relpath record] …] a form] :missing [form-index …]}.
   A form's records are found by its text (their span); one whose text has none, and is not in empty (the digests of forms
   that make no code), is missing: the records do not hold the file. Forms of one text take their records by the numbers in
   their statements' names, in order (stmt-named!), the definition that kept its name last (named-twice!)"
  [rs text empty]
  (let [form-of (fn [r] (let [nm (:name r) i (find-bytes nm "/__form" 0)] (when (>= i 0) (mod (parse-int (subs nm (+ i 7))) 1000000))))
        by-dig (reduce (fn [m [rel r]] (update m (after-colon (or (:span r) (:of r) "sha256:-")) (fn [v] (conj (or v []) [rel r])))) {} rs)
        digs (mapv (fn [[f _]] (sha f)) (form-texts text))
        times (reduce (fn [m d] (assoc m d (inc (get m d 0)))) {} digs)
        ;; a text's records, one group an occurrence, or nil when they are not that many
        groups (into {} (map (fn [[d v]]
                               (let [n (get times d 0)
                                     js (b/sort-ints (vec (set (keep (fn [[_ r]] (form-of r)) v))))
                                     named (filterv (fn [[_ r]] (nil? (form-of r))) v)
                                     of (fn [j] (filterv (fn [[_ r]] (= j (form-of r))) v))]
                                 [d (cond (= n 1) [v]
                                          (and (= (count js) n) (seq js)) (let [g (mapv of js)] (conj (pop g) (into (peek g) named)))
                                          (and (= (inc (count js)) n) (seq named)) (conj (mapv of js) named)
                                          :else nil)]))
                             by-dig))]
    (loop [i 0 seen {} own [] missing []]
      (if (= i (count digs))
        {:own own :missing missing}
        (let [d (nth digs i) k (get seen d 0) g (get (get groups d) k)]
          (recur (inc i) (assoc seen d (inc k))
                 (conj own (vec (b/sort-by-index (fn [[_ x] [_ y]] (< (or (:order x) 0) (or (:order y) 0))) (vec g))))
                 (if (or (seq g) (contains? empty d)) missing (conj missing i))))))))

(defn file-unit
  "what a file of a program is started from: its records rs placed at its forms (own-records) -> {:recs [[relpath record] …]
   :names [name …] :run <its lines of the run list> :clos [[closure <its lines>] …] :missing [form-index …]}, in load
   order: its definitions in its forms' order, a form's functions first (fns-first). The lifted closures its records name,
   and those these name, are apart and in no file's lines (at: a closure's name -> [relpath record], or nil where it has no
   record): two files whose functions have one closure have one record of it, and it stands once, ahead of the first file
   that names it (run-order)"
  [rs text empty at]
  (let [{:keys [own missing]} (own-records rs text empty)
        own (mapv (fn [g] (filterv (fn [[_ r]] (not (clo? (:name r)))) g)) own)
        by-name (into {} (map (fn [[_ r]] [(:name r) r]) (apply concat own)))
        named (memo1 (fn [n] (if-let [r (or (get by-name n) (second (at n)))] (filterv at (leaf-clos r)) [])))
        lined (mapv (fn [g] (mapv (fn [[rel r]] [[rel r] (run-lines rel r)]) g)) own)
        recs (vec (mapcat (fn [g] (let [fn? (fn [z] (every? (fn [l] (second l)) (second z)))] (map first (concat (filter fn? g) (remove fn? g))))) lined))
        names (mapv (fn [[_ r]] (:name r)) recs)
        all (with-closures names #{} named)
        text-of (fn [ls] (b/join-bytes (mapcat (fn [l] [(nth l 3) "\n"]) ls)))]
    {:recs recs :names names :missing missing
     :run (text-of (mapcat (fn [g] (fns-first (mapcat second g))) lined))
     :clos (mapv (fn [c] (let [[rel r] (at c)] [c (text-of (run-lines rel r))])) (subvec all 0 (- (count all) (count names))))}))

(defn program-run
  "the units (file-unit) of a program's files ([[source text] …], in load order) from the records tree at root
   -> {:units {source unit} :missing [[source form-index] …] :closures {a closure's name [relpath record]}, all there are, as read}.
   defs: the tree's records where they are read already (stamp-read), or nil"
  [root files empty defs]
  (let [by-src (reduce (fn [by [rel _ r]] (update by (:source r) (fn [v] (conj (or v []) [rel r]))))
                       {} (or defs (map (fn [[rel d raw]] [rel d (read-record raw)]) (all-defs root))))
        clo-rec (into {} (for [[_ v] by-src [rel r] v :when (clo? (:name r))] [(:name r) [rel r]]))
        units (mapv (fn [[src text]] [src (file-unit (get by-src src []) text empty clo-rec)]) files)]
    {:units (into {} units) :closures clo-rec
     :missing (vec (mapcat (fn [[src u]] (map (fn [i] [src i]) (:missing u))) units))}))

(defn named-records
  "the records of the named definitions (those there are) and how a closure's is found, for file-unit -> [[[relpath record] …] at]"
  [root names]
  (let [rd (memo1 (fn [n] (let [rel (def-rel n) raw (read-bytes (join-path (join-path root rel) "record"))] (when raw [rel (read-record raw)]))))]
    [(vec (keep rd names)) rd]))

(defn run-order
  "units ([{:run :clos} …], in load order) as one text of a run list, a closure once, ahead of the first that names it;
   have: an atom, the set of the closures placed before"
  [units have]
  (b/join-bytes (mapcat (fn [u] (concat (keep (fn [[c t]] (when-not (contains? @have c) (swap! have conj c) t)) (:clos u)) [(:run u)])) units)))

(def look-ups
  "the functions that look a name up while they run (analyzer.vs rd-dyn-name?, and those that ask what a namespace is or expand a
   form), as code names them: what a function that calls one reads stands in no record of it"
  #{"eval" "resolve" "ns-resolve" "requiring-resolve" "find-var" "ns-interns" "ns-map" "ns-publics" "ns-refers" "ns-aliases" "find-ns"
    "the-ns" "all-ns" "load-string" "load-file" "load-reader" "load" "macroexpand" "macroexpand-1"})

(defn- code-name? "may a leaf be the name of a definition or a lifted closure, or one of look-ups" [l]
  (or (clo? l) (contains? look-ups l)
      (and (>= (index-of-byte l 47 1) 1) (< (count l) 200) (not= (.charCodeAt l 0) 2)
           (< (find-bytes l " " 0) 0) (< (find-bytes l "\t" 0) 0) (< (find-bytes l "\n" 0) 0))))

(defn- named "a leaf as the name it may be: a qualified symbol's leaf (what a macro's template names) is <mark>ns<NUL>name.
   A look-up a template names is looked up by the code made, not while the macro runs" [l]
  (let [i (if (and (> (count l) 2) (= 1 (.charCodeAt l 0))) (index-of-byte l 0 1) -1)]
    (if (and (> i 1) (not (contains? look-ups (subs l (inc i))))) (b/join-bytes [(subs l 1 i) "/" (subs l (inc i))]) l)))

(defn- leaf-names "the names among a record's leaves (code-name?), each once, but those in had" [r had]
  (vec (distinct (remove had (filter code-name? (map named (leaf-values r)))))))

(defn- class-leaves
  "the names with a dot and no slash among leaves, each once, in order: the classes a record's code may name (a symbol's
   leaf less its mark, a constructor's less its last dot)"
  [ls]
  (vec (distinct (keep (fn [l]
                         (let [n (count l) l (if (and (> n 1) (<= 1 (.charCodeAt l 0) 4)) (subs l 1) l) n (count l)
                               l (if (and (> n 1) (= 46 (.charCodeAt l (dec n)))) (subs l 0 (dec n)) l)]
                           (when (and (>= (index-of-byte l 46 1) 1) (< (count l) 200)
                                      (loop [i 0] (or (>= i (count l))
                                                      (let [c (.charCodeAt l i)]
                                                        (and (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122) (= c 46) (= c 95) (= c 36) (= c 45)) (recur (inc i)))))))
                             l)))
                       ls))))

(defn- fact-flags
  "what a compile may ask of a definition besides that it is there: r, a session runs it when it installs it; m, a macro; v, a
   function that takes the rest of its arguments; h, no function (a value, a multimethod); s, code that says a class whole"
  [run? leaves rest? fn?]
  (cat* (if run? "r" "") (if (some (fn [l] (keyword-leaf? ":macro" l)) leaves) "m" "") (if rest? "v" "") (if fn? "" "h")
        (if (some (fn [l] (keyword-leaf? ":super" l)) leaves) "s" "")))

(defn- tab-line [w xs] (if (seq xs) [(cat* w " ") (b/join-bytes (interpose "\t" xs)) "\n"] []))

(defn unit-deps
  "what a later launch judges a file's definitions by without reading their records (unit: file-unit's), a line a record:
   `N <v|f|-> <the digest of its form> <its record's digest, 12> <its entry's name> <name>`, v a value definition (a value
   stage 3 hoisted ahead of a function, `<x>__zh…`, makes it none), f a function, - a top-level form, and its fact-flags after it, the fields parted by tabs; then `R` and the other names its
   modules stand under, `D <name>` for each of its `deps` lines, `L` and the names its code holds (a dep that is not among them was only read by its compile), `C` and the
   classes it may name (class-leaves; a tab between), and `I <name>` for each definition it inlines. After them the lifted closures the file's records name (at: a closure's name -> [relpath record]), each
   `K <closure>`, the names its code holds and the classes it may name, a tab before each. sha-of: a name's record digest, or nil"
  [vsdir root unit at sha-of]
  (reset! vs-dir vsdir)
  (b/join-bytes
   (concat
    (mapcat (fn [[rel r]]
             (let [nm (:name r) raw (:raw r) span (when (some? (:span r)) (source-span r))
                   deps (mapv (fn [l] (if (>= (index-of-byte l 47 1) 0) l (cat* "vs.core/" l)))
                              (let [t (read-bytes (join-path (join-path root rel) "deps"))] (if t (text-lines t) [])))]
               (concat ["N\t" (cond (some (fn [m] (and (= 2 (get m "kind")) (not (helper-name? (mod-name m r))))) (:mods r)) "v" (>= (find-bytes nm "/__form" 0) 0) "-" :else "f")
                        (fact-flags (pos? (or (:load r) 0)) (leaf-values r) (some (fn [m] (present m "rest")) (:mods r)) (some (fn [m] (= 1 (get m "kind"))) (:mods r)))
                        "\t" (after-colon (or (:span r) (:of r) "sha256:-")) "\t" (subs (or (sha-of nm) (record-digest raw)) 0 12)
                        "\t" (if (some? span) (entry-name r span) "-") "\t" nm "\n"]
                       (tab-line "R" (distinct (remove (fn [x] (or (= x "") (= x nm))) (map (fn [m] (mod-name m r)) (:mods r)))))
                       (mapcat (fn [d] ["D " d "\n"]) deps)
                       (tab-line "L" (leaf-names r #{nm}))
                       (tab-line "C" (class-leaves (leaf-values r)))
                       (loop [p (find-bytes raw "\ninline " 0) out []]
                         (if (< p 0) out (let [e (line-end raw (inc p) (count raw))] (recur (find-bytes raw "\ninline " e) (conj out "I " (subs raw (+ p 8) e) "\n"))))))))
           (:recs unit))
    (mapcat (fn [[c _]] (concat ["K " c] (mapcat (fn [n] ["\t" n]) (concat (leaf-names (second (at c)) #{c}) (class-leaves (leaf-values (second (at c)))))) ["\n"])) (:clos unit)))))

(defn names-made
  "the names the code of a session's mapped requests (rids) names: the leaves of the records each brought (prec: parse-prec's of
   its p.rec, rows: its rows), a symbol's less its mark"
  [[recs _] rows rids]
  (let [;; an install has no D row: its I row counts what it brought (units-of)
        [ranges _] (reduce (fn [[m at] l]
                             (let [w (fields l) t (first w)]
                               (cond (= t "I") [m (+ at (to-int (nth w 2)))]
                                     (= t "D") (let [e (to-int (nth w 6))] [(assoc m (to-int (nth w 1)) [at e]) e])
                                     :else [m at])))
                           [{} 0] (filter (fn [l] (or (starts? l "I ") (starts? l "D "))) rows))]
    (vec (distinct (mapcat (fn [rid] (let [[a z] (get ranges rid [0 0])]
                                       (mapcat (fn [i] (keep (fn [[_ l]] (let [l (named l) l (if (and (> (count l) 1) (= 1 (.charCodeAt l 0)) (not (va? l))) (subs l 1) l)] (when (code-name? l) l)))
                                                             (:leaves (nth recs i))))
                                               (range a (min z (count recs))))))
                           rids)))))

(defn unit-types
  "a file's part of THE TYPE TABLE (type-table) as install entries, its closures' with it; limit: bundle's type-limit"
  [unit at limit]
  (b/join-bytes (type-entries (keep (fn [r] (when (and (some? (:type r)) (ses/type-fits? (:type r) limit)) [(:name r) (:type r)]))
                                    (concat (map second (:recs unit)) (keep (fn [[c _]] (second (at c))) (:clos unit)))))))

(defn def-entry
  "one definition's install entries, each to do what its own compile did (bundle :loads), as a text kept beside its record
   that entry-parts gives a number: a line `<head> <a hole's kind> <the bytes after it> …`, then those bytes; the kinds: -, no
   hole (the first), f, the form's number, and a number, what the compile did with a form. A definition's entries are made so
   once, however often it is installed"
  [vsdir root head n]
  (reset! vs-dir vsdir)
  (let [e (install-entries root #{} true true nil n)
        _ (link-flavored! (:lf e))
        texts (loop [xs (seq (:parts e)) k "-" ps [] out []]
                (let [x (first xs)]
                  (cond (nil? xs) (conj out [k (b/join-bytes ps)])
                        (string? x) (recur (next xs) k (conj ps x) out)
                        :else (recur (next xs) (if (= x :form) "f" (str (first x))) [] (conj out [k (b/join-bytes ps)])))))]
    (b/join-bytes (concat [head] (mapcat (fn [[k t]] [" " k " " (str (count t))]) texts) ["\n"] (map second texts)))))

(defn entry-parts
  "the install entries of a def-entry's text, its form's number n; run?: each form does what its compile did, else none does"
  [t n run?]
  (let [e (index-of-byte t 10 0) ws (rest (fields (subs t 0 e)))]
    (loop [ws ws p (inc e) out []]
      (if (empty? ws)
        out
        (let [k (first ws) z (+ p (to-int (second ws)))]
          (recur (drop 2 ws) z
                 (into out (cond (= k "-") [(subs t p z)]
                                 (= k "f") [(b/uleb n) (subs t p z)]
                                 :else [(b/uleb (if run? (to-int k) 0)) (subs t p z)]))))))))

(defn- past-ulebs "past the n ulebs at p" [s p n] (loop [n n p p] (if (= n 0) p (recur (dec n) (wasm/leb-end s p)))))
(defn- len-at "the uleb at p and the place after it" [s p] [(wasm/uleb s p) (wasm/leb-end s p)])

(defn bundle-deps
  "the definitions of an install bundle (bundle, without :loads: the served stream's) as unit-deps has them, their digests
   the places [from, to) of their entries: `<from>-<to>`. The lifted closures an entry carries are names its modules stand under"
  [s]
  (let [z (count s)]
    (loop [p 5 from 5 recs [] leaves [] v false kinds #{} out []]
      (let [t (if (>= p z) 0 (.charCodeAt s p)) q (inc p)]
        (cond
          (= t 0) (b/join-bytes out)
          (= t 1) (let [q (past-ulebs s q 1) kind (wasm/uleb s q) q (wasm/leb-end s q) [n q] (len-at s q) nm (subs s q (+ q n)) [c q] (len-at s (+ q n))
                        [q leaves] (loop [c c q q leaves leaves]
                                     (if (= c 0) [q leaves]
                                         (let [[n q] (len-at s q) l (subs s q (+ q n)) [k q] (len-at s (+ q n))]
                                           (recur (dec c) (past-ulebs s q k) (conj leaves l)))))
                        [n q] (len-at s q)]
                    (recur (+ q n) from (conj recs nm) leaves v (conj kinds kind) out))
          (= t 2) (let [[n q] (len-at s q)] (recur (past-ulebs s (+ q n) 2) from (conj recs (subs s q (+ q n))) leaves v kinds out))
          (= t 9) (let [[n q] (len-at s q)] (recur (+ q n) from recs leaves v kinds out))
          (= t 12) (recur (wasm/leb-end s q) from recs leaves v kinds out)
          (= t 10) (recur (wasm/leb-end s q) from recs leaves (or v (>= (wasm/uleb s q) 65536)) kinds out)
          (= t 11) (let [[n q] (len-at s q) [n q] (len-at s (+ q n))] (recur (+ q n) from recs leaves v kinds out))
          (= t 8) (let [[n q] (len-at s q) nm (subs s q (+ q n)) [n q] (len-at s (+ q n)) [c q] (len-at s (wasm/leb-end s (+ q n)))
                        [q deps] (loop [c c q q deps []]
                                   (if (= c 0) [q deps] (let [[n q] (len-at s q)] (recur (dec c) (+ q n) (conj deps (subs s q (+ q n)))))))]
                    ;; the session runs each of its forms (boot.vs ses_install: a bundle that says of none what is done with it)
                    (recur q q [] [] false #{}
                           (-> out
                               (into ["N\tf" (fact-flags (or (contains? kinds 0) (contains? kinds 2)) leaves v (contains? kinds 1)) "\t-\t" (str from) "-" (str q) "\t" nm "\t" nm "\n"])
                               (into (tab-line "R" (distinct (remove (fn [x] (or (= x "") (= x nm))) recs))))
                               (into (mapcat (fn [d] ["D " d "\n"]) deps))
                               (into (tab-line "L" (distinct (filter code-name? (map named (remove #{nm} leaves))))))
                               (into (tab-line "C" (class-leaves leaves))))))
          :else (die 1 (cat* "records: a tag " (str t) " at " (str p) " of an install bundle")))))))

(defn stream-entries
  "the entries [from, z) of a definition in an install bundle s that says of no form what a session is to do with it (tag 12), said
   here: run? each is run, else none"
  [s from z run?]
  (loop [p from a from out []]
    (if (or (>= p z) (not= 1 (.charCodeAt s p)))
      (conj out (subs s a z))
      (let [q (wasm/leb-end s (inc p)) kind (wasm/uleb s q) [n q] (len-at s (wasm/leb-end s q)) [c q] (len-at s (+ q n))
            q (loop [c c q q] (if (= c 0) q (let [[n q] (len-at s q) [k q] (len-at s (+ q n))] (recur (dec c) (past-ulebs s q k)))))
            [n q] (len-at s q)
            e (let [q (+ q n)] (if (= 10 (.charCodeAt s q)) (wasm/leb-end s (inc q)) q))]
        (if (contains? #{0 2} kind)
          (recur e e (conj out (subs s a e) (b/uleb 12) (b/uleb (if run? 1 0))))
          (recur e a out))))))

(defn install-bundle "install entries (texts) as one bundle's bytes" [entries]
  (b/join-bytes (concat ["VSRB" (b/byte-str 1)] entries [(b/uleb 0)])))

(defn template-entries "the entries that say of these entry names that each is a template (tag 9)" [names]
  (b/join-bytes (mapcat (fn [nm] [(b/uleb 9) (b/uleb (count nm)) nm]) names)))

;; ── the divergence mark (records.py snapshot / mark_divergence) ─────────────────────────────────────────────────

(defn- snap-name "records.py's `raw.split('\\n')[1][5:]`: a record's second line, its `name ` cut off" [raw]
  (let [a (find-bytes raw "\n" 0) e (find-bytes raw "\n" (inc a)) e (if (< e 0) (count raw) e)] (subs raw (+ a 6) e)))

(defn- snapshot-dir!
  "records.py snapshot, taken a definition directory at a time: the first time this write touches d (before it writes
   or removes it), its record and stamps go into snap under the record's name (its second line). A record this write
   never touches is never read again (mark-divergence reads only the records it wrote); MEASURED 2026-11-24: the
   whole-tree snapshot was 12.4 s of a 99.6 s eve write"
  [snap touched d]
  (when-not (contains? @touched d)
    (swap! touched conj d)
    (let [raw (read-bytes (join-path d "record"))]
      (when raw
        (let [bd (join-path d "built")
              st (if (dir? bd)
                   (reduce (fn [st f] (let [k (last-index-of-byte f 64)] (assoc st (unesc (subs f 0 k)) (subs f (inc k))))) {} (or (list-dir bd) []))
                   {})
]
          (swap! snap assoc (snap-name raw) [raw st]))))))

(defn snapshot
  "records.py snapshot: {name: [record text, {dep: stamp digest12}]} — the whole tree before a write (mark-divergence!'s
   input; write itself takes it a directory at a time, snapshot-dir!)"
  [root]
  (if (not (dir? root)) {}
      (reduce (fn [m [_ d raw]]
                (let [bd (join-path d "built")
                      st (if (dir? bd)
                           (reduce (fn [st f] (let [k (last-index-of-byte f 64)] (assoc st (unesc (subs f 0 k)) (subs f (inc k))))) {} (or (list-dir bd) []))
                           {})]
                  (assoc m (snap-name raw) [raw st])))
              {} (all-defs root))))

(defn- span-line [raw] (first (filter (fn [l] (starts? l "span ")) (lines raw))))

(defn mark-divergence! [root snap names minter]
  (if (or (nil? minter) (= minter "") (= minter "unknown"))
    []
    (let [cur (atom {})
          dig12 (fn [n] (if (contains? @cur n) (get @cur n)
                            (let [raw (read-bytes (join-path (join-path root (def-rel n)) "record"))
                                  v (when raw (subs (record-digest raw) 0 12))]
                              (swap! cur assoc n v) v)))]
      (reduce (fn [marked n]
                (let [[old stamps] (get snap n) rp (join-path (join-path root (def-rel n)) "record") new (when (some? old) (read-bytes rp))
                      om (when (some? new) (parse-minter (lines old)))]
                  (if (or (nil? new) (nil? om) (= (first om) minter) (= (first om) "unknown") (= (record-digest old) (record-digest new))
                          (nil? (span-line old)) (not= (span-line old) (span-line new))
                          (some (fn [[dep dg]] (not= (dig12 dep) dg)) stamps))
                    marked
                    (do (write-bytes! rp (cat* (b/join-bytes (interpose "\n" (filter (fn [l] (and (> (count l) 0) (not (starts? l "minter ")))) (lines new))))
                                               "\nminter " minter " diverged=" (first om) "\n"))
                        (conj marked n)))))
              [] names))))

;; ── write ───────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- def-dirs
  "[[relpath dir] …] — every directory a definition could be in (all-defs' order), no record read"
  [root]
  (reduce (fn [out ns]
            (let [nd (join-path root ns)]
              (if (or (starts? ns ".") (not (dir? nd)))
                out
                (reduce (fn [out n] (conj out [(cat* ns "/" n) (join-path nd n)])) out (sort-strs (or (list-dir nd) []))))))
          [] (sort-strs (or (list-dir root) []))))

(defn- private-body?
  "a function's body lifted under a name no program can spell, `\\x01hb<ns>/<name>#<site>` (program_runtime.vs hb_lift): a function
   the file defines again, or defines in a branch, has one, and only the records of its own site name it"
  [nm]
  (and (>= (count nm) 3) (= (.charCodeAt nm 0) 1) (= (subs nm 1 3) "hb")))

(defn- lost-names
  "in a `--load` write, [[source name] …]: the records a written source has of a form whose text stands in it unchanged that
   this write neither makes nor keeps (made: {source #{name}}, stand: {source #{form digest}}; have: every record's name ->
   [source span order of]). What records a form comes to is its text's and its macros' to say: with neither changed each of
   them is there again, so one that is not is a loss, whatever the session answered for the form. A form built against a
   macro this write changes may come to others. MEASURED before (2026-12-27, usermanager, three bodies of
   ring/util/response.clj edited): file-response's record of the private function its code captures went with nothing in its
   place, and the launch said nothing. A record without a name of its own (`<ns>/__form<j>`) goes by its form's place in the
   file, which a form put in above it moves: of these a form has to have as many as it had. MEASURED before (2026-12-27,
   usermanager's controllers/user.clj with one function put in under its ns form): (defn render-page ...)'s went from
   __form4 to __form5, and the write was refused as one that loses __form4. Which of a form's records have a name is said by the
   file's other forms too: of two (defn f ...) the last has f's name and the first a body of its own (private-body?), and with the
   second taken out the first is as any other. So a form's records are counted, named or not, over as many forms of its text as
   the file had and has, and a private body nothing names after the write is no loss. MEASURED before (2026-12-30, test/hosts/run-edit
   p2.vs to p3.vs, and a file of six forms): either (defn f ...) taken out, the write was refused and the program linked whole at every launch.
   A record that another form's takes the place of, its own form left with fewer than it had, is a loss as one with nothing in its place
   is: a macro may define a name no text shows (session.vs twice-defined reads the texts). What a helper's record holds (cap-name?)
   is the file's, not its form's: it is lost when a name it makes is made nowhere after the write and something names it. MEASURED
   before (2026-12-30, test/hosts/run-edit p2.vs to p3.vs): an edited function made p/zhcap_c_reduce ahead of the one that had made
   it, and the write was refused as one that loses it"
  [root have made stand units recs texts]
  (let [numbered? (fn [nm] (>= (find-bytes nm "/__form" 0) 0))
        digs (delay (reduce (fn [m [src us]]
                              (reduce (fn [m u]
                                        (let [{nm :name s :s e :e of :of held :held} @u t (get texts src)]
                                          (if (and nm (not held)) (assoc m [src nm] (if of (cat* "sha256:" of) (when (and s e t) (cat* "sha256:" (sha (subs t s e)))))) m)))
                                      m us))
                            {} (om-entries units)))
        own? (fn [nm] (not (or (clo? nm) (private-body? nm) (cap-name? nm))))
        ;; how many records of their own the forms of text d of src have after this write: those it makes, and those it keeps
        after (fn [src d] (count (filter (fn [nm] (and (own? nm)
                                                       (= d (if (contains? @digs [src nm]) (get @digs [src nm]) (let [[s span _ of] (get have nm)] (when (= s src) (or span of)))))))
                                         (get made src))))
        ;; the forms of src with text d: before, by the numbers its records without a name have; now, in the text
        before (fn [src d] (filter (fn [[nm [s span _ of]]] (and (= s src) (= d (or span of)) (own? nm))) have))
        forms-before (fn [src d] (count (set (keep (fn [[nm]] (when (numbered? nm) (let [n (parse-int (subs nm (+ 7 (find-bytes nm "/__form" 0))))] (rem n 1000000)))) (before src d)))))
        forms-now (fn [src d] (count (filter (fn [[f]] (= d (cat* "sha256:" (sha f)))) (form-texts (get texts src)))))
        short? (fn [src d] (< (* (forms-before src d) (after src d)) (* (forms-now src d) (count (before src d)))))
        macros (delay (set (for [[_ us] (om-entries units) u us :let [m @u]
                                 :when (and (:name m) (not (:held m)) (some (fn [i] (some (fn [[_ l]] (keyword-leaf? ":macro" l)) (:leaves (nth recs i)))) (idxs-of u)))]
                             (:name m))))
        by-form (fn [src d] (keep (fn [[nm [s span _ of]]] (when (and (= s src) (= d (or span of))) nm)) have))
        expands? (fn [nm] (let [t (read-bytes (join-path (join-path root (def-rel nm)) "deps"))]
                            (some (fn [l] (contains? @macros (if (>= (index-of-byte l 47 1) 0) l (cat* "vs.core/" l)))) (if t (text-lines t) []))))
        remade (delay (set (for [[_ us] (om-entries units) u us :let [m @u] :when (and (:name m) (not (:held m)))] (:name m))))
        named? (fn [nm] (or (some (fn [[_ us]] (some (fn [u] (and (not (:held @u)) (some (fn [i] (some (fn [[_ l]] (= l nm)) (:leaves (nth recs i)))) (idxs-of u)))) us))
                                  (om-entries units))
                            (some (fn [[k [src]]] (and (not= k nm) (not (contains? @remade k)) (or (not (contains? made src)) (contains? (get made src) k))
                                                       (let [t (read-bytes (join-path (join-path root (def-rel k)) "record"))]
                                                         (and t (contains-bytes? t (cat* (subs nm 1) "\""))))))
                                  have)))
        ;; the helpers a record of the tree makes, by the first name each of its modules holds
        caps (fn [nm] (let [t (read-bytes (join-path (join-path root (def-rel nm)) "record")) r (when t (read-record t))]
                        (cons nm (when r (filter cap-name? (keep (fn [m] (first (leaves-of r (get m "role")))) (:mods r)))))))
        stands? (fn [k src] (and (not (contains? @remade k)) (or (not (contains? made src)) (contains? (get made src) k))))
        caps-after (delay (into (set (for [[_ us] (om-entries units) u us :when (not (:held @u)) i (idxs-of u) :let [[_ l] (first (:leaves (nth recs i)))] :when (and l (cap-name? l))] l))
                                (mapcat (fn [[k [src]]] (when (and (cap-name? k) (stands? k src)) (caps k))) have)))]
    (vec (sort (for [[nm [src span _ of]] have
                     :let [d (or span of)]
                     :when (and (contains? made src) (some? d) (not (clo? nm)) (contains? (get stand src #{}) d)
                                (or (not (contains? (get made src) nm)) (let [by (get @digs [src nm])] (and (some? by) (not= by d) (not (numbered? nm)) (or (cap-name? nm) (short? src d)))))
                                (or (not (numbered? nm)) (short? src d))
                                (not (some expands? (by-form src d)))
                                (cond (cap-name? nm) (some (fn [h] (and (not (contains? @caps-after h)) (named? h))) (caps nm))
                                      (private-body? nm) (named? nm)
                                      :else true))]
                 [src nm])))))

(defn- held-record
  "the record a held unit (a C row of THE SESSION's harvest) stands for when the row names the definition's ENTRY name
   (entry-name: ns/<def head>) and the record goes by its form's first root — the record of that namespace whose span is
   the form defining <def head> in `srcbytes` -> its name; nil when the row names a record itself or none matches.
   MEASURED before (2026-12-08, `vs run p.vs` after an edit): `(defn f …)`'s record p/f__zhsp-rel answered its C row as
   p/f, the deletion pass below found p/f__zhsp-rel unproduced and deleted it, and the next run compiled f again — two
   compiles and two native builds of the program's module per edit"
  [root nm srcbytes]
  (when (and srcbytes (not (exists? (join-path (join-path root (def-rel nm)) "record"))))
    (let [[ns h] (split-name nm)]
      (when-let [f (some (fn [f] (when (= h (ses/def-head f)) f)) (ses/split-forms srcbytes))]
        (let [tag (cat* "\nspan sha256:" (ses/sha f) " ")
              nsd (join-path root (esc ns))]
          (some (fn [x] (let [raw (read-bytes (join-path (join-path nsd x) "record"))]
                          (when (and raw (contains-bytes? raw tag)) (:name (read-record raw)))))
                (or (list-dir nsd) [])))))))

(defn- ranks-held
  "the ranks the records an edited file's session took as they stand (its held units) have in their forms -> {form #{rank}}.
   MEASURED before (2026-12-30): in a file edited elsewhere the store of the Var of `(defn both …)`, whose function was taken
   so, was ranked alone, 0 and not 1: its record was not the first launch's, and nothing in it said the function comes first"
  [root us home-of texts t]
  (let [form-of (delay (reduce (fn [m [j x]] (let [d (cat* "sha256:" (sha x))] (if (contains? m d) m (assoc m d j)))) {} (map-indexed vector texts)))]
    (reduce (fn [m u] (let [n (:name @u) n (when (and n (:held @u)) (if (contains? home-of n) n (held-record root n t)))
                            [_ span order] (when n (get home-of n)) j (when (and span (not (clo? n)) (not= order 1000000)) (get @form-of span))]
                        (if (nil? j) m (assoc m j (conj (get m j #{}) (or order 0))))))
            {} us)))

(defn heads
  "what write asks of the records a tree holds before it writes: {:home {name [source span order form]} :src {definition directory: source}}.
   A launch reads them while its session runs, when it has nothing else to do, and hands them to write. MEASURED before (2026-12-31,
   usermanager, one line edited): 640 ms of the 1,284 of its write, after the 1,860 it had waited for the session"
  [root]
  (if (dir? root)
    (let [hs (mapv (fn [[rel _ raw]] [rel (read-head raw)]) (all-defs root))]
      {:home (reduce (fn [m [_ r]] (if (some? (:name r)) (assoc m (:name r) [(:source r) (:span r) (:order r) (:of r)]) m)) {} hs)
       :src (reduce (fn [m [rel r]] (assoc m rel (:source r))) {} hs)})
    {:home {} :src {}}))

(defn write
  "records.py write <session-dir> <ses.out> <root> <req>=<source>[:<file>] … [--only=@<names>] [--forms] [--minter=<sha>]
   [--overflow=throw]: the session's records into the layout -> 0. vanames-file: records.py's RECORDS_VANAMES (the
   rest-arm names every session dumped), or nil; the minter otherwise $VS_RECORDS_MINTER. --overflow=throw: the session
   compiled under `--long-overflow throw`, and each record says so (record-text). --load: each record says what the
   session did with its form (its `load ` line), which a later session installing it does again (bundle :loads), and a body
   with no span the form it came from (`of `); and a definition of a form this write holds no compile of stays; a
   form that made no code is a line `RECORDS-EMPTY <its text's sha256> <source>`. A write that would lose a record of a form
   that did not change writes nothing: a line `RECORDS-LOST <source> <name>` each (lost-names), and 3. --inst=<request>, one each: a request that
   installed records after the first mapped one. had: (heads root) of the tree as it is, or nil;
   under :prec it may hold the session's p.rec as it is read already (parse-prec), and under :wrote what is told of each
   definition once its record and modules are written: its directory under the root and the record"
  ([vsdir sdir out root pairs vanames-file] (write vsdir sdir out root pairs vanames-file nil))
  ([vsdir sdir out root pairs vanames-file had]
  (reset! vs-dir vsdir)
  (reset! plast (System/currentTimeMillis))
  (let [overflow (when (some (fn [p] (= p "--overflow=throw")) pairs) "throw")
        load? (boolean (some (fn [p] (= p "--load")) pairs))
        insts (set (keep (fn [p] (when (starts? p "--inst=") (to-int (subs p 7)))) pairs))
        made-file (some (fn [p] (when (starts? p "--made=") (subs p 7))) pairs)
        pairs (vec (remove (fn [p] (or (starts? p "--overflow=") (starts? p "--inst=") (starts? p "--made=") (= p "--load"))) pairs))
        [reqsrc only forms minter]
        (reduce (fn [[reqsrc only forms minter] p]
                  (cond (starts? p "--only=@") [reqsrc (set (name-lines (or (read-bytes (subs p 8)) (die 1 (cat* "records: cannot read " (subs p 8)))))) forms minter]
                        (= p "--forms") [reqsrc only true minter]
                        (starts? p "--minter=") [reqsrc only forms (subs p 9)]
                        :else (let [i (index-of-byte p 61 0) rid (to-int (subs p 0 i)) v (subs p (inc i))
                                    c (index-of-byte v 58 0)
                                    [src sf] (if (< c 0) [v ""] [(subs v 0 c) (subs v (inc c))])]
                                [(om-put reqsrc rid [src (if (= sf "") (basename src) sf)]) only forms minter])))
                [(om) nil false nil] pairs)
        minter (if (and (some? minter) (not= minter "")) minter (System/getenv "VS_RECORDS_MINTER"))
        ;; each definition directory's record source as this write knows it (the deletion pass reads no record twice)
        had (if (:home had) had (merge had (heads root)))
        src-of (atom (:src had))
        home-of (:home had)
        _ (trace "write: home-of")
        held (set (keys home-of))
        snap (atom {}) touched (atom #{})
        _ (trace "write: snapshot")
        rows (parse-rows (or (read-bytes out) (die 1 (cat* "records: cannot read " out))))
        _ (trace (str "write: rows " (count rows)))
        ;; the definitions whose records say a file that is no part of this write
        theirs (if load? (let [mine (set (map (fn [[_ [src _]]] src) (om-entries reqsrc)))]
                           (set (keep (fn [[nm [src]]] (when (and (some? src) (not (contains? mine src)) (not (clo? nm))) nm)) home-of)))
                   #{})
        [units recs clos] (units-of sdir rows reqsrc forms insts load? theirs (:prec had))
        _ (trace "write: units-of")
        arity (reduce (fn [m f] (if (= (first f) "A") (assoc m (to-int (nth f 2)) (to-int (nth f 3))) m)) {} rows)
        vanames (into (set (filter va? (map :name recs)))
                      (when vanames-file
                        (keep (fn [l] (when (> (count (strip l)) 0) l)) (text-lines (or (read-bytes vanames-file) (die 1 (cat* "records: cannot read " vanames-file)))))))
        stmt-ns (atom (reduce (fn [m [_ [src _]]]
                                (if (contains? m src) m
                                    (let [t (read-bytes (join-path vsdir src))] (assoc m src (or (when t (ns-of t)) (basename-noext src))))))
                              {} (om-entries reqsrc)))
        ctx {:wrote (:wrote had) :arity arity :vanames vanames :minter minter :overflow overflow :load load? :forms forms :stmt-ns stmt-ns :nl (atom {})
             :touch (fn [d] (snapshot-dir! snap touched d))
             ;; records.py builds the cid table a unit; it is the session's, so once (MEASURED 2026-11-24: 16.9 s of a
             ;; 1,362-unit write rebuilt a 2,835-entry map per unit)
             :cidinfo (into {} (map (fn [[c a x]] [c [a x]]) clos))}
        reqbytes (reduce (fn [m [rid [_ sf]]] (let [t (read-bytes (join-path sdir sf))] (if t (assoc m rid t) m))) {} (om-entries reqsrc))
        reqof (reduce (fn [m [rid [src _]]] (assoc m src rid)) {} (b/sort-by-index (fn [x y] (< (first x) (first y))) (vec (om-entries reqsrc))))
        ;; A RECOMPILED CALLER GOES HOME
        units (reduce
               (fn [units src]
                 (let [[units stay]
                       (reduce
                        (fn [[units stay] u]
                          (let [nm (:name @u) h (when nm (get home-of nm))]
                            ;; a closure's name is its code's: of several files that have it the record says one (stands-first?, below)
                            (if (or (nil? h) (nil? (first h)) (= (first h) src) (:held @u) (and load? (clo? nm)))
                              [units (conj stay u)]
                              (let [[hsrc hspan horder] h
                                    hreq (get reqof hsrc)
                                    t (when (some? hreq) (get reqbytes hreq))
                                    se (when (and (some? t) (some? hspan) (starts? hspan "sha256:"))
                                         (let [want (subs hspan 7)]
                                           (some (fn [[f p]] (when (= (sha f) want) [p (+ p (count f))])) (form-texts t))))]
                                (if (nil? se)
                                  (do (println (cat* "RECORDS-REFUSED " (py-text nm) ": built in " (py-text src) "'s request, its home " (py-text hsrc) " "
                                                              (if (nil? hreq) "is not mapped in this write" "holds no form of its recorded span") " — not written"))
                                      [units stay])
                                  (let [nu (atom (let [x (assoc @u :source hsrc :req hreq :s (first se) :e (second se))] (if (some? horder) (assoc x :seq horder) x)))]
                                    (println (cat* "RECORDS-REHOMED " (py-text nm) ": built in " (py-text src) "'s request, written to " (py-text hsrc) " with its recorded span"))
                                    [(om-put units hsrc (conj (filterv (fn [x] (not= (:name @x) nm)) (om-get units hsrc [])) nu)) stay]))))))
                        [units []] (om-get units src))]
                   (om-put units src stay)))
               units (:k units))
        acc (atom {:written [] :changed [] :skipped []})
        zrows (b/sort-by-index (fn [x y] (< (first x) (first y)))
                               (vec (keep (fn [f] (when (= (first f) "Z") [(to-int (nth f 1)) (to-int (nth f 2)) (to-int (nth f 3)) (to-int (nth f 4)) (to-int (nth f 5))])) rows)))
        ;; once for the write (MEASURED before, 2026-12-27: once a source, 15.5 s of the 124 s write of a first launch's 144 files)
        ranges (req-ranges rows)
        srcs (if load? (distinct (concat (:k units) (map (fn [[_ [src _]]] src) (om-entries reqsrc)))) (:k units))
        clo-file (if load? (closure-files units) {})
        passed (atom #{})   ;; the closures whose record said a file of this write that no longer has them
        made (atom {})   ;; source -> the names this write produced from it (--made=<file>: `<source>\t<name>` lines)
        stand (atom {})]   ;; in a `--load` write, source -> the digests of its forms as they are now
    (trace "write: rehomed")
    (doseq [src srcs]
      (let [us (or (om-get units src) []) produced (atom #{})]
        (if forms
          (stmt-form-spans! ctx src us recs reqsrc reqbytes)
          (let [t (when load? (get reqbytes (get reqof src)))]
            (if (nil? t)
              (stmt-named! src us recs reqbytes zrows nil nil)
              (let [fs (form-texts t) spans (mapv (fn [[f p]] [p (+ p (count f))]) fs) texts (mapv first fs)
                    [lo hi] (get ranges (get reqof src) [0 0])
                    zs (filterv (fn [z] (and (<= lo (first z)) (< (first z) hi))) zrows)   ;; the file's own
                    kept (kept-records src us home-of spans texts zs
                                       (keep (fn [u] (let [m @u] (when (:held m) (if (contains? home-of (:name m)) (:name m) (held-record root (:name m) t))))) us))
                    used (atom (into kept (keep (fn [u] (:name @u)) us)))]
                (stmt-named! src us recs reqbytes zs used (ranks-held root us home-of texts t))
                (named-twice! us used (kept-forms kept home-of texts))
                (load-facts! us zs recs spans texts)
                (doseq [d (no-code src us home-of spans texts zs)] (println (cat* "RECORDS-EMPTY " d " " (py-text src))))
                (swap! stand assoc src (set (map (fn [t] (cat* "sha256:" (sha t))) texts)))
                (swap! produced into kept)))))
        ;; every name is known before a record is written, so a write that would lose one writes nothing (lost-names)
        (doseq [u us]
          (let [m @u]
            (when (:name m)
              (swap! produced conj (:name m))
              (when (:held m) (when-let [r (held-record root (:name m) (get reqbytes (:req m)))] (swap! produced conj r))))))
        (swap! made assoc src @produced)))
    (let [lost (if load? (lost-names root home-of @made @stand units recs (into {} (map (fn [src] [src (get reqbytes (get reqof src))]) (keys @stand)))) [])]
     (if (seq lost)
      (do (doseq [[src nm] lost] (println (cat* "RECORDS-LOST " (py-text src) " " (py-text nm)))) 3)
      (do
    (doseq [src srcs]
      (let [us (or (om-get units src) [])]
        (doseq [u us]
          (let [m @u srcbytes (get reqbytes (:req m))]
            (cond
              (nil? (:name m))
              (let [ix (idxs-of u)]
                (swap! acc update :skipped conj [src (count ix) (b/sort-ints (vec (set (map (fn [i] (:kind (nth recs i))) ix))))]))
              (and (some? only) (not (contains? only (:name m))) (not (contains? held (:name m)))) nil
              (:held m) nil
              ;; a closure's record says one file of those that have it (stands-first?): of this write's, and of a file that stands
              (and load? (clo? (:name m))
                   (or (not= src (get clo-file (:name m)))
                       (let [raw (read-bytes (join-path (join-path root (def-rel (:name m))) "record")) was (when raw (:source (read-record raw)))]
                         (cond (or (nil? was) (= was src)) false
                               ;; two files, one name: one code. Another is no record of either
                               (and (nil? (get reqof was)) (not= (code-of raw) (code-of (write-unit (assoc ctx :text true) root u recs clos sdir srcbytes))))
                               (do (println (cat* "RECORDS-REFUSED " (py-text (:name m)) ": built in " (py-text src) "'s request, its record of " (py-text was) " is of other code — not written")) true)
                               (not (contains? @made was)) (stands-first? was src)
                               :else (do (when-not (contains? (get @made was) (:name m)) (swap! passed conj (:name m))) false)))))
              nil
              :else
              (let [[nm ch] (write-unit ctx root u recs clos sdir srcbytes)]
                (swap! src-of assoc (def-rel nm) (:source @u))
                (swap! made update src conj nm)
                (swap! acc update :written conj nm)
                (when ch (swap! acc update :changed conj nm))))))
        (trace (str "write: units of " src))))
    ;; the definitions a written source no longer makes: one pass over the tree, after every source is written (a
    ;; definition another source took is that one's by then). MEASURED before (2026-12-23): the pass ran once a source,
    ;; the whole tree each time — a first run writes 143 libraries
    ;; a closure another file's record names stays, and says that file. MEASURED before (2026-12-27, ce.late edited, whose
    ;; closure ce.one has too): its one record said ce.late and went, and ce.one's function named nothing
    (when-not forms
     (let [going
      (vec (keep (fn [[rel d]]
        (let [known (contains? @src-of rel)
              raw (when-not known (read-bytes (join-path d "record")))
              rs (if known (get @src-of rel) (when raw (:source (read-record raw))))]
          (when (contains? @made rs)
            (let [sl (index-of-byte rel 47 0) ns (unesc (subs rel 0 sl)) n (unesc (subs rel (inc sl)))
                  nm (if (not= ns "_") (cat* ns "/" n) n)]
              (when-not (contains? (get @made rs) nm)
                [rel d nm]))))) (def-dirs root)))
           doomed (set (filter clo? (map (fn [g] (nth g 2)) going)))
           stay (if (and load? (or (seq doomed) (seq @passed))) (still-named root (into doomed @passed) (set (map first going))) {})]
      (doseq [nm @passed]
        (let [d (join-path root (def-rel nm)) raw (read-bytes (join-path d "record")) [src dig] (get stay nm)]
          (when (and raw src (stands-first? src (:source (read-record raw))))
            (snapshot-dir! snap touched d)
            (write-bytes! (join-path d "record") (said-of raw src dig)))))
      (doseq [[_ d nm] going]
        (snapshot-dir! snap touched d)
        (if-let [[src dig] (get stay nm)]
          (write-bytes! (join-path d "record") (said-of (read-bytes (join-path d "record")) src dig))
          (do (rm-tree! d) (println (py-text (cat* "RECORDS-DELETED " nm))))))))
    (when made-file (write-bytes! made-file (b/join-bytes (for [[src ns] @made n (sort-strs (vec ns)) x [src "\t" n "\n"]] x))))
    (trace "write: units written")
    (pm-report)
    (let [{:keys [written changed skipped]} @acc
          marked (mark-divergence! root @snap changed minter)]
      (trace "write: divergence")
      (println (cat* "RECORDS-WRITE: units " (str (count written)) " · records changed " (str (count changed)) " · diverged " (str (count marked))))
      (doseq [n marked] (println (cat* "RECORDS-DIVERGED " (py-text n) ": span and dependencies unchanged, output changed — the emitters differ")))
      (doseq [n changed] (println (py-text (cat* "RECORDS-CHANGED " n))))
      (doseq [[src nr kinds] skipped]
        (println (cat* "RECORDS-SKIPPED " (py-text src) ": an unnamed unit of " (str nr) " records, kinds [" (b/join-bytes (interpose ", " (map str kinds)))
                                "] — no directory (the layout's rule)")))
      0)))))))

;; ── verify: a sealed artifact against the root ──────────────────────────────────────────────────────────────────

(defn verify
  "records.py verify <root> <artifact> <artifact.seal>: the artifact's bytes are the sealed ones, and every sealed record
   is the root's current record (digest and modules) and not stale (`check`'s rule) -> 0, else 1"
  [vsdir root artifact seal]
  (let [cur-check (check* vsdir root nil true)
        [bad recs]
        (reduce (fn [[bad recs] l]
                  (let [f (fields l)
                        bad (if (and (= (first f) "artifact")
                                     (not= (sha (or (read-bytes artifact) (die 1 (cat* "records: cannot read " artifact)))) (get f 1)))
                              (conj bad "artifact bytes differ") bad)]
                    (if (not= (first f) "record")
                      [bad recs]
                      (let [n (nth f 1) d (join-path root (def-rel n)) raw (read-bytes (join-path d "record"))]
                        (if (nil? raw)
                          [(conj bad (cat* n ": deleted")) (inc recs)]
                          (let [bad (if (not= (record-digest raw) (nth f 2)) (conj bad (cat* n ": record changed")) bad)
                                ms (mapv (fn [m] (sha (or (read-bytes (join-path d (get m "file"))) (die 1 (cat* "records: cannot read " d "/" (get m "file"))))))
                                         (:mods (read-record raw)))
                                bad (if (not= ms (vec (drop 3 f))) (conj bad (cat* n ": modules changed")) bad)
                                bad (if (contains? cur-check n) (conj bad (cat* n ": stale")) bad)]
                            [bad (inc recs)]))))))
                [[] 0] (text-lines (or (read-bytes seal) (die 1 (cat* "records: cannot read " seal)))))]
    (doseq [x bad] (println (py-text (cat* "RECORDS-UNVERIFIED " x))))
    (println (cat* "RECORDS-VERIFY: " (if (empty? bad) "VALID" "INVALID") " · " (str recs) " sealed records · " (str (count bad)) " problems"))
    (if (empty? bad) 0 1)))

;; ── stream: a program link's input from named definitions ───────────────────────────────────────────────────────

(defn stream
  "records.py stream <root> <out-dir> [--session=<dir>] <name>…: run 0 the named definitions' records (r0/p.rec +
   m<k>.wasm, deps first), run 1 a session's dump when given (r1/), all.rec the runs in order -> 0"
  [vsdir root outd outd-label names extra-session]
  (reset! vs-dir vsdir)
  (mkdirs! (join-path outd "r0"))
  (let [[parts k clos form]
        (reduce (fn [[parts k clos _] [form n]]
                  (let [d (join-path root (def-rel n))
                        r (read-record (or (read-bytes (join-path d "record")) (die 1 (cat* "records: no record for " n))))]
                    (if (= (:link r) "drop-hc")
                      [parts k clos form]
                      (let [[parts k clos] (reduce (fn [[parts k clos] [m mod lv]]
                                                     (write-bytes! (cat* outd "/r0/m" (str k) ".wasm") mod)
                                                     [(conj parts (stream-entry form m r mod lv)) (inc k)
                                                      (if (present m "cid") (conj clos [(get m "cid") (get m "capc") (get m "argc")]) clos)])
                                                   [parts k clos] (record-modules d r))]
                        [parts k clos form]))))
                [[] 0 [] -1] (map-indexed vector (order-defs root names)))
        rec (b/join-bytes (conj parts (closures-entry clos)))
        _ (write-bytes! (cat* outd "/r0/p.rec") rec)
        [r1 nprog]
        (if (nil? extra-session)
          ["" 0]
          (let [_ (mkdirs! (join-path outd "r1"))
                [recs sclos] (parse-prec (or (read-bytes (join-path extra-session "p.rec")) (die 1 (cat* "records: cannot read " extra-session "/p.rec"))))
                parts (mapv (fn [[i r]]
                              (write-bytes! (cat* outd "/r1/m" (str i) ".wasm")
                                            (or (read-bytes (cat* extra-session "/m" (str i) ".wasm")) (die 1 (cat* "records: cannot read " extra-session "/m" (str i) ".wasm"))))
                              (let [nm (:name r)]
                                (b/join-bytes (concat [(b/uleb 1) (b/uleb (+ form 1 (:form r))) (b/uleb (:kind r)) (b/uleb (count nm)) nm (b/uleb (count (:leaves r)))]
                                                      (mapcat (fn [[a lb]] [(b/uleb a) (b/uleb (count lb)) lb]) (:leaves r))
                                                      [(b/uleb (:modlen r))]))))
                            (map-indexed vector recs))
                r1 (b/join-bytes (conj parts (closures-entry sclos)))]
            (write-bytes! (cat* outd "/r1/p.rec") r1)
            [r1 (count recs)]))
        allrec (cat* rec r1)]
    (write-bytes! (cat* outd "/all.rec") allrec)
    (println (cat* "RECORDS-STREAM: " outd-label " · run 0 " (str k) " records · run 1 (the program) " (str nprog) " · closures "
                   (str (count clos)) " · " (str (count allrec)) " B"))
    0))

;; ── a session request's record stream (records.py parse_dstream) ────────────────────────────────────────────────

(defn- parse-dstream
  "boot.vs ses_wrec's `d<id>.rec` -> [[[k rec] …] clos installs]: tag 5 · k then tag 1, tag 2 closures, tag 3 earlier
   installs, tags 6 / 7 slots"
  [b]
  (let [n (count b) u (fn [p] [(wasm/uleb b p) (wasm/leb-end b p)])]
    (loop [p 0 k nil recs [] clos [] inst []]
      (if (>= p n)
        [recs clos inst]
        (let [[t p] (u p)]
          (cond
            (= t 0) (recur p k recs clos inst)
            (= t 5) (let [[k p] (u p)] (recur p k recs clos inst))
            (= t 1)
            (let [[form p] (u p) [kind p] (u p) [nl p] (u p) name (subs b p (+ p nl)) p (+ p nl) [lc p] (u p)
                  [lv p] (loop [j 0 p p lv []]
                           (if (= j lc) [lv p] (let [[a p] (u p) [ll p] (u p)] (recur (inc j) (+ p ll) (conj lv [a (subs b p (+ p ll))])))))
                  [ml p] (u p)]
              (recur p nil (conj recs [k {:form form :kind kind :name name :leaves lv :modlen ml}]) clos inst))
            (= t 2)
            (let [[cnt p] (u p)
                  [clos p] (loop [j 0 p p clos clos]
                             (if (= j cnt) [clos p] (let [[l p] (u p) cid (subs b p (+ p l)) p (+ p l) [a p] (u p) [c p] (u p)] (recur (inc j) p (conj clos [cid a c])))))]
              (recur p k recs clos inst))
            (= t 3)
            (let [[cnt p] (u p)
                  [inst p] (loop [j 0 p p inst inst]
                             (if (= j cnt) [inst p] (let [[l p] (u p) nm (subs b p (+ p l)) p (+ p l) [ar p] (u p) [sl p] (u p)] (recur (inc j) p (conj inst [nm ar sl])))))]
              (recur p k recs clos inst))
            (or (= t 6) (= t 7))
            (let [[cnt p] (u p)
                  p (loop [j 0 p p] (if (= j (* cnt (if (= t 6) 1 2))) p (recur (inc j) (wasm/leb-end b p))))]
              (recur p k recs clos inst))
            :else (die 1 (cat* "d.rec: tag " (str t) " at " (str p)))))))))

;; ── closure / keepset: THE SELECTION CLOSURE ────────────────────────────────────────────────────────────────────

(defn- pmangle "records.py _pmangle: `/` -> `--`, `.` -> `-`" [s]
  (b/join-bytes (map (fn [i] (let [c (.charCodeAt s i)] (cond (= c 47) "--" (= c 46) "-" :else (b/byte-str c)))) (range (count s)))))

(defn- resolve-all
  "records.py resolve: a leaf's text -> every definition here it names (the census rule), in records.py's order"
  [root nss text]
  (let [has? (fn [c] (exists? (join-path (join-path root (def-rel c)) "record")))
        have (fn [out c] (if (and (not (some (fn [x] (= x c)) out)) (has? c)) (conj out c) out))
        qual (>= (index-of-byte text 47 1) 0)
        out (if qual (have [] text) (reduce (fn [out ns] (have out (cat* (unesc ns) "/" text))) [] nss))
        tails (if qual [text (subs text (inc (last-index-of-byte text 47)))] [text])]
    (reduce (fn [out s]
              (let [base (cat* "vs.core/prog--" (pmangle s))
                    out (have (have out base) (cat* base "--&"))]
                (reduce (fn [out k] (have out (cat* base "--" (str k)))) out (range 21))))
            out tails)))

(defn keepset
  "records.py closure / keepset <root> <session-dir | d<id>.rec | names-file> [--out f]: what a program's records reach
   over the root's records (leaves by the census rule, and deps), to a fixed point -> the sorted names"
  [vsdir root seeds-from outp]
  (reset! vs-dir vsdir)
  (let [texts (cond
                (and (dir? seeds-from) (exists? (join-path seeds-from "p.rec")))
                (vec (for [r (first (parse-prec (read-bytes (join-path seeds-from "p.rec")))) [_ lb] (:leaves r)] lb))
                (ends? seeds-from ".rec")
                (vec (for [[_ r] (first (parse-dstream (or (read-bytes seeds-from) (die 1 (cat* "records: cannot read " seeds-from)))))
                           :when (or (= (:name r) "") (not (exists? (join-path (join-path root (def-rel (:name r))) "record"))))
                           [_ lb] (:leaves r)]
                       lb))
                :else (name-lines (or (read-bytes seeds-from) (die 1 (cat* "records: cannot read " seeds-from)))))
        nss (filterv (fn [ns] (and (dir? (join-path root ns)) (not (starts? ns ".")))) (sort-strs (or (list-dir root) [])))
        ;; a text's resolution, once: the same leaf and dependency names recur across thousands of records, and
        ;; each resolution stats up to 180 candidate directories (records.py resolves each occurrence afresh)
        memo (atom {})
        resolve* (fn [t] (let [m @memo] (if (contains? m t) (get m t) (let [v (resolve-all root nss t)] (swap! memo assoc t v) v))))
        keep (loop [work texts keep #{}]
               (if (empty? work) keep
                   (let [t (peek work) work (pop work)
                         [work keep] (reduce (fn [[work keep] n]
                                               (if (contains? keep n) [work keep]
                                                   (let [d (join-path root (def-rel n))
                                                         r (read-record (read-bytes (join-path d "record")))
                                                         work (into work (mapcat identity (vals (second (leaf-roles+ r)))))
                                                         work (into work (text-lines (read-bytes (join-path d "deps"))))]
                                                     [work (conj keep n)])))
                                             [work keep] (resolve* t))]
                     (recur work keep))))
        keep (sort-strs (vec keep))]
    (when outp (write-bytes! outp (py-text (b/join-bytes (mapcat (fn [n] [n "\n"]) keep)))))
    (println (cat* "RECORDS-CLOSURE: " (str (count keep)) " definitions"))
    0))

;; ── restream / seal: THE STATIC ARTIFACT ────────────────────────────────────────────────────────────────────────

(defn restream
  "records.py restream <session-dir> <d<id>.rec> <out-dir> [stem]: the census stream as a program link's run
   (<stem>.rec + r0/m<rk>.wasm) -> 0"
  [sdir stream outd outd-label stem]
  (let [b (or (read-bytes stream) (die 1 (cat* "records: cannot read " stream)))
        [recs clos inst] (parse-dstream b)]
    (when (seq inst)
      (die 1 (cat* "restream: the stream carries " (str (count inst)) " earlier installs — a static artifact needs the "
                   "request's whole census (a session's first exec)")))
    (mkdirs! (join-path outd "r0"))
    (write-bytes! (join-path outd (cat* stem ".rec")) b)
    (doseq [[rk [k _]] (map-indexed vector recs)]
      (write-bytes! (cat* outd "/r0/m" (str rk) ".wasm")
                    (or (read-bytes (cat* sdir "/m" (str k) ".wasm")) (die 1 (cat* "records: cannot read " sdir "/m" (str k) ".wasm")))))
    (println (cat* "RECORDS-RESTREAM: " (str (count recs)) " records · " (str (count clos)) " closures · " (str (count b)) " B -> "
                   outd-label "/" stem ".rec + r0/"))
    0))

(defn- sealed-set "records.py _sealed_set -> [[[name record-digest [module digests]] …] (by name) nrec]" [root stream]
  (let [[recs _ _] (parse-dstream (or (read-bytes stream) (die 1 (cat* "records: cannot read " stream))))
        names (sort-strs (vec (set (keep (fn [[_ r]] (let [n (:name r)] (when (and (> (count n) 0) (exists? (join-path (join-path root (def-rel n)) "record"))) n))) recs))))]
    [(mapv (fn [n] (let [d (join-path root (def-rel n)) raw (read-bytes (join-path d "record"))]
                     [n (record-digest raw) (mapv (fn [m] (sha (or (read-bytes (join-path d (get m "file"))) (die 1 (cat* "records: cannot read " d "/" (get m "file"))))))
                                                  (:mods (read-record raw)))]))
           names)
     (count recs)]))

(defn seal
  "records.py seal <root> <artifact> <d<id>.rec> <builder> [closure]: <artifact>.seal, the artifact bound to its
   records -> 1 when a sealed record is outside the closure, else 0"
  [root root-label artifact artifact-label stream builder closure]
  (let [[sealed nrec] (sealed-set root stream)
        sel (when closure (set (map strip (text-lines (or (read-bytes closure) (die 1 (cat* "records: cannot read " closure)))))))
        outside (sort-strs (vec (keep (fn [[n _ _]] (when (and (some? sel) (not (contains? sel n))) n)) sealed)))
        art (or (read-bytes artifact) (die 1 (cat* "records: cannot read " artifact)))
        ls (concat ["vs-seal 1" (cat* "artifact " (sha art) " " (str (count art)))
                    (cat* "builder " (sha (or (read-bytes builder) (die 1 (cat* "records: cannot read " builder)))))
                    (cat* "stream " (sha (read-bytes stream)) " " (str nrec))]
                   (when closure [(cat* "closure " (sha (read-bytes closure)) " " (str (count sel)))])
                   (map (fn [[n rs ms]] (cat* "record " n " " rs " " (b/join-bytes (interpose " " ms)))) sealed))]
    (write-bytes! (cat* artifact ".seal") (py-text (b/join-bytes (mapcat (fn [l] [l "\n"]) ls))))
    (println (cat* "RECORDS-SEAL: " artifact-label ".seal · " (str (count sealed)) " records of " root-label " · " (str (- nrec (count sealed)))
                   " the program's own · outside the closure " (str (count outside))
                   (if (seq outside) (cat* " " (py-text (b/join-bytes (interpose " " outside)))) "")))
    (if (seq outside) 1 0)))

;; ── stats / layout / minter / census ───────────────────────────────────────────────────────────────────────────

(defn- walk-files "every file under d as [parent-dir-name name size]" [d]
  (mapcat (fn [f] (let [p (join-path d f)]
                    (if (dir? p) (walk-files p)
                        (let [r (wasi/path-filestat p)] [[(subs d (inc (last-index-of-byte d 47))) f (if (number? r) 0 (u64-at r 32))]]))))
          (or (list-dir d) [])))

(defn- round-half-even "n/d rounded to an integer, ties to even (Python's format of a float that is exactly a tie)" [n d]
  (let [q (quot n d) r (- n (* q d))] (cond (> (* 2 r) d) (inc q) (< (* 2 r) d) q (odd? q) (inc q) :else q)))

(defn stats
  "records.py stats <root> [names…]: files, bytes, per def -> 0"
  [root names]
  (let [defs (all-defs root)
        defs (if (seq names) (let [want (set names)] (filterv (fn [[_ _ raw]] (contains? want (:name (read-record raw)))) defs)) defs)
        nd (count defs)
        [files tot by] (reduce (fn [[files tot by] [pd f sz]]
                                 (let [ext (cond (= pd "built") "stamp" (>= (last-index-of-byte f 46) 0) (subs f (inc (last-index-of-byte f 46))) :else f)
                                       [c b] (get by ext [0 0])]
                                   [(inc files) (+ tot sz) (assoc by ext [(inc c) (+ b sz)])]))
                               [0 0 {}] (mapcat (fn [[_ d _]] (walk-files d)) defs))
        dn (max 1 nd)
        tenths (round-half-even (* 10 files) dn)
        pad-l (fn [s w] (cat* (b/join-bytes (repeat (max 0 (- w (count s))) " ")) s))
        pad-r (fn [s w] (cat* s (b/join-bytes (repeat (max 0 (- w (count s))) " "))))]
    (println (cat* "RECORDS-STATS: definitions " (str nd) " · files " (str files) " · bytes " (str tot) " · per def " (str (round-half-even tot dn)) " B · "
                   (str (quot tenths 10)) "." (str (rem tenths 10)) " files"))
    (doseq [k (sort-strs (vec (keys by)))]
      (let [[c b] (get by k)] (println (cat* "  " (pad-r k 7) " files " (pad-l (str c) 6) " bytes " (pad-l (str b) 10)))))
    0))

(defn layout
  "records.py layout <root>: every record's `layout` line recomputed from its modules (the census rule) -> 0"
  [root]
  (let [[n changed]
        (reduce (fn [[n changed] [_ d raw]]
                  (let [r (read-record raw)]
                    (if (contains? kernel-links (:link r))
                      [n changed]
                      (let [offs (reduce (fn [o m] (mem-offsets (or (read-bytes (join-path d (get m "file"))) "") o)) #{} (:mods r))
                            tag (cat* "layout " (layout-family offs))
                            ls (filterv (fn [l] (> (count l) 0)) (lines raw))
                            at (keep-indexed (fn [i l] (when (starts? l "layout ") i)) ls)
                            ls (if (seq at)
                                 (vec (keep-indexed (fn [i l] (cond (= i (first at)) tag (some (fn [j] (= j i)) (rest at)) nil :else l)) ls))
                                 (let [k (or (first (keep-indexed (fn [i l] (when (starts? l "minter ") i)) ls)) (count ls))]
                                   (vec (concat (subvec ls 0 k) [tag] (subvec ls k)))))
                            new (b/join-bytes (mapcat (fn [l] [l "\n"]) ls))]
                        (if (not= new raw)
                          (do (write-bytes! (join-path d "record") new) [(inc n) (inc changed)])
                          [(inc n) changed])))))
                [0 0] (all-defs root))]
    (println (cat* "RECORDS-LAYOUT: " (str n) " records · " (str changed) " rewritten"))
    0))

(defn minter
  "records.py minter <root> <sha|unknown>: a `minter` line on every record that has none -> 0"
  [root m]
  (let [[n changed] (reduce (fn [[n changed] [_ d raw]]
                              (if (nil? (parse-minter (lines raw)))
                                (do (write-bytes! (join-path d "record") (cat* raw "minter " m "\n")) [(inc n) (inc changed)])
                                [(inc n) changed]))
                            [0 0] (all-defs root))]
    (println (cat* "RECORDS-MINTER: " (str n) " records · " (str changed) " given minter " m))
    0))

(defn- mem-offset-counts
  "records.py mem_offsets: {offset immediate: its load / store instruction count} over a module, added to acc"
  [s acc]
  (if (= (count s) 0)
    acc
    (reduce (fn [acc [id a e]]
              (if (not= id 10) acc
                  (each-body s a e
                             (fn [acc _ is be]
                               (loop [p is acc acc]
                                 (if (>= p be) acc
                                     (let [op (.charCodeAt s p) q (step s p)
                                           o (cond (and (>= op 0x28) (<= op 0x3e)) (wasm/uleb s (wasm/leb-end s (inc p)))
                                                   (= op 0xfe) (let [sub (wasm/uleb s (inc p)) r (wasm/leb-end s (inc p))]
                                                                 (when (not= sub 3) (wasm/uleb s (wasm/leb-end s r))))
                                                   :else nil)]
                                       (recur q (if (nil? o) acc (assoc acc o (inc (get acc o 0)))))))))
                             acc)))
            acc (sections s))))

(defn census
  "records.py census <root>: THE LAYOUT-CONSTANT CENSUS — per immediate its instructions and modules, per family its
   modules and records -> 0"
  [root]
  (let [st (reduce
            (fn [st [_ d raw]]
              (let [r (read-record raw)
                    [st roffs]
                    (reduce (fn [[st roffs] m]
                              (let [o (mem-offset-counts (or (read-bytes (join-path d (get m "file"))) "") {})
                                    st (update st :nmod inc)]
                                (if (empty? o)
                                  [st roffs]
                                  (let [st (-> st (update :nmem inc) (update :nins + (reduce + (vals o)))
                                               (update :nzv + (if (some (fn [k] (and (not= k 0) (contains? layout-value k))) (keys o)) 1 0)))
                                        st (reduce (fn [st [k v]] (-> st (update-in [:imm-i k] (fnil + 0) v) (update-in [:imm-m k] (fnil inc 0)))) st o)
                                        roffs (reduce (fn [ro [k v]] (assoc ro k (+ (get ro k 0) v))) roffs o)
                                        st (if (some (fn [k] (contains? layout-value k)) (keys o)) (update-in st [:fam-m "value"] inc) st)
                                        st (if (some (fn [k] (contains? layout-collection k)) (keys o)) (update-in st [:fam-m "collection"] inc) st)]
                                    [st roffs]))))
                            [(update st :nrec inc) {}] (:mods r))
                    tag (layout-family (set (keys roffs)))
                    st (update-in st [:fam-r tag] (fnil inc 0))
                    st (if (starts? tag "value collection") (update st :both conj (:name r)) st)]
                (if (= tag "none") (update st :none inc) st)))
            {:imm-i {} :imm-m {} :nmod 0 :nmem 0 :nins 0 :fam-m {"value" 0 "collection" 0} :fam-r {} :both [] :none 0 :nrec 0 :nzv 0}
            (all-defs root))
        imms (b/sort-ints (vec (keys (:imm-i st))))
        fr (:fam-r st)
        sum-of (fn [fam] (reduce + (keep (fn [[t c]] (when (some (fn [x] (= x fam)) (fields t)) c)) fr)))]
    (println (cat* "LAYOUT-CENSUS: records " (str (:nrec st)) " · modules " (str (:nmod st)) " · with a load or store " (str (:nmem st))
                   " · load/store instructions " (str (:nins st)) " · distinct immediates " (str (count imms))))
    (doseq [k imms]
      (println (cat* "LAYOUT-IMM " (str k) " " (cond (contains? layout-value k) "value" (contains? layout-collection k) "collection" :else "OTHER")
                     ": instructions " (str (get (:imm-i st) k)) " · modules " (str (get (:imm-m st) k)))))
    (println (cat* "LAYOUT-MODULES: value " (str (get (:fam-m st) "value")) " (a nonzero value offset " (str (:nzv st)) ") · collection "
                   (str (get (:fam-m st) "collection"))))
    (println (cat* "LAYOUT-RECORDS: value " (str (sum-of "value")) " · collection " (str (sum-of "collection")) " · both " (str (count (:both st)))
                   " · none " (str (:none st)) " · per tag "
                   (b/join-bytes (interpose " · " (map (fn [t] (cat* "\"" t "\" " (str (get fr t)))) (sort-strs (vec (keys fr))))))))
    (doseq [n (:both st)] (println (cat* "LAYOUT-BOTH " n)))
    0))

;; ── kernel-records: THE FOLD's records for one kernel port (toolchain/kernel-records) ─────────────────────────

(defn- edn-ws? [c] (or (= c 32) (= c 9) (= c 13) (= c 10) (= c 44)))

(defn- edn-read
  "toolchain/kernel-records `edn`: the EDN subset the port's data defs use at t[i:] -> [value end]; a string is
   [:str bytes] (each `\\\\x` read as x), a vector [:vec items], a map [:map [[k v] …]], an integer a number, nil nil,
   a keyword [:str \":k\"]"
  [t i]
  (let [n (count t)
        i (loop [i i] (cond (>= i n) i
                            (= (.charCodeAt t i) 59) (recur (loop [i i] (if (and (< i n) (not= (.charCodeAt t i) 10)) (recur (inc i)) i)))
                            (edn-ws? (.charCodeAt t i)) (recur (inc i))
                            :else i))
        c (.charCodeAt t i)]
    (cond
      (= c 34)
      (loop [j (inc i) parts [] st (inc i)]
        (let [x (.charCodeAt t j)]
          (cond (= x 34) [[:str (b/join-bytes (conj parts (subs t st j)))] (inc j)]
                (= x 92) (recur (+ j 2) (conj parts (subs t st j) (subs t (inc j) (+ j 2))) (+ j 2))
                :else (recur (inc j) parts st))))
      (or (= c 91) (= c 123))
      (let [close (if (= c 91) 93 125)
            [xs e] (loop [i (inc i) xs []]
                     (let [i (loop [i i] (if (or (edn-ws? (.charCodeAt t i))) (recur (inc i)) i))]
                       (if (= (.charCodeAt t i) close) [xs (inc i)]
                           (let [[v i] (edn-read t i)] (recur i (conj xs v))))))]
        [(if (= c 91) [:vec xs] [:map (mapv vec (partition 2 xs))]) e])
      :else
      (let [j (loop [j i] (if (and (< j n) (let [x (.charCodeAt t j)] (not (or (= x 32) (= x 9) (= x 13) (= x 10) (= x 44) (= x 91) (= x 93) (= x 123) (= x 125) (= x 40) (= x 41) (= x 34))))) (recur (inc j)) j))
            tok (subs t i j)]
        (cond (= tok "nil") [nil j]
              (starts? tok ":") [[:str tok] j]
              :else [(to-int tok) j])))))

(defn- edn-str "Python's '%s' of a data value" [v]
  (cond (nil? v) "None" (number? v) (str v) (= (first v) :str) (second v) :else (die 1 (cat* "kernel-records: no text for " (str v)))))

(defn- edn-items "a vector's or map's items (a map: its [k v] pairs)" [v] (if (nil? v) [] (second v)))

(defn- data-def
  "the quoted value of `(def <name> \"<doc>\" '<value>)` in the port's text, or nil"
  [t nm]
  (let [pat (cat* "\n(def " nm "\n") at (find-bytes t pat 0)]
    (when (>= at 0)
      (let [[_ i] (edn-read t (+ at (count pat)))
            i (loop [i i] (if (let [c (.charCodeAt t i)] (or (= c 32) (= c 9) (= c 13) (= c 10))) (recur (inc i)) i))]
        (when (not= (.charCodeAt t i) 39) (die 1 (cat* "(def " nm " …): its value is no quoted form")))
        (first (edn-read t (inc i)))))))

(defn- kv "a key-value pair: a map's [k v], or a two-item vector's items" [p] (if (keyword? (first p)) (second p) p))

(defn- guard-token [g]
  (if (or (number? g) (and (vector? g) (= (first g) :str)))
    (edn-str g)
    (b/join-bytes (interpose "," (map (fn [[k v]] (cat* (subs (edn-str k) 1) "=" (b/join-bytes (interpose "+" (map edn-str (edn-items v)))))) (edn-items g))))))

(defn- why-comment [w] (if (and (some? w) (> (count (edn-str w)) 0)) (cat* "  # " (edn-str w)) ""))

(defn- table-lines [t]
  (let [rows (data-def t "ground-rows")]
    (if (nil? rows)
      []
      (let [out (mapv (fn [r] (let [r (edn-items r) g (when (> (count r) 3) (nth r 3))]
                                (cat* "link ground " (edn-str (nth r 0)) " " (edn-str (nth r 1)) " " (edn-str (nth r 2))
                                      (if (nil? g) "" (cat* " " (guard-token g))) (why-comment (when (> (count r) 4) (nth r 4))))))
                      (edn-items rows))
            out (into out (map (fn [x] (let [[nm spec w] (edn-items x)] (cat* "link guard " (edn-str nm) " " (guard-token spec) (why-comment w))))
                               (edn-items (data-def t "ground-guards"))))
            legs (into {} (map (fn [p] (let [[k v] (kv p)] [(edn-str k) v])) (edn-items (data-def t "leg-names"))))
            out (into out (map (fn [p] (let [[k v] (kv p)] (cat* "link leg " (edn-str k) " " (edn-str v)))) (edn-items (get legs ":legs"))))
            out (into out (map (fn [p] (let [[k v] (kv p)] (cat* "link leg " (edn-str k) " " (edn-str v) " byname"))) (edn-items (get legs ":byname"))))
            out (into out (map (fn [p] (let [[k v] (kv p)] (cat* "link leg " (edn-str k) " " (edn-str v) " direct"))) (edn-items (get legs ":direct"))))]
        (doseq [l out] (when (contains-bytes? l "\n") (die 1 "kernel-records: a data line carries a newline")))
        out))))

(defn- str-end "toolchain/kernel-records string_end: the offset after the string whose quote is at p, or -1" [s p]
  (let [n (count s)] (loop [q (inc p)] (cond (>= q n) -1 (= (.charCodeAt s q) 92) (recur (+ q 2)) (= (.charCodeAt s q) 34) (inc q) :else (recur (inc q))))))

(defn- lstrip-cs "str.lstrip(' \\t\\r\\f\\v')" [s] (let [n (count s) i (loop [i 0] (if (and (< i n) (contains? #{32 9 13 12 11} (.charCodeAt s i))) (recur (inc i)) i))] (subs s i)))

(defn- roster-lines [vsdir]
  (let [paths ["src/vs/core_vars.vs" "src/vs/intern.vs"]
        [cvt ivt] (mapv (fn [p] (or (read-bytes (join-path vsdir p)) (die 1 (cat* "kernel-records: cannot read " p)))) paths)
        a (find-bytes cvt "(def core-var-table" 0) bb (find-bytes cvt "\n   ])" a)
        cv (vec (keep (fn [line] (let [q (- (count line) (count (lstrip-cs line)))]
                                   (when (and (< q (count line)) (= (.charCodeAt line q) 34))
                                     (let [e (str-end line q) rest (when (> e 0) (lstrip-cs (subs line e)))]
                                       (when (and (some? rest) (or (= rest "") (starts? rest ";"))) (subs line (inc q) (dec e)))))))
                      (lines (subs cvt a bb))))
        hexv* (fn [c] (cond (<= 48 c 57) (- c 48) (<= 97 c 102) (- c 87) (<= 65 c 70) (- c 55) :else -1))
        band (loop [from 0 out []]
               (let [m (find-bytes ivt "[\"" from)]
                 (if (< m 0) out
                     (let [e (str-end ivt (inc m))]
                       (if (< e 0) (recur (inc m) out)
                           (let [n (count ivt)
                                 k (loop [k e] (if (and (< k n) (contains? #{32 9 13 10 12 11} (.charCodeAt ivt k))) (recur (inc k)) k))
                                 v (when (and (< (inc k) n) (= (subs ivt k (+ k 2)) "0x"))
                                     (let [h (loop [h (+ k 2)] (if (and (< h n) (>= (hexv* (.charCodeAt ivt h)) 0)) (recur (inc h)) h))]
                                       (when (and (> h (+ k 2)) (< h n) (= (.charCodeAt ivt h) 93))
                                         (reduce (fn [v i] (+ (* 16 v) (hexv* (.charCodeAt ivt i)))) 0 (range (+ k 2) h)))))]
                             (recur (inc m) (if (and (some? v) (<= 1 v 255)) (conj out (subs ivt (+ m 2) (dec e))) out))))))))]
    (doseq [x (concat cv band)] (when (or (contains-bytes? x "\\") (contains-bytes? x " ")) (die 1 (cat* "kernel-records: a roster name carries an escape or a space: " x))))
    (when (or (< (count cv) 300) (< (count band) 200)) (die 1 (cat* "kernel-records: core-name roster too small: core_vars " (str (count cv)) ", band " (str (count band)))))
    (let [inb (set band) bs (sort-strs (vec inb)) rest (sort-strs (vec (remove inb (set (concat cv band)))))]
      (vec (concat (map (fn [p] (cat* "roster-source " p " sha256:" (sha (read-bytes (join-path vsdir p))))) paths)
                   (map (fn [x] (cat* "link roster " x " band")) bs)
                   (map (fn [x] (cat* "link roster " x)) rest))))))

(defn- unhex [h] (b/join-bytes (map (fn [i] (b/byte-str (+ (* 16 (hexv (.charCodeAt h (* 2 i)))) (hexv (.charCodeAt h (inc (* 2 i))))))) (range (quot (count h) 2)))))

(defn- export-of
  "the `:export \"x\"` of a defn's text (records.py's `\\(wasm/defn-? [^\\s{]+\\s+\\{[^{}]*?:export \"([^\"\\\\]+)\"`), or nil"
  [t]
  (let [n (count t)
        p (cond (starts? t "(wasm/defn- ") 12 (starts? t "(wasm/defn ") 11 :else -1)]
    (when (>= p 0)
      (let [ws? (fn [c] (or (= c 32) (<= 9 c 13)))
            e (loop [e p] (if (and (< e n) (not (ws? (.charCodeAt t e))) (not= (.charCodeAt t e) 123)) (recur (inc e)) e))
            w (loop [w e] (if (and (< w n) (ws? (.charCodeAt t w))) (recur (inc w)) w))]
        (when (and (> e p) (> w e) (< w n) (= (.charCodeAt t w) 123))
          (let [stop (loop [k (inc w)] (if (and (< k n) (not= (.charCodeAt t k) 123) (not= (.charCodeAt t k) 125)) (recur (inc k)) k))]
            (loop [from (inc w)]
              (let [i (find-bytes t ":export \"" from)]
                (when (and (>= i 0) (< i stop))
                  (let [s (+ i 9) q (loop [q s] (if (and (< q n) (not= (.charCodeAt t q) 34) (not= (.charCodeAt t q) 92)) (recur (inc q)) q))]
                    (if (and (> q s) (< q n) (= (.charCodeAt t q) 34)) (subs t s q) (recur (inc i)))))))))))))

(defn kernel-records
  "toolchain/kernel-records <port.vs> <ns> <plan-dir> <bodies> <minter-sha> <out-root>: one record a defn of the port
   (its k1.body) and the port's context record -> 0"
  [vsdir port ns plan bodies minter-sha root root-label]
  (when-not (and (= (count minter-sha) 64) (every? (fn [i] (let [c (.charCodeAt minter-sha i)] (or (<= 48 c 57) (<= 97 c 102)))) (range 64)))
    (die 1 (cat* "kernel-records: <minter-sha> must be the builder's full sha256 (64 hex), not '" minter-sha "'")))
  (let [src (or (read-bytes port) (die 1 (cat* "kernel-records: cannot read " port)))
        spans (mapv (fn [l] (mapv to-int (filterv (fn [x] (> (count x) 0)) (fields l)))) (text-lines (read-bytes (join-path plan "defns"))))
        ctx (or (read-bytes (join-path plan "context")) (die 1 "kernel-records: no context"))
        ks (reduce (fn [m l] (let [f (split-max l 32 3)] (if (= (first f) "K") (assoc m (to-int (nth f 1)) [(nth f 2) (unhex (nth f 3))]) m)))
                   {} (text-lines (read-bytes bodies)))
        _ (when (not= (count ks) (count spans)) (die 1 (cat* "kernel-records: bodies " (str (count ks)) ", defns " (str (count spans)))))
        rel (if (starts? port (cat* vsdir "/")) (subs port (inc (count vsdir))) (die 1 (cat* "kernel-records: " port " is outside " vsdir)))
        write (fn [name span-bytes body link ctx-text data]
                (let [d (join-path root (cat* (esc ns) "/" (esc name)))]
                  (mkdirs! d)
                  (when (some? body) (write-bytes! (join-path d "k1.body") body))
                  (when (some? ctx-text) (write-bytes! (join-path d "context") ctx-text))
                  (write-bytes! (join-path d "record")
                                (b/join-bytes (mapcat (fn [l] [l "\n"])
                                                      (concat ["vs-record 1" (cat* "name " ns "/" name) (cat* "source " rel)
                                                               (cat* "span sha256:" (sha span-bytes) " " (str (count span-bytes)))]
                                                              (when (some? body) [(cat* "module kbody k1.body sha256:" (sha body) " " (str (count body)) " mode=k1")])
                                                              (when (some? ctx-text) [(cat* "module kcontext context sha256:" (sha ctx-text) " " (str (count ctx-text)))
                                                                                      (cat* "port sha256:" (sha src))])
                                                              [link] data ["layout kernel" (cat* "minter " minter-sha)]))))))]
    (doseq [[k [s e]] (map-indexed vector spans)]
      (let [[name body] (get ks k) text (subs src s e) pre (subs text 0 (min (count text) (+ (count name) 40)))]
        ;; records.py's assert, as Python groups it: (starts and ` name `) or ` name\n`
        (when-not (or (and (starts? text "(wasm/defn") (contains-bytes? pre (cat* " " name " "))) (contains-bytes? pre (cat* " " name "\n")))
          (die 1 (cat* "kernel-records: defn " (str k) " span does not name " name)))
        (let [ex (export-of text)]
          (write name text body "link kernel   # a kernel port defn: the bake places its body in its port module (kernel-assemble)" nil
                 (if ex [(cat* "link export \"" ex "\"")] [])))))
    (write "module-form" ctx nil "link kernel-context   # the module items every defn body of this port is written against" ctx
           (vec (concat (table-lines src) (if (= ns "vs.kernel.wasm.vars") (roster-lines vsdir) []))))
    (let [nsd (join-path root (esc ns))
          keep (conj (set (map (fn [k] (esc (first (get ks k)))) (range (count spans)))) (esc "module-form"))
          gone (sort-strs (vec (filter (fn [x] (and (not (contains? keep x)) (exists? (join-path (join-path nsd x) "record")))) (or (list-dir nsd) []))))]
      (doseq [x gone] (rm-tree! (join-path nsd x)))
      (println (cat* "KERNEL-RECORDS: " ns " " (str (count spans)) " defns + context · " root-label
                     (if (seq gone) (cat* " · removed " (str (count gone)) ": " (b/join-bytes (interpose " " gone))) "")))
      0)))

;; ── TYPES AS FACTS: the coverage census (U1 §2.6, §5) ─────────────────────────────────────────────────────────────

(defn- type-reason-head
  "the head of an Any text's reason: [:any :eval] -> :eval, [:any [:no-summary \"x\"]] -> [:no-summary; nil for a typed text"
  [t]
  (when (starts? t "[:any ")
    (let [x (subs t 6)
          e (loop [i 0] (if (and (< i (count x)) (let [c (.charCodeAt x i)] (and (not= c 32) (not= c 93)))) (recur (inc i)) i))]
      (subs x 0 e))))

(defn types-census
  "the records tool's `types` verb: RECORDS-TYPES: definitions <n> · typed <t> · any <a> · missing <m>, then one
   RECORDS-TYPES-WHY <reason-head> <count> per Any reason (byte order) -> 1 when a record whose source is a corpus file
   has no type line (closures, rest arms and kernel-port records carry none and are not counted), else 0;
   corpus-only: count only the corpus files' records"
  [vsdir root corpus-only]
  (reset! vs-dir vsdir)
  (let [corpus (set corpus-order)
        st (reduce (fn [st [_ _ raw]]
                     (let [r (read-record raw) nm (or (:name r) "") src (or (:source r) "")
                           def? (and (not (contains? kernel-links (:link r))) (not (rest-arm? nm))
                                     (< (find-bytes nm "/clo-" 0) 0) (not (starts? src "src/vs/kernel/")))
                           in? (contains? corpus src)]
                       (if (or (not def?) (and corpus-only (not in?)))
                         st
                         (let [t (:type r) h (when (some? t) (type-reason-head t))
                               st (update st :n inc)]
                           (cond (nil? t) (if in? (update st :missing inc) st)
                                 (nil? h) (update st :typed inc)
                                 :else (-> st (update :any inc) (update :why (fn [w] (assoc w h (inc (get w h 0)))))))))))
                   {:n 0 :typed 0 :any 0 :missing 0 :why {}} (all-defs root))]
    (println (cat* "RECORDS-TYPES: definitions " (str (:n st)) " · typed " (str (:typed st)) " · any " (str (:any st))
                   " · missing " (str (:missing st))))
    (doseq [h (sort-strs (vec (keys (:why st))))]
      (println (cat* "RECORDS-TYPES-WHY " h " " (str (get (:why st) h)))))
    (if (> (:missing st) 0) 1 0)))
