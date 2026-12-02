(ns vs.toolchain.records
  "vs.toolchain.records — THE RECORDS TOOL in the language (docs/build-as-library.md change list item 8, §8 its ledger):
   the verbs of toolchain/records.py ported one at a time, each held byte-identical to the Python's output on this tree
   before the next, as a library a build program calls in-process and as the tool toolchain/records.vs. records.py is
   deleted (John, 2026-12-01: the Python records tool is never run again); its header, the layout's specification, is
   kept below. Every decision — what a definition's records are, which constants are leaves, what each depends on,
   every address — is THE SESSION's (or THE LINK's); this file only re-encodes them.

   THE LAYOUT (no file is shared by two definitions; no index file exists):
     <root>/<ns>/<def>/        one directory per definition; <ns> and <def> are the name's two halves, percent-escaped
                               (bytes outside [a-z0-9._-] as %XX, a leading '.' too) — case-safe, portable, injective
       record                  text: the definition's identity, source, span digest, modules (role, digest, bytes,
                               kind, closure row), each module's leaves in order, its link class (drop-hc)
       deps                    text: THE SESSION's dependency record — every var its IR reads (ses_deps), one a line,
                               sorted (the entry's own keep/leave-out is session history, so it is not written)
       built/<dep>@<digest12>  empty files, one per dependency that has a record here: the digest of that dependency's
                               `record` file (record-digest: its provenance lines left out) this record was compiled
                               against (a STAMP — a name, not content, so concurrent updates merge as add / delete pairs)
       <role>.wasm             a module in CANONICAL form: every leaf `i32.const <address>` is `global.get <k>` of an
                               imported i32 global in module `l` NAMED BY THE LEAF'S NAME BYTES (the record's leaf
                               order), the `vs.pos` section left out — so the bytes are the same whichever session
                               compiled it and wherever the def sits in its file. No <role>.cwasm: never in git.
       pos                     text: the module's `vs.pos` marks, lines relative to the form's first line (debug only)
   `write` does not stamp (`stamps` is the final pass over the whole tree); a unit with no name (an unnamed kind-0
   whole-program form) gets no directory — it is counted and reported.

   Every verb is ported, each byte-identical to records.py on this tree when it was ported (docs/build-as-library.md
   §8): `check` (THE PROVENANCE RULE: span, stamps, layout, minter — stale / doubled, each with its reason), `write`,
   `stamps`, `linkstream` (THE BUILDER LINK's stream from the tree alone: one run per corpus file in the corpus order,
   the file's definitions in source order, every record carried — drop-hc records with their modules), `evestream`
   (eve's records as one run), `bundle` (THE INSTALL's input, boot.vs ses_install, \"VSRB\" 1), `stream`,
   `closure`/`keepset` (THE SELECTION CLOSURE), `restream`, `seal`, `verify`, `stats`, `census` (THE LAYOUT-CONSTANT
   CENSUS), `layout`, `family`, `minter`, `kernel-records`; and, since records.py's deletion, check-artifact-freshness's
   `defdrift` and `perturb-form`. Each verb prints its report lines to *out* and answers its exit code; a refusal
   throws ex-info {:records/exit 1} whose message is records.py's SystemExit text.

   Paths are absolute: the root, the out dir, and `vs-dir` — the ValueScript tree a record's `source` is read against
   (records.py's VSDIR). Names are byte strings and are only ever joined by vs.toolchain.bytes/join-bytes: a record's
   name may begin with the byte 0x01 (a rest arm's `\\x01va<ns>/<name>`), which `str` does not carry as a piece
   (merge2.vs stream-bytes)." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sha256 :as h]
            [vs.toolchain.scan :as scan]
            [vs.toolchain.wasm :as wasm]))

(b/init-bytes!)

(defn cat*
  "the byte strings given, one after another, in one leaf (vs.toolchain.bytes/join-bytes of them). Two to four parts are
   put into the leaf directly — MEASURED (bench/perfc/records-speed/micro3.vs, 2026-12-02, wasmtime): a three-part
   join-bytes 16.3 us (its reduces over the rest seq), the leaf and three puts 4.8 us"
  ([] (b/join-bytes []))
  ([a] (b/join-bytes [a]))
  ([a x] (let [out (b/leaf (+ (count a) (count x)))] (b/put-str out (b/put-str out 0 a) x) out))
  ([a x y] (let [out (b/leaf (+ (count a) (count x) (count y)))] (b/put-str out (b/put-str out (b/put-str out 0 a) x) y) out))
  ([a x y z] (let [out (b/leaf (+ (count a) (count x) (count y) (count z)))]
               (b/put-str out (b/put-str out (b/put-str out (b/put-str out 0 a) x) y) z) out))
  ([a x y z & more] (b/join-bytes (list* a x y z more))))

(defn- join-vec
  "the byte strings of the vector v, one after another, in one leaf (join-bytes of a vector, by index: no seq is walked)"
  [v]
  (let [n (count v)
        total (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (count (nth v i)))) s))
        out (b/leaf total)]
    (loop [i 0 p 0] (when (< i n) (recur (inc i) (b/put-str out p (nth v i)))))
    out))

;; ── THE TABLE: one thread's open-addressing hash table on two arrays ──────────────────────────────────────────────
;; A ThreadUnsafe table (CLAUDE.md rule 12: what one thread holds and never shares carries the name): a verb's own
;; index — a definition's number by its directory, a memo by name — built and read by the one thread running the verb
;; and dropped with it; no value is reachable from it but the keys and values it was given. MEASURED
;; (bench/perfc/records-speed/micro3.vs, 2026-12-02, wasmtime, 20,000 names): a get 2.2 us; a persistent map's assoc
;; 41.7 us, an atom's swap! assoc 43 us, a set's conj 36 us. [keys values mask count] in one 4-slot array; a key is
;; never nil; the capacity is a power of two kept above twice the count.

(defn- thread-unsafe-table
  "an empty table sized for about n keys"
  [n]
  (let [cap (loop [c 16] (if (< c (* 2 n)) (recur (* 2 c)) c)) t (make-array 4)]
    (aset t 0 (make-array cap)) (aset t 1 (make-array cap)) (aset t 2 (dec cap)) (aset t 3 0)
    t))

(defn- tu-slot [ks mask k]
  (loop [i (bit-and (hash k) mask)]
    (let [x (aget ks i)] (if (or (nil? x) (= x k)) i (recur (bit-and (inc i) mask))))))

(defn- tu-has? "is k a key of t" [t k] (some? (aget (aget t 0) (tu-slot (aget t 0) (aget t 2) k))))

(defn- tu-get "k's value in t, or nil" [t k]
  (let [ks (aget t 0) i (tu-slot ks (aget t 2) k)] (when (some? (aget ks i)) (aget (aget t 1) i))))

(declare tu-put!)

(defn- tu-grow! [t]
  (let [ks (aget t 0) vs (aget t 1) n (alength ks) n2 (* 2 n)]
    (aset t 0 (make-array n2)) (aset t 1 (make-array n2)) (aset t 2 (dec n2)) (aset t 3 0)
    (dotimes [i n] (let [k (aget ks i)] (when (some? k) (tu-put! t k (aget vs i)))))))

(defn- tu->map "the table's entries as a persistent map (for a small table: a report's counts)" [t]
  (let [ks (aget t 0) vs (aget t 1) n (alength ks)]
    (loop [i 0 m {}] (if (< i n) (recur (inc i) (let [k (aget ks i)] (if (some? k) (assoc m k (aget vs i)) m))) m))))

(defn- tu-put! "k -> v in t; t" [t k v]
  (let [ks (aget t 0) i (tu-slot ks (aget t 2) k)]
    (if (some? (aget ks i))
      (aset (aget t 1) i v)
      (do (aset ks i k) (aset (aget t 1) i v) (aset t 3 (inc (aget t 3)))
          (when (> (* 2 (aget t 3)) (alength ks)) (tu-grow! t))))
    t))

(def ^:private trace? (some? (System/getenv "VS_RECORDS_TRACE")))
(def ^:private t0 (System/currentTimeMillis))
(defn- trace "a phase's elapsed milliseconds on stderr, under VS_RECORDS_TRACE" [msg]
  (when trace? (binding [*out* *err*] (println (str "RECORDS-TRACE " (- (System/currentTimeMillis) t0) " ms " msg)))))

(def ^:private prof (atom {}))
(def ^:private plast (atom 0))
(defn- pm "under VS_RECORDS_TRACE: the milliseconds since the last mark, added to label k (a phase profile)" [k]
  (when trace? (let [t (System/currentTimeMillis)] (swap! prof update k (fn [v] (+ (or v 0) (- t @plast)))) (reset! plast t))))
(defn- pm-report [] (when trace? (binding [*out* *err*] (doseq [[k v] (sort-by (fn [[_ v]] (- v)) @prof)] (println (str "RECORDS-PROF " k " " v " ms"))))))
;; under VS_RECORDS_TRACE, a step inside a per-record loop: the ms since the last sub! added to slot k (an int-array
;; add and an atom reset, not pm's swap! of a map — cheap enough to call a few times a record)
(def ^:private sub-ms (int-array 16))
(def ^:private sub-last (atom 0))
(defn- sub! [k]
  (when trace? (let [t (System/currentTimeMillis)] (aset sub-ms k (+ (aget sub-ms k) (- t @sub-last))) (reset! sub-last t))))
(defn- sub-report [labels]
  (when trace? (binding [*out* *err*] (dotimes [k (count labels)] (println (str "RECORDS-SUB " (nth labels k) " " (aget sub-ms k) " ms"))))))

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
  (loop [cookie 0 acc (transient [])]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (if (= cookie 0) nil (persistent! acc))
        (let [n (count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (subs r (+ k 24) (+ k 24 nl))]
                                (recur (+ k 24 nl) (if (or (= nm ".") (= nm "..")) acc (conj! acc nm)) (u64-at r k)))))))]
          (if (or (< n 16384) (nil? c)) (persistent! acc) (recur c acc)))))))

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
  ;; built transient: a conj! 0.9 us against a vector conj's 7.4 (bench/perfc/records-speed/micro2.vs, 2026-12-02)
  (let [sep (b/byte-str c) n (count s)]
    (loop [st 0 out (transient [])]
      (let [i (find-bytes s sep st)]
        (if (< i 0) (persistent! (conj! out (subs s st n))) (recur (inc i) (conj! out (subs s st i))))))))

(defn lines [s] (split-at-byte s 10))

(defn text-lines
  "a text file's lines as Python iterates them, newline stripped (a final newline ends the last line); [] for nil"
  [s]
  (if (nil? s) [] (let [ls (lines s)] (if (= (peek ls) "") (pop ls) ls))))
(defn fields [l] (split-at-byte l 32))

(defn starts? [s p] (let [n (count p)] (and (>= (count s) n) (= (subs s 0 n) p))))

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

(defn- safe-run
  "the first position at or after i of a byte esc escapes (outside [a-z0-9._-]), else n — the typed loop"
  [s i n]
  (let [n (+ n 0)]
    (loop [i (+ i 0)]
      (if (>= i n)
        n
        (cond (< (.charCodeAt s i) 45) i
              (< (.charCodeAt s i) 47) (recur (+ i 1))          ;; - .
              (< (.charCodeAt s i) 48) i
              (< (.charCodeAt s i) 58) (recur (+ i 1))          ;; 0-9
              (< (.charCodeAt s i) 95) i
              (< (.charCodeAt s i) 96) (recur (+ i 1))          ;; _
              (< (.charCodeAt s i) 97) i
              (< (.charCodeAt s i) 123) (recur (+ i 1))         ;; a-z
              :else i)))))

(declare esc-from)

(defn esc
  "records.py esc: each byte outside [a-z0-9._-] (and a leading `.`) as %xx. A name with nothing to escape is returned
   as it is, and an escaped one is joined from its runs (MEASURED 2026-11-24: the per-byte join cost 0.2 ms a name —
   stamps' 80,301 dependency lines spent 22 s in it)"
  [s]
  ;; the run of safe bytes from 0 in the typed loop (vs.toolchain.scan's shape: < tests only); a name that is all safe
  ;; bytes, past a leading `.`, is returned with no other work (MEASURED before, 2026-12-01, bench/perfc/records-speed/
  ;; phases.vs: 70 us a name, this loop's and / or / = tests on the boxed path every byte)
  (let [n (count s)
        i0 (if (< n 1) 0
               (if (< (.charCodeAt s 0) 46) 0 (if (< (.charCodeAt s 0) 47) 0 (safe-run s 0 n))))]
    (if (>= i0 n)
      s
      (esc-from s i0 n))))

(defn- esc-from
  "esc of s from byte i0 on, the bytes before it safe"
  [s i0 n]
  (let []
    (loop [i i0 st 0 parts nil]
      (if (>= i n)
        (if (nil? parts) s (b/join-bytes (conj parts (subs s st n))))
        (let [c (.charCodeAt s i)]
          (if (and (or (and (<= 97 c) (<= c 122)) (and (<= 48 c) (<= c 57)) (= c 46) (= c 95) (= c 45)) (not (and (= i 0) (= c 46))))
            (recur (inc i) st parts)
            ;; a byte >= 0x80 is a Latin-1 code point to records.py, which escapes its UTF-8 encoding (two bytes)
            (recur (inc i) (inc i) (if (< c 128)
                                     (conj (conj (or parts []) (subs s st i)) (aget pct c))
                                     (conj (conj (conj (or parts []) (subs s st i)) (aget pct (+ 0xc0 (quot c 64)))) (aget pct (+ 0x80 (rem c 64))))))))))))

(defn- hexv [c] (cond (and (<= 48 c) (<= c 57)) (- c 48) (and (<= 97 c) (<= c 102)) (- c 87) :else -1))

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

(def ^:private provenance ["layout " "minter " "order "])
(def ^:private provenance-nl ["\nlayout " "\nminter " "\norder "])   ;; each prefix after a newline, built once

(defn- provenance-cuts
  "the [start end) ranges record_digest leaves out: each line that starts with a provenance prefix, with the newline
   that joins it to the line before (the first line: itself alone — record-digest then drops the newline the cut
   leaves first), by byte search"
  [raw]
  (let [n (count raw)
        first-cut (when (some (fn [k] (starts? raw k)) provenance)
                    (let [e (find-bytes raw "\n" 0)] [0 (if (< e 0) n e)]))]
    (reduce (fn [cuts pat]
              (loop [p 0 cuts cuts]
                (let [i (find-bytes raw pat p)]
                  (if (< i 0) cuts
                      (let [e (find-bytes raw "\n" (inc i)) e (if (< e 0) n e)]
                        (recur e (conj cuts [i e])))))))
            (if first-cut [first-cut] []) provenance-nl)))

(defn record-digest
  "sha256 of a `record` file's bytes with its provenance lines left out (the stamps' and seals' digest)"
  [raw]
  (let [cuts (provenance-cuts raw)]
    (if (empty? cuts)
      (sha raw)
      (let [cuts (b/sort-by-index (fn [x y] (< (first x) (first y))) cuts)
            [parts p] (reduce (fn [[parts p] [s e]] [(if (> s p) (conj parts (subs raw p s)) parts) (if (> e p) e p)]) [[] 0] cuts)]
        (let [out (join-vec (conj parts (subs raw p)))]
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

(defn- parse-module [l]
  ;; a line with one or two key=value fields (17,556 of the tree's 24,759 module lines: `kind`, `mode`, `kind arity`)
  ;; is one map literal; MEASURED before (2026-12-02, micro.vs): the literal of two keys and an assoc a field, 40 us each
  (let [f (fields l) n (count f)
        kv (fn [x] (let [i (index-of-byte x 61 0) k (subs x 0 i) v (subs x (inc i))] [k (if (contains? int-keys k) (parse-int v) v)]))
        plain? (fn [k] (and (not= k "role") (not= k "file")))]
    (cond
      (= n 6) (let [[k v] (kv (nth f 5))] (if (plain? k) {"role" (nth f 1) "file" (nth f 2) k v} (assoc {"role" (nth f 1) "file" (nth f 2)} k v)))
      (= n 7) (let [[k v] (kv (nth f 5)) [k2 v2] (kv (nth f 6))]
                (if (and (plain? k) (plain? k2) (not= k k2))
                  {"role" (nth f 1) "file" (nth f 2) k v k2 v2}
                  (assoc (assoc {"role" (nth f 1) "file" (nth f 2)} k v) k2 v2)))
      :else
      (reduce (fn [m x] (let [[k v] (kv x)] (assoc m k v)))
              {"role" (nth f 1) "file" (nth f 2)} (drop 5 f)))))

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

(defn read-record
  "a record file's text -> {:name :source :span :link :layout :order :mods [{…}] :raw} — line by line by position:
   a leaf line (more than half of a record's lines) is only stepped over; the leaves are parsed when first asked for
   ((leaves-of r role), once a record). MEASURED 2026-11-24: the vector-of-lines parse cost 14.3 s over the tree's
   15,261 records"
  [raw]
  (let [n (count raw) lt (atom nil)]
    (loop [p 0 name nil source nil span nil order nil link nil layout nil mods [] l0 -1 l1 -1]
      (if (>= p n)
        {:name name :source source :span span :order order :link link :layout layout :mods mods :raw raw :lrange [l0 l1] :lt lt}
        (let [e (line-end raw p n) c (.charCodeAt raw p)]
          (cond
            (and (= c 108) (at? raw p "leaf ")) (recur (inc e) name source span order link layout mods (if (< l0 0) p l0) e)
            (or (= c 109) (= c 110) (= c 115) (= c 111) (= c 108))
            ;; by the line's first two bytes, then its one prefix (a line of none of them is stepped over)
            (let [c2 (if (< (inc p) n) (.charCodeAt raw (inc p)) 0)]
              (cond
                (and (= c 109) (= c2 111) (at? raw p "module ")) (recur (inc e) name source span order link layout (conj mods (parse-module (subs raw p e))) l0 l1)
                (and (= c 110) (= c2 97) (at? raw p "name ")) (recur (inc e) (subs raw (+ p 5) e) source span order link layout mods l0 l1)
                (and (= c 115) (= c2 111) (at? raw p "source ")) (recur (inc e) name (field1 (subs raw p e)) span order link layout mods l0 l1)
                (and (= c 115) (= c2 112) (at? raw p "span ")) (recur (inc e) name source (field1 (subs raw p e)) order link layout mods l0 l1)
                (and (= c 111) (= c2 114) (at? raw p "order ")) (recur (inc e) name source span (parse-int (field1 (subs raw p e))) link layout mods l0 l1)
                (and (= c 108) (= c2 105) (at? raw p "link ")) (recur (inc e) name source span order (or link (field1 (subs raw p e))) layout mods l0 l1)
                (and (= c 108) (= c2 97) (at? raw p "layout ")) (recur (inc e) name source span order link (subs raw (+ p 7) e) mods l0 l1)
                (and (= (- e p) 4) (at? raw p "name")) (recur (inc e) "" source span order link layout mods l0 l1)
                (and (= (- e p) 6) (at? raw p "layout")) (recur (inc e) name source span order link "" mods l0 l1)
                :else (recur (inc e) name source span order link layout mods l0 l1)))
            :else (recur (inc e) name source span order link layout mods l0 l1)))))))

(defn- read-head
  "a record's head lines -> {:name :source :span :order}, read up to its first `module` or `leaf` line (record-text and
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
  (persistent!
   (reduce (fn [out ns]
             (let [nd (join-path root ns)]
               (if (or (starts? ns ".") (not (dir? nd)))
                 out
                 (reduce (fn [out n]
                           (let [d (join-path nd n) raw (read-bytes (join-path d "record"))]
                             (if (nil? raw) out (conj! out [(cat* ns "/" n) d raw]))))
                         (do (trace (str "list " ns)) out) (sort-strs (or (list-dir nd) []))))))
           (transient []) (sort-strs (or (list-dir root) [])))))

;; ── the source's forms (records.py split_forms: THE SESSION's ses_scan rules, simplified) ────────────────────────

(def ^:private alnum-extra
  ;; the bytes >= 0x80 Python's chr(c).isalnum() accepts (records.py reads a source's bytes as Latin-1 code points)
  #{170 178 179 181 185 186 188 189 190})

(defn- alnum? [c]
  (or (and (<= 48 c) (<= c 57)) (and (<= 65 c) (<= c 90)) (and (<= 97 c) (<= c 122)) (contains? alnum-extra c)
      (and (>= c 192) (not= c 215) (not= c 247))))

(defn- space? [c] (or (and (<= 9 c) (<= c 13)) (and (<= 28 c) (<= c 32)) (= c 133) (= c 160)))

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

(defn- split-forms
  "the top-level form spans of a source as [[start end] …] (records.py split_forms, byte for byte): a `;` skips to the
   newline; a string runs to its closing quote (a backslash takes the byte after it); a `\\` char takes the alphanumeric
   bytes after the byte it escapes; brackets count depth; at depth 0 a string, a char or a closing bracket ends a form,
   whitespace or a comma ends an atom. A form opened at depth 0 is crossed by form-end, typed; this loop walks only
   the bytes between forms. MEASURED (bench/perfc/records-speed/micro13.vs, 2026-12-01, the 165 sources the tree's records
   name, 15.8 MB): 24,690 ms a byte at a time, 701 ms with form-end; the spans identical"
  [t]
  (let [n (count t)]
    (loop [i 0 depth 0 start -1 out (transient [])]
      (if (>= i n)
        (persistent! (if (>= start 0) (conj! out [start n]) out))
        (let [c (.charCodeAt t i)]
          (cond
            (= c 0x3b) (recur (let [j (find-bytes t "\n" i)] (if (< j 0) n j)) depth start out)
            (= c 0x22)
            (let [s (if (< start 0) i start)
                  e (+ 1 (loop [q (+ i 1)]
                           (if (>= q n) q
                               (let [d (.charCodeAt t q)] (cond (= d 0x22) q (= d 0x5c) (recur (+ q 2)) :else (recur (+ q 1)))))))]
              (if (= depth 0) (recur e depth -1 (conj! out [s (min e n)])) (recur e depth s out)))
            (= c 0x5c)
            (let [s (if (< start 0) i start)
                  e (loop [q (+ i 2)] (if (and (< q n) (alnum? (.charCodeAt t q))) (recur (+ q 1)) q))]
              (if (= depth 0) (recur e depth -1 (conj! out [s (min e n)])) (recur e depth s out)))
            (or (= c 0x28) (= c 0x5b) (= c 0x7b))
            (if (= depth 0)
              (let [s (if (< start 0) i start) e (scan/form-end t n (+ i 1) 1)] (recur e 0 -1 (conj! out [s e])))
              (recur (+ i 1) (+ depth 1) (if (< start 0) i start) out))
            (or (= c 0x29) (= c 0x5d) (= c 0x7d))
            (let [d (- depth 1)]
              (if (and (= d 0) (>= start 0)) (recur (+ i 1) d -1 (conj! out [start (+ i 1)])) (recur (+ i 1) d start out)))
            ;; inside a form (a depth and a start) any other byte is stepped over
            (and (not= depth 0) (>= start 0)) (recur (+ i 1) depth start out)
            ;; (here a start means depth 0)
            (or (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 32)) (= c 133) (= c 160) (= c 0x2c))   ;; space? or a comma
            (if (>= start 0) (recur (+ i 1) depth -1 (conj! out [start i])) (recur (+ i 1) depth start out))
            :else (recur (+ i 1) depth (if (< start 0) i start) out)))))))

(def ^:private form-index (thread-unsafe-table 256))   ;; a source's path -> its entry (nil when the file is gone)

(defn- source-entry
  "[form digest -> its LAST index, form digest -> its bytes] (two tables) of the source at its repo-relative path
   (records.py's `{sha(f): i …}` and `{sha(x): x …}`), nil when the file is gone. MEASURED before (2026-12-02): two
   persistent-map assocs a top-level form, ~80 us"
  [src]
  (let [path (join-path @vs-dir src) c form-index]
    (if (tu-has? c path)
      (tu-get c path)
      (let [t (read-bytes path)
            v (when t
                (let [spans (split-forms t) n (count spans) ix (thread-unsafe-table n) bs (thread-unsafe-table n)]
                  (loop [i 0]
                    (when (< i n)
                      (let [sp (nth spans i) x (subs t (nth sp 0) (nth sp 1)) d (sha x)] (tu-put! ix d i) (tu-put! bs d x))
                      (recur (inc i))))
                  [ix bs]))]
        (tu-put! c path v)
        v))))

(defn- source-forms [src] (first (source-entry src)))

(defn- source-span
  "the definition's source text by its span digest, found in its source file (records.py source_span), or nil"
  [r]
  (when-let [e (source-entry (:source r))] (tu-get (second e) (after-colon (:span r)))))

;; ── the freshness gate's records clause (scripts/check-artifact-freshness: its python3 heredocs over records.py) ──

(defn- second-word
  "the second run of non-whitespace bytes of x (Python bytes.split()[1:2]), or \"\""
  [x]
  (let [n (count x)
        ws? (fn [c] (or (= c 32) (and (<= 9 c) (<= c 13))))
        skip (fn [i w?] (loop [i i] (if (and (< i n) (= w? (ws? (.charCodeAt x i)))) (recur (inc i)) i)))
        a (skip 0 true) b (skip a false) c (skip b true) d (skip c false)]
    (subs x c d)))

(defn- head-60
  "the first line of x, its first 60 bytes, as Python's .decode('utf-8', 'replace') writes them: a character the cut
   leaves incomplete becomes U+FFFD"
  [x]
  (let [e (find-bytes x "\n" 0) l (if (< e 0) x (subs x 0 e)) l (if (> (count l) 60) (subs l 0 60) l) n (count l)
        lead (loop [i (dec n) k 0] (if (and (>= i 0) (< k 3) (= 0x80 (bit-and (.charCodeAt l i) 0xc0))) (recur (dec i) (inc k)) i))
        c (if (>= lead 0) (.charCodeAt l lead) 0)
        need (cond (= 0xc0 (bit-and c 0xe0)) 2 (= 0xe0 (bit-and c 0xf0)) 3 (= 0xf0 (bit-and c 0xf8)) 4 :else 1)]
    (if (and (>= lead 0) (> need 1) (< (- n lead) need)) (cat* (subs l 0 lead) (b/byte-str 0xef) (b/byte-str 0xbf) (b/byte-str 0xbd)) l)))

(defn defdrift
  "check-artifact-freshness's records clause: per corpus file `f`, the definitions of the records tree `root` whose span
   is no top-level form of `now`/f (CHANGED-DEF, by name), the forms of `now`/f that are neither a form of `land`/f, nor
   a record's span, nor the new text of a changed definition (NEW-FORM, its first line's first 60 bytes), then
   `FILE <f> <changed> <new> <records>` — `FILE <f> absent 0 0` when `now` lacks f -> 0"
  [root now land corpus]
  (let [forms (fn [base f]
                (when-let [t (read-bytes (join-path base f))]
                  (reduce (fn [[m ks] [s e]] (let [x (subs t s e) d (sha x)] [(assoc m d x) (if (contains? m d) ks (conj ks d))]))
                          [{} []] (split-forms t))))
        spans (reduce (fn [sp [_ _ raw]]
                        (let [r (read-record raw)]
                          (if (:span r)
                            (let [k (cat* "vs/" (:source r) "")] (assoc sp k (conj (get sp k []) [(after-colon (:span r)) (:name r)])))
                            sp)))
                      {} (all-defs root))]
    (doseq [f corpus]
      (let [fnow (forms now f) fl (or (first (forms land f)) {})]
        (if (nil? fnow)
          (println (cat* "FILE " f " absent 0 0"))
          (let [[fm ks] fnow
                rec (get spans f [])
                have (set (map first rec))
                ch (sort-strs (vec (keep (fn [[dg n]] (when-not (contains? fm dg) n)) rec)))
                short (set (map (fn [n] (let [i (index-of-byte n 47 0)] (if (< i 0) n (subs n (inc i))))) ch))
                new (filterv (fn [dg] (and (not (contains? fl dg)) (not (contains? have dg))
                                           (not (contains? short (second-word (get fm dg))))))
                             ks)]
            (doseq [n ch] (println (cat* "CHANGED-DEF " f (cat* " " n ""))))
            (doseq [dg new] (println (cat* "NEW-FORM " f (cat* " " (head-60 (get fm dg)) ""))))
            (println (cat* "FILE " f " " (str (count ch)) " " (str (count new)) " " (str (count rec))))))))
    0))

(defn perturb-form
  "the freshness gate's PERTURB_FORM self-test: ` nil` inserted before the closing bracket of the file's first `(defn `
   form (records.py split_forms), the file rewritten -> 0"
  [path]
  (let [t (or (read-bytes path) (die 1 (cat* "perturb-form: no file " path)))
        [s e] (or (first (filter (fn [[s e]] (starts? (subs t s e) "(defn ")) (split-forms t)))
                  (die 1 (cat* "perturb-form: no (defn form in " path)))
        j (dec (+ (find-bytes t (subs t s e) 0) (- e s)))]
    (write-bytes! path (cat* (subs t 0 j) " nil" (subs t j)))
    0))

;; ── the instruction walk (wasmlite's $lk_rewrite _step: a memarg is two LEBs) ───────────────────────────────────

(def ^:private op-class
  ;; each opcode's immediates for the walk, looked up once: 0 none, 1 one LEB, 2 two LEBs (a memarg, as wasmlite's
  ;; _step reads it; call_indirect), 9 the general rule (wasm/instr-end)
  (let [a (int-array 256)]
    (dotimes [i 256]
      (aset a i (cond (or (<= i 0x01) (= i 0x05) (= i 0x0b) (= i 0x0f) (= i 0x1a) (= i 0x1b) (= i 0xd1) (= i 0x0a) (= i 0x19) (and (<= 0x45 i) (<= i 0xc4))) 0
                      (or (= i 0x0c) (= i 0x0d) (= i 0x07) (= i 0x18) (= i 0x08) (= i 0x09) (and (<= 0x20 i) (<= i 0x26)) (= i 0x41) (= i 0x42)
                          (= i 0x10) (= i 0x12) (= i 0xd2)) 1
                      (or (and (<= 0x28 i) (<= i 0x3e)) (= i 0x11) (= i 0x13)) 2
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

;; THE CHECK'S MODULE WALK. MEASURED (bench/perfc/records-speed/, 2026-12-01, wasmtime): the runtime keeps a loop unboxed —
;; ~10-20 ns a byte — only while its body is byte reads, arithmetic, `<` / `>=` tests in if / cond, nested loops of the
;; same, and an aget / aset of an int-array parameter; a let, an and, an or, an = or a call in the body puts every
;; iteration on the boxed path (micro12: 360-1,080 ns a byte). So walk-body is written to that shape and stops only where
;; the walk needs more (an opcode of op-class 9, an atomic, an offset past 512), which body-offsets, a plain loop, takes;
;; the offsets below 512 are marked in `seen` (an int-array of 512) with the record's number g and read back by
;; marked-offsets. mem-offsets' walk over the same modules was ~1 us an instruction.

(defn- walk-body
  "from p, the instructions of a body up to be: each memory access's offset below 512 marked in seen with g -> where it
   stopped, be or past it when done, else the instruction body-offsets must take"
  [s p be oc seen g]
  (let [e (+ be 0) g (+ g 0)]
    (loop [p (+ p 0)]
      (if (>= p e)
        p
        (if (< (.charCodeAt s p) 0x28)
          (cond (< (aget oc (.charCodeAt s p)) 1) (recur (+ p 1))
                (< (aget oc (.charCodeAt s p)) 2) (recur (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))
                (< (aget oc (.charCodeAt s p)) 3)
                (recur (loop [q (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))]
                         (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))
                :else p)
          (if (< (.charCodeAt s p) 0x3f)
            ;; a load or store: its align LEB, then its offset LEB
            (if (< (loop [q (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))) r 0 m 1]
                     (if (< (.charCodeAt s q) 128) (+ r (* (.charCodeAt s q) m)) (recur (+ q 1) (+ r (* (- (.charCodeAt s q) 128) m)) (* m 128))))
                   512)
              (do (aset seen (loop [q (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))) r 0 m 1]
                               (if (< (.charCodeAt s q) 128) (+ r (* (.charCodeAt s q) m)) (recur (+ q 1) (+ r (* (- (.charCodeAt s q) 128) m)) (* m 128))))
                        g)
                  (recur (loop [q (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))]
                           (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))))
              p)
            (cond (< (aget oc (.charCodeAt s p)) 1) (recur (+ p 1))
                  (< (aget oc (.charCodeAt s p)) 2) (recur (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))
                  (< (aget oc (.charCodeAt s p)) 3)
                  (recur (loop [q (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))]
                           (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))
                  :else p)))))))

(defn- body-offsets
  "walk-body over the instructions [is be) of s, taking the instructions it stops at: an offset past 512 into the set in
   (aget bigbox 0), an atomic's offset marked or kept the same way, any other through step -> nil"
  [s is be oc seen g bigbox]
  (loop [p is]
    (let [q (walk-body s p be oc seen g)]
      (when (< q be)
        (let [op (.charCodeAt s q)]
          (cond
            (and (>= op 0x28) (<= op 0x3e))
            (let [a (wasm/leb-end s (+ q 1)) o (wasm/uleb s a) b (aget bigbox 0)]
              (when-not (contains? b o) (aset bigbox 0 (conj b o)))
              (recur (wasm/leb-end s a)))
            (= op 0xfe)
            (let [nq (step s q) sub (wasm/uleb s (+ q 1)) r (wasm/leb-end s (+ q 1))]
              (when-not (= sub 3)
                (let [o (wasm/uleb s (wasm/leb-end s r))]
                  (if (< o 512)
                    (aset seen o g)
                    (let [b (aget bigbox 0)] (when-not (contains? b o) (aset bigbox 0 (conj b o)))))))
              (recur nq))
            :else (recur (step s q))))))))

(defn- code-offsets
  "body-offsets over every body of the code section payload [a z) of s -> nil"
  [s a z oc seen g bigbox]
  (let [a (+ a 0)
        cnt (loop [q a r 0 m 1] (let [c (.charCodeAt s q)] (if (< c 128) (+ r (* c m)) (recur (+ q 1) (+ r (* (- c 128) m)) (* m 128)))))
        p0 (loop [q a] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))]
    (loop [k 0 p p0]
      (when (< k cnt)
        (let [sz (loop [q p r 0 m 1] (let [c (.charCodeAt s q)] (if (< c 128) (+ r (* c m)) (recur (+ q 1) (+ r (* (- c 128) m)) (* m 128)))))
              bs (loop [q p] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))
              be (+ bs sz)
              nl (loop [q bs r 0 m 1] (let [c (.charCodeAt s q)] (if (< c 128) (+ r (* c m)) (recur (+ q 1) (+ r (* (- c 128) m)) (* m 128)))))
              is (loop [j 0 q (loop [q bs] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))]
                   (if (< j nl) (recur (+ j 1) (+ 1 (loop [q q] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))) q))]
          (body-offsets s is be oc seen g bigbox)
          (recur (+ k 1) be))))))

(defn- module-offsets
  "the memory immediates of every body of the module bytes s (\"\" for a module file that is not there: none), marked
   and kept as body-offsets does -> nil"
  [s oc seen g bigbox]
  (let [n (count s)]
    (when (> n 0)
      (when-not (and (>= n 8) (= (subs s 0 4) "\u0000asm")) (die 1 "records: not a wasm module"))
      (loop [p 8]
        (when (< p n)
          (let [id (.charCodeAt s p)
                sz (loop [q (+ p 1) r 0 m 1] (let [c (.charCodeAt s q)] (if (< c 128) (+ r (* c m)) (recur (+ q 1) (+ r (* (- c 128) m)) (* m 128)))))
                q (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))]
            (when (= id 10) (code-offsets s q (+ q sz) oc seen g bigbox))
            (recur (+ q sz))))))))

(defn- next-marked "the first offset at or after k (below 512) that seen marks with g, else 512" [seen k g]
  (let [g (+ g 0)] (loop [o (+ k 0)] (if (>= o 512) o (if (< (aget seen o) g) (recur (+ o 1)) o)))))

(defn- marked-offsets
  "the offsets below 512 seen marks with g (marks only grow: a later record's number is larger), in order"
  [seen g]
  (loop [k 0 out (transient [])]
    (let [o (next-marked seen k g)] (if (>= o 512) (persistent! out) (recur (+ o 1) (conj! out o))))))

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
  "a dependency's text -> the one definition (its directory a key of the stamp state's `ids`) a stamp names, or nil"
  [ids text]
  (let [qual (>= (index-of-byte text 47 1) 0)
        cand (if qual text (cat* "vs.core/" text))]
    (when (tu-has? ids (def-rel cand)) cand)))

(defn- new-stamp-state
  "the stamp digests' state over the tree's entries [[rel d raw] …] (all-defs'): each definition's number by its
   directory (`ids`), its record by number, and by number the memos — the record digest (`rd`), the vs.macros edges
   (`md`, the numbers its `deps` resolve to in vs.macros), the closure line `<name> <record digest>\\n` (`mline`) —
   with a mark array for the closure walk (one thread's; MEASURED before, 2026-12-02: check's stamp digests were
   16.2 s of 79 s over 18,850 definitions — an atom's swap! assoc per memo entry, a persistent set conj per closure
   member of each of the 629 vs.macros definitions, every closure re-joined from a lazy seq)"
  [root entries]
  (let [n (count entries)
        ids (thread-unsafe-table n)
        raws (make-array n)]
    (loop [i 0] (when (< i n) (let [e (nth entries i)] (tu-put! ids (nth e 0) i) (aset raws i (nth e 2))) (recur (inc i))))
    {:root root :ids ids :raws raws :rd (make-array n) :md (make-array n) :mline (make-array n)
     :mark (int-array n) :gen (int-array 1) :memo (thread-unsafe-table n)}))

(defn- digest-of "definition number i's record_digest (memoized)" [st i]
  (let [rd (:rd st) v (aget rd i)]
    (if (some? v) v (let [v (record-digest (aget (:raws st) i))] (aset rd i v) v))))

(defn- macro-deps
  "[[name number] …] of the vs.macros definitions definition number i (named nm)'s `deps` resolve to, in its lines'
   order (memoized)"
  [st i nm]
  (let [md (:md st) v (aget md i)]
    (if (some? v)
      v
      (let [ids (:ids st)
            v (persistent!
               (reduce (fn [out l] (let [d (resolve-dep ids l)]
                                     (if (and d (starts? d "vs.macros/")) (conj! out [d (tu-get ids (def-rel d))]) out)))
                       (transient [])
                       (text-lines (read-bytes (join-path (join-path (:root st) (def-rel nm)) "deps")))))]
        (aset md i v)
        v))))

(defn- closure-line "`<name> <record digest>\\n` of definition number i named nm (memoized)" [st i nm]
  (let [ml (:mline st) v (aget ml i)]
    (if (some? v) v (let [v (cat* nm " " (digest-of st i) "\n")] (aset ml i v) v))))

(defn- stamp-digest
  "the 12 hex digits a `built/` stamp of dep carries: its record_digest, and for a vs.macros definition the digest of
   its closure within vs.macros — each member's `<name> <record digest>\\n`, the members in byte order (records.py
   stamp_digest, THE MACRO EDGE); nil for a name with no record. Memoized by name (st's `memo`; a nil as false)"
  [st dep]
  (let [memo (:memo st) hit (tu-get memo dep)]
    (if (some? hit)
      (if (false? hit) nil hit)
      (let [ids (:ids st)
            i0 (tu-get ids (def-rel dep))
            v (cond (nil? i0) nil
                    (not (starts? dep "vs.macros/")) (subs (digest-of st i0) 0 12)
                    :else
                    ;; the closure by number: a mark array stamped with this walk's generation, an explicit stack
                    (let [mark (:mark st) g (inc (aget (:gen st) 0))
                          _ (aset (:gen st) 0 g)
                          _ (aset mark i0 g)
                          members (loop [stack [[dep i0]] members (transient [[dep i0]])]
                                    (if (empty? stack)
                                      (persistent! members)
                                      (let [[nm i] (peek stack)
                                            [stack members]
                                            (reduce (fn [[stack members] [dn di]]
                                                      (if (= (aget mark di) g) [stack members]
                                                          (do (aset mark di g) [(conj stack [dn di]) (conj! members [dn di])])))
                                                    [(pop stack) members] (macro-deps st i nm))]
                                        (recur stack members))))
                          byname (thread-unsafe-table (count members))
                          _ (doseq [[nm i] members] (tu-put! byname nm i))
                          order (sort-strs (mapv first members))]
                      (subs (sha (join-vec (mapv (fn [nm] (closure-line st (tu-get byname nm) nm)) order))) 0 12)))]
        (tu-put! memo dep (if (nil? v) false v))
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
                                            (if (and (>= c 0) (not (or (and (<= 9 c) (<= c 13)) (= c 32) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125))))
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

(defn minter-of
  "[primary cutoffs diverged] of a record's text (records.py parse_minter(raw, full=True)), [\"unknown\" [] []] when it
   names no minter"
  [raw]
  (let [ls (minter-line raw)]
    (if (empty? ls)
      ["unknown" [] []]
      ;; `minter <sha>` alone (no cutoff=, no diverged=): its second field without the split
      (let [l (nth ls 0)]
        (if (< (find-bytes l " " 7) 0) [(subs l 7) [] []] (or (parse-minter ls) ["unknown" [] []]))))))

(defn- leaf-clos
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
                                                    (let [c (.charCodeAt raw k)] (or (and (<= 48 c) (<= c 57)) (and (<= 97 c) (<= c 102)))) (recur (inc k))
                                                    :else false))
                            ;; the line's start, scanned back from i in place (it was a copy of raw's first i bytes a hit)
                            (let [ls (loop [k (dec i)] (cond (< k 0) 0 (= (.charCodeAt raw k) 10) (inc k) :else (recur (dec k))))]
                              (at? raw ls "leaf ")))]
                (recur (inc i) (if ok (conj out (subs raw (inc i) (dec e))) out)))))))))

(defn- leaf-clo
  "the lifted closure a leaf line names (records.py's `\"(clo-[0-9a-f]{16})\"$`), or nil"
  [l]
  (let [n (count l)]
    (when (and (>= n 23) (= (.charCodeAt l (dec n)) 34) (= (.charCodeAt l (- n 22)) 34) (= (subs l (- n 21) (- n 17)) "clo-")
               (every? (fn [i] (let [c (.charCodeAt l i)] (or (and (<= 48 c) (<= c 57)) (and (<= 97 c) (<= c 102))))) (range (- n 17) (dec n))))
      (subs l (- n 21) (dec n)))))

(defn- sort-by-name-stable
  "the tuples of v (each a vector whose first element is a byte-string name) in b/sort-by-index's order by cmp-bytes
   on the name — stable: tuples of one name keep their order — through sort-strs of the distinct names and a table of
   each name's tuples (MEASURED before, 2026-12-02: the .vs merge sort with a comparator fn over check's 18,850 minted
   tuples)"
  [v]
  (let [t (thread-unsafe-table (count v))
        names (persistent! (reduce (fn [names x]
                                     (let [k (nth x 0) have (tu-get t k)]
                                       (if (nil? have) (do (tu-put! t k [x]) (conj! names k)) (do (tu-put! t k (conj have x)) names))))
                                   (transient []) v))]
    (persistent! (reduce (fn [out k] (reduce conj! out (tu-get t k))) (transient []) (sort-strs names)))))

(defn- check*
  "records.py cmd_check: the provenance rule over the tree at root, its report printed -> 1 when a record is stale or
   doubled, else 0; quiet (records.py quiet=True): nothing printed -> the set of the stale records' names"
  [vsdir root bor-arg quiet]
  (reset! vs-dir vsdir)
  (reset! plast (System/currentTimeMillis))
  (let [entries (all-defs root)
        st (new-stamp-state root entries)
        _ (trace (str "all-defs " (count entries)))
        ;; a record's lines only for a kernel-port record (its rules read them); the others are read by position
        defs (mapv (fn [[rel d raw]] (let [r (read-record raw)] [d (if (contains? kernel-links (:link r)) (assoc r :lines (lines raw)) r)])) entries)
        _ (trace "parsed")
        _ (pm :c-parse)
        ;; each definition's stamp digest by its name (a table: a name maps to nil when its record is under another directory)
        cur (reduce (fn [t [_ r]] (tu-put! t (or (:name r) :records/no-name) (when (:name r) (stamp-digest st (:name r))))) (thread-unsafe-table (count defs)) defs)
        _ (pm :c-cur)
        ;; the per-definition rules, in records.py's order. Findings go into transient vectors (the cells of A) and
        ;; counts into tables, never an accumulator map: MEASURED before (2026-12-02, 18,850 definitions), the rules
        ;; were 34.9 s of check's 79 s — an `update` / `update-in` of one map per finding and per family, 40-80 us each.
        ;; A: 0 why [name reason] · 1 untagged · 2 unpriced [name field] · 3 minted [name minter source]
        ;;    4 named order (lifted closures) · 5 stale [name dep] · 6 doubled [name dep]
        A (let [a (make-array 7)] (dotimes [k 7] (aset a k (transient []))) a)
        push! (fn [k x] (aset A k (conj! (aget A k) x)))
        bump! (fn [t k] (tu-put! t k (inc (or (tu-get t k) 0))))
        fams-t (thread-unsafe-table 8)
        kmint-t (thread-unsafe-table 16)
        there-t (thread-unsafe-table 512)
        there? (fn [src] (let [v (tu-get there-t src)]
                           (if (some? v) v (let [v (exists? (join-path @vs-dir src))] (tu-put! there-t src v) v))))
        seen (int-array 512)
        nd (count defs)
        _ (reset! sub-last (System/currentTimeMillis))
        _ (loop [i 0]
            (when (< i nd)
              (when (= 0 (rem i 1000)) (trace (str "rules " i)))
              (sub! 0)
              (let [dr (nth defs i) d (nth dr 0) r (nth dr 1) n (:name r) kern (contains? kernel-links (:link r))
                    why (fn [w] (push! 0 [n w]))]
                (when (and (some? (:span r)) (not kern))
                  (cond (not (there? (:source r))) (why (cat* "its source " (:source r) " is gone"))
                        (not (tu-has? (source-forms (:source r)) (after-colon (:span r))))
                        (why "its span matches no form of the current source")))
                (sub! 1)
                (if kern
                  (let [ctx (= (:link r) "kernel-context")
                        m (minter-of (:raw r))]
                    (when (not= (:layout r) "kernel") (why "a kernel-port record without `layout kernel`"))
                    (when (and (= (:link r) "kernel") (not (kernel-span-ok? r))) (why "its span matches no defn of the current port"))
                    (when (and ctx (not (kernel-context-ok? d r))) (why "its context is not the text its span digest names"))
                    (when (and ctx (not (kernel-port-ok? r)))
                      (why (cat* "its port " (:source r) " changed since its records were written (every body is written in the"
                                 " port's whole index space): re-encode the port")))
                    (when ctx (doseq [p (kernel-sources-bad r)] (why (cat* "its roster source " p " changed since its records were written"))))
                    (when (not= (count (first m)) 64) (why (cat* "kernel minter " (first m) " is no builder sha256")))
                    (bump! kmint-t (first m))
                    (sub! 2))
                  (let [lay (:layout r)]
                    (if (nil? lay)
                      (push! 1 n)
                      (let [g (inc i)
                            bigbox (let [b (make-array 1)] (aset b 0 #{}) b)
                            _ (reduce (fn [_ m] (module-offsets (or (read-bytes (join-path d (get m "file"))) "") op-class seen g bigbox))
                                      nil (:mods r))
                            _ (sub! 3)
                            now (layout-family (into (marked-offsets seen g) (aget bigbox 0)))
                            _ (sub! 4)]
                        (when (not= now lay) (why (cat* "layout tag \"" lay "\" but its modules bake \"" now "\"")))
                        (doseq [f (fields now)] (if (starts? f "other=") (push! 2 [n f]) (bump! fams-t f)))
                        (sub! 5)))
                    (push! 3 [n (minter-of (:raw r)) (:source r)])
                    (sub! 6))))
              (recur (inc i))))
        _ (trace "rules done")
        _ (sub-report ["between" "span" "kernel" "modules" "layout-family" "fields" "minter"])
        _ (pm :c-rules)
        minted (persistent! (aget A 3))
        ;; the evidence: cutoff pairs per source file, divergence pairs anywhere (the first record that shows each)
        size-t (thread-unsafe-table 16)
        cutf-t (thread-unsafe-table 256)
        div-t (thread-unsafe-table 16)
        _ (reduce (fn [_ [n [p cut dv] src]]
            (when (not= p "unknown") (bump! size-t p))
            (when (seq cut)
              (let [ms (vec (cons p cut))]
                (doseq [i (range (count ms)) j (range (inc i) (count ms))]
                  (when (not= (nth ms i) (nth ms j)) (tu-put! cutf-t [src (pair-key (nth ms i) (nth ms j))] true)))))
            (doseq [x dv] (let [k (pair-key p x)] (when-not (tu-has? div-t k) (tu-put! div-t k n)))))
          nil minted)
        size (tu->map size-t)
        div (tu->map div-t)
        sizes (sort-strs (vec (keys size)))
        bor (or bor-arg (when (seq sizes) (reduce (fn [best x] (if (> (get size x) (get size best)) x best)) (first sizes) (rest sizes))))
        bor-s (or bor "None")
        [nbor equiv]
        (reduce (fn [[nbor equiv] [n [p cut _] src]]
                  (cond (or (= p bor) (some (fn [c] (= c bor)) cut)) [(inc nbor) equiv]
                        (= p "unknown") (do (push! 0 [n "minter unknown"]) [nbor equiv])
                        :else
                        (let [pair (pair-key p bor-s)]
                          (cond (contains? div pair)
                                (do (push! 0 [n (cat* "minted by " (pre16 p) ", which diverged from the tree's builder of record " (pre16 bor-s)
                                                      " (shown by " (get div pair) ": same span and dependencies, different output) — re-mint it with"
                                                      " the builder of record")])
                                    [nbor equiv])
                                (not (tu-has? cutf-t [src pair]))
                                (do (push! 0 [n (cat* "minted by " (pre16 p) ", unverified: no record of " src " shows it reproducing the output of the"
                                                      " tree's builder of record " (pre16 bor-s) " (a copied or fresh-root record)")])
                                    [nbor equiv])
                                :else [(inc nbor) (conj equiv p)]))))
                [0 #{}]
                (sort-by-name-stable minted))
        ;; A LIFTED CLOSURE NAMED IS A LIFTED CLOSURE CARRIED
        carried-t (thread-unsafe-table 1024)
        named-t (thread-unsafe-table 1024)
        _ (reduce (fn [_ [_ r]]
            (when (starts? (:name r) "clo-") (tu-put! carried-t (:name r) true))
            ;; a `module clo-…` line is a module whose role is the closure; a leaf line ending in a closure's quoted name
            ;; is found by searching the record's leaf lines for `"clo-`, not line by line
            (reduce (fn [_ m] (let [ro (get m "role")] (when (starts? ro "clo-") (tu-put! carried-t ro true)))) nil (:mods r))
            (reduce (fn [_ c] (when-not (tu-has? named-t c) (tu-put! named-t c (:name r)) (push! 4 c))) nil (leaf-clos r)))
          nil defs)
        _ (doseq [c (sort-strs (persistent! (aget A 4)))]
            (when-not (tu-has? carried-t c)
              (push! 0 [(tu-get named-t c) (cat* "names the lifted closure " c ", which no record carries (a re-mint of its carrier's source"
                                                 " alone dropped it): re-mint the closure's sources together")])))
        _ (pm :c-evidence+closures)
        members (vec (cons bor-s (sort-strs (vec equiv))))
        ;; the stamps: each built/<dep>@<digest12> against the dependency's current record (list-dir answers nil where
        ;; built/ is no directory: no stat a definition)
        _ (reduce (fn [_ [d r]]
            (let [fs (list-dir (join-path d "built")) n (:name r)]
              (when (some? fs)
                (let [first-t (thread-unsafe-table (count fs)) twice-t (thread-unsafe-table 4)
                      sord (persistent!
                            (reduce (fn [sord f]
                                      (let [i (last-index-of-byte f 64) dep (unesc (subs f 0 i)) dig (subs f (inc i))]
                                        (if (tu-has? first-t dep) (do (tu-put! twice-t dep true) sord) (do (tu-put! first-t dep dig) (conj! sord dep)))))
                                    (transient []) fs))]
                  (reduce (fn [_ dep]
                            (cond (tu-has? twice-t dep) (push! 6 [n dep])
                                  (and (tu-has? cur dep) (not= (tu-get first-t dep) (tu-get cur dep))) (push! 5 [n dep])
                                  (not (tu-has? cur dep)) (push! 5 [n (cat* dep " (deleted)")])))
                          nil sord)))))
          nil defs)
        stale (persistent! (aget A 5))
        doubled (persistent! (aget A 6))
        untagged (persistent! (aget A 1))
        unpriced (persistent! (aget A 2))
        why (let [w (aget A 0)
                  w (reduce (fn [w [n f]] (conj! w [n (cat* "bakes an immediate of no current layout family (" f ")")])) w unpriced)
                  w (reduce (fn [w n] (conj! w [n "no layout line (back-fill: toolchain/records.vs layout <root>)"])) w untagged)]
              (persistent! w))
        acc {:untagged untagged :unpriced unpriced}
        kmint (tu->map kmint-t)
        fams (tu->map fams-t)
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
      (println (cat* "RECORDS-CHECK: definitions " (str (aget cur 3)) " · stale " (str nstale) " · doubled " (str (count doubled)) " · layout "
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
  "records.py stamp_all over the tree's entries: the built/ stamps of the named definitions"
  [root entries names]
  (let [st (new-stamp-state root entries)
        ids (:ids st)
        ;; a set of strings is a table here (keys only): a conj 36 us, a table put ~3 us (micro2/micro3, 2026-12-02)
        table-of (fn [xs] (reduce (fn [t x] (tu-put! t x true)) (thread-unsafe-table (count xs)) xs))]
    (doseq [nm names]
      (let [d (join-path root (def-rel nm)) bd (join-path d "built")
            deps (text-lines (read-bytes (join-path d "deps")))
            want-t (thread-unsafe-table (count deps))
            want (persistent!
                  (reduce (fn [w l] (let [dep (resolve-dep ids l) dig (when dep (stamp-digest st dep))]
                                      (if dig
                                        (let [f (cat* (esc dep) "@" dig)]
                                          (if (tu-has? want-t f) w (do (tu-put! want-t f true) (conj! w f))))
                                        w)))
                          (transient []) deps))
            hv (or (when (dir? bd) (list-dir bd)) [])
            hs (table-of hv)
            depset (table-of deps)]
        (doseq [f hv]
          (when-not (tu-has? want-t f)
            (let [dep (unesc (subs f 0 (last-index-of-byte f 64)))]
              (when-not (and (exists? (join-path d "deps")) (tu-has? depset dep) (not (tu-has? ids (def-rel dep))))
                (wasi/path-unlink-file (join-path bd f))))))
        (when (pos? (count want)) (mkdirs! bd))
        (doseq [f (sort-strs want)]
          (when-not (tu-has? hs f) (write-bytes! (join-path bd f) "")))
        (when (and (dir? bd) (empty? (list-dir bd))) (wasi/path-remove-directory bd))))
    nil))

(defn stamp-all
  "records.py stamp_all(root, names): the named definitions' built/ stamps against the tree's current records, nothing
   printed -> nil"
  [vsdir root names]
  (reset! vs-dir vsdir)
  (stamp-all* root (all-defs root) names))

(defn stamps
  "records.py stamps: every definition's built/ stamps against the whole tree's current records — one empty file
   <esc dep>@<digest12> per dependency that has a record here; a stamp superseded by a new one goes, a stamp whose
   dependency's record is gone stays (a tombstone check reports) -> 0"
  [vsdir root]
  (reset! vs-dir vsdir)
  (let [entries (all-defs root)
        names (mapv (fn [[_ _ raw]] (:name (read-record raw))) entries)]
    (stamp-all* root entries names)
    (let [n (reduce (fn [n [_ d _]] (let [bd (join-path d "built")] (+ n (if (dir? bd) (count (list-dir bd)) 0)))) 0 entries)]
      (println (cat* "RECORDS-STAMPS: " (str n) " stamps over " (str (count names)) " definitions")))
    0))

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

(defn- next-gget
  "from p, the first instruction of [p be) of s that is a global.get (0x23) or of op-class 9 (step's general rule),
   else be — in the typed loop (vs.toolchain.scan's shape: < / >= tests, nested loops, an aget of the parameter oc)"
  [s p be oc]
  (let [e (+ be 0)]
    (loop [p (+ p 0)]
      (if (>= p e)
        e
        (if (< (.charCodeAt s p) 0x23)
          (cond (< (aget oc (.charCodeAt s p)) 1) (recur (+ p 1))
                (< (aget oc (.charCodeAt s p)) 2) (recur (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))
                (< (aget oc (.charCodeAt s p)) 3)
                (recur (loop [q (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))]
                         (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))
                :else p)
          (if (< (.charCodeAt s p) 0x24)
            p
            (cond (< (aget oc (.charCodeAt s p)) 1) (recur (+ p 1))
                  (< (aget oc (.charCodeAt s p)) 2) (recur (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))
                  (< (aget oc (.charCodeAt s p)) 3)
                  (recur (loop [q (loop [q (+ p 1)] (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1))))]
                           (if (< (.charCodeAt s q) 128) (+ q 1) (recur (+ q 1)))))
                  :else p)))))))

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
                                                     ;; next-gget walks to the next global.get (or an op-class-9 opcode, which
                                                     ;; step takes here) in the typed loop: step a call an instruction was ~1 us
                                                     (loop [p0 is cut bs base 0 pieces [] rel []]
                                                       (let [p (next-gget s p0 be op-class)]
                                                         (if (>= p be) [(conj pieces (subs s cut be)) rel]
                                                             (let [q (step s p)]
                                                               (if (= (.charCodeAt s p) 0x23)
                                                                 (let [g (wasm/uleb s (inc p)) off (+ base (- p cut))]
                                                                   (recur q q (+ off 6) (conj pieces (subs s cut p) "A" (enc-s5 (+ placeholder (* 8 g)))) (conj rel [g (inc off)])))
                                                                 (recur q cut base pieces rel))))))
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
  "THE TEMPLATE INPUT: the definitions some record of the tree inlines (its `inline` lines)"
  [root]
  (reduce (fn [t [_ _ raw]] (reduce (fn [t l] (if (starts? l "inline ") (conj t (subs l 7)) t)) t (lines raw))) #{} (all-defs root)))

(defn- bundle-entry-parts
  "a module's bundle entry as a vector of its parts: 1 · form · kind · name · each leaf (length · bytes · its sites, a
   count then each) · the module (length · bytes) · when it has an arity, 10 · the arity — built in a transient vector
   (MEASURED before, 2026-12-01: concat / mapcat over the leaves and their sites, a lazy step each, ~28 us)"
  [form kind nm lv sites mod arity]
  (let [lv (vec lv) sites (vec sites) k (min (count lv) (count sites))
        v (transient [(b/uleb 1) (b/uleb form) (b/uleb kind) (b/uleb (count nm)) nm (b/uleb (count lv))])
        v (loop [g 0 v v]
            (if (< g k)
              (recur (inc g) (reduce (fn [v x] (conj! v (b/uleb x)))
                                     (conj! (conj! (conj! v (b/uleb (count (nth lv g)))) (nth lv g)) (b/uleb (count (nth sites g))))
                                     (nth sites g)))
              v))
        v (conj! (conj! v (b/uleb (count mod))) mod)]
    (persistent! (if (some? arity) (conj! (conj! v (b/uleb 10)) (b/uleb arity)) v))))

(defn- stream-entry-bytes
  "a module's entry in a link stream: 1 · form · kind · name · its leaves (each placeholder(g) · length · bytes) · the
   module's length — built in a transient vector and joined once (MEASURED before, 2026-12-01: concat / mapcat over the
   leaves, a lazy step each, ~28 us)"
  [form kind nm lv mod]
  (let [lv (vec lv) k (count lv)
        v (transient [(b/uleb 1) (b/uleb form) (b/uleb kind) (b/uleb (count nm)) nm (b/uleb k)])
        v (loop [g 0 v v]
            (if (< g k)
              (recur (inc g) (conj! (conj! (conj! v (b/uleb (+ placeholder (* 8 g)))) (b/uleb (count (nth lv g)))) (nth lv g)))
              v))]
    (join-vec (persistent! (conj! v (b/uleb (count mod)))))))

(defn bundle
  "records.py bundle: THE INSTALL's input (boot.vs ses_install, \"VSRB\" 1) for the named definitions, deps first
   (or in the given order: keep-order); templates: tag 9 after each entry the tree inlines; keep-drophc: a library's
   drop-hc records too, and a link-flavored fn module refused -> 0"
  [vsdir root outp outp-label names {:keys [templates keep-order keep-drophc]}]
  (reset! vs-dir vsdir)
  (let [tset (if templates (template-names root) #{})
        [parts nrec nleaf nent ntpl lf]
        (reduce
         (fn [[parts nrec nleaf nent ntpl lf] [form n]]
           (let [d (join-path root (def-rel n))
                 raw (or (read-bytes (join-path d "record")) (die 1 (cat* "records: no record for " n)))
                 r (read-record raw)]
             (if (and (= (:link r) "drop-hc") (not keep-drophc))
               [parts nrec nleaf nent ntpl lf]
               (let [mods (mapv (fn [m] (let [lv (leaves-of r (get m "role"))
                                              [mod sites] (session-form-of d (get m "file") (count lv))]
                                          [m mod lv sites]))
                                (:mods r))
                     lf (if keep-drophc
                          (into lf (keep (fn [[m mod _ _]] (when (and (contains? #{1 5} (get m "kind")) (not (contains-bytes? mod "invoke.d0")))
                                                              (let [x (mod-name m r)] (if (= x "") (:name r) x)))) mods))
                          lf)
                     parts (reduce (fn [parts [m mod lv sites]]
                                     (let [nm (mod-name m r)]
                                       (into parts (bundle-entry-parts form (get m "kind") nm lv sites mod
                                                                       (when (present m "arity") (+ (get m "arity") (if (present m "rest") 0x10000 0)))))))
                                   parts mods)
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
                     [parts nent ntpl]
                     (if (nil? span)
                       [parts nent ntpl]
                       (let [deps (if (some? dtext) (text-lines dtext) []) nm (:name r)
                             parts (into parts (concat [(b/uleb 8) (b/uleb (count nm)) nm (b/uleb (count span)) span (b/uleb (count mods)) (b/uleb (count deps))]
                                                       (mapcat (fn [x] [(b/uleb (count x)) x]) deps)))]
                         (if (contains? tset nm)
                           [(into parts [(b/uleb 9) (b/uleb (count nm)) nm]) (inc nent) (inc ntpl)]
                           [parts (inc nent) ntpl])))]
                 [parts (+ nrec (count mods)) (+ nleaf (reduce + (map (fn [[_ _ lv _]] (count lv)) mods))) nent ntpl lf]))))
         [["VSRB" (b/byte-str 1)] 0 0 0 0 []]
         (map-indexed vector (if keep-order names (order-defs root names))))]
    (when (seq lf)
      (die 1 (cat* "RECORDS-BUNDLE: " (str (count lf)) " link-flavored fn modules (first " (first lf) ") — re-mint their sources with "
                   "toolchain/eve-mint (loader flavor: invoke.d0-d3)")))
    (let [out (b/join-bytes (conj parts (b/uleb 0)))]
      (write-bytes! outp out)
      (println (cat* "RECORDS-BUNDLE: " outp-label " " (str (count out)) " B · records " (str nrec) " · leaves " (str nleaf)
                     " · entries " (str nent) (if templates (cat* " · templates " (str ntpl)) "")))
      0)))

;; ── linkstream: THE BUILDER LINK's stream from the tree alone ───────────────────────────────────────────────────

(def ^:private corpus-order
  ["src/vs/reader.vs" "src/vs/ir.vs" "src/vs/analyzer_scope.vs" "src/vs/macros.vs" "src/vs/analyzer.vs" "src/vs/core.vs"
   "src/vs/jit/wasm_numtype.vs" "src/vs/jit/wasm_builder.vs" "src/vs/jit_wasm.vs" "src/vs/jit/runtime_abi.vs"
   "src/vs/compiler_utils.vs" "src/vs/wasm/backend.vs" "src/vs/wasm/encode.vs"])

(defn eve-order []
  (name-lines (or (read-bytes (join-path @vs-dir "toolchain/eve-closure.txt")) (die 1 "records: no toolchain/eve-closure.txt"))))

(defn linkstream
  "records.py linkstream: the builder link's stream from the tree at root into the directory outd (printed as
   outd-label) -> 0; a stale record or a source outside the corpus throws"
  [vsdir root outd outd-label]
  (reset! vs-dir vsdir)
  (let [outd outd
        _ (mkdirs! outd)
        entries (all-defs root)
        [by-src src-order kern]
        (reduce (fn [[by so kern] [_ d raw]]
                  (let [r (read-record raw) s (:source r)]
                    (if (contains? kernel-links (:link r))
                      [by so (assoc kern s (inc (get kern s 0)))]
                      [(update by s (fn [v] (conj (or v []) [d r]))) (if (contains? by s) so (conj so s)) kern])))
                [{} [] {}] entries)]
    (when (seq kern)
      (println (cat* "RECORDS-LINKSTREAM: " (str (reduce + (vals kern))) " kernel-port records left to the bake ("
                     (b/join-bytes (interpose ", " (sort-strs (vec (keys kern))))) ")")))
    (let [by-src (reduce dissoc by-src (eve-order))
          corpus (set corpus-order)
          unknown (sort-strs (filterv (fn [s] (not (contains? corpus s))) (vec (keys by-src))))]
      (when (seq unknown)
        (die 1 (cat* "linkstream: records from sources outside the corpus: ["
                     (b/join-bytes (interpose ", " (map (fn [s] (cat* "'" s "'")) unknown))) "]")))
      (let [[parts k ndefs unmatched]
            (reduce
             (fn [[parts k ndefs unmatched] src]
               (let [defs (get by-src src)]
                 (if (empty? defs) [parts k ndefs unmatched]
                     (let [order (or (source-forms src) (die 1 (cat* "records: cannot read " src)))
                           dig (fn [r] (when (:span r) (after-colon (:span r))))
                           before? (fn [[_ x] [_ y]]
                                     (let [ix (tu-get order (dig x)) iy (tu-get order (dig y))]
                                       (cond (and ix iy) (or (< ix iy) (and (= ix iy) (< (b/cmp-bytes (:name x) (:name y)) 0)))
                                             ix true
                                             iy false
                                             :else (< (b/cmp-bytes (:name x) (:name y)) 0))))
                           defs (b/sort-by-index before? defs)
                           [rec k clos unmatched]
                           (reduce
                            (fn [[rec k clos unmatched] [form [d r]]]
                              (let [unmatched (if (tu-has? order (dig r)) unmatched (conj unmatched (:name r)))]
                                (reduce
                                 (fn [[rec k clos unmatched] m]
                                   (let [canon (or (read-bytes (join-path d (get m "file"))) (die 1 (cat* "records: cannot read " d "/" (get m "file"))))
                                         mod (first (session-form canon (count (leaves-of r (get m "role")))))
                                         lv (leaves-of r (get m "role"))
                                         nm (mod-name m r)]
                                     (write-bytes! (cat* outd "/m" (str k) ".wasm") mod)
                                     [(conj rec (stream-entry-bytes form (get m "kind") nm lv mod))
                                      (inc k)
                                      (if (present m "cid") (conj clos [(get m "cid") (get m "capc") (get m "argc")]) clos)
                                      unmatched]))
                                 [rec k clos unmatched] (:mods r))))
                            [[] k [] unmatched] (map-indexed vector defs))
                           tail (join-vec (persistent! (conj! (reduce (fn [v [cid a c]] (conj! (conj! (conj! (conj! v (b/uleb (count cid))) cid) (b/uleb a)) (b/uleb c)))
                                                                      (transient [(b/uleb 2) (b/uleb (count clos))]) clos)
                                                              (b/uleb 0))))]
                       [(conj (into parts rec) tail) k (+ ndefs (count defs)) unmatched]))))
             [[] 0 0 []] corpus-order)
            allrec (b/join-bytes parts)]
        (write-bytes! (cat* outd "/all.rec") allrec)
        (println (cat* "RECORDS-LINKSTREAM: " outd-label " · runs " (str (count by-src)) " · " (str ndefs) " definitions · " (str k)
                       " modules · all.rec " (str (count allrec)) " B"))
        (when (seq unmatched)
          (doseq [n unmatched] (println (cat* "RECORDS-LINKSTREAM-STALE " n " (span matches no form of the current source)")))
          (die 1 (cat* "linkstream: " (str (count unmatched)) " stale records — re-mint their files before linking")))
        0))))

;; ── evestream: eve's vendored records as one run ───────────────────────────────────────────────────────────────

(defn- macro-leaf? "the :macro keyword as a leaf: `\\x02:macro` or `:macro`" [x]
  (or (= x ":macro") (and (= (count x) 7) (= (.charCodeAt x 0) 2) (= (subs x 1) ":macro"))))

(defn- rest-arm? "a rest arm's name: `\\x01va<ns>/<name>`" [nm]
  (and (>= (count nm) 3) (= (.charCodeAt nm 0) 1) (= (subs nm 1 3) "va")))

(defn- clo-leaves [lv] (filterv (fn [x] (starts? x "clo-")) lv))

(defn- leaf-values "a record's leaves, role by role in the order the roles first appear (Python's dict order)" [r]
  (let [[roles by] (leaf-roles+ r)]
    (mapcat (fn [role] (get by role)) roles)))

(defn- stream-entry
  "a stream record entry (tag 1) of module m of record r, form `form`, with its session-form bytes mod"
  [form m r mod lv]
  (stream-entry-bytes form (get m "kind") (mod-name m r) lv mod))

(defn- closures-entry [clos]
  (join-vec (persistent! (conj! (reduce (fn [v [cid a c]] (conj! (conj! (conj! (conj! v (b/uleb (count cid))) cid) (b/uleb a)) (b/uleb c)))
                                        (transient [(b/uleb 2) (b/uleb (count clos))]) clos)
                                (b/uleb 0)))))

(defn- record-modules "[[m mod lv] …] of a record: each module's session form and leaves" [d r]
  (mapv (fn [m] (let [lv (leaves-of r (get m "role"))]
                  [m (first (session-form-of d (get m "file") (count lv))) lv]))
        (:mods r)))

(defn evestream
  "records.py evestream: eve's vendored records as ONE run, a program link's run 0 (p.rec + m<k>.wasm, names, macros,
   forms in outd): the closure's sources (toolchain/eve-closure.txt) in closure order, or the subset srcs (a vector,
   in closure order) with every lifted closure it names and does not carry linked ahead from its carrier -> 0"
  [vsdir root outd outd-label srcs]
  (reset! vs-dir vsdir)
  (let [closure (eve-order)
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
                                 (reduce (fn [prov m] (let [c (present m "cid")] (if (and c (not (contains? prov c))) (assoc prov c [d r]) prov))) prov (:mods r))
                                 prov)
                          by (if (and (contains? sset src) (not kern)) (update by src (fn [v] (conj (or v []) [d r]))) by)]
                      [by prov]))
                  [{} {}] (all-defs root))
          missing (filterv (fn [x] (not (contains? by-src x))) srcs)
          _ (when (seq missing)
              (die 1 (cat* "evestream: no records for " (str (count missing)) " closure sources (first " (first missing) ") — eve-mint them")))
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
                  [[] 0 0 []] extra)
          [parts k form clos unmatched names macros]
          (reduce
           (fn [acc src]
             (let [order (or (source-forms src) (die 1 (cat* "records: cannot read " src)))
                   dig (fn [r] (when (:span r) (after-colon (:span r))))
                   lifted? (fn [r] (and (nil? (:span r)) (starts? (:name r) "clo-")))
                   rank (fn [r] (let [i (tu-get order (dig r))] (cond (some? i) 0 (lifted? r) -1 :else 1)))
                   before? (fn [[_ x] [_ y]]
                             (let [rx (rank x) ry (rank y)]
                               (cond (not= rx ry) (< rx ry)
                                     (and (= rx 0) (not= (tu-get order (dig x)) (tu-get order (dig y)))) (< (tu-get order (dig x)) (tu-get order (dig y)))
                                     (and (= rx 0) (not= (or (:order x) 0) (or (:order y) 0))) (< (or (:order x) 0) (or (:order y) 0))
                                     :else (< (b/cmp-bytes (:name x) (:name y)) 0))))]
               (reduce
                (fn [[parts k form clos unmatched names macros] [d r]]
                  (let [unmatched (if (or (tu-has? order (dig r)) (lifted? r)) unmatched (conj unmatched (:name r)))
                        [parts k clos mac]
                        (reduce (fn [[parts k clos mac] [m mod lv]]
                                  (write-bytes! (cat* outd "/m" (str k) ".wasm") mod)
                                  [(conj parts (stream-entry form m r mod lv)) (inc k)
                                   (if (present m "cid") (conj clos [(get m "cid") (get m "capc") (get m "argc")]) clos)
                                   (or mac (some macro-leaf? lv))])
                                [parts k clos false] (record-modules d r))
                        nm (:name r)
                        macros (if (and mac (not (contains-bytes? nm "/__form")))
                                 (let [v (if (rest-arm? nm) (subs nm 3) nm)
                                       v (if (and (starts? v "va") (dir? (join-path root (esc (first (split-name (subs v 2))))))) (subs v 2) v)]
                                   (if (some (fn [x] (= x v)) macros) macros (conj macros v)))
                                 macros)]
                    [parts k (inc form) clos unmatched (conj names nm) macros]))
                acc (b/sort-by-index before? (get by-src src)))))
           [parts k form clos [] [] []] srcs)
          rec (b/join-bytes (conj parts (closures-entry clos)))]
      (when (seq unmatched)
        (doseq [n (take 20 unmatched)] (println (cat* "RECORDS-EVESTREAM-STALE " n " (span matches no form of the current source)")))
        (die 1 (cat* "evestream: " (str (count unmatched)) " stale records — re-mint their files (toolchain/eve-mint)")))
      (write-bytes! (cat* outd "/p.rec") rec)
      (write-bytes! (cat* outd "/names") (b/join-bytes (mapcat (fn [n] [n "\n"]) names)))
      (write-bytes! (cat* outd "/macros") (b/join-bytes (mapcat (fn [n] [n "\n"]) macros)))
      (write-bytes! (cat* outd "/forms") (cat* (str form) "\n"))
      (println (cat* "RECORDS-EVESTREAM: " outd-label " · sources " (str (count srcs)) " · " (str form) " definitions · " (str k) " modules · "
                     "closures " (str (count clos)) " · macros " (str (count macros)) " · p.rec " (str (count rec)) " B"))
      0)))

;; ── write: THE SESSION's records into the layout ────────────────────────────────────────────────────────────────

(def ^:private big 1073741824)   ; records.py's 1 << 30: a unit with no request sorts after every request

(defn- va-name "\\x01va + nm (a rest arm's record name)" [nm] (cat* (b/byte-str 1) "va" nm))
(defn- va? "a name that begins \\x01va" [nm] (and (>= (count nm) 3) (= (.charCodeAt nm 0) 1) (= (subs nm 1 3) "va")))
(defn- clo? [nm] (and (some? nm) (starts? nm "clo-")))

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

(def ^:private row-tags #{"V" "C" "N" "T" "D" "K" "Y" "E" "I" "S" "R" "J" "A"})

(defn- parse-rows "records.py parse_rows: a session's rows, each split at its first seven spaces" [t]
  (into [] (keep (fn [l] (let [f (split-max l 32 7)] (when (and (>= (count f) 2) (contains? row-tags (first f))) f))))
        (text-lines t)))

(defn parse-prec
  "records.py parse_prec: a session's p.rec -> [[{:form :kind :name :leaves [[address bytes] …]} …] [[cid capc argc] …]]"
  [b]
  (let [n (count b)
        u (fn [p] [(wasm/uleb b p) (wasm/leb-end b p)])]
    (loop [p 0 recs [] clos []]
      (if (>= p n)
        [recs clos]
        (let [[t p] (u p)]
          (cond
            (= t 0) (recur p recs clos)
            (= t 1)
            (let [[form p] (u p) [kind p] (u p) [nl p] (u p) name (subs b p (+ p nl)) p (+ p nl) [lc p] (u p)
                  [lv p] (loop [k 0 p p lv []]
                           (if (= k lc) [lv p]
                               (let [[a p] (u p) [ll p] (u p)] (recur (inc k) (+ p ll) (conj lv [a (subs b p (+ p ll))])))))
                  [ml p] (u p)]
              (recur p (conj recs {:form form :kind kind :name name :leaves lv :modlen ml}) clos))
            (= t 2)
            (let [[cnt p] (u p)
                  [clos p] (loop [k 0 p p clos clos]
                             (if (= k cnt) [clos p]
                                 (let [[l p] (u p) cid (subs b p (+ p l)) p (+ p l) [a p] (u p) [c p] (u p)]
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

(defn- ns-of
  "records.py's re.search(rb'\\(ns\\s+([^\\s()\\[\\]{}]+)', text): the first `(ns` form's name, or nil"
  [t]
  (let [n (count t)
        ws? (fn [c] (or (= c 32) (and (<= 9 c) (<= c 13))))
        stop? (fn [c] (or (ws? c) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125)))]
    (loop [from 0]
      (let [i (find-bytes t "(ns" from)]
        (if (< i 0) nil
            (let [j (+ i 3)]
              (if (and (< j n) (ws? (.charCodeAt t j)))
                (let [k (loop [k j] (if (and (< k n) (ws? (.charCodeAt t k))) (recur (inc k)) k))
                      e (loop [e k] (if (and (< e n) (not (stop? (.charCodeAt t e)))) (recur (inc e)) e))]
                  (if (> e k) (subs t k e) (recur (inc i))))
                (recur (inc i)))))))))

(defn- basename-noext "os.path.splitext(os.path.basename(p))[0]" [p]
  (let [b (subs p (inc (last-index-of-byte p 47)))
        d (last-index-of-byte b 46)]
    (if (> d 0) (subs b 0 d) b)))

(defn- basename [p] (subs p (inc (last-index-of-byte p 47))))

(defn- form-texts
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
  "units_of's `every` tail (`write --forms`): a definition framed by reach goes home; a closure is its own record"
  [result recs kinfo reqsrc rows]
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
                   (om-put result src (conj (om-get result src [])
                                            (atom {:name nm :r0 (reduce min ix) :nr (count ix) :idxs (b/sort-ints (vec (set ix))) :s nil :e nil
                                                   :deps nil :source src :req tgt :seq 1000000 :inline []}))))))))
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

(defn- units-of
  "records.py units_of: the definitions a session's dump holds, by its rows -> [units recs clos], units an ordered map
   source -> [unit atom …]"
  [sdir rows reqsrc every]
  (let [[recs clos] (parse-prec (or (read-bytes (join-path sdir "p.rec")) (die 1 (cat* "records: no " sdir "/p.rec"))))
        rec (fn [i] (nth recs i))
        named-kind? (fn [r] (contains? #{1 2 3 4} (:kind r)))
        in-req? (fn [rid] (om-has? reqsrc rid))
        p1 (reduce (fn [st f]
                     (let [tag (first f)]
                       (cond
                         (= tag "Y") (let [r0 (to-int (nth f 1))] (assoc st :ys (assoc (:ys st) r0 (conj (get (:ys st) r0 []) [(nth f 7) (to-int (nth f 2))]))))
                         (= tag "J") (let [r0 (to-int (nth f 1))] (assoc st :js (assoc (:js st) r0 (conj (get (:js st) r0 []) (nth f 7)))))
                         (= tag "K") (let [r0 (to-int (nth f 1)) nr (to-int (nth f 2)) s (to-int (nth f 3)) e (to-int (nth f 4))]
                                       (assoc st :kinfo (om-put (:kinfo st) r0 {:name (nth f 7) :r0 r0 :nr nr :s s :e e :deps (get (:ys st) r0 [])})
                                              :ys (dissoc (:ys st) r0)))
                         (= tag "D") (assoc st :req-end (assoc (:req-end st) (to-int (nth f 1)) (to-int (nth f 6))))
                         (= tag "C") (let [rid (to-int (nth f 1))] (assoc st :cby (assoc (:cby st) rid (conj (get (:cby st) rid []) [(to-int (nth f 4)) (to-int (nth f 3)) (nth f 7)]))))
                         :else st)))
                   {:ys {} :js {} :kinfo (om) :req-end {} :cby {}} rows)
        js (:js p1) cby (:cby p1)
        ;; starts: [[rid lo hi] …] in rid order
        starts (loop [ks (b/sort-ints (vec (keys (:req-end p1)))) prev 0 out []]
                 (if (empty? ks) out
                     (let [rid (first ks) hi (get (:req-end p1) rid)] (recur (rest ks) hi (conj out [rid prev hi])))))
        start-of (into {} (map (fn [[rid lo hi]] [rid [lo hi]]) starts))
        kinfo (reduce (fn [o [r0 k]]
                        (om-put o r0 (assoc k :req (some (fn [[rid lo hi]] (when (and (<= lo r0) (< r0 hi)) rid)) starts))))
                      (om) (om-entries (:kinfo p1)))
        vdef (reduce (fn [m f] (if (and (= (first f) "V") (starts? (nth f 7) "#'")) (assoc m (subs (nth f 7) 2) (to-int (nth f 1))) m)) {} rows)
        firstleaf (reduce (fn [m [rid lo hi]]
                            (if (not (in-req? rid)) m
                                (reduce (fn [m i]
                                          (reduce (fn [m [_ t]]
                                                    (if (and (or (>= (index-of-byte t 47 1) 0) (starts? t "clo-")) (not (contains? m t))) (assoc m t rid) m))
                                                  m (:leaves (rec i))))
                                        m (range lo hi))))
                          {} starts)
        kcov (atom (reduce (fn [s [r0 k]] (into s (range r0 (+ r0 (:nr k))))) #{} (om-entries kinfo)))
        walked (atom #{}) late (atom {}) orphan (atom []) cur-dr (atom nil) cur-form (atom nil)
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
                      dr (if (and (nil? dr) (not (in-req? rid))) (get firstleaf nm) dr)
                      cur (when (and (some? dr) (in-req? dr)) nm)]
                  (when cur
                    (late-add! dr [cur [i] nil]) (swap! kcov conj i) (swap! walked conj i) (reset! cur-dr dr) (reset! cur-form (:form r)))
                  (recur (inc i) cur))
                (and (some? cur) (= (:form r) @cur-form))
                (do (swap! (peek (get @late @cur-dr)) (fn [x] (assoc x 1 (conj (nth x 1) i))))
                    (swap! kcov conj i) (swap! walked conj i) (recur (inc i) cur))
                :else
                (do (when (and (clo? nm) (not (contains? @kcov i))) (swap! orphan conj i))
                    (recur (inc i) nil))))))))
    (let [owner (reduce (fn [m [i r]]
                          (reduce (fn [m [_ t]] (if (and (starts? t "clo-") (not (contains? m t)) (not= t (:name r))) (assoc m t i) m)) m (:leaves r)))
                        {} (map-indexed vector recs))
          wlo (b/sort-by-index (fn [x y] (tuple< x y)) (mapv (fn [[rid lo _]] [lo rid]) starts))
          wlo-lo (mapv first wlo)
          win (fn [i] (let [j (dec (bisect-right wlo-lo i))] (when (>= j 0) (second (nth wlo j)))))
          py-or (fn [& xs] (some (fn [x] (when (and (some? x) (not= x 0)) x)) xs))
          home (fn home [i depth]
                 (let [r (rec i) nm (:name r)
                       dr (when (and (named-kind? r) (not (clo? nm)) (> (count nm) 0))
                            (py-or (get vdef nm) (when (va? nm) (get vdef (subs nm 3))) (get firstleaf nm)))]
                   (cond (and (some? dr) (in-req? dr)) dr
                         (and (clo? nm) (< depth 12) (contains? owner nm)) (home (get owner nm) (inc depth))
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
                                           named (filterv (fn [i] (and (named-kind? (rec i)) (not (clo? (:name (rec i)))))) idxs)]
                                       (conj units (atom {:name (when (seq named) (:name (rec (first named)))) :r0 (first idxs) :nr (count idxs) :idxs idxs
                                                          :s nil :e nil :deps nil :source src :req rid}))))
                                   units (b/sort-ints (vec (keys groups))))
                     units (reduce (fn [units la]
                                     (let [[nm idx dps] @la
                                           u (some (fn [u] (when (= (:name @u) nm) u)) units)]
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
        [(if every (units-every result recs kinfo reqsrc rows) result) recs clos]))))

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

(defn- calls-any?
  "records.py calls_to over a walk already made: does any of the call targets `calls` name a function import in names"
  [s calls names]
  (let [imps (reduce (fn [imps [id a _]] (if (= id 2) (mapv (fn [[m f _ _]] (cat* m "." f)) (filterv (fn [x] (= (nth x 2) 0)) (import-list s a))) imps)) [] (sections s))]
    (boolean (some (fn [[i f]] (and (contains? names f) (contains? calls i))) (map-indexed vector imps)))))

(defn- canonical
  "records.py canonical: a session's module (leaves as i32.const <address>) and its leaves [[address bytes] …] ->
   [canonical bytes, the leaf order [address …], the vs.pos payload or nil, the module's memory offsets (mem-offsets:
   a leaf rewrite moves no memarg, so the one walk serves both)]"
  [s leaves]
  (let [addr-idx (reduce (fn [m [k [a _]]] (if (contains? m a) (die 1 (cat* "records: a leaf address twice in one record: " (str a))) (assoc m a k)))
                         {} (map-indexed vector leaves))
        names (mapv second leaves)
        _ (when (not= (count (set names)) (count names)) (die 1 "records: two leaves of one record share name bytes — their imports cannot be told apart"))
        seen (atom #{}) i64 (atom 0) pos (atom nil) offs (atom #{}) calls (atom #{})
        add-off (fn [o] (when-not (contains? @offs o) (swap! offs conj o)))
        out (reduce
             (fn [out [id a e]]
               (cond
                 (and (or (= id 6) (= id 11))) (die 1 (cat* "records: a record module with a global or data section (section " (str id) ")"))
                 (and (= id 0) (let [nl (wasm/uleb s a) q (wasm/leb-end s a)] (= (subs s q (+ q nl)) "vs.pos")))
                 (let [nl (wasm/uleb s a) q (wasm/leb-end s a)] (reset! pos (subs s (+ q nl) e)) out)
                 (= id 10)
                 ;; cut only at a leaf site: the bytes between are one run (MEASURED 2026-11-24: a piece an
                 ;; instruction was 35.6 s of a 1,362-unit write)
                 (let [bodies (mapv (fn [[bs is be]]
                                      (let [nb (loop [p is cut bs parts []]
                                                 (if (>= p be) (b/join-bytes (conj parts (subs s cut be)))
                                                     (let [op (.charCodeAt s p) q (step s p)]
                                                       (cond
                                                         (= op 0x41)
                                                         (let [v (wasm/sleb s (inc p)) k (get addr-idx v)]
                                                           (if (some? k)
                                                             (do (when-not (contains? @seen v) (swap! seen conj v))
                                                                 (recur q q (conj parts (subs s cut p) "#" (b/uleb k))))
                                                             (recur q cut parts)))
                                                         (= op 0x42) (do (when (contains? addr-idx (wasm/sleb s (inc p))) (swap! i64 inc)) (recur q cut parts))
                                                         (or (= op 0x10) (= op 0x12))
                                                         (let [x (wasm/uleb s (inc p))] (when-not (contains? @calls x) (swap! calls conj x)) (recur q cut parts))
                                                         (and (>= op 0x28) (<= op 0x3e)) (do (add-off (wasm/uleb s (wasm/leb-end s (inc p)))) (recur q cut parts))
                                                         (= op 0xfe) (let [sub (wasm/uleb s (inc p)) r (wasm/leb-end s (inc p))]
                                                                       (when (not= sub 3) (add-off (wasm/uleb s (wasm/leb-end s r))))
                                                                       (recur q cut parts))
                                                         :else (recur q cut parts)))))]
                                        (cat* (b/uleb (count nb)) nb)))
                                    (body-parts s a e))]
                   (conj out [id (b/join-bytes (cons (b/uleb (count bodies)) bodies))]))
                 :else (conj out [id (subs s a e)])))
             [] (sections s))]
    (when (> @i64 0) (die 1 (cat* "records: " (str @i64) " leaf sites are i64.const — the canonical form carries i32 leaves only")))
    (when (some (fn [[a _]] (not (contains? @seen a))) leaves) (die 1 "records: leaves the stream names that no i32.const holds"))
    (let [order (mapv first leaves)
          out (mapv (fn [[id pay]]
                      (if (= id 2)
                        (let [ents (import-list pay 0)]
                          (when (some (fn [x] (= (nth x 2) 3)) ents) (die 1 "records: a record module importing a global"))
                          [id (b/join-bytes (concat [(b/uleb (+ (count ents) (count order)))] (map (fn [x] (nth x 3)) ents)
                                                    (mapcat (fn [lb] [(b/uleb 1) "l" (b/uleb (count lb)) lb (b/byte-str 3) (b/byte-str 0x7f) (b/byte-str 0)]) names)))])
                        [id pay]))
                    out)]
      (when (and (seq order) (not (some (fn [[id _]] (= id 2)) out))) (die 1 "records: leaves but no import section"))
      [(b/join-bytes (cons "\u0000asm\u0001\u0000\u0000\u0000" (map (fn [[id pay]] (sec-bytes id pay)) out))) order @pos @offs @calls])))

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
    (let [u (fn [p] [(wasm/uleb b p) (wasm/leb-end b p)])
          [ver p] (u 0) [nf p] (u p)
          p (loop [k 0 p p] (if (= k nf) p (let [[l p] (u p)] (recur (inc k) (+ p l)))))
          [n p] (u p)
          ls (loop [k 0 p p ls [(cat* "vs-pos " (str ver) " relative")]]
               (if (= k n) ls
                   (let [[vals p] (loop [j 0 p p vals []] (if (= j 6) [vals p] (let [[v p] (u p)] (recur (inc j) p (conj vals v)))))
                         [l p] (u p) mac (subs b p (+ p l)) p (+ p l)
                         [off fl ln col eln ecol] vals
                         [ln eln] (if (and (= fl 2) form-line) [(- ln (dec form-line)) (- eln (dec form-line))] [ln eln])]
                     (recur (inc k) p (conj ls (rstrip-py (cat* (if at (at off) (str off)) " " (str fl) " " (str ln) " " (str col) " " (str eln) " " (str ecol) " " mac)))))))]
      (b/join-bytes (mapcat (fn [l] [l "\n"]) ls)))))

(defn- qbytes "records.py qbytes: a leaf's bytes quoted (a leaf of printable bytes and no quote or backslash as it is)" [s]
  (if (let [n (count s)] (loop [i 0] (cond (>= i n) true
                                           (let [c (.charCodeAt s i)] (and (>= c 32) (< c 127) (not= c 0x22) (not= c 0x5c))) (recur (inc i))
                                           :else false)))
    (cat* "\"" s "\"")
  (cat* "\"" (b/join-bytes (map (fn [i] (let [c (.charCodeAt s i)]
                                          (cond (or (= c 0x22) (= c 0x5c)) (cat* "\\" (b/byte-str c))
                                                (and (>= c 32) (< c 127)) (b/byte-str c)
                                                :else (cat* "\\x" (wasm/hex2 c)))))
                                (range (count s))))
        "\"")))

(defn- roles [recs idxs]
  (first (reduce (fn [[out seen] i]
                   (let [r (nth recs i) nm (:name r)
                         role (if (clo? nm) nm
                                  (case (:kind r) 1 "fn" 3 "fn" 4 "fn" 2 "value" 0 "meta" (die 1 (cat* "records: kind " (str (:kind r))))))]
                     (if (contains? seen role)
                       (let [k (inc (get seen role))] [(conj out (cat* role "." (str k))) (assoc seen role k)])
                       [(conj out role) (assoc seen role 0)])))
                 [[] {}] idxs)))

(defn- record-text [name source span mods drop-hc inline seq]
  (let [offs (reduce (fn [acc m] (into acc (:offs m))) #{} mods)
        ls (concat ["vs-record 1" (cat* "name " name) (cat* "source " source)]
                   (when (some? span) [(cat* "span sha256:" (sha span) " " (str (count span)))])
                   (when (and (some? seq) (not= seq 0)) [(cat* "order " (str seq))])
                   (map (fn [m] (cat* "module " (:role m) " " (:role m) ".wasm sha256:" (sha (:canon m)) " " (str (count (:canon m))) " kind=" (str (:kind m))
                                      (if (:cid m) (cat* " cid=" (:cid m) " capc=" (str (:capc m)) " argc=" (str (:argc m))) "")
                                      (if (and (:arity m) (not= (:arity m) 0)) (cat* " arity=" (str (:arity m))) "")
                                      (if (:rest m) " rest=1" "")
                                      (if (:fname m) (cat* " fname=" (:fname m)) "")))
                        mods)
                   (mapcat (fn [m] (map-indexed (fn [k lb] (cat* "leaf " (:role m) " " (str k) " " (qbytes lb))) (:leaves m))) mods)
                   (map (fn [t] (cat* "inline " t)) (sort-strs (vec (set inline))))
                   (when drop-hc ["link drop-hc   # a module calls the interop imports h.c0-2: a pair link keeps the template's member"])
                   [(cat* "layout " (layout-family offs))])]
    (b/join-bytes (mapcat (fn [l] [l "\n"]) ls))))

(defn- with-minter
  "records.py with_minter: rec with its minter line — a re-mint whose digest equals the old record's keeps the old
   minter and adds this builder as a cutoff"
  [rec old minter]
  (let [minter (if (and (some? minter) (not= minter "")) minter "unknown")
        rec (b/join-bytes (mapcat (fn [l] [l "\n"]) (filter (fn [l] (and (> (count l) 0) (not (starts? l "minter ")))) (lines rec))))]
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

(defn ends? [s x] (let [n (count s) k (count x)] (and (>= n k) (= (subs s (- n k)) x))))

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
  "records.py write_unit -> [name changed?]"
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
                            [[] #{}] (map vector idxs raws cans)))
        _ (pm :w-raws+dedupe)
        idxs (mapv first keep) raws (mapv second keep) cans (mapv (fn [x] (nth x 2)) keep)
        name (or (:name m0) (cat* "_top/" (subs (sha (b/join-bytes raws)) 0 12)))
        ;; a module without the bytes of an `h`.`c…` import name calls none (the walk only when it might)
        ;; records.py calls_to, answered from the canonical walk's call targets (no second walk)
        drop-hc (boolean (some (fn [[m c]] (and (some (fn [x] (contains-bytes? m x)) (:hc-pats ctx)) (calls-any? m (nth c 4) #{"h.c0" "h.c1" "h.c2"}))) (map vector raws cans)))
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
                [[] []] (map vector (roles recs idxs) idxs raws cans))
        d (join-path root (def-rel name))
        _ (pm :w-canonical+pos)
        role-set (set (map :role mods))]
    ((:touch ctx) d)
    (when (dir? d)
      (doseq [f (or (list-dir d) [])]
        (when (or (ends? f ".wasm") (ends? f ".cwasm"))
          (when-not (contains? role-set (subs f 0 (last-index-of-byte f 46))) (wasi/path-unlink-file (join-path d f))))))
    (mkdirs! d)
    (let [rp (join-path d "record")
          old (read-bytes rp)
          _ (pm :w-dir)
          rt (record-text name (:source m0) span mods drop-hc (or (:inline m0) []) (:seq m0))
          _ (pm :w-record-text)
          rec (with-minter rt old (:minter ctx))
          _ (pm :w-with-minter)
          changed (or (nil? old) (not= (record-digest old) (record-digest rec)))]
      (when (not= old rec) (write-bytes! rp rec))
      (doseq [m mods]
        (let [wp (join-path d (cat* (:role m) ".wasm"))]
          (when (not= (read-bytes wp) (:canon m)) (write-bytes! wp (:canon m)))))
      (pm :w-write)
      (let [dp (join-path d "deps")]
        (if (some? (:deps m0))
          (write-bytes! dp (py-text (b/join-bytes (mapcat (fn [n] [n "\n"]) (sort-strs (vec (set (map first (:deps m0)))))))))
          (when (exists? dp) (wasi/path-unlink-file dp))))
      (let [pt (if (forms-quiet? ctx)
                 ""
                 (b/join-bytes (mapcat (fn [[role p]] (when (some? p) [(cat* "== " role "\n") p])) poss)))
            pp (join-path d "pos")]
        (cond (> (count pt) 0) (write-bytes! pp (py-text pt))
              (and (:forms ctx) (exists? pp)) (wasi/path-unlink-file pp)))
      [name changed])))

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

(defn- stmt-form-spans! [ctx src us reqsrc reqbytes]
  (when-not (contains? compiler-corpus src)
    (let [mine (vec (keep (fn [[rid [s2 _]]] (when (and (= s2 src) (contains? reqbytes rid)) rid)) (om-entries reqsrc)))
          whole (set (map (fn [rid] (sha (get reqbytes rid))) mine))]
      (doseq [u us]
        (let [m @u]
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
                      (swap! u assoc :name (cat* (get @(:stmt-ns ctx) src (basename-noext src)) "/__form" (str j))))
                    (swap! u assoc :s 0 :e (count rb))))))))))))

(defn- stmt-named! [src us recs reqbytes]
  (when-not (contains? compiler-corpus src)
    (let [todo (filterv (fn [u] (and (nil? (:s @u)) (not (:held @u)))) us)
          srcbytes (some (fn [u] (get reqbytes (:req @u))) us)]
      (when (and (seq todo) (some? srcbytes))
        (let [fts (form-texts srcbytes)
              starts (mapv second fts)
              by-start (reduce (fn [m [j s]] (assoc m s j)) {} (map-indexed vector starts))
              deltas (set (keep (fn [u] (let [m @u] (when (and (some? (:name m)) (some? (:s m)) (contains? by-start (:s m)))
                                                      (- (:form (nth recs (:r0 m))) (get by-start (:s m)))))) us))
              deltas (if (empty? deltas) #{(reduce min (map (fn [u] (:form (nth recs (:r0 @u)))) us))} deltas)]
          (if (not= (count deltas) 1)
            (println (cat* "RECORDS-STATEMENTS " (py-text src) ": the form offset is not one value (["
                                    (b/join-bytes (interpose ", " (map str (b/sort-ints (vec deltas))))) "]) — statements left unnamed"))
            (let [delta (first deltas)
                  nsn (or (ns-of srcbytes) (basename-noext src))]
              (doseq [u todo]
                (let [m @u j (- (:form (nth recs (:r0 m))) delta)]
                  (when (and (<= 0 j) (< j (count fts)))
                    (let [[f s] (nth fts j)]
                      (if (some? (:name m))
                        (if (not (contains-bytes? f (short-name (:name m))))
                          (println (cat* "RECORDS-STATEMENTS " (py-text src) ": " (py-text (:name m)) " is not named by form " (str j) " — left without a span"))
                          (swap! u assoc :s s :e (+ s (count f))))
                        (swap! u assoc :name (cat* nsn "/__form" (str j)) :s s :e (+ s (count f)))))))))))))))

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

(defn write
  "records.py write <session-dir> <ses.out> <root> <req>=<source>[:<file>] … [--only=@<names>] [--forms] [--minter=<sha>]:
   the session's records into the layout -> 0. vanames-file: records.py's RECORDS_VANAMES (the rest-arm names every
   session dumped), or nil; the minter otherwise $VS_RECORDS_MINTER"
  [vsdir sdir out root pairs vanames-file]
  (reset! vs-dir vsdir)
  (reset! plast (System/currentTimeMillis))
  (let [[reqsrc only forms minter]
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
        src-of (atom {})
        home-of (if (dir? root)
                  (reduce (fn [m [rel _ raw]]
                            (let [r (read-head raw)]
                              (swap! src-of assoc rel (:source r))
                              (if (some? (:name r)) (assoc m (:name r) [(:source r) (:span r) (:order r)]) m)))
                          {} (all-defs root))
                  {})
        _ (trace "write: home-of")
        held (set (keys home-of))
        snap (atom {}) touched (atom #{})
        _ (trace "write: snapshot")
        rows (parse-rows (or (read-bytes out) (die 1 (cat* "records: cannot read " out))))
        _ (trace (str "write: rows " (count rows)))
        [units recs clos] (units-of sdir rows reqsrc forms)
        _ (trace "write: units-of")
        arity (reduce (fn [m f] (if (= (first f) "A") (assoc m (to-int (nth f 2)) (to-int (nth f 3))) m)) {} rows)
        vanames (into (set (filter va? (map :name recs)))
                      (when vanames-file
                        (keep (fn [l] (when (> (count (strip l)) 0) l)) (text-lines (or (read-bytes vanames-file) (die 1 (cat* "records: cannot read " vanames-file)))))))
        stmt-ns (atom (reduce (fn [m [_ [src _]]]
                                (if (contains? m src) m
                                    (let [t (read-bytes (join-path vsdir src))] (assoc m src (or (when t (ns-of t)) (basename-noext src))))))
                              {} (om-entries reqsrc)))
        ctx {:arity arity :vanames vanames :minter minter :forms forms :stmt-ns stmt-ns :nl (atom {})
             :touch (fn [d] (snapshot-dir! snap touched d))
             ;; records.py builds the cid table a unit; it is the session's, so once (MEASURED 2026-11-24: 16.9 s of a
             ;; 1,362-unit write rebuilt a 2,835-entry map per unit)
             :cidinfo (into {} (map (fn [[c a x]] [c [a x]]) clos))
             ;; an `h`.`c0`-`c2` import's name bytes: a module holding none of them calls none
             :hc-pats (mapv (fn [d] (cat* "h" (b/byte-str 2) "c" d)) ["0" "1" "2"])}
        reqbytes (reduce (fn [m [rid [_ sf]]] (let [t (read-bytes (join-path sdir sf))] (if t (assoc m rid t) m))) {} (om-entries reqsrc))
        reqof (reduce (fn [m [rid [src _]]] (assoc m src rid)) {} (b/sort-by-index (fn [x y] (< (first x) (first y))) (vec (om-entries reqsrc))))
        ;; A RECOMPILED CALLER GOES HOME
        units (reduce
               (fn [units src]
                 (let [[units stay]
                       (reduce
                        (fn [[units stay] u]
                          (let [nm (:name @u) h (when nm (get home-of nm))]
                            (if (or (nil? h) (nil? (first h)) (= (first h) src) (:held @u))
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
        acc (atom {:written [] :changed [] :skipped []})]
    (trace "write: rehomed")
    (doseq [src (:k units)]
      (let [us (om-get units src) produced (atom #{})]
        (if forms (stmt-form-spans! ctx src us reqsrc reqbytes) (stmt-named! src us recs reqbytes))
        (doseq [u us]
          (let [m @u srcbytes (get reqbytes (:req m))]
            (cond
              (nil? (:name m))
              (let [ix (idxs-of u)]
                (swap! acc update :skipped conj [src (count ix) (b/sort-ints (vec (set (map (fn [i] (:kind (nth recs i))) ix))))]))
              (and (some? only) (not (contains? only (:name m))) (not (contains? held (:name m)))) (swap! produced conj (:name m))
              (:held m) (swap! produced conj (:name m))
              :else
              (let [[nm ch] (write-unit ctx root u recs clos sdir srcbytes)]
                (swap! src-of assoc (def-rel nm) (:source @u))
                (swap! produced conj nm)
                (swap! acc update :written conj nm)
                (when ch (swap! acc update :changed conj nm))))))
        (trace (str "write: units of " src))
        (when-not forms
          (doseq [[rel d] (def-dirs root)]
            (let [sl (index-of-byte rel 47 0) ns (unesc (subs rel 0 sl)) n (unesc (subs rel (inc sl)))
                  nm (if (not= ns "_") (cat* ns "/" n) n)
                  known (contains? @src-of rel)
                  raw (when-not known (read-bytes (join-path d "record")))
                  rs (if known (get @src-of rel) (when raw (:source (read-record raw))))]
              (when (and (some? raw) (not known)) (swap! src-of assoc rel rs))
              (when (and (or known (some? raw)) (not (contains? @produced nm)) (= rs src))
                (snapshot-dir! snap touched d) (rm-tree! d) (swap! src-of dissoc rel) (println (py-text (cat* "RECORDS-DELETED " nm)))))))))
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
      0)))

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
        hexv* (fn [c] (cond (and (<= 48 c) (<= c 57)) (- c 48) (and (<= 97 c) (<= c 102)) (- c 87) (and (<= 65 c) (<= c 70)) (- c 55) :else -1))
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
                             (recur (inc m) (if (and (some? v) (and (<= 1 v) (<= v 255))) (conj out (subs ivt (+ m 2) (dec e))) out))))))))]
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
      (let [ws? (fn [c] (or (= c 32) (and (<= 9 c) (<= c 13))))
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
  (when-not (and (= (count minter-sha) 64) (every? (fn [i] (let [c (.charCodeAt minter-sha i)] (or (and (<= 48 c) (<= c 57)) (and (<= 97 c) (<= c 102))))) (range 64)))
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
