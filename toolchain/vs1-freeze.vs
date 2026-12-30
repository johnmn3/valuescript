(ns vs.tool.vs1-freeze
  "vs1-freeze <in-dir> <plan-dir> <out-dir> — the frozen pair under the corpus's names (vs/docs/build.md, \"Freezing the
   pair\"; the driver is vs/toolchain/vs1-freeze). `vs1-freeze names <in-dir> <plan-dir>` prints the pair's members
   (closures aside) under the names the freeze gives them, one a line — the names the driver's verdicts are judged for
   (verdicts.tsv may be absent then).

   Reads <in-dir>/vs1_node.wasm, vs1_node.manifest.json and ground.json, and the plan the driver wrote in <plan-dir>:
     renames.tsv    `old TAB new`: a qualified row renames that name exactly (a member the corpus renamed, a namespace
                    it renamed); a bare row renames a name's tail
     spellings.tsv  the bare names the corpus spells otherwise than the pair (`corpus TAB pair`: the rename wave's
                    vs/toolchain/pair-spellings.tsv, read at the freeze-input commit)
     drop.txt       members whose exports go: the bake arms nothing for them, so the corpus may delete their source
     verdicts.tsv   `name TAB verdict TAB pair-name` for every pair member the corpus defines at the freeze commit (same,
                    rename-only, docstring or changed: the source of its body against the source it was compiled from)
     corpus/        the ten corpus files at the freeze commit (corpus/vs/src/vs/…)

   A name is respelled only where the corpus spells it otherwise, and only to a spelling something answers:
     a member (an export): through its exact row, else its tail's row when the corpus defines the new name;
     a qualified string: through its exact row; a MIS-QUALIFIED bridge — a `__vs…` tail under a namespace no export
       of that name has, which the bake armed by its tail alone — as the new name of the one export with that tail; else
       its tail's row when a ground row or an export answers the new name;
     a bare string: through spellings.tsv; else, when it is the tail of exactly one export — or of several, exactly
       one of which the corpus still defines under its new name (the others' sources are gone) — as that export's new
       tail. Counting a gone export would leave the bare name ambiguous to the bake while the pair calls it, or, once
       the live one is renamed, alias it to the gone one's body (MEASURED: `__vs-w-call-arg`, the tail of
       vs.jit-wasm's, renamed `call-arg`, and of vs.jit.runtime-abi's, deleted: kept as it was, the cut's
       call-by-name-2 armed the deleted member's body and the landing kept it as an orphan).

   Writes <out-dir>/vs1_node.wasm — every section byte for byte but Export, whose function names are respelled and the
   dropped ones gone; <out-dir>/vs1_node.manifest.json — the member names, the signatures' keys and the interned
   strings respelled (each at its offset: the bake's intern layout repair moves one that outgrows its slot),
   `frozenFrom` (the sha256s of the pair and manifest it was made from) and `sourceDigests`: member -> the
   docstring-free digest of its defining form at the freeze commit, for every member whose body is faithful to that
   source (same / rename-only / docstring) — a changed member has none, so a landing that keeps its body reads STALE;
   and <out-dir>/ground.json, line for line but its `renamed` table, the rows only the pair's old spellings reached — a
   row whose name the pair no longer interns, a twin row (leg, target, guard) under the name the pair now interns, and
   no corpus token spelling its tail — and its `about`, which describes the table as it then is (`ground-about`).

   Refused (exit 1, nothing written): a renamed export onto a name another export has; a respelled string equal to
   another string (the bake's dispatch arms compare a name by its offset); a dropped name the pair does not export; a
   faithful member whose form the corpus tree lacks. One receipt line on success: `VS1-FREEZE: …`. Solution code
   (rule 16): every computation here is the language's own."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.manifest :as mf]
            [vs.toolchain.sha256 :as sha]
            [vs.file :as file]))

(defn- fail [msg] (println (str "vs1-freeze: " msg)) (System/exit 1))

;; ── text and tables ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- split-tabs
  "s split at every tab"
  [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 start 0 out []]
      (cond (= i n) (conj out (vs.core/byte-subs s start n))
            (= (.charCodeAt s i) 9) (recur (inc i) (inc i) (conj out (vs.core/byte-subs s start i)))
            :else (recur (inc i) start out)))))

(defn- rows
  "the tab-separated rows of a text, blank lines and `#` lines skipped"
  [text]
  (vec (keep (fn [l] (when (and (> (count l) 0) (not (.startsWith l "#"))) (split-tabs l))) (mf/lines text))))

(defn- table
  "a lookup over [k v] pairs (the first of a key wins): {:ix :vals}"
  [pairs]
  (let [ks (mapv first pairs)] {:ix (b/str-index ks) :vals (mapv second pairs) :keys ks}))

(defn- lookup [t k]
  (let [ps (b/str-group (:ix t) k)] (if (empty? ps) nil (nth (:vals t) (first ps)))))

(defn- in? [t k] (>= (b/str-pos (:ix t) k) 0))

(defn- tail-of [s] (vs.core/byte-subs s (inc (.lastIndexOf s "/"))))
(defn- ns-of [s] (vs.core/byte-subs s 0 (.lastIndexOf s "/")))

(defn- underscores
  "s with every `-` an `_` (a namespace's last segment as the manifest's module key)"
  [s]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 out []]
      (if (= i n) (apply str out) (recur (inc i) (conj out (if (= (.charCodeAt s i) 45) "_" (vs.core/byte-subs s i (inc i)))))))))

;; ── the corpus: its definitions and their docstring-free digests ────────────────────────────────────────────────

(defn code-digests
  "a corpus file's `name -> docstring-free digest` table: every name a top-level form defines (the LAST form of a name
   wins), the sha256 of its normalized form without its docstring (vs.toolchain.manifest's undoc, member-src.py
   --code's rule), 16 hex digits"
  [src]
  (let [[text bounds nf] (mf/top-forms src)]
    (loop [k 0 out ()]
      (if (= k nf)
        (table (vec out))                               ; newest first: the first of a key wins
        (let [t (vs.core/byte-subs text (aget bounds (* 2 k)) (aget bounds (inc (* 2 k)))) nm (mf/form-name t)]
          (recur (inc k) (if nm (cons [nm (subs (sha/hex (mf/undoc t)) 0 16)] out) out)))))))

(defn- symbol-char? [c]
  (or (and (>= c 48) (<= c 57)) (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122))
      (= c 95) (= c 45) (= c 63) (= c 33) (= c 42) (= c 60) (= c 62) (= c 61) (= c 43)))

(defn token-in?
  "whether t occurs in text as a whole token: not after a symbol character, `.`, `/` or `:`, not before a symbol
   character (a miss searches on past the match; pc is the code of the character before s, -1 at the text's start)"
  [text t]
  (let [k (vs.core/byte-count t)]
    (loop [s text pc -1]
      (let [i (or (vs.core/byte-index-of s t) -1)]
        (cond (< i 0) false
              (and (let [c (if (= i 0) pc (.charCodeAt s (dec i)))]
                     (or (< c 0) (not (or (symbol-char? c) (= c 46) (= c 47) (= c 58)))))
                   (or (= (+ i k) (vs.core/byte-count s)) (not (symbol-char? (.charCodeAt s (+ i k))))))
              true
              :else (recur (vs.core/byte-subs s (inc i)) (.charCodeAt s i)))))))

(defn- load-corpus
  "the corpus tree's files — the corpus files the pair was compiled from, its manifest's `modules` by file stem (a
   corpus file added after the pair is not among them): {:text {ns text} :digests {ns table}}"
  [dir modules]
  (reduce (fn [acc [ns path]]
            (let [f (tail-of path)]
              (if (some (fn [m] (= (str m ".vs") f)) modules)
                (let [t (file/read-file (str dir "/" path))]
                  (-> acc (assoc-in [:text ns] t) (assoc-in [:digests ns] (code-digests t))))
                acc)))
          {} mf/ns-file))

(defn- defined [plan q] (let [t (get (:digests (:corpus plan)) (ns-of q))] (when t (lookup t (tail-of q)))))

;; ── the names ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn- only-by-tail
  "the one pair export whose name's tail is t, or nil (none, or more than one)"
  [plan t]
  (let [ps (b/str-group (:tails plan) t)] (when (= (count ps) 1) (nth (:exports plan) (first ps)))))

(defn new-member
  "a member's name in the corpus's spelling"
  [plan e]
  (or (lookup (:qual plan) e)
      (let [t (lookup (:tok plan) (tail-of e)) n (when t (str (ns-of e) "/" t))] (when (and n (defined plan n)) n))
      e))

;; the bare-string rule's export for t: the one export with that tail, or of several the one the corpus still defines
(defn- only-live-by-tail
  [plan t]
  (let [ps (b/str-group (:tails plan) t)
        live (if (> (count ps) 1)
               (vec (filter (fn [p] (let [e (nth (:exports plan) p)] (defined plan (new-member plan e)))) ps))
               ps)]
    (when (= (count live) 1) (nth (:exports plan) (first live)))))

(defn new-string
  "an interned string in the corpus's spelling (the rules in the ns docstring); a string that begins with `:` — a
   keyword on this leg, whose string methods trip — is no name, and stays"
  [plan s]
  (cond
    (keyword? s) s
    (>= (.indexOf s "/") 0)
    (or (lookup (:qual plan) s)
        (let [tail (tail-of s)]
          (or (when (and (.startsWith tail "__vs") (< (b/str-pos (:export-ix plan) s) 0))
                (let [e (only-by-tail plan tail)] (when e (new-member plan e))))
              (let [t (lookup (:tok plan) tail) n (when t (str (ns-of s) "/" t))]
                (when (and n (or (in? (:row-names plan) n) (in? (:new-exports plan) n))) n))))
        s)
    :else
    (or (lookup (:spell plan) s)
        (let [e (only-live-by-tail plan s)]
          (when e (let [n (new-member plan e)] (when (not= n e) (tail-of n)))))
        s)))

;; ── the module: the Export section respelled ────────────────────────────────────────────────────────────────────

(defn- export-entries
  "the Export section's body [p, e) as [name kind index] entries"
  [s p e]
  (let [n (wasm/uleb s p)]
    (loop [i 0 q (wasm/leb-end s p) out []]
      (if (= i n)
        (do (when (not= q e) (fail "the Export section does not end where its entries do")) out)
        (let [len (wasm/uleb s q) a (wasm/leb-end s q) z (+ a len) kind (.charCodeAt s z) idx (wasm/uleb s (inc z))]
          (recur (inc i) (wasm/leb-end s (inc z)) (conj out [(vs.core/byte-subs s a z) kind idx])))))))

(defn- export-section
  "the bytes of an Export section of entries [name kind index]"
  [entries]
  (let [body (b/join-bytes (cons (b/uleb (count entries))
                                 (mapcat (fn [[nm kind idx]] [(b/uleb (count nm)) nm (b/byte-str kind) (b/uleb idx)]) entries)))]
    (b/join-bytes [(b/byte-str 7) (b/uleb (vs.core/byte-count body)) body])))

(defn respell-module
  "the pair's bytes with its function exports respelled and the dropped ones gone -> {:bytes :renamed :dropped}"
  [plan s]
  (let [secs (loop [p 8 out []]
               (if (< p (vs.core/byte-count s))
                 (let [q (wasm/leb-end s (inc p)) e (+ q (wasm/uleb s (inc p)))] (recur e (conj out [(.charCodeAt s p) p q e])))
                 out))
        ex (some (fn [x] (when (= (first x) 7) x)) secs)
        _ (when (nil? ex) (fail "the pair has no Export section"))
        entries (export-entries s (nth ex 2) (nth ex 3))
        drop? (fn [[nm kind _]] (and (= kind 0) (in? (:drop plan) nm)))
        kept (vec (remove drop? entries))
        out (mapv (fn [[nm kind idx]] [(if (= kind 0) (new-member plan nm) nm) kind idx]) kept)
        names (mapv first out)
        ix (b/str-index names)]
    (let [dup (some (fn [i] (when (not= (b/str-pos ix (nth names i)) i) (nth names i))) (range (count names)))]
      (when dup (fail (str "two exports would be named " dup))))
    {:bytes (b/join-bytes [(vs.core/byte-subs s 0 (nth ex 1)) (export-section out) (vs.core/byte-subs s (nth ex 3))])
     :renamed (count (filter identity (map (fn [a z] (not= (first a) (first z))) kept out)))
     :dropped (mapv first (filter drop? entries))}))

;; ── the manifest ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- json-val
  "the JSON value at p of s, as vs.toolchain.manifest/json-text writes it: an object an [:object k v …], an array a
   vector, the scalars as they read"
  [s p]
  (let [p (loop [p p] (let [c (.charCodeAt s p)] (if (or (= c 32) (= c 10) (= c 13) (= c 9)) (recur (inc p)) p)))
        c (.charCodeAt s p)]
    (cond
      (= c 123) (vec (cons :object (mapcat (fn [[k at]] [k (json-val s at)]) (b/json-entries s p))))
      (= c 91) (mapv (fn [at] (json-val s at)) (b/json-array-positions s p))
      :else (b/json-read s p))))

(defn- obj-get [o k] (loop [i 1] (cond (>= i (count o)) nil (= (nth o i) k) (nth o (inc i)) :else (recur (+ i 2)))))

(defn- obj-set
  "o with key k's value v: in place when o has k, else appended"
  [o k v]
  (loop [i 1]
    (cond (>= i (count o)) (conj (conj o k) v)
          (= (nth o i) k) (assoc o (inc i) v)
          :else (recur (+ i 2)))))

(defn- obj-vals [o] (mapv (fn [i] (nth o (inc i))) (range 1 (count o) 2)))

(defn- respell-strings
  "an [:object offset string …] respelled; refuses a respelling that makes two strings equal"
  [plan o]
  (let [r (vec (cons :object (mapcat (fn [i] [(nth o i) (new-string plan (nth o (inc i)))]) (range 1 (count o) 2))))
        vals (obj-vals r)
        ix (b/str-index vals)]
    (let [dup (some (fn [i] (when (not= (b/str-pos ix (nth vals i)) i) (nth vals i))) (range (count vals)))]
      (when dup (fail (str "two interned strings would read " dup))))
    r))

(defn source-digests
  "member -> the docstring-free digest of its defining form in the corpus tree, for every member the verdicts read
   faithful (same / rename-only / docstring) -> [:object …] in the members' order"
  [plan members]
  (vec (cons :object
             (mapcat (fn [m]
                       (let [v (lookup (:verdicts plan) m)]
                         (if (or (= v "same") (= v "rename-only") (= v "docstring"))
                           (let [d (defined plan m)]
                             (when (nil? d) (fail (str m " is faithful but its form is not in the corpus tree")))
                             [m d])
                           [])))
                     members))))

(defn- index-of [v x] (loop [i 0] (cond (= i (count v)) -1 (= (nth v i) x) i :else (recur (inc i)))))

;; ── ground.json ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- row-of
  "a ground.json row line -> [leg name target guard-text], or nil for any other line"
  [l]
  (let [p (or (vs.core/byte-index-of l "{\"leg\":") -1)]
    (when (>= p 0)
      (let [es (b/json-entries l p)
            f (fn [k] (some (fn [e] (when (= (first e) k) (second e))) es))
            g (f "guard")]
        [(b/json-read l (f "leg")) (b/json-read l (f "name")) (b/json-read l (f "target"))
         (if g (vs.core/byte-subs l g (b/json-skip l g)) "")]))))

;; the `about` of the ground.json the freeze writes: the table as it is, with no `renamed` table beside it
(def ground-about
  ["THE GROUND ROWS: the grounding table of the bake's dispatch synthesis (vs/src/vs/toolchain/bake.vs `read-ground`)."
   "Each row is one arm of the pair's call-by-name / method dispatcher `leg` for the interned name `name`: `target` is the"
   "program-runtime.wat export it calls (`:trap` = an error path: the arm traps), `guard` (absent = unguarded) the domain"
   "the arm is taken in — a number is a receiver spec ({pos:[n], str:[n]}), an object lists the local indices each term"
   "tests (pos: > 0 · str: kernel string_is_string · nil: == 0; nested, so the first term guards the rest), a string names"
   "one of `guards` below. `why` says why the row is there. The bake derives two uses from this one file: the dispatcher"
   "arms (every row whose name the pair interns, guarded ones included, in this order — the first arm on a name wins) and"
   "the link's ground rows (the unguarded, non-`:trap` rows whose name the bake's member exclusion does not name;"
   "`member-excluded?`): a ground row wins over a member of the same name."])

(defn- with-about
  "the lines of a JSON text whose `about` array (its lines from ` \"about\": [` to ` ],`) is replaced by `about`"
  [ls about]
  (let [a (index-of ls " \"about\": [")
        _ (when (< a 0) (fail "ground.json has no about"))
        z (loop [j a] (cond (>= j (count ls)) (fail "ground.json's about does not close") (= (nth ls j) " ],") j :else (recur (inc j))))
        q (fn [t] (str "  \"" t "\""))
        body (vec (map-indexed (fn [i t] (if (< i (dec (count about))) (str (q t) ",") (q t))) about))]
    (vec (concat (subvec ls 0 (inc a)) body (subvec ls z)))))

(defn respell-ground
  "ground.json's text without its `renamed` table and the rows only the pair's old spellings reached -> [text dropped]"
  [plan text old-strings new-strings]
  (let [ls (mf/lines text)
        parsed (mapv row-of ls)
        twin-key (fn [r] (str (nth r 0) "\t" (nth r 2) "\t" (nth r 3)))
        twins (table (vec (keep (fn [r] (when r [(str (twin-key r) "\t" (nth r 1)) true])) parsed)))
        corpus-text (apply str (vals (:text (:corpus plan))))
        drop-row? (fn [r]
                    (let [nm (nth r 1) nn (new-string plan nm)]
                      (and (in? old-strings nm) (not= nn nm) (not (in? new-strings nm))
                           (in? twins (str (twin-key r) "\t" nn))
                           (not (token-in? corpus-text (tail-of nm))))))
        dropped (vec (keep (fn [r] (when (and r (drop-row? r)) (nth r 1))) parsed))
        kept (vec (keep (fn [i] (let [r (nth parsed i)] (when (not (and r (drop-row? r))) (nth ls i)))) (range (count ls))))
        ren (let [i (index-of kept " \"renamed\": {")] (when (< i 0) (fail "ground.json has no renamed table")) i)
        close (loop [j ren] (if (= (nth kept j) " }") j (recur (inc j))))
        before (subvec kept 0 ren)
        last-row (loop [j (dec (count before))] (if (.startsWith (nth before j) "  {\"leg\":") j (recur (dec j))))
        strip-comma (fn [l] (if (.endsWith l ",") (subs l 0 (dec (count l))) l))
        fixed (vec (map (fn [j l]
                                  (cond (= j last-row) (strip-comma l)
                                        (and (.startsWith l "  {\"leg\":") (< j last-row)) (str (strip-comma l) ",")
                                        (= j (dec (count before))) (strip-comma l)
                                        :else l))
                             (range (count before)) before))]
    [(str (apply str (interpose "\n" (with-about (vec (concat fixed (subvec kept (inc close)))) ground-about))) "\n") dropped]))


;; ── the run ─────────────────────────────────────────────────────────────────────────────────────────────────────

(def note
  (str "The frozen pair: the compiler the template cut (vs/toolchain/bake-cut) takes its code from — one whole-program "
       "module, every member exported by its full name, its host calls as the u.* / h.* / k.* legs THE LINK binds. "
       "Its code was compiled once and is not compiled again; vs/toolchain/vs1-freeze respells its names to the "
       "corpus's (vs/docs/build.md, \"Freezing the pair\"). sourceDigests holds, for each member whose body is "
       "faithful to the source at the freeze commit, the docstring-free digest of that source."))

(defn- read-plan
  "the plan in plan-dir over the pair's manifest and ground.json (verdicts.tsv only when `verdicts?`)"
  [plan-dir man ground-text verdicts?]
  (let [renames (rows (file/read-file (str plan-dir "/renames.tsv")))
        exports (obj-get man "memberNames")
        plan {:qual (table (vec (keep (fn [r] (when (>= (.indexOf (nth r 0) "/") 0) [(nth r 0) (nth r 1)])) renames)))
              :tok (table (vec (keep (fn [r] (when (< (.indexOf (nth r 0) "/") 0) [(nth r 0) (nth r 1)])) renames)))
              :spell (table (mapv (fn [r] [(nth r 1) (nth r 0)]) (rows (file/read-file (str plan-dir "/spellings.tsv")))))
              :drop (table (mapv (fn [r] [(nth r 0) true]) (rows (file/read-file (str plan-dir "/drop.txt")))))
              :verdicts (table (if verdicts?
                                 (mapv (fn [r] [(nth r 0) (nth r 1)]) (rows (file/read-file (str plan-dir "/verdicts.tsv"))))
                                 []))
              :corpus (load-corpus (str plan-dir "/corpus") (obj-get man "modules"))
              :exports exports
              :export-ix (b/str-index exports)
              :tails (b/str-index (mapv tail-of exports))
              :row-names (table (vec (keep (fn [l] (let [r (row-of l)] (when r [(nth r 1) true]))) (mf/lines ground-text))))}]
    (assoc plan :new-exports (table (mapv (fn [e] [(new-member plan e) true]) exports)))))

(defn member-names
  "the pair's members, closures aside, under the names the freeze gives them, one a line"
  [in-dir plan-dir]
  (b/init-bytes!)
  (let [man (json-val (file/read-file (str in-dir "/vs1_node.manifest.json")) 0)
        plan (read-plan plan-dir man (file/read-file (str in-dir "/ground.json")) false)]
    (doseq [e (obj-get man "memberNames")]
      (when (not (.startsWith e "vs.clo/")) (println (new-member plan e))))))

(defn freeze
  [in-dir plan-dir out-dir]
  (b/init-bytes!)
  (let [pair (file/read-file (str in-dir "/vs1_node.wasm"))
        man-text (file/read-file (str in-dir "/vs1_node.manifest.json"))
        ground-text (file/read-file (str in-dir "/ground.json"))
        _ (when (not= (vs.core/byte-subs pair 0 4) (str (char 0) "asm")) (fail "vs1_node.wasm is not a wasm module"))
        man (json-val man-text 0)
        exports (obj-get man "memberNames")
        plan (read-plan plan-dir man ground-text true)
        mod (respell-module plan pair)
        _ (doseq [k (:keys (:drop plan))]
            (when (not (some (fn [d] (= d k)) (:dropped mod))) (fail (str "drop: " k " is not an export of the pair"))))
        keep-at (vec (keep (fn [i] (when (not (in? (:drop plan) (nth exports i))) i)) (range (count exports))))
        names (mapv (fn [i] (new-member plan (nth exports i))) keep-at)
        strings (obj-get man "internedStrings")
        new-strings (respell-strings plan strings)
        sigs (obj-get man "memberSigs")
        entry-names (obj-get man "entryNames")
        entry-idxs (obj-get man "entryIdxs")
        per-module (reduce (fn [o d]
                             (let [ns (ns-of d)
                                   k (if (= ns "vs.jit-wasm") "jit_wasm" (underscores (vs.core/byte-subs ns (inc (.lastIndexOf ns ".")))))
                                   v (obj-get o k)]
                               (when (nil? v) (fail (str "perModuleMemberCount has no module for " d)))
                               (obj-set o k (dec v))))
                           (obj-get man "perModuleMemberCount") (:dropped mod))
        members (vec (remove (fn [m] (.startsWith m "vs.clo/")) names))
        digests (source-digests plan members)
        out-man (-> man
                    (obj-set "entryNames" (mapv (fn [i] (new-member plan (nth entry-names i))) keep-at))
                    (obj-set "entryIdxs" (mapv (fn [i] (nth entry-idxs i)) keep-at))
                    (obj-set "memberNames" names)
                    (obj-set "bytesLen" (vs.core/byte-count (:bytes mod)))
                    (obj-set "calleeNames" (respell-strings plan (obj-get man "calleeNames")))
                    (obj-set "note" note)
                    (obj-set "perModuleMemberCount" per-module)
                    (obj-set "internedStrings" new-strings)
                    (obj-set "memberSigs" (vec (cons :object (mapcat (fn [i] (let [k (nth sigs i)]
                                                                                (if (in? (:drop plan) k) [] [(new-member plan k) (nth sigs (inc i))])))
                                                                   (range 1 (count sigs) 2)))))
                    (obj-set "frozenFrom" [:object "pair" (sha/hex pair) "manifest" (sha/hex man-text)])
                    (obj-set "sourceDigests" digests))
        [ground-out ground-dropped] (respell-ground plan ground-text
                                                    (table (mapv (fn [v] [v true]) (obj-vals strings)))
                                                    (table (mapv (fn [v] [v true]) (obj-vals new-strings))))
        respelled (count (filter identity (map (fn [a z] (not= a z)) (obj-vals strings) (obj-vals new-strings))))]
    (file/write-file (str out-dir "/vs1_node.wasm") (:bytes mod))
    (file/write-file (str out-dir "/vs1_node.manifest.json") (str (mf/json-text out-man "") "\n"))
    (file/write-file (str out-dir "/ground.json") ground-out)
    (println (str "VS1-FREEZE: exports renamed " (:renamed mod) " · dropped " (count (:dropped mod))
                  " (" (apply str (interpose " " (:dropped mod))) ") · strings respelled " respelled " of "
                  (count (obj-vals strings)) " · ground rows dropped " (count ground-dropped)
                  " · sourceDigests " (quot (dec (count digests)) 2) " of " (count members) " members · "
                  (vs.core/byte-count pair) " -> " (vs.core/byte-count (:bytes mod)) " B"))))

(let [args (vec *command-line-args*)]
  (cond (and (= (count args) 3) (= (first args) "names")) (member-names (nth args 1) (nth args 2))
        (= (count args) 3) (freeze (nth args 0) (nth args 1) (nth args 2))
        :else (fail "usage: vs1-freeze <in-dir> <plan-dir> <out-dir> | vs1-freeze names <in-dir> <plan-dir>")))
