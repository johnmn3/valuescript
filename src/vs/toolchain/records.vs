(ns vs.toolchain.records
  "vs.toolchain.records — THE RECORDS TOOL in the language (docs/build-as-library.md change list item 8, §8 its ledger):
   the verbs of toolchain/records.py ported one at a time, each held byte-identical to the Python's output on this tree
   before the next, as a library a build program calls in-process and as the tool toolchain/records.vs. The layout,
   the provenance rule and every verb's contract are records.py's header (its docstring); this file re-encodes them
   and decides nothing new.

   Ported: `check` (THE PROVENANCE RULE: span, stamps, layout, minter, the lifted closures) and `linkstream` (THE
   BUILDER LINK's stream from the tree alone: all.rec + m<k>.wasm, one run per corpus file in CORPUS order). Each
   prints its report lines to *out* and answers its exit code; a refusal throws ex-info {:records/exit 1} whose message
   is records.py's SystemExit text.

   Paths are absolute: the root, the out dir, and `vs-dir` — the ValueScript tree a record's `source` is read against
   (records.py's VSDIR). Names are byte strings and are only ever joined by vs.toolchain.bytes/join-bytes: a record's
   name may begin with the byte 0x01 (a rest arm's `\\x01va<ns>/<name>`), which `str` does not carry as a piece
   (merge2.vs stream-bytes)." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sha256 :as h]
            [vs.toolchain.wasm :as wasm]))

(b/init-bytes!)

(defn- cat* [& parts] (b/join-bytes parts))

(def ^:private trace? (some? (System/getenv "VS_RECORDS_TRACE")))
(def ^:private t0 (System/currentTimeMillis))
(defn- trace "a phase's elapsed milliseconds on stderr, under VS_RECORDS_TRACE" [msg]
  (when trace? (binding [*out* *err*] (println (str "RECORDS-TRACE " (- (System/currentTimeMillis) t0) " ms " msg)))))

(defn- die [code msg] (throw (ex-info msg {:records/exit code})))

;; ── paths and the file system (one wasi arm each; a failure is the errno as a number) ─────────────────────────────

(def ^:private vs-dir (atom "/"))
(defn- join-path [a x] (cat* a "/" x))

(defn- read-bytes "the file's bytes, or nil" [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))
(defn- stat-type "3 a directory, 4 a regular file, … — nil when it cannot be stat'ed" [p]
  (let [r (wasi/path-filestat p)] (if (number? r) nil (.charCodeAt r 16))))
(defn- exists? [p] (not (nil? (stat-type p))))
(defn- dir? [p] (= 3 (stat-type p)))

(defn- u64-at [s k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn- list-dir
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

(defn- mkdirs! [p]
  (when-not (dir? p)
    (let [i (loop [i (dec (count p))] (cond (<= i 0) 0 (= (.charCodeAt p i) 47) i :else (recur (dec i))))]
      (when (> i 0) (mkdirs! (subs p 0 i)))
      (wasi/path-create-directory p))))

(defn- write-bytes! [p s]
  (let [e (wasi/path-write p s 0)] (when-not (= e 0) (die 1 (cat* "records: cannot write " p " (errno " (str e) ")")))))

;; ── bytes: lines, fields, prefixes ──────────────────────────────────────────────────────────────────────────────

(defn- find-bytes "the first byte index at or after `from` where x occurs in s, or -1" [s x from]
  (if (>= from (count s)) -1 (let [i (str/index-of s x from)] (if (nil? i) -1 i))))

(defn- split-at-byte
  "every segment of s between bytes c (Python's s.split(c): empty segments kept, the trailing one too)"
  [s c]
  (let [sep (b/byte-str c) n (count s)]
    (loop [st 0 out []]
      (let [i (find-bytes s sep st)]
        (if (< i 0) (conj out (subs s st n)) (recur (inc i) (conj out (subs s st i))))))))

(defn- lines [s] (split-at-byte s 10))

(defn- text-lines
  "a text file's lines as Python iterates them, newline stripped (a final newline ends the last line); [] for nil"
  [s]
  (if (nil? s) [] (let [ls (lines s)] (if (= (peek ls) "") (pop ls) ls))))
(defn- fields [l] (split-at-byte l 32))

(defn- starts? [s p] (let [n (count p)] (and (>= (count s) n) (= (subs s 0 n) p))))

(defn- index-of-byte [s c from] (find-bytes s (b/byte-str c) from))
(defn- last-index-of-byte [s c] (loop [i (dec (count s))] (cond (< i 0) -1 (= (.charCodeAt s i) c) i :else (recur (dec i)))))

(defn- after-colon "s after its first `:` (str.split(':', 1)[1])" [s] (subs s (inc (index-of-byte s 58 0))))

(defn- pre16 [s] (subs s 0 (min 16 (count s))))

(defn- sha [s] (h/hex s))

(defn- parse-int [s] (loop [i 0 v 0] (if (< i (count s)) (recur (inc i) (+ (* v 10) (- (.charCodeAt s i) 48))) v)))

;; ── names and paths (records.py esc / unesc / split_name / def_dir) ─────────────────────────────────────────────

(def ^:private hexd "0123456789abcdef")

(defn- esc [s]
  (let [n (count s)]
    (b/join-bytes
     (map (fn [i] (let [c (.charCodeAt s i)]
                    (if (and (or (<= 97 c 122) (<= 48 c 57) (= c 46) (= c 95) (= c 45)) (not (and (= i 0) (= c 46))))
                      (b/byte-str c)
                      (cat* "%" (subs hexd (quot c 16) (inc (quot c 16))) (subs hexd (rem c 16) (inc (rem c 16)))))))
          (range n)))))

(defn- hexv [c] (cond (<= 48 c 57) (- c 48) (<= 97 c 102) (- c 87) :else -1))

(defn- unesc [s]
  (let [n (count s)]
    (b/join-bytes
     (loop [i 0 out []]
       (cond (>= i n) out
             (and (= (.charCodeAt s i) 37) (< (+ i 2) n) (>= (hexv (.charCodeAt s (inc i))) 0) (>= (hexv (.charCodeAt s (+ i 2))) 0))
             (recur (+ i 3) (conj out (b/byte-str (+ (* 16 (hexv (.charCodeAt s (inc i)))) (hexv (.charCodeAt s (+ i 2)))))))
             :else (recur (inc i) (conj out (b/byte-str (.charCodeAt s i)))))))))

(defn- split-name [nm]
  (let [i (if (and (> (count nm) 0) (= (.charCodeAt nm 0) 47)) -1 (index-of-byte nm 47 1))]
    (if (> i 0) [(subs nm 0 i) (subs nm (inc i))] ["_" nm])))

(defn- def-rel "a definition's directory under the root: <esc ns>/<esc name>" [nm]
  (let [[ns n] (split-name nm)] (cat* (esc ns) "/" (esc n))))

;; ── the record file (records.py read_record, record_digest, parse_minter) ───────────────────────────────────────

(def ^:private provenance ["layout " "minter " "order "])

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

(defn- record-digest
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
      (b/join-bytes
       (loop [i 1 out []]
         (cond (>= i n) out
               (= (.charCodeAt s i) 92)
               (if (= (.charCodeAt s (inc i)) 120)
                 (recur (+ i 4) (conj out (b/byte-str (+ (* 16 (hexv (.charCodeAt s (+ i 2)))) (hexv (.charCodeAt s (+ i 3)))))))
                 (recur (+ i 2) (conj out (subs s (inc i) (+ i 2)))))
               :else (recur (inc i) (conj out (subs s i (inc i))))))))))

(defn- field1 "the second space-separated field of a line" [l]
  (let [i (index-of-byte l 32 0)]
    (if (< i 0) nil (let [j (index-of-byte l 32 (inc i))] (subs l (inc i) (if (< j 0) (count l) j))))))

(defn- parse-module [l]
  (let [f (fields l)]
    (reduce (fn [m kv] (let [i (index-of-byte kv 61 0) k (subs kv 0 i) v (subs kv (inc i))]
                         (assoc m k (if (contains? int-keys k) (parse-int v) v))))
            {"role" (nth f 1) "file" (nth f 2)} (drop 5 f))))

(defn- read-record
  "a record file's text -> {:name :source :span :link :layout :order :mods [{…}] :leafq [[role quoted] …]}; a
   module's leaves are (leaves-of r role)"
  [raw]
  (loop [ls (seq (lines raw)) name nil source nil span nil order nil link nil layout nil mods [] leafq []]
    (if (nil? ls)
      {:name name :source source :span span :order order :link link :layout layout :mods mods :leafq leafq}
      (let [l (first ls) c (if (> (count l) 0) (.charCodeAt l 0) 0) more (next ls)]
        (cond
          (and (= c 108) (starts? l "leaf "))
          (let [i (index-of-byte l 32 5) q (index-of-byte l 32 (inc i))]
            (recur more name source span order link layout mods (conj leafq [(subs l 5 i) (subs l (inc q))])))
          (and (= c 109) (starts? l "module ")) (recur more name source span order link layout (conj mods (parse-module l)) leafq)
          (and (= c 110) (starts? l "name ")) (recur more (subs l 5) source span order link layout mods leafq)
          (and (= c 115) (starts? l "source ")) (recur more name (field1 l) span order link layout mods leafq)
          (and (= c 115) (starts? l "span ")) (recur more name source (field1 l) order link layout mods leafq)
          (and (= c 111) (starts? l "order ")) (recur more name source span (parse-int (field1 l)) link layout mods leafq)
          (and (= c 108) (starts? l "link ")) (recur more name source span order (or link (field1 l)) layout mods leafq)
          (and (= c 108) (starts? l "layout ")) (recur more name source span order link (subs l 7) mods leafq)
          (= l "name") (recur more "" source span order link layout mods leafq)
          (= l "layout") (recur more name source span order link "" mods leafq)
          :else (recur more name source span order link layout mods leafq))))))

(defn- leaves-of "a module's leaves (by its role), in the record's order, as bytes" [r role]
  (into [] (keep (fn [[ro q]] (when (= ro role) (unq q)))) (:leafq r)))

(defn- all-defs
  "[[relpath dir raw] …] — every definition directory holding a `record`, namespaces then names in byte order"
  [root]
  (reduce (fn [out ns]
            (let [nd (join-path root ns)]
              (if (or (starts? ns ".") (not (dir? nd)))
                out
                (reduce (fn [out n]
                          (let [d (join-path nd n) raw (read-bytes (join-path d "record"))]
                            (if (nil? raw) out (conj out [(cat* ns "/" n) d raw]))))
                        (do (trace (str "list " ns)) out) (b/sort-strings (or (list-dir nd) []))))))
          [] (b/sort-strings (or (list-dir root) []))))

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

(defn- split-forms
  "the top-level form spans of a source as [[start end] …] (records.py split_forms, byte for byte: inside a form the
   scan jumps from one special byte to the next)"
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

(defn- step [s p]
  (let [op (.charCodeAt s p)
        q (if (and (>= op 0x28) (<= op 0x3e)) (wasm/leb-end s (wasm/leb-end s (inc p))) (wasm/instr-end s p))]
    (when (< q 0) (die 1 (cat* "records: an opcode THE LINK walk does not carry at " (str p) ": " (str op))))
    q))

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
  (if (= (count s) 0)
    acc
    (reduce (fn [acc [id a e]]
              (if (not= id 10) acc
                  (each-body s a e
                             (fn [acc _ is be]
                               (loop [p is acc acc]
                                 (if (>= p be) acc
                                     (let [op (.charCodeAt s p) q (step s p)]
                                       (cond (and (>= op 0x28) (<= op 0x3e))
                                             (recur q (conj acc (wasm/uleb s (wasm/leb-end s (inc p)))))
                                             (= op 0xfe)
                                             (let [sub (wasm/uleb s (inc p)) r (wasm/leb-end s (inc p))]
                                               (if (= sub 3) (recur q acc) (recur q (conj acc (wasm/uleb s (wasm/leb-end s r))))))
                                             :else (recur q acc))))))
                             acc)))
            acc (sections s))))

(def ^:private layout-value #{0 4 8 12 16 20 24 28 36 40 44 48 52 328 332 336})
(def ^:private layout-collection #{256 325 32 328 332 336})

(defn- layout-family [offs]
  (let [fam (filterv some? [(when (some layout-value offs) "value") (when (some layout-collection offs) "collection")])
        other (b/sort-ints (filterv (fn [o] (and (not (contains? layout-value o)) (not (contains? layout-collection o)))) (vec offs)))]
    (cat* (b/join-bytes (interpose " " (if (empty? fam) ["none"] fam)))
          (if (empty? other) "" (cat* " other=" (b/join-bytes (interpose "," (map str other))))))))

;; ── check: THE PROVENANCE RULE ──────────────────────────────────────────────────────────────────────────────────

(def ^:private kernel-links #{"kernel" "kernel-context"})

(defn- resolve-dep
  "a dependency's text -> the one definition (by relpath membership in `have`) a stamp names, or nil"
  [have text]
  (let [qual (>= (index-of-byte text 47 1) 0)
        cand (if qual text (cat* "vs.core/" text))]
    (when (contains? have (def-rel cand)) cand)))

(defn- cached [st k key f]
  (let [c (get st k) m @c]
    (if (contains? m key) (get m key) (let [v (f)] (swap! c assoc key v) v))))

(defn- digest-of "a definition's record_digest, by its name (memoized in st)" [st nm]
  (cached st :rd nm (fn [] (record-digest (get (:raw st) (def-rel nm))))))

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
            v (cond (not (contains? have (def-rel dep))) nil
                    (not (starts? dep "vs.macros/")) (subs (digest-of st dep) 0 12)
                    :else
                    (let [seen (loop [seen #{dep} todo [dep]]
                                 (if (empty? todo) seen
                                     (let [[seen todo] (reduce (fn [[seen todo] d]
                                                                 (if (contains? seen d) [seen todo] [(conj seen d) (conj todo d)]))
                                                               [seen (pop todo)] (macro-deps st (peek todo)))]
                                       (recur seen todo))))]
                      (subs (sha (b/join-bytes (mapcat (fn [n] [n " " (digest-of st n) "\n"]) (b/sort-strings (vec seen))))) 0 12)))]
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

(defn- leaf-clo
  "the lifted closure a leaf line names (records.py's `\"(clo-[0-9a-f]{16})\"$`), or nil"
  [l]
  (let [n (count l)]
    (when (and (>= n 23) (= (.charCodeAt l (dec n)) 34) (= (.charCodeAt l (- n 22)) 34) (= (subs l (- n 21) (- n 17)) "clo-")
               (every? (fn [i] (let [c (.charCodeAt l i)] (or (<= 48 c 57) (<= 97 c 102)))) (range (- n 17) (dec n))))
      (subs l (- n 21) (dec n)))))

(defn check
  "records.py check: the provenance rule over the tree at root -> 1 when a record is stale or doubled, else 0"
  [vsdir root bor-arg]
  (reset! vs-dir vsdir)
  (let [entries (all-defs root)
        have (set (map first entries))
        raws (into {} (map (fn [[rel _ raw]] [rel raw]) entries))
        st (new-stamp-state root have raws)
        memo (atom {})
        _ (trace (str "all-defs " (count entries)))
        defs (mapv (fn [[rel d raw]] (let [ls (lines raw)] [d (assoc (read-record raw) :lines ls :raw raw)])) entries)
        _ (trace "parsed")
        cur (reduce (fn [m [_ r]] (assoc m (:name r) (stamp-digest st memo (:name r)))) {} defs)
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
                         m (or (parse-minter (:lines r)) ["unknown" [] []])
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
                         m (or (parse-minter (:lines r)) ["unknown" [] []])]
                     (update acc :minted conj [n m (:source r)])))))
             {:why [] :untagged [] :unpriced [] :fams {} :kmint {} :minted []}
             (map-indexed (fn [i x] (when (= 0 (rem i 1000)) (trace (str "rules " i))) x) defs))
        _ (trace "rules done")
        minted (:minted acc)
        ;; the evidence: cutoff pairs per source file, divergence pairs anywhere (the first record that shows each)
        [size cutf div div-order]
        (reduce (fn [[size cutf div dord] [n [p cut dv] src]]
                  (let [size (if (not= p "unknown") (assoc size p (inc (get size p 0))) size)
                        ms (vec (cons p cut))
                        cutf (reduce (fn [cutf [i j]] (if (not= (nth ms i) (nth ms j)) (conj cutf [src (pair-key (nth ms i) (nth ms j))]) cutf))
                                     cutf (for [i (range (count ms)) j (range (inc i) (count ms))] [i j]))
                        [div dord] (reduce (fn [[div dord] x] (let [k (pair-key p x)] (if (contains? div k) [div dord] [(assoc div k n) (conj dord k)])))
                                           [div dord] dv)]
                    [size cutf div dord]))
                [{} #{} {} []] minted)
        sizes (b/sort-strings (vec (keys size)))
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
                    (reduce (fn [[carried named nord] l]
                              (cond (starts? l "module clo-") [(conj carried (nth (fields l) 1)) named nord]
                                    (starts? l "leaf ") (let [c (leaf-clo l)]
                                                          (if (and c (not (contains? named c))) [carried (assoc named c (:name r)) (conj nord c)] [carried named nord]))
                                    :else [carried named nord]))
                            [carried named nord] (:lines r))))
                [#{} {} []] defs)
        why (reduce (fn [why c] (if (contains? carried c) why
                                    (conj why [(get named c) (cat* "names the lifted closure " c ", which no record carries (a re-mint of its carrier's source"
                                                                   " alone dropped it): re-mint the closure's sources together")])))
                    why (b/sort-strings named-order))
        members (vec (cons bor-s (b/sort-strings (vec equiv))))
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
        fams (:fams acc)]
    (doseq [[n dep] stale] (println (cat* "RECORDS-STALE " n " built against an older " dep)))
    (doseq [[n w] why] (println (cat* "RECORDS-STALE " n ": " w)))
    (doseq [[n dep] doubled] (println (cat* "RECORDS-DOUBLED " n " stamps two versions of " dep " (a merge: recompile)")))
    (when (seq kmint)
      (println (cat* "RECORDS-CHECK-KERNEL: " (str (reduce + (vals kmint))) " kernel-port records · layout kernel · minter "
                     (b/join-bytes (interpose " " (map (fn [m] (cat* (pre16 m) " " (str (get kmint m)))) (b/sort-strings (vec (keys kmint)))))))))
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
      (if (or (> nstale 0) (seq doubled)) 1 0))))

;; ── stamps: the final pass ──────────────────────────────────────────────────────────────────────────────────────

(defn stamps
  "records.py stamps: every definition's built/ stamps against the whole tree's current records — one empty file
   <esc dep>@<digest12> per dependency that has a record here; a stamp superseded by a new one goes, a stamp whose
   dependency's record is gone stays (a tombstone check reports) -> 0"
  [vsdir root]
  (reset! vs-dir vsdir)
  (let [entries (all-defs root)
        have (set (map first entries))
        st (new-stamp-state root have (into {} (map (fn [[rel _ raw]] [rel raw]) entries)))
        memo (atom {})
        names (mapv (fn [[_ _ raw]] (:name (read-record raw))) entries)]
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
              (when-not (and (exists? (join-path d "deps")) (contains? depset dep) (not (contains? have (def-rel dep))))
                (wasi/path-unlink-file (join-path bd f))))))
        (when (seq want) (mkdirs! bd))
        (doseq [f (b/sort-strings (vec want))]
          (when-not (contains? hs f) (write-bytes! (join-path bd f) "")))
        (when (and (dir? bd) (empty? (list-dir bd))) (wasi/path-remove-directory bd))))
    (let [n (reduce (fn [n [_ d _]] (let [bd (join-path d "built")] (+ n (if (dir? bd) (count (list-dir bd)) 0)))) 0 entries)]
      (println (cat* "RECORDS-STAMPS: " (str n) " stamps over " (str (count names)) " definitions")))
    0))

;; ── family: the records a layout family's change re-emits ───────────────────────────────────────────────────────

(defn family
  "records.py family: every record whose `layout` line names the family fam, one a line, in byte order; the count on
   stderr -> 0"
  [root fam]
  (let [out (b/sort-strings (vec (keep (fn [[_ _ raw]] (let [r (read-record raw)]
                                                        (when (some (fn [f] (= f fam)) (fields (or (:layout r) ""))) (:name r))))
                                       (all-defs root))))]
    (doseq [n out] (println n))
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
                                               (let [[pieces n rel]
                                                     (loop [p is pieces [(subs s bs is)] n (- is bs) rel []]
                                                       (if (>= p be) [pieces n rel]
                                                           (let [q (step s p)]
                                                             (if (= (.charCodeAt s p) 0x23)
                                                               (let [g (wasm/uleb s (inc p))]
                                                                 (recur q (conj pieces "A" (enc-s5 (+ placeholder (* 8 g)))) (+ n 6) (conj rel [g (inc n)])))
                                                               (recur q (conj pieces (subs s p q)) (+ n (- q p)) rel)))))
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

(defn- present "a module key's value when it is there and non-empty (Python's truthiness of m.get(k))" [m k]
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
                              [(assoc state n 1) out] (b/sort-strings (vec (get deps n []))))]
      [(assoc state n 2) (conj out n)])))

(defn- order-defs
  "deps first (the cache entries then hold every dependency installed before them), ties by name"
  [root names]
  (let [deps (reduce (fn [m n] (assoc m n (text-lines (read-bytes (join-path (join-path root (def-rel n)) "deps"))))) {} names)]
    (second (reduce (fn [acc n] (order-visit deps acc n)) [{} []] (b/sort-strings (vec names))))))

(defn- template-names
  "THE TEMPLATE INPUT: the definitions some record of the tree inlines (its `inline` lines)"
  [root]
  (reduce (fn [t [_ _ raw]] (reduce (fn [t l] (if (starts? l "inline ") (conj t (subs l 7)) t)) t (lines raw))) #{} (all-defs root)))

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
                                              canon (or (read-bytes (join-path d (get m "file"))) (die 1 (cat* "records: cannot read " d "/" (get m "file"))))
                                              [mod sites] (session-form canon (count lv))]
                                          [m mod lv sites]))
                                (:mods r))
                     lf (if keep-drophc
                          (into lf (keep (fn [[m mod _ _]] (when (and (contains? #{1 5} (get m "kind")) (not (contains-bytes? mod "invoke.d0")))
                                                              (let [x (mod-name m r)] (if (= x "") (:name r) x)))) mods))
                          lf)
                     parts (reduce (fn [parts [m mod lv sites]]
                                     (let [nm (mod-name m r)]
                                       (into parts
                                             (concat [(b/uleb 1) (b/uleb form) (b/uleb (get m "kind")) (b/uleb (count nm)) nm (b/uleb (count lv))]
                                                     (mapcat (fn [leaf ss] (concat [(b/uleb (count leaf)) leaf (b/uleb (count ss))] (map b/uleb ss))) lv sites)
                                                     [(b/uleb (count mod)) mod]
                                                     (if (present m "arity")
                                                       [(b/uleb 10) (b/uleb (+ (get m "arity") (if (present m "rest") 0x10000 0)))]
                                                       [])))))
                                   parts mods)
                     parts (reduce (fn [parts [m _ _ _]]
                                     (if (present m "cid")
                                       (let [c (get m "cid")] (into parts [(b/uleb 2) (b/uleb (count c)) c (b/uleb (get m "capc")) (b/uleb (get m "argc"))]))
                                       parts))
                                   parts mods)
                     dtext (read-bytes (join-path d "deps"))
                     span (when (and (some? (:span r)) (some? dtext)) (source-span r))
                     [parts nent ntpl]
                     (if (nil? span)
                       [parts nent ntpl]
                       (let [deps (text-lines dtext) nm (:name r)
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

(defn- eve-order []
  (filterv (fn [l] (> (count l) 0))
           (map (fn [l] (let [n (count l)
                              s (loop [i 0] (if (and (< i n) (space? (.charCodeAt l i))) (recur (inc i)) i))
                              e (loop [e n] (if (and (> e s) (space? (.charCodeAt l (dec e)))) (recur (dec e)) e))]
                          (subs l s e)))
                (lines (or (read-bytes (join-path @vs-dir "toolchain/eve-closure.txt")) (die 1 "records: no toolchain/eve-closure.txt"))))))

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
                     (b/join-bytes (interpose ", " (b/sort-strings (vec (keys kern))))) ")")))
    (let [by-src (reduce dissoc by-src (eve-order))
          corpus (set corpus-order)
          unknown (b/sort-strings (filterv (fn [s] (not (contains? corpus s))) (vec (keys by-src))))]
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
                                     (let [ix (get order (dig x)) iy (get order (dig y))]
                                       (cond (and ix iy) (or (< ix iy) (and (= ix iy) (< (b/cmp-bytes (:name x) (:name y)) 0)))
                                             ix true
                                             iy false
                                             :else (< (b/cmp-bytes (:name x) (:name y)) 0))))
                           defs (b/sort-by-index before? defs)
                           [rec k clos unmatched]
                           (reduce
                            (fn [[rec k clos unmatched] [form [d r]]]
                              (let [unmatched (if (contains? order (dig r)) unmatched (conj unmatched (:name r)))]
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
                                 [rec k clos unmatched] (:mods r))))
                            [[] k [] unmatched] (map-indexed vector defs))
                           tail (b/join-bytes (concat [(b/uleb 2) (b/uleb (count clos))]
                                                      (mapcat (fn [[cid a c]] [(b/uleb (count cid)) cid (b/uleb a) (b/uleb c)]) clos)
                                                      [(b/uleb 0)]))]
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
  (let [roles (reduce (fn [v [role _]] (if (some #{role} v) v (conj v role))) [] (:leafq r))]
    (mapcat (fn [role] (leaves-of r role)) roles)))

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
  (mapv (fn [m] (let [lv (leaves-of r (get m "role"))
                      canon (or (read-bytes (join-path d (get m "file"))) (die 1 (cat* "records: cannot read " d "/" (get m "file"))))]
                  [m (first (session-form canon (count lv))) lv]))
        (:mods r)))

(defn evestream
  "records.py evestream: eve's vendored records as ONE run, a program link's run 0 (p.rec + m<k>.wasm, names, macros,
   forms in outd): the closure's sources (toolchain/eve-closure.txt) in closure order, or the subset srcs (a vector,
   in closure order) with every lifted closure it names and does not carry linked ahead from its carrier -> 0"
  [vsdir root outd outd-label srcs]
  (reset! vs-dir vsdir)
  (let [closure (eve-order)
        cset (set closure)
        subset? (some? srcs)
        srcs (or srcs closure)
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
                   rank (fn [r] (let [i (get order (dig r))] (cond (some? i) 0 (lifted? r) -1 :else 1)))
                   before? (fn [[_ x] [_ y]]
                             (let [rx (rank x) ry (rank y)]
                               (cond (not= rx ry) (< rx ry)
                                     (and (= rx 0) (not= (get order (dig x)) (get order (dig y)))) (< (get order (dig x)) (get order (dig y)))
                                     (and (= rx 0) (not= (get x :order 0) (get y :order 0))) (< (get x :order 0) (get y :order 0))
                                     :else (< (b/cmp-bytes (:name x) (:name y)) 0))))]
               (reduce
                (fn [[parts k form clos unmatched names macros] [d r]]
                  (let [unmatched (if (or (contains? order (dig r)) (lifted? r)) unmatched (conj unmatched (:name r)))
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

