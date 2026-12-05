(ns vs.tool.dropdel
  "dropdel — THE LINK drops a template member whose source defn was deleted from the corpus.
     dropdel <template.wasm> <stream-dir> <repo> [--force-drop <name>[,<name>…]]   the drop list, after drophc
                                                                                   and before pairlink
     dropdel --verify <template.wasm> <linked.wasm> <stream-dir> [<template-sha256> <linked-sha256>]
                                                                                   the proof, after pairlink and its seal
   The drop rule, with its guards in the order they apply.
   A template member — a `member` row of the template's sealed table (`<stem>.symtab`, vs.toolchain.symtab)
   in a corpus namespace — that the stream has no record of is an orphan; one whose defining form is absent from the
   corpus at <repo> (vs.toolchain.corpus: member-src.py's forms) is a candidate, and it is dropped when
     · no name the link could resolve to it (its name, its tail, the alias keys of a tail `vs-S` / `-c2-S<digits>`, its
       `ground` rows' keys) is a code token of the corpus or a leaf / record name of the stream;
     · its function is named by candidate member rows only, is not the start function, and no element segment or
       global init holds it;
     · every template body that calls it is another dropped member's or one the link SUPERSEDES ($lk_repoint: each of
       its rows a `vs.` member or closure row with a fn-def record whose module is not empty, whose `$entry` has the
       member's functype, served by no `override` row at the def's arity) — to a fixpoint; no surviving body takes a
       reference to it; it is not in <stream-dir>/dropdel-keep.txt.
   A DECLARED drop: <repo>/vs/.dropdel-declared lists names (first token of a line, then `# CLASS reason`; `;` lines are
   comments) whose only blockers are the two NAME guards — a corpus token and a stream leaf / record name spelled like one of
   the member's link keys, where each such spelling is a binding or data name, not a call or value reference to the member. A
   declared name passes those two guards and nothing else: the callers, other-names, start / element / global-init and
   dropdel-keep.txt guards, the fixpoint and `--verify` all still apply (a call that did resolve to the member would be bound to
   a name-throwing stub once its row is gone, which gate 12 reads against vs/.unresolved-callees), and the
   name prints `DECLARED <name>: <class reason>` when it drops (`DECLARED-STALE` when it is not a source-absent orphan, so the
   list only shrinks).
   A candidate that fails is KEPT, named with its reason. --force-drop <name>[,<name>…] (a negative control; dropdel.py's DROPDEL_FORCE_DROP)
   drops those past the guard.
   The second kind of candidate: a RETYPED member. A template member the stream does have a record of, whose name the
   generation defines under ANOTHER TYPE — a `vs.` name with fn-def records (modules not empty), none taking the
   member's parameter count and none served by an override row at its arity — is not one `$lk_repoint` supersedes (it
   re-points a call only to a def of the SAME functype), so the template's old body stays in the link, and with it the
   orphans it calls, which then read as called by a body \"the link does not supersede\". It is a candidate when its row is
   a `plain` signature (a `rest` / `multi` body is a dispatcher the link calls by its own convention, not by arity), its
   function is named by candidate names only, holds no other row or slot, is not the start function, no element segment
   or global init holds it, it calls a source-absent orphan the guard leaves in the drop set (the only bodies this rule
   touches are those holding one), and it is not in dropdel-keep.txt; it then drops by the same fixpoint — every body that
   calls it another dropped member's or one the link supersedes. Its row goes with it: the link writes the generation's
   def a row of its own (the new type), and `--verify` accepts that row for a name the drop list marks `# retyped`.
   The drop list: <stream-dir>/dropdel.txt — `# template <sha256> <bytes>`, then (when the rule dropped any)
   `# retyped <name>[,<name>…]`, then `<funcidx>\\t<name>[,<name>…]` per dropped function (the link and `manifest` read
   a `#` line as a comment, and `manifest` takes the retyped names out of the members that must have left the artifact).
   --verify: the linked module's table has no row naming a dropped function (nor a member row keyed by a dropped
   orphan; a retyped name must instead have a member row that names no dropped function), each dropped function carries
   the stub (`unreachable`, the template's type), and none is reachable from a root (`_start`, every row's function,
   every slot, the start function, element segments, global inits) once the trampolines' shadowed arms are discounted.
   The two digests, when given, are the template's and the link's sha256 (hex) as the caller computed them, in a
   process of its own (the chain's `sha`, as it hands `symtab seal` and `symtab verify` theirs); without them the proof
   hashes both files itself, and that costs the slab ~160 B a byte (MEASURED on gen-1's 4,794,754-byte link and the
   2,074,658-byte template: ~1.1 GB of the proof's 2 GiB, which it then exceeds).
   Exit 0 OK · 3 the only failures are dropped members the link still reaches (appended to dropdel-keep.txt) · 1
   otherwise · 2 usage. Run compiled, with a directory holding every path preopened as `/`."
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.callgraph :as graph]
            [vs.toolchain.stream :as stream]
            [vs.toolchain.symtab :as symtab]
            [vs.toolchain.corpus :as corpus]
            [vs.toolchain.sha256 :as sha256]))

(defn- fail [msg] (println msg) (System/exit 1))

(defn- py-ints "Python's list of ints: [1, 2]" [xs] (str "[" (str/join ", " xs) "]"))

(defn- split-on
  "the pieces of s between the bytes c"
  [s c]
  (let [n (.-length s)]
    (loop [i 0 a 0 out []]
      (cond (= i n) (conj out (.slice s a n))
            (= c (.charCodeAt s i)) (recur (+ i 1) (+ i 1) (conj out (.slice s a i)))
            :else (recur (+ i 1) a out)))))

(defn- trim
  "s without its leading and trailing whitespace"
  [s]
  (let [n (.-length s) ws? (fn [i] (let [c (.charCodeAt s i)] (or (= c 32) (and (>= c 9) (<= c 13)))))
        a (loop [i 0] (if (and (< i n) (ws? i)) (recur (+ i 1)) i))
        b (loop [i n] (if (and (> i a) (ws? (- i 1))) (recur (- i 1)) i))]
    (.slice s a b)))

(defn- index-of [s c] (loop [i 0] (cond (= i (.-length s)) -1 (= c (.charCodeAt s i)) i :else (recur (+ i 1)))))

(defn- parse-int [s] (loop [i 0 v 0] (if (< i (.-length s)) (recur (+ i 1) (+ (* v 10) (- (.charCodeAt s i) 48))) v)))

;; ── the template's table, indexed ───────────────────────────────────────────────────────────────────────

(defn- by-function
  "the rows of the kinds kind? per function -> [head (an int array over the functions: its first row, -1 none), next
   (an int array over the rows: the next row of the same function, -1 none)], rows in table order"
  [t nf kind?]
  (let [head (vs.core/int-array (max nf 1)) tail (vs.core/int-array (max nf 1)) next (vs.core/int-array (max (:nrows t) 1))]
    (loop [f 0] (when (< f nf) (vs.core/aset head f -1) (recur (+ f 1))))
    (loop [r 0]
      (when (< r (:nrows t))
        (vs.core/aset next r -1)
        (let [f (symtab/row-fi t r)]
          (when (and (>= f 0) (< f nf) (kind? (symtab/row-kind t r)))
            (if (< (vs.core/aget head f) 0) (vs.core/aset head f r) (vs.core/aset next (vs.core/aget tail f) r))
            (vs.core/aset tail f r)))
        (recur (+ r 1))))
    [head next]))

(defn- keys-of "the keys of function f's rows in an index from `by-function`" [t [head next] f]
  (if (or (< f 0) (>= f (vs.core/alength head)))
    []
    (loop [r (vs.core/aget head f) out []] (if (< r 0) out (recur (vs.core/aget next r) (conj out (symtab/row-key t r)))))))

(defn- row-index
  "the rows of kind k whose key passes keep?, indexed by key (each key's LAST row: a dict's last write) ->
   {:ix (vs.toolchain.corpus/index over their keys) :rows (an int array: the row at each position)}"
  [t k keep?]
  (let [keys (vs.core/make-array (max (:nrows t) 1)) rows (vs.core/int-array (max (:nrows t) 1))
        n (loop [r 0 n 0]
            (if (< r (:nrows t))
              (if (= k (symtab/row-kind t r))
                (let [key (symtab/row-key t r)]
                  (if (keep? key) (do (vs.core/aset keys n key) (vs.core/aset rows n r) (recur (+ r 1) (+ n 1))) (recur (+ r 1) n)))
                (recur (+ r 1) n))
              n))]
    {:ix (corpus/index keys n) :rows rows}))

(defn- row-for "the row a `row-index` holds for key, or -1" [ri key]
  (let [i (corpus/find-str (:ix ri) key)] (if (< i 0) -1 (vs.core/aget (:rows ri) i))))

(defn- index-keys "the distinct keys of a `row-index`" [ri]
  (map (fn [i] (vs.core/aget (:keys (:ix ri)) i)) (corpus/positions (:ix ri))))

;; ── the stream ──────────────────────────────────────────────────────────────────────────────────────────

(defn- read-records [d]
  (let [st (try (stream/read-stream (slurp (str d "/all.rec"))) (catch Exception e (fail (str "DROPDEL: cannot read " d "/all.rec"))))]
    (when (:bad-tag st) (fail (str "DROPDEL: bad record tag " (:bad-tag st) " at " (:at st) " in " d "/all.rec")))
    st))

(defn- read-keep
  "<stream-dir>/dropdel-keep.txt -> {name the first reason given for it}"
  [d]
  (let [b (try (slurp (str d "/dropdel-keep.txt")) (catch Exception e ""))]
    (reduce (fn [out l]
              (let [l (trim l)]
                (if (= l "")
                  out
                  (let [i (index-of l 32) nm (if (< i 0) l (.slice l 0 i)) why (if (< i 0) "" (.slice l (+ i 1)))]
                    (if (contains? out nm) out (assoc out nm why))))))
            {} (split-on b 10))))

(defn- read-declared
  "<repo>/vs/.dropdel-declared -> {name its `# CLASS reason` text}: the first token of every line that is neither blank nor a
   `;` comment; an absent file declares nothing"
  [repo]
  (let [b (try (slurp (str repo "/vs/.dropdel-declared")) (catch Exception e ""))]
    (reduce (fn [m l]
              (let [l (trim l)]
                (if (or (= l "") (= 59 (.charCodeAt l 0)))
                  m
                  (let [h (index-of l 35) head (trim (if (< h 0) l (.slice l 0 h))) sp (index-of head 32)]
                    (assoc m (if (< sp 0) head (.slice head 0 sp)) (if (< h 0) "" (trim (.slice l (+ h 1)))))))))
            {} (split-on b 10))))

(defn- limits-end [b p] (let [q (wasm/leb-end b (+ p 1))] (if (odd? (.charCodeAt b p)) (wasm/leb-end b q) q)))

(defn- entry-type
  "a record module's `$entry` functype bytes (the bytes b of the module), or nil — read from its section headers,
   imports, function and export entries and the one type, nothing else (a record module is an input object, §9.4)"
  [b]
  (when (and (> (.-length b) 8) (= 0x61 (.charCodeAt b 1)))
    (let [n (.-length b)
          [ts is fs es] (loop [p 8 ts -1 is -1 fs -1 es -1]
                          (if (< p n)
                            (let [id (.charCodeAt b p) q (wasm/leb-end b (+ p 1)) e (+ q (wasm/uleb b (+ p 1)))]
                              (recur e (if (= id 1) q ts) (if (= id 2) q is) (if (= id 3) q fs) (if (= id 7) q es)))
                            [ts is fs es]))
          ;; the function imports' types, in order
          ftypes (if (< is 0)
                   []
                   (loop [i 0 q (wasm/leb-end b is) out []]
                     (if (< i (wasm/uleb b is))
                       (let [q (+ (wasm/leb-end b q) (wasm/uleb b q)) q (+ (wasm/leb-end b q) (wasm/uleb b q)) k (.charCodeAt b q) r (+ q 1)]
                         (cond (= k 0) (recur (+ i 1) (wasm/leb-end b r) (conj out (wasm/uleb b r)))
                               (= k 1) (recur (+ i 1) (limits-end b (+ r 1)) out)
                               (= k 2) (recur (+ i 1) (limits-end b r) out)
                               (= k 3) (recur (+ i 1) (+ r 2) out)
                               :else (recur (+ i 1) (wasm/leb-end b (+ r 1)) out)))
                       out)))
          x (if (< es 0)
              -1
              (loop [i 0 q (wasm/leb-end b es)]
                (if (< i (wasm/uleb b es))
                  (let [l (wasm/uleb b q) a (wasm/leb-end b q) k (.charCodeAt b (+ a l))]
                    (if (and (= k 0) (= l 6) (= (.slice b a (+ a l)) "$entry"))
                      (wasm/uleb b (+ a l 1))
                      (recur (+ i 1) (wasm/leb-end b (+ a l 1)))))
                  -1)))
          t (cond (< x 0) -1
                  (< x (count ftypes)) (nth ftypes x)
                  (< fs 0) -1
                  :else (loop [i 0 q (wasm/leb-end b fs)] (if (< i (- x (count ftypes))) (recur (+ i 1) (wasm/leb-end b q)) (wasm/uleb b q))))]
      (when (and (>= t 0) (>= ts 0))
        (loop [i 0 q (wasm/leb-end b ts)]
          (let [r (+ q 1) r (+ (wasm/leb-end b r) (wasm/uleb b r)) r (+ (wasm/leb-end b r) (wasm/uleb b r))]
            (if (= i t) (.slice b q r) (recur (+ i 1) r))))))))

(defn- type-index
  "module m's types by their bytes -> an index whose position for a type's bytes is the FIRST type with them"
  [m]
  (let [n (:ntypes m) a (vs.core/make-array (max n 1))]
    (loop [i 0] (when (< i n) (let [[x y] (wasm/type-range m (- n 1 i))] (vs.core/aset a i (.slice (:bytes m) x y))) (recur (+ i 1))))
    {:ix (corpus/index a n) :n n}))

(defn- first-type
  "the first type whose bytes are t, from a `type-index`, or -1"
  [types t]
  (let [i (corpus/find-str (:ix types) t)] (if (< i 0) -1 (- (:n types) 1 i))))

;; ── the link's keys ─────────────────────────────────────────────────────────────────────────────────────

(defn- link-keys
  "the texts $lk_resolve resolves to member name: its name, its tail, the alias keys of a tail `vs-S` (S) or `-c2-S`
   (S and S less each trailing digit), and its ground rows' keys"
  [name ground]
  (let [i (loop [j (- (.-length name) 1)] (cond (< j 0) -1 (= 47 (.charCodeAt name j)) j :else (recur (- j 1))))
        tail (.slice name (+ i 1))
        ks (into #{name tail} ground)
        ks (if (and (.startsWith tail "vs-") (> (.-length tail) 3)) (conj ks (.slice tail 3)) ks)]
    (if (.startsWith tail "-c2-")
      (loop [rest (.slice tail 4) ks ks]
        (if (= rest "")
          ks
          (let [ks (conj ks rest) c (.charCodeAt rest (- (.-length rest) 1))]
            (if (and (>= c 48) (<= c 57)) (recur (.slice rest 0 (- (.-length rest) 1)) ks) ks))))
      ks)))

(defn- signature
  "a text's length, first and last byte, folded into 16 bits"
  [l c0 c1]
  (bit-and (+ (* (+ (* l 31) c0) 31) c1) 65535))

(defn- key-index
  "link keys -> {:ix (an index over them) :n :sigs (an int array: 1 at every key's `signature`)}. A text whose
   signature no key has is not hashed: reading a byte costs ~60 B of slab, and the corpus has ~110,000 tokens"
  [ks]
  (let [v (vec (distinct ks)) n (count v) a (vs.core/make-array (max n 1)) sigs (vs.core/int-array 65536)]
    (loop [i 0]
      (when (< i n)
        (let [k (nth v i) l (.-length k)]
          (vs.core/aset a i k)
          (when (> l 0) (vs.core/aset sigs (signature l (.charCodeAt k 0) (.charCodeAt k (- l 1))) 1)))
        (recur (+ i 1))))
    {:ix (corpus/index a n) :n n :sigs sigs}))

(defn- key-at
  "the position of the key spelled by bytes [a, b) of s, or -1"
  [kx s a b]
  (if (and (< a b) (= 1 (vs.core/aget (:sigs kx) (signature (- b a) (.charCodeAt s a) (.charCodeAt s (- b 1))))))
    (corpus/find-range (:ix kx) s a b)
    -1))

(defn- mark-token!
  "the key a corpus code token [a, b) of src names — the token itself, or its text after any `/` — marked in named"
  [kx src a b named]
  (let [i (key-at kx src a b)] (when (>= i 0) (vs.core/aset named i 1)))
  (loop [j a]
    (when (< j b)
      (when (= 47 (.charCodeAt src j))
        (let [i (key-at kx src (+ j 1) b)] (when (>= i 0) (vs.core/aset named i 1))))
      (recur (+ j 1)))))

(defn- mark-texts!
  "every key that is a leaf text or a record name of the stream is marked in carried"
  [st kx carried]
  (let [b (:bytes st)]
    (loop [k 0] (when (< k (:records st))
                  (let [i (key-at kx b (vs.core/aget (:name-at st) k) (vs.core/aget (:name-end st) k))] (when (>= i 0) (vs.core/aset carried i 1)))
                  (recur (+ k 1))))
    (loop [j 0] (when (< j (:leaves st))
                  (let [i (key-at kx b (vs.core/aget (:leaf-at st) j) (vs.core/aget (:leaf-end st) j))] (when (>= i 0) (vs.core/aset carried i 1)))
                  (recur (+ j 1))))))

;; ── the drop list ───────────────────────────────────────────────────────────────────────────────────────

(defn- read-corpus
  "one pass over the corpus at repo: which orphans' defining forms it has -> an int array over the orphans (an array of
   n, indexed by oix): 1 defined, 0 absent, -1 its file cannot be read; and every key of kx a code token names marked
   in named"
  [repo orphans n oix kx named]
  (let [out (vs.core/int-array (max n 1))]
    (doseq [[ns path] corpus/files]
      (let [src (corpus/read-file repo path) prefix (str ns "/")]
        (loop [i 0] (when (< i n) (when (.startsWith (vs.core/aget orphans i) prefix) (vs.core/aset out i (if (nil? src) -1 0))) (recur (+ i 1))))
        (when src
          (doseq [nm (second (corpus/scan-forms src (if (> (:n kx) 0) (fn [acc a b] (mark-token! kx src a b named) acc) nil) 0))]
            (let [i (corpus/find-str oix (str prefix nm))] (when (>= i 0) (vs.core/aset out i 1)))))))
    out))

(defn- def-entry
  "the record module at path p -> [its `$entry` functype bytes or nil, its size], read once into the cache etypes (an
   atom over path -> that pair; an unreadable module is size 0)"
  [etypes p]
  (if (contains? @etypes p)
    (get @etypes p)
    (let [m (try (slurp p) (catch Exception e "")) t (try (entry-type m) (catch Exception e nil)) r [t (.-length m)]]
      (reset! etypes (assoc @etypes p r))
      r)))

(defn- name-superseded?
  "member name nm of template function c is served by the stream: a `vs.` name whose first fn-def record (module not
   empty) with c's functype comes before any whose module is unreadable or that an override row serves at its arity"
  [ctx c nm]
  (and (.startsWith nm "vs.")
       (let [T (:T ctx) etypes (:etypes ctx)]
         (loop [ps (seq ((:defs ctx) nm))]
           (if (nil? ps)
             false
             (let [[t size] (def-entry etypes (first ps))]
               (cond (= size 0) (recur (next ps))                  ; an empty module is no def
                     (nil? t) false
                     ((:overridden? ctx) nm (wasm/uleb t 1)) false
                     (= (first-type (:types ctx) t) (wasm/func-type T c)) true
                     :else (recur (next ps)))))))))

(defn- name-retyped?
  "member name nm, whose template body takes p parameters, is defined by the stream under ANOTHER TYPE: a `vs.` name
   with at least one fn-def record whose module is not empty, every such module's `$entry` readable, none taking p
   parameters and none served by an override row at its arity ($lk_repoint re-points a call only to a def of the same
   functype, so nothing of the generation reaches the template's body by this name)"
  [ctx nm p]
  (and (.startsWith nm "vs.")
       (loop [ps (seq ((:defs ctx) nm)) seen false]
         (if (nil? ps)
           seen
           (let [[t size] (def-entry (:etypes ctx) (first ps))]
             (cond (= size 0) (recur (next ps) seen)
                   (nil? t) false
                   ((:overridden? ctx) nm (wasm/uleb t 1)) false
                   (= (wasm/uleb t 1) p) false
                   :else (recur (next ps) true)))))))

(defn- param-count "template function c's parameter count (its type's, past the 0x60 tag)" [T c]
  (let [[a _] (wasm/type-range T (wasm/func-type T c))] (wasm/uleb (:bytes T) (+ a 1))))

(defn- superseded?
  "$lk_repoint's supersession of template function c: its every row a `vs.` member or closure row with a fn-def
   record whose module is not empty, whose $entry has c's functype, and that no override row serves at the def's
   arity. ctx: {:T :S :named-rows :roles :defs :overridden? :types :etypes}"
  [ctx c]
  (let [nms (keys-of (:S ctx) (:named-rows ctx) c)]
    (and (seq nms) (= 0 (vs.core/aget (:roles ctx) c))
         (loop [xs (seq nms)] (cond (nil? xs) true (name-superseded? ctx c (first xs)) (recur (next xs)) :else false)))))

;; ── the fixpoint ────────────────────────────────────────────────────────────────────────────────────────
;; The rule, as a pass over the candidates D in sorted order: the first candidate that fails leaves D with its reason, and
;; the pass starts again, until none fails. A candidate fails when a name of its function other than its own is outside D
;; (it stays), or a caller of its function that is not dropped takes a reference to it or is not superseded. Leaving D
;; can only add failures (a name outside D stays; a function that leaves the drop set is a caller that is not dropped),
;; so a pass's first failure is the least position that fails, and the verdicts can be kept: an int array of them, judged
;; again only for the candidates a removal touches. The removals, their order and their reasons are a full pass's.
;; MEASURED 2026-10-03 on the rename wave's gen-1 (737 candidates, 126 kept by the guard): the pass form rebuilt the drop
;; set's names and functions as sets on every removal and ran past the 2 GiB slab (32,768 pages) at the 118th or so.

(defn- superseded-at?
  "`superseded?` of template function c, kept in the int array sup (0 not yet judged, 1 superseded, 2 not)"
  [ctx sup c]
  (let [v (vs.core/aget sup c)]
    (if (= v 0)
      (let [ok (superseded? ctx c) w (if ok 1 2)] (vs.core/aset sup c w) ok)
      (= v 1))))

(defn- names-stay?
  "a name of candidate i's function other than its own is outside D: a name no candidate has, or a candidate's that left"
  [fs i]
  (if (= 1 (vs.core/aget (:sfail fs) i))
    true
    (let [off (:noff fs) at (:npos fs) inD (:inD fs) e (vs.core/aget off (+ i 1))]
      (loop [k (vs.core/aget off i)]
        (cond (>= k e) false
              (= 0 (vs.core/aget inD (vs.core/aget at k))) true
              :else (recur (+ k 1)))))))

(defn- callers-fail?
  "a caller of candidate i's function that is not dropped (its count 0) takes a reference to it or is not superseded"
  [fs i]
  (let [cs (:callers fs) at (:at cs) x (vs.core/aget (:fx fs) i) a (vs.core/aget (:off cs) x) e (+ a (vs.core/aget (:len cs) x)) cnt (:cnt fs)]
    (loop [k a]
      (if (>= k e)
        false
        (let [v (vs.core/aget at k) c (bit-shift-right v 8)]
          (cond (> (vs.core/aget cnt c) 0) (recur (+ k 1))
                (= (bit-and v 255) 0xd2) true
                (superseded-at? (:ctx fs) (:sup fs) c) (recur (+ k 1))
                :else true))))))

(defn- fails? [fs i] (if (names-stay? fs i) true (callers-fail? fs i)))

(defn- fail-reason
  "candidate i's reason, as a pass gives it in the state fs: the first name of its function, in table order, that stays,
   else the first caller, in the callers' order, that is not dropped and takes a reference to it or is not superseded"
  [fs i]
  (let [ctx (:ctx fs) n (vs.core/aget (:cand fs) i) x (vs.core/aget (:fx fs) i) oix (:oix fs) inD (:inD fs) cnt (:cnt fs) tn (:names ctx)
        stays (filter (fn [e] (and (not= e n) (let [p (corpus/find-str oix e)] (or (< p 0) (= 0 (vs.core/aget inD p))))))
                      (keys-of (:S ctx) (:named-rows ctx) x))]
    (if (seq stays)
      (str "its function " x " is also named by " (first stays) ", which stays")
      (let [cs (:callers ctx) at (:at cs) a (vs.core/aget (:off cs) x) e (+ a (vs.core/aget (:len cs) x))]
        (loop [k a]
          (if (>= k e)
            (fail (str "DROPDEL: the fixpoint judged " n " failing and found no reason"))
            (let [v (vs.core/aget at k) c (bit-shift-right v 8)]
              (cond (> (vs.core/aget cnt c) 0) (recur (+ k 1))
                    (= (bit-and v 255) 0xd2) (str "func " c " \"" (symtab/name-of tn c) "\" takes a reference to it (ref.func)")
                    (superseded-at? ctx (:sup fs) c) (recur (+ k 1))
                    :else (str "called by func " c " \"" (symtab/name-of tn c) "\", which the link does not supersede")))))))))

(defn- rejudge!
  "every candidate at positions [a, b) of the int array at that is in D and not failing yet: failing now, its verdict"
  [fs at a b]
  (let [inD (:inD fs) F (:F fs)]
    (loop [k a]
      (when (< k b)
        (let [j (vs.core/aget at k)]
          (when (and (= 1 (vs.core/aget inD j)) (= 0 (vs.core/aget F j)) (fails? fs j)) (vs.core/aset F j 1)))
        (recur (+ k 1))))))

(defn- leave!
  "candidate i leaves D: its function's count drops; the candidates whose function a name of it names are judged again,
   and, when no candidate of its function is left in D, the candidates its function calls"
  [fs i]
  (let [cnt (:cnt fs) x (vs.core/aget (:fx fs) i) ndoff (:ndoff fs) cdoff (:cdoff fs)]
    (vs.core/aset (:inD fs) i 0)
    (vs.core/aset cnt x (- (vs.core/aget cnt x) 1))
    (rejudge! fs (:ndep fs) (vs.core/aget ndoff i) (vs.core/aget ndoff (+ i 1)))
    (when (= 0 (vs.core/aget cnt x)) (rejudge! fs (:cdep fs) (vs.core/aget cdoff x) (vs.core/aget cdoff (+ x 1))))))

(defn- first-failing [F inD n] (loop [i 0] (cond (>= i n) -1 (and (= 1 (vs.core/aget inD i)) (= 1 (vs.core/aget F i))) i :else (recur (+ i 1)))))

(defn- prefix!
  "counts in off[1..n] -> offsets: off[i] is the sum of the counts before i"
  [off n]
  (loop [i 0] (when (< i n) (vs.core/aset off (+ i 1) (+ (vs.core/aget off i) (vs.core/aget off (+ i 1)))) (recur (+ i 1)))))

(defn- sort-unique!
  "the ints at [a, b) of array v sorted ascending (by insertion: a target's callers arrive nearly sorted, by caller),
   each kept once from a on -> how many"
  [v a b]
  (loop [i (+ a 1)]
    (when (< i b)
      (let [x (vs.core/aget v i)]
        (loop [j i]
          (if (and (> j a) (> (vs.core/aget v (- j 1)) x))
            (do (vs.core/aset v j (vs.core/aget v (- j 1))) (recur (- j 1)))
            (vs.core/aset v j x))))
      (recur (+ i 1))))
  (if (>= a b)
    0
    (loop [i (+ a 1) w (+ a 1)]
      (if (< i b)
        (if (= (vs.core/aget v i) (vs.core/aget v (- w 1)))
          (recur (+ i 1) w)
          (do (vs.core/aset v w (vs.core/aget v i)) (recur (+ i 1) (+ w 1))))
        (- w a)))))

(defn- caller-index
  "the callers of each target function, from the edges of the call graph g of module T (nf functions): an int array of
   offsets over the functions into :at, an entry caller × 256 + opcode, a target's entries ascending and each once
   (`sort-by` over a set of [caller opcode]) -> {:off :at :len}. As a map of sets it cost ~190 MB of slab on the rename
   wave's gen-1"
  [g T nf targets]
  (let [mark (vs.core/int-array (max nf 1)) edges (:edges g) offs (:offsets g) nimp (:nimp T) off (vs.core/int-array (+ nf 1))]
    (doseq [x targets] (vs.core/aset mark x 1))
    (loop [f nimp]
      (when (< f nf)
        (loop [j (vs.core/aget offs f)]
          (when (< j (vs.core/aget offs (+ f 1)))
            (let [x (wasm/edge-target (vs.core/aget edges j))]
              (when (= 1 (vs.core/aget mark x)) (vs.core/aset off (+ x 1) (+ (vs.core/aget off (+ x 1)) 1))))
            (recur (+ j 1))))
        (recur (+ f 1))))
    (prefix! off nf)
    (let [at (vs.core/int-array (max (vs.core/aget off nf) 1)) fill (vs.core/int-array (max nf 1)) len (vs.core/int-array (max nf 1))]
      (loop [f nimp]
        (when (< f nf)
          (loop [j (vs.core/aget offs f)]
            (when (< j (vs.core/aget offs (+ f 1)))
              (let [e (vs.core/aget edges j) x (wasm/edge-target e)]
                (when (= 1 (vs.core/aget mark x))
                  (vs.core/aset at (+ (vs.core/aget off x) (vs.core/aget fill x)) (+ (* f 256) (wasm/edge-op e)))
                  (vs.core/aset fill x (+ (vs.core/aget fill x) 1))))
              (recur (+ j 1))))
          (recur (+ f 1))))
      (loop [x 0]
        (when (< x nf)
          (when (= 1 (vs.core/aget mark x)) (vs.core/aset len x (sort-unique! at (vs.core/aget off x) (vs.core/aget off (+ x 1)))))
          (recur (+ x 1))))
      {:off off :at at :len len})))

(defn- caller-functions
  "the functions that call x, ascending, each once: x's `caller-index` entries less their opcodes"
  [cs x]
  (let [at (:at cs) a (vs.core/aget (:off cs) x) e (+ a (vs.core/aget (:len cs) x))]
    (loop [k a prev -1 out []]
      (if (>= k e)
        out
        (let [c (bit-shift-right (vs.core/aget at k) 8) out2 (if (= c prev) out (conj out c))]
          (recur (+ k 1) c out2))))))

(defn- fixpoint
  "the fixpoint over the candidates order (sorted, the drop set D) -> [D keep], keep with every removal's reason. ctx as
   `superseded?`, and :member-fi :callers :names; nf the template's function count"
  [ctx order keep nf]
  (let [n (count order) S (:S ctx) named-rows (:named-rows ctx) member-fi (:member-fi ctx)
        csx (:callers ctx) cat (:at csx) coff (:off csx) clen (:len csx)
        cand (let [a (vs.core/make-array (max n 1))] (loop [i 0] (when (< i n) (vs.core/aset a i (nth order i)) (recur (+ i 1)))) a)
        oix (corpus/index cand n)
        fx (vs.core/int-array (max n 1)) inD (vs.core/int-array (max n 1)) F (vs.core/int-array (max n 1)) sfail (vs.core/int-array (max n 1))
        cnt (vs.core/int-array (max nf 1)) sup (vs.core/int-array (max nf 1)) ks (vs.core/make-array (max n 1))
        noff (vs.core/int-array (+ n 1)) ndoff (vs.core/int-array (+ n 1)) cdoff (vs.core/int-array (+ nf 1))
        _ (loop [i 0]
            (when (< i n)
              (let [x (member-fi (vs.core/aget cand i)) row (keys-of S named-rows x)]
                (vs.core/aset fx i x) (vs.core/aset inD i 1) (vs.core/aset cnt x (+ (vs.core/aget cnt x) 1)) (vs.core/aset ks i row)
                ;; the other names of its function: one no candidate has fails it for good; a candidate's is counted
                (doseq [e row]
                  (let [p (corpus/find-str oix e)]
                    (when (< p 0) (vs.core/aset sfail i 1))
                    (when (and (>= p 0) (not= p i))
                      (vs.core/aset noff (+ i 1) (+ (vs.core/aget noff (+ i 1)) 1)) (vs.core/aset ndoff (+ p 1) (+ (vs.core/aget ndoff (+ p 1)) 1)))))
                ;; its function's callers: each counted for the candidates it judges
                (loop [k (vs.core/aget coff x)]
                  (when (< k (+ (vs.core/aget coff x) (vs.core/aget clen x)))
                    (let [c (bit-shift-right (vs.core/aget cat k) 8)] (vs.core/aset cdoff (+ c 1) (+ (vs.core/aget cdoff (+ c 1)) 1)))
                    (recur (+ k 1)))))
              (recur (+ i 1))))
        _ (do (prefix! noff n) (prefix! ndoff n) (prefix! cdoff nf))
        npos (vs.core/int-array (max (vs.core/aget noff n) 1)) ndep (vs.core/int-array (max (vs.core/aget ndoff n) 1))
        cdep (vs.core/int-array (max (vs.core/aget cdoff nf) 1))
        nfill (vs.core/int-array (max n 1)) ndfill (vs.core/int-array (max n 1)) cdfill (vs.core/int-array (max nf 1))
        _ (loop [i 0]
            (when (< i n)
              (doseq [e (vs.core/aget ks i)]
                (let [p (corpus/find-str oix e)]
                  (when (and (>= p 0) (not= p i))
                    (vs.core/aset npos (+ (vs.core/aget noff i) (vs.core/aget nfill i)) p) (vs.core/aset nfill i (+ (vs.core/aget nfill i) 1))
                    (vs.core/aset ndep (+ (vs.core/aget ndoff p) (vs.core/aget ndfill p)) i) (vs.core/aset ndfill p (+ (vs.core/aget ndfill p) 1)))))
              (let [x (vs.core/aget fx i)]
                (loop [k (vs.core/aget coff x)]
                  (when (< k (+ (vs.core/aget coff x) (vs.core/aget clen x)))
                    (let [c (bit-shift-right (vs.core/aget cat k) 8)]
                      (vs.core/aset cdep (+ (vs.core/aget cdoff c) (vs.core/aget cdfill c)) i) (vs.core/aset cdfill c (+ (vs.core/aget cdfill c) 1)))
                    (recur (+ k 1)))))
              (recur (+ i 1))))
        fs {:ctx ctx :cand cand :oix oix :fx fx :inD inD :F F :sfail sfail :cnt cnt :sup sup :noff noff :npos npos
            :ndoff ndoff :ndep ndep :callers csx :cdoff cdoff :cdep cdep}]
    (loop [i 0] (when (< i n) (when (fails? fs i) (vs.core/aset F i 1)) (recur (+ i 1))))
    (loop [keep keep]
      (let [i (first-failing F inD n)]
        (if (< i 0)
          [(loop [i 0 D #{}] (if (< i n) (let [D2 (if (= 1 (vs.core/aget inD i)) (conj D (vs.core/aget cand i)) D)] (recur (+ i 1) D2)) D)) keep]
          (let [nm (vs.core/aget cand i) why (fail-reason fs i)]
            (leave! fs i)
            (recur (assoc keep nm why))))))))

(defn- drop-list [tpath d repo force]
  (let [tb (try (slurp tpath) (catch Exception e (fail (str "DROPDEL: cannot read " tpath))))
        tsha (sha256/hex tb)
        T (wasm/parse tb)
        S (try (symtab/table-of tpath tsha) (catch Exception e (fail (str "DROPDEL: " (ex-message e)))))
        nf (wasm/func-count T)
        named-rows (by-function S nf (fn [k] (or (= k 1) (= k 2))))
        ground-rows (by-function S nf (fn [k] (= k 4)))
        roles (let [a (vs.core/int-array (max nf 1))]
                (loop [r 0] (when (< r (:nrows S))
                              (let [f (symtab/row-fi S r) k (symtab/row-kind S r)]
                                (when (and (>= f 0) (< f nf) (not= k 1) (not= k 2)) (vs.core/aset a f 1)))
                              (recur (+ r 1))))
                (loop [i 0] (when (< i 19) (let [x (vs.core/aget (:slots S) i)] (when (and (>= x 0) (< x nf)) (vs.core/aset a x 1))) (recur (+ i 1))))
                a)
        corpus-ns (map (fn [[ns _]] (str ns "/")) corpus/files)
        members (row-index S 1 (fn [key] (some (fn [p] (.startsWith key p)) corpus-ns)))
        member-keys (vec (index-keys members))
        member-fi (fn [n] (symtab/row-fi S (row-for members n)))
        st (read-records d)
        have (let [n (:records st) a (vs.core/make-array (max n 1))]
               (loop [k 0] (when (< k n) (vs.core/aset a k (stream/record-name st k)) (recur (+ k 1))))
               (corpus/index a n))
        orphan-list (filterv (fn [key] (< (corpus/find-str have key) 0)) member-keys)
        norph (count orphan-list)
        orphans (let [a (vs.core/make-array (max norph 1))] (loop [i 0] (when (< i norph) (vs.core/aset a i (nth orphan-list i)) (recur (+ i 1)))) a)
        ;; every orphan's link keys (the candidates' are among them), marked in the one pass over the corpus that
        ;; also finds which orphans' defining forms it has
        kx (key-index (mapcat (fn [n] (link-keys n (keys-of S ground-rows (member-fi n)))) orphan-list))
        named (vs.core/int-array (max (:n kx) 1)) carried (vs.core/int-array (max (:n kx) 1))
        defined (read-corpus repo orphans norph (corpus/index orphans norph) kx named)
        cand-names (corpus/sorted-vec (map (fn [i] (vs.core/aget orphans i)) (filter (fn [i] (= 0 (vs.core/aget defined i))) (range norph))))
        cand-set (into #{} cand-names)
        in-cand? (fn [nm] (contains? cand-set nm))
        ;; supersession: a name's fn-def records whose module is not empty, in stream order
        def-records (loop [k 0 m {}]                       ; every fn-def record by name, in stream order
                      (if (< k (:records st))
                        (recur (+ k 1) (if (= 1 (vs.core/aget (:kind st) k))
                                         (let [nm (stream/record-name st k)] (assoc m nm (conj (get m nm []) k)))
                                         m))
                        m))
        defs (fn [nm] (map (fn [k] (str d "/m" k ".wasm")) (get def-records nm [])))
        overrides (row-index S 3 (fn [_] true))
        overridden? (fn [nm n]
                      (and (< (.-length nm) 1000)
                           (let [r (row-for overrides nm)]
                             (or (and (>= r 0) (= n (symtab/row-params S r)))
                                 (>= (row-for overrides (str nm "/" n)) 0)))))
        ;; the keys of every candidate, named by a corpus token or carried by the stream
        cand-keys (mapv (fn [n] (link-keys n (keys-of S ground-rows (member-fi n)))) cand-names)
        _ (when (> (:n kx) 0) (mark-texts! st kx carried))
        flagged (fn [marks ks] (first (corpus/sorted-vec (filter (fn [k] (= 1 (vs.core/aget marks (corpus/find-str (:ix kx) k)))) ks))))
        prior (read-keep d)
        declared (read-declared repo)
        [D keep] (reduce (fn [[D keep] [n ks]]
                           (let [x (member-fi n)
                                 other (concat (remove in-cand? (keys-of S named-rows x))
                                               (if (= 1 (vs.core/aget roles x)) ["a row of another kind, or a slot"] []))
                                 tok (let [t (flagged named ks)] (if (contains? declared n) nil t)) hit (let [h (flagged carried ks)] (if (contains? declared n) nil h))]
                             (cond (contains? prior n) [D (assoc keep n (str "an earlier link reached it (" (let [w (get prior n)] (.slice w 0 (min 160 (.-length w)))) ")"))]
                                   tok [D (assoc keep n (str "a corpus token names it (" tok ")"))]
                                   hit [D (assoc keep n (str "the stream carries a name the link resolves to it (" hit ")"))]
                                   (seq other) [D (assoc keep n (str "its function " x " is also named by " (first other)))]
                                   (= x (:start T)) [D (assoc keep n "it is the start function")]
                                   (some (fn [y] (= y x)) (:elem-funcs T)) [D (assoc keep n "an element segment holds it")]
                                   (some (fn [y] (= y x)) (:global-funcs T)) [D (assoc keep n "a global init holds it")]
                                   :else [(conj D n) keep])))
                         [#{} {}] (map vector cand-names cand-keys))
        forced-names (filter (fn [n] (and (>= (row-for members n) 0) (not (contains? prior n)) (not (contains? D n))))
                             (if (string? force) (split-on force 44) []))
        g (graph/call-graph T (symtab/trampolines S))
        _ (when (seq (:bad g)) (fail (str "DROPDEL: " (count (:bad g)) " template bodies the walker cannot read (first: func " (first (:bad g)) ") — refusing to judge callers")))
        ;; the second kind of candidate, a RETYPED member (the header): a template body that holds an orphan the guard leaves in
        ;; D — one of the callers of D's functions — whose name the stream does have a record of and defines under another
        ;; type. etypes is the record modules' `$entry` cache, shared with the fixpoint's supersession reads.
        etypes (atom {})
        holders (let [hc (caller-index g T nf (into #{} (map member-fi D)))]
                  (vec (into #{} (mapcat (fn [n] (caller-functions hc (member-fi n))) D))))
        rctx {:defs defs :overridden? overridden? :etypes etypes}
        retyped-names (corpus/sorted-vec
                        (mapcat (fn [c]
                                  (let [nms (keys-of S named-rows c) rows (map (fn [n] (row-for members n)) nms)]
                                    (if (and (seq nms) (every? (fn [r] (and (>= r 0) (= 0 (symtab/row-sig S r)))) rows)
                                             (every? (fn [n] (>= (corpus/find-str have n) 0)) nms)
                                             (every? (fn [n] (name-retyped? rctx n (param-count T c))) nms))
                                      nms
                                      [])))
                                holders))
        retyped-set (into #{} retyped-names)
        in-D? (fn [nm] (or (in-cand? nm) (contains? retyped-set nm)))
        [D keep] (reduce (fn [[D keep] n]
                           (let [x (member-fi n)
                                 other (concat (remove in-D? (keys-of S named-rows x))
                                               (if (= 1 (vs.core/aget roles x)) ["a row of another kind, or a slot"] []))]
                             (cond (contains? prior n) [D (assoc keep n (str "an earlier link reached it (" (let [w (get prior n)] (.slice w 0 (min 160 (.-length w)))) ")"))]
                                   (seq other) [D (assoc keep n (str "its function " x " is also named by " (first other)))]
                                   (= x (:start T)) [D (assoc keep n "it is the start function")]
                                   (some (fn [y] (= y x)) (:elem-funcs T)) [D (assoc keep n "an element segment holds it")]
                                   (some (fn [y] (= y x)) (:global-funcs T)) [D (assoc keep n "a global init holds it")]
                                   :else [(conj D n) keep])))
                         [D keep] retyped-names)
        ;; the callers of every candidate's function (and every retyped and forced one's): caller × 256 + opcode, ascending
        targets (into #{} (map member-fi (concat cand-names retyped-names forced-names)))
        callers (caller-index g T nf targets)
        names (symtab/lazy-names (str (if (.endsWith tpath ".wasm") (.slice tpath 0 (- (.-length tpath) 5)) tpath) ".names"))
        ;; to a fixpoint: a function drops with all its names or not at all; every surviving caller is superseded
        ctx {:T T :S S :named-rows named-rows :roles roles :defs defs :overridden? overridden? :member-fi member-fi
             :callers callers :names names :types (type-index T) :etypes etypes}
        [D keep] (fixpoint ctx (corpus/sorted-vec D) keep nf)
        retyped-dropped (filterv (fn [n] (contains? D n)) retyped-names)
        retyped-dropped-set (into #{} retyped-dropped)
        declared-dropped (filterv (fn [n] (and (contains? declared n) (contains? D n))) cand-names)
        declared-stale (filterv (fn [n] (not (in-cand? n))) (corpus/sorted-vec (keys declared)))
        D (into D forced-names)
        keep (let [forced (into #{} forced-names)] (into {} (remove (fn [[n _]] (contains? forced n)) keep)))
        xs (reduce (fn [m n] (let [x (member-fi n)] (assoc m x (if (contains? m x) (str (get m x) "," n) n)))) (sorted-map) (corpus/sorted-vec D))
        lp (str d "/dropdel.txt")]
    (try (spit lp (str "# template " tsha " " (.-length tb) "\n"
                       (if (seq retyped-dropped) (str "# retyped " (str/join "," retyped-dropped) "\n") "")
                       (str/join "" (map (fn [[x ns]] (str x "\t" ns "\n")) xs))))
         (catch Exception e (fail (str "DROPDEL: cannot write " lp))))
    (println (str "DROPDEL: template " (.slice tsha 0 16) " (" (.-length tb) " B) · member rows " (count member-keys)
                  " · records " (:records st) " · orphans " norph " · source-absent " (count cand-names) " · dropped " (count D)
                  " · kept by the guard " (count keep) " -> the drop list dropdel.txt (" (count xs) " function(s))"
                  (if (seq retyped-dropped) (str " · retyped " (count retyped-dropped)) "")
                  (if (seq declared-dropped) (str " · declared " (count declared-dropped)) "")
                  (if (seq forced-names) (str " · FORCED past the guard (a negative control): " (str/join "," forced-names)) "")))
    (doseq [[x ns] xs]
      (let [[_ bs be] (wasm/body T x)]
        (println (str "  DROP " ns " func " x " body " (- be bs) " B -> unreachable; callers "
                      (py-ints (caller-functions callers x))
                      (if (some (fn [n] (contains? retyped-dropped-set n)) (split-on ns 44))
                        (str "; retyped (the stream's defs of it do not take its " (param-count T x) " params)")
                        "")))))
    (doseq [n (corpus/sorted-vec (keys keep))] (println (str "  KEEP " n ": " (get keep n))))
    (doseq [n declared-dropped] (println (str "  DECLARED " n ": " (get declared n))))
    (doseq [n declared-stale] (println (str "  DECLARED-STALE " n ": not a source-absent orphan of this template")))))

;; ── the proof ───────────────────────────────────────────────────────────────────────────────────────────

(defn- read-list
  "<stream-dir>/dropdel.txt -> [{funcidx names} (sorted), [template sha256, bytes] or nil, the names its `# retyped` line gives]"
  [d]
  (let [b (try (slurp (str d "/dropdel.txt")) (catch Exception e (fail (str "DROPDEL-VERIFY: cannot read " d "/dropdel.txt"))))]
    (reduce (fn [[xs tmpl rt] l]
              (cond (.startsWith l "# template ") (let [p (split-on l 32)] [xs [(nth p 2) (nth p 3)] rt])
                    (.startsWith l "# retyped ") [xs tmpl (into rt (split-on (trim (.slice l 10)) 44))]
                    (or (= "" (trim l)) (.startsWith l "#")) [xs tmpl rt]
                    :else (let [i (index-of l 9)]
                            [(assoc xs (parse-int (if (< i 0) l (.slice l 0 i))) (if (< i 0) "" (.slice l (+ i 1)))) tmpl rt])))
            [(sorted-map) nil #{}] (split-on b 10))))

(defn- roots
  "linked module L's roots with its table S: `_start`, every row's function, every slot, the start function, element
   segments, global inits — each function once, with its first reason -> [the functions in order, an int array of
   reasons over the functions: a row's index, or -1 `_start` · -2 start · -3 element segment · -4 global init · -100 - i
   slot i]"
  [L S]
  (let [nf (wasm/func-count L) why (vs.core/int-array (max nf 1))]
    (loop [f 0] (when (< f nf) (vs.core/aset why f -5) (recur (+ f 1))))
    (let [add (fn [fs f r] (if (or (< f 0) (>= f nf) (not= -5 (vs.core/aget why f))) fs (do (vs.core/aset why f r) (conj fs f))))
          fs (loop [i 0 fs []]
               (if (< i (:nexports L))
                 (let [x (wasm/export L i)]
                   (recur (+ i 1) (if (and (= 0 (:kind x)) (= "_start" (wasm/export-name L i))) (add fs (:index x) -1) fs)))
                 fs))
          fs (loop [r 0 fs fs] (if (< r (:nrows S)) (recur (+ r 1) (add fs (symtab/row-fi S r) r)) fs))
          fs (loop [i 0 fs fs] (if (< i 19) (recur (+ i 1) (add fs (vs.core/aget (:slots S) i) (- -100 i))) fs))
          fs (if (some? (:start L)) (add fs (:start L) -2) fs)
          fs (reduce (fn [fs x] (add fs x -3)) fs (:elem-funcs L))
          fs (reduce (fn [fs x] (add fs x -4)) fs (:global-funcs L))]
      [fs why])))

(defn- reason
  "a root's reason, as dropdel.py prints it"
  [S code]
  (cond (>= code 0) (str (symtab/kind-name (symtab/row-kind S code)) " row " (symtab/row-key S code))
        (= code -1) "export _start"
        (= code -2) "start"
        (= code -3) "element segment"
        (= code -4) "global init"
        :else (str "slot " (nth symtab/slot-names (- -100 code)))))

(defn- verify [tpath lpath d tdigest ldigest]
  (let [tb (try (slurp tpath) (catch Exception e (fail (str "DROPDEL-VERIFY: cannot read " tpath))))
        lb (try (slurp lpath) (catch Exception e (fail (str "DROPDEL-VERIFY: cannot read " lpath))))
        D (wasm/parse tb) L (wasm/parse lb)
        S (try (symtab/table-of lpath (or ldigest (sha256/hex lb))) (catch Exception e (fail (str "DROPDEL-VERIFY: " (ex-message e)))))
        [xs tmpl rt] (read-list d)
        dnames (into #{} (remove (fn [n] (contains? rt n)) (mapcat (fn [[_ ns]] (split-on ns 44)) xs)))
        tsha (or tdigest (sha256/hex tb))
        fails (if (and tmpl (not= tmpl [tsha (str (.-length tb))]))
                [(str "the drop list was computed over template " (.slice (first tmpl) 0 (min 16 (.-length (first tmpl)))) "…, not " (.slice tsha 0 16) "…")]
                [])
        fails (if (not= (:nimp L) (:nimp D)) (conj fails (str "the link has " (:nimp L) " imports, the template " (:nimp D) ": indices do not line up")) fails)
        names (symtab/lazy-names (str (if (.endsWith lpath ".wasm") (.slice lpath 0 (- (.-length lpath) 5)) lpath) ".names"))
        ;; a retyped name's row is the generation's def's, written by the link once the template's was dropped: it must exist
        [fails nrow] (loop [r 0 fails fails nrow 0 reborn #{}]
                       (if (< r (:nrows S))
                         (let [f (symtab/row-fi S r) k (symtab/row-kind S r) key (symtab/row-key S r)]
                           (if (or (contains? xs f) (and (or (= k 1) (= k 2)) (contains? dnames key)))
                             (recur (+ r 1) (conj fails (str "the link's table has a " (symtab/kind-name k) " row " key " naming dropped func " f)) (+ nrow 1) reborn)
                             (recur (+ r 1) fails nrow (if (and (= k 1) (contains? rt key)) (conj reborn key) reborn))))
                         [(reduce (fn [fails n] (if (contains? reborn n) fails (conj fails (str "the retyped name " n " has no member row in the link's table (the generation's def's)"))))
                                  fails (corpus/sorted-vec rt))
                          nrow]))
        [fails nstub] (reduce (fn [[fails nstub] [x n]]
                                (let [[_ bs be] (if (>= x (:nimp L)) (wasm/body L x) [0 0 0])]
                                  (if (or (not= (wasm/func-type L x) (wasm/func-type D x)) (not= (.slice lb bs be) "\u0000\u0000\u000b"))
                                    [(conj fails (str "func " x " (" n ") does not carry the stub in the link")) nstub]
                                    [fails (+ nstub 1)])))
                              [fails 0] xs)
        g (graph/call-graph L (symtab/trampolines S))
        fails (if (seq (:bad g)) (conj fails (str (count (:bad g)) " linked bodies the walker cannot read (first: func " (first (:bad g)) ")")) fails)
        [rs why] (roots L S)
        par (graph/reach g rs)
        reached (reduce (fn [out [x n]]
                          (if (= -2 (vs.core/aget par x))
                            out
                            (let [ch (loop [y x ch []] (if (= y -1) ch (recur (vs.core/aget par y) (conj ch y))))]
                              (conj out [n (str (str/join " <- " (map (fn [c] (str c ":" (symtab/name-of names c))) ch))
                                                " [" (reason S (vs.core/aget why (peek ch))) "]")]))))
                        [] xs)
        bad (or (seq fails) (seq reached))]
    (println (str "DROPDEL-VERIFY: " (count xs) " dropped · rows naming them " nrow " · stubs " nstub "/" (count xs)
                  " · reachable " (count reached) " (" (:shadowed g) " shadowed arms discounted over " (:tramps g)
                  " trampolines, " (:bucketed g) " bucketed; " (graph/reached-count par) " of " (wasm/func-count L)
                  " functions reachable from " (count rs) " roots) -> " (if bad "FAILED" "OK")))
    (doseq [f fails] (println (str "  " f)))
    (doseq [[n path] reached] (println (str "  " n " is reachable: " path)))
    (cond (and (seq reached) (empty? fails))
          (let [kp (str d "/dropdel-keep.txt")
                old (try (slurp kp) (catch Exception e ""))]
            (spit kp (str old (str/join "" (for [[n path] reached e (split-on n 44)]
                                             (str e " reachable in the link: " (.slice path 0 (min 400 (.-length path))) "\n")))))
            (System/exit 3))
          bad (System/exit 1)
          :else nil)))

(let [args (vec *command-line-args*)]
  (cond (= (first args) "--verify")
        (cond (= 4 (count args)) (verify (nth args 1) (nth args 2) (nth args 3) nil nil)
              (= 6 (count args)) (verify (nth args 1) (nth args 2) (nth args 3) (nth args 4) (nth args 5))
              :else (do (println "usage: dropdel --verify <template.wasm> <linked.wasm> <stream-dir> [<template-sha256> <linked-sha256>]")
                        (System/exit 2)))
        (= 3 (count args)) (drop-list (nth args 0) (nth args 1) (nth args 2) nil)
        (and (= 5 (count args)) (= "--force-drop" (nth args 3))) (drop-list (nth args 0) (nth args 1) (nth args 2) (nth args 4))
        :else (do (println "usage: dropdel <template.wasm> <stream-dir> <repo> [--force-drop <name>[,<name>…]]") (System/exit 2))))
