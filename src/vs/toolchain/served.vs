(ns vs.toolchain.served
  "vs.toolchain.served — THE SERVED STREAM's bookkeeping (toolchain/served-stream, ported verb by verb, each held
   byte-identical to the Python's output; docs/build-as-library.md §8): a closed set of library sources compiled once
   into a record stream, which a program that requires them links as run 0 instead of compiling them in front of
   itself. The stream directory's files and every verb's contract are served-stream's docstring; this file re-encodes
   them over vs.toolchain.records and decides nothing new. Paths are absolute; each verb prints its report to *out* and
   answers its exit code; a refusal throws ex-info {:records/exit 1}." {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.records :as r]))

(b/init-bytes!)

(def ^:private cat* r/cat*)

(defn- c-at [s i] (.charCodeAt s i))

(defn- write-lines!
  "lines, each followed by a newline, as UTF-8 text of Latin-1 names (Python's text mode over names it read Latin-1)"
  [p ls]
  (r/write-bytes! p (r/py-text (b/join-bytes (mapcat (fn [l] [l "\n"]) ls)))))

(defn- write-text!
  "lines, each followed by a newline, as they are (text Python read as UTF-8 and writes back as UTF-8)"
  [p ls]
  (r/write-bytes! p (b/join-bytes (mapcat (fn [l] [l "\n"]) ls))))

;; ── the source's namespaces (served-stream strip_noise / ns_names) ───────────────────────────────────────────────

(defn- delim? "served-stream's `' \\t\\r\\n,()[]{}\";'`" [c]
  (or (= c 32) (= c 9) (= c 13) (= c 10) (= c 44) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125) (= c 34) (= c 59)))

(defn strip-noise
  "served-stream strip_noise: src with strings blanked (`\"\"`), comments and character literals dropped (a character
   literal leaves one space)"
  [src]
  (let [n (count src)]
    (loop [i 0 st 0 parts []]
      (if (>= i n)
        (b/join-bytes (conj parts (subs src st n)))
        (let [c (c-at src i)]
          (cond
            (= c 59) (let [j (loop [j i] (if (and (< j n) (not= (c-at src j) 10)) (recur (inc j)) j))]
                       (recur j j (conj parts (subs src st i))))
            (= c 34) (let [j (loop [j (inc i)] (if (and (< j n) (not= (c-at src j) 34)) (recur (if (= (c-at src j) 92) (+ j 2) (inc j))) j))]
                       (recur (inc j) (inc j) (conj parts (subs src st i) "\"\"")))
            (and (= c 92) (< (inc i) n))
            (let [j (loop [j (+ i 2)] (if (and (< j n) (not (delim? (c-at src j)))) (recur (inc j)) j))]
              (recur j j (conj parts (subs src st i) " ")))
            :else (recur (inc i) st parts)))))))

(defn- ws? "Python's \\s over ASCII and Latin-1" [c] (or (<= 9 c 13) (<= 28 c 32) (= c 133) (= c 160)))
(defn- name-char? "[A-Za-z0-9_.*+!?<>=$-]" [c]
  (or (<= 65 c 90) (<= 97 c 122) (<= 48 c 57) (= c 95) (= c 46) (= c 42) (= c 43) (= c 33) (= c 63) (= c 60) (= c 62) (= c 61) (= c 36) (= c 45)))

(defn ns-names
  "served-stream ns_names: every namespace a source's top-level (ns …) forms name — the regex
   `(?m)^\\(ns\\s+(?:\\^(?:\\{[^}]*\\}|\\S+)\\s+)*([A-Za-z0-9_.*+!?<>=$-]+)` over the stripped text"
  [text]
  (let [t (strip-noise text) n (count t)
        skip-ws (fn [k] (loop [k k] (if (and (< k n) (ws? (c-at t k))) (recur (inc k)) k)))]
    (loop [ls 0 out []]
      (if (> ls n)
        out
        (let [nl (r/find-bytes t "\n" ls) le (if (< nl 0) n nl)
              out (if (and (< (+ ls 3) n) (= (subs t ls (+ ls 3)) "(ns") (ws? (c-at t (+ ls 3))))
                    (let [k (loop [k (skip-ws (+ ls 3))]
                              ;; a metadata form, then whitespace: `^{…}` or `^<non-space>+`
                              (if (and (< k n) (= (c-at t k) 94))
                                (let [e (if (and (< (inc k) n) (= (c-at t (inc k)) 123) (>= (r/find-bytes t "}" (inc k)) 0))
                                          (inc (r/find-bytes t "}" (inc k)))
                                          (loop [e (inc k)] (if (and (< e n) (not (ws? (c-at t e)))) (recur (inc e)) e)))]
                                  (if (and (> e (inc k)) (< e n) (ws? (c-at t e))) (recur (skip-ws e)) k))
                                k))
                          e (loop [e k] (if (and (< e n) (name-char? (c-at t e))) (recur (inc e)) e))]
                      (if (> e k) (conj out (subs t k e)) out))
                    out)]
          (if (< nl 0) out (recur (inc nl) out)))))))

;; ── manifest / records / join ───────────────────────────────────────────────────────────────────────────────────

(defn- macro-leaf? [x] (or (= x ":macro") (and (= (count x) 7) (= (c-at x 0) 2) (= (subs x 1) ":macro"))))

(defn- relpath "os.path.relpath(p, root) for a path under root (else p as it is)" [p root]
  (if (r/starts? p (cat* root "/")) (subs p (inc (count root))) p))

(defn manifest
  "served-stream manifest <stream dir> <tree root> <pre.map>: files.sha256, namespaces, macros, forms from the dump
   and the composed prelude's piece map -> 0"
  [sdir sdir-label root premap]
  (let [labels (reduce (fn [ls line] (let [i (r/index-of-byte line 9 0) lab (subs line (inc i))]
                                       (if (or (= lab "<prelude>") (some (fn [x] (= x lab)) ls)) ls (conj ls lab))))
                       [] (r/text-lines (or (r/read-bytes premap) (r/die 1 (cat* "served-stream: cannot read " premap)))))
        [shas nss] (reduce (fn [[shas nss] lab]
                             (let [p (if (r/starts? lab "/") lab (r/join-path root lab))
                                   bs (or (r/read-bytes p) (r/die 1 (cat* "served-stream: cannot read " p)))]
                               [(conj shas (cat* (r/sha bs) "  " (relpath p root)))
                                (reduce (fn [nss x] (if (some (fn [y] (= y x)) nss) nss (conj nss x))) nss (ns-names bs))]))
                           [[] []] labels)
        _ (write-text! (r/join-path sdir "files.sha256") shas)
        _ (write-text! (r/join-path sdir "namespaces") nss)
        [recs _] (r/parse-prec (or (r/read-bytes (r/join-path sdir "p.rec")) (r/die 1 (cat* "served-stream: no " sdir "/p.rec"))))
        by-form (reduce (fn [m x] (assoc m (:form x) (conj (get m (:form x) []) x))) {} recs)
        macros (reduce (fn [ms form]
                         (let [rs (get by-form form)]
                           (if (not (some (fn [x] (some (fn [[_ lb]] (macro-leaf? lb)) (:leaves x))) rs))
                             ms
                             (reduce (fn [ms x] (let [nm (:name x)]
                                                  (if (and (contains? #{1 2 3 4} (:kind x)) (>= (r/index-of-byte nm 47 0) 0) (not (r/starts? nm "clo-"))
                                                           (not (some (fn [y] (= y nm)) ms)))
                                                    (conj ms nm) ms)))
                                     ms rs))))
                       [] (b/sort-ints (vec (keys by-form))))
        nforms (inc (reduce max -1 (map :form recs)))]
    (write-lines! (r/join-path sdir "macros") macros)
    (r/write-bytes! (r/join-path sdir "forms") (cat* (str nforms) "\n"))
    (println (cat* "SERVED-STREAM: " sdir-label " · files " (str (count labels)) " · namespaces " (str (count nss)) " · macros " (str (count macros))
                   " · records " (str (count recs)) " · forms " (str nforms)))
    0))

(defn records
  "served-stream records <records root> <stream dir> <tree root> [<srcs>]: the stream from eve's vendored records
   (records evestream), then files.sha256, namespaces, THE SHAPES and eve.vsrb -> 0"
  [vsdir rroot sdir sdir-label root srcs]
  (r/evestream vsdir rroot sdir sdir-label srcs)
  (let [srcs (if (seq srcs) srcs (r/eve-order))
        [shas nss] (reduce (fn [[shas nss] src]
                             (let [bs (or (r/read-bytes (r/join-path root src)) (r/die 1 (cat* "served-stream: cannot read " src)))]
                               [(conj shas (cat* (r/sha bs) "  " src))
                                (reduce (fn [nss x] (if (some (fn [y] (= y x)) nss) nss (conj nss x))) nss (ns-names bs))]))
                           [[] []] srcs)
        _ (write-text! (r/join-path sdir "files.sha256") shas)
        _ (write-text! (r/join-path sdir "namespaces") nss)
        names (filterv (fn [l] (> (count (r/strip l)) 0)) (r/text-lines (r/read-bytes (r/join-path sdir "names"))))
        ;; THE SHAPES: a stub `(defn <name> [p1 … & r] nil)` for each of eve's single-arity rest defs
        by-ns (reduce (fn [o n]
                        (if (or (< (r/index-of-byte n 47 1) 0) (= (c-at n 0) 1))
                          o
                          (let [raw (r/read-bytes (r/join-path (r/join-path rroot (r/def-rel n)) "record"))]
                            (if (nil? raw)
                              o
                              (let [m (some (fn [m] (when (and (r/present m "rest") (r/present m "arity")) m)) (:mods (r/read-record raw)))]
                                (if (nil? m)
                                  o
                                  (let [i (r/index-of-byte n 47 0) ns (subs n 0 i) nm (subs n (inc i))]
                                    (if (contains? (:m o) ns)
                                      (assoc-in o [:m ns] (conj (get (:m o) ns) [nm (- (get m "arity") 64)]))
                                      {:k (conj (:k o) ns) :m (assoc (:m o) ns [[nm (- (get m "arity") 64)]])}))))))))
                      {:k [] :m {}} names)
        shape-lines (vec (mapcat (fn [ns]
                                   (cons (cat* "(ns " ns ")")
                                         (map (fn [[nm c]]
                                                (cat* "(defn " nm " [" (b/join-bytes (interpose " " (map (fn [i] (cat* "p" (str i))) (range 1 c))))
                                                      (if (> c 1) " " "") "& r] nil)"))
                                              (get (:m by-ns) ns))))
                                 (:k by-ns)))
        ;; THE PROGRAM'S NAMESPACE (toolchain/served-stream's shapes writer): the shapes end where a file with no ns form
        ;; begins, `user` — they go in front of the program's first window
        shape-lines (if (seq (:k by-ns)) (conj shape-lines "(ns user)") shape-lines)]
    (write-lines! (r/join-path sdir "shapes.vs") shape-lines)
    (r/write-bytes! (r/join-path sdir "shapes.forms") (cat* (str (count shape-lines)) "\n"))
    (r/bundle vsdir rroot (r/join-path sdir "eve.vsrb") (r/join-path sdir-label "eve.vsrb") names {:keep-order true :keep-drophc true})
    (println (cat* "SERVED-STREAM: " sdir-label " · from records · files " (str (count srcs)) " · namespaces " (str (count nss))))
    0))

(defn- prec-entries "a p.rec's records as stream entries, each form + base, then its closures entry" [recs clos base]
  (b/join-bytes (concat (map (fn [x] (let [nm (:name x)]
                                       (b/join-bytes (concat [(b/uleb 1) (b/uleb (+ base (:form x))) (b/uleb (:kind x)) (b/uleb (count nm)) nm (b/uleb (count (:leaves x)))]
                                                             (mapcat (fn [[a lb]] [(b/uleb a) (b/uleb (count lb)) lb]) (:leaves x))
                                                             [(b/uleb (:modlen x))]))))
                             recs)
                        [(b/uleb 2) (b/uleb (count clos))]
                        (mapcat (fn [[cid a c]] [(b/uleb (count cid)) cid (b/uleb a) (b/uleb c)]) clos)
                        [(b/uleb 0)])))

(defn- drop-forms!
  "served-stream drop_forms: the records of a run's first nstub forms (THE SHAPES' stubs) left out of its p.rec and its
   modules renumbered, in place"
  [prec nstub]
  (let [d (subs prec 0 (loop [i (dec (count prec))] (if (= (c-at prec i) 47) i (recur (dec i)))))
        [recs clos] (r/parse-prec (r/read-bytes prec))
        keep (vec (keep-indexed (fn [i x] (when (>= (:form x) nstub) i)) recs))]
    (when (not= (count keep) (count recs))
      (doseq [[j i] (map-indexed vector keep)] (wasi/path-rename (cat* d "/m" (str i) ".wasm") (cat* d "/m" (str j) ".wasm.k")))
      (doseq [f (or (r/list-dir d) [])] (when (and (r/starts? f "m") (r/ends? f ".wasm")) (wasi/path-unlink-file (r/join-path d f))))
      (doseq [j (range (count keep))] (wasi/path-rename (cat* d "/m" (str j) ".wasm.k") (cat* d "/m" (str j) ".wasm")))
      (r/write-bytes! prec (prec-entries (mapv (fn [i] (nth recs i)) keep) clos 0)))))

;; ── prune: link only the eve a program reaches ───────────────────────────────────────────────────────────────────
;; THE REACHED STREAM (perf-B 2026-11-28): the served stream staged for one program's link (a copy: p.rec, m<i>.wasm,
;; forms) cut to the forms that program reaches. Roots: the forms defining a name any program run references (its
;; records' leaves), and every form holding no named entry — a top-level effect (extend-protocol, a registration) —
;; whose namespace the program loads (keep-ns: its require closure); then each kept form's leaves, transitively. A form
;; is kept or dropped whole; the kept ones renumbered dense in order, their modules renamed, the closures of dropped
;; forms left out, `forms` rewritten. MEASURED before (2026-11-28, a 15-line program on eve.thread.pool, 4 cores): every
;; eve program linked all 7,693 forms (19.7 MB of modules) — compile 8m34s, a 41 MB threads module, its native build
;; 10m01s, a warm run 1m27s; the walk keeps 1,506 forms (4.0 MB, 20.3%).
(defn- name-ns [nm]
  (let [i (loop [i (dec (count nm))] (cond (< i 1) -1 (= (c-at nm i) 47) i :else (recur (dec i))))]
    (when (and (> i 0) (not (r/starts? nm "clo-"))) (subs nm 0 i))))

(defn prune!
  "the staged stream at dir cut to what the program runs prog-precs reach, its effect forms those of keep-ns (a set of
   namespace names) -> [kept-forms all-forms]"
  [dir prog-precs keep-ns]
  (let [prec (r/join-path dir "p.rec")
        [recs clos] (r/parse-prec (r/read-bytes prec))
        n (count recs)
        ;; per form: its entry indexes, names, leaves; the namespace of each form (an unnamed form's: the last named
        ;; form's before it — a source's forms are consecutive)
        forms (reduce (fn [m [i x]]
                        (let [f (:form x) e (get m f {:idx [] :names [] :refs []})]
                          (assoc m f {:idx (conj (:idx e) i)
                                      :names (if (= "" (:name x)) (:names e) (conj (:names e) (:name x)))
                                      :refs (into (:refs e) (map second (:leaves x)))})))
                      {} (map-indexed vector recs))
        order (vec (sort (keys forms)))
        definer (reduce (fn [m f] (reduce (fn [m nm] (if (contains? m nm) m (assoc m nm f))) m (:names (get forms f)))) {} order)
        fns (loop [fs order last nil m {}]
              (if (empty? fs) m
                  (let [f (first fs) ns (some name-ns (:names (get forms f))) ns (or ns last)]
                    (recur (rest fs) ns (assoc m f ns)))))
        prog-refs (reduce (fn [acc p] (let [[rs _] (r/parse-prec (r/read-bytes p))] (reduce (fn [a x] (into a (map second (:leaves x)))) acc rs))) [] prog-precs)
        roots (concat (keep (fn [nm] (get definer nm)) prog-refs)
                      (filter (fn [f] (and (empty? (:names (get forms f))) (contains? keep-ns (get fns f)))) order))
        kept (loop [st (vec roots) seen #{}]
               (if (empty? st) seen
                   (let [f (peek st) st (pop st)]
                     (if (contains? seen f) (recur st seen)
                         (recur (into st (keep (fn [nm] (let [g (get definer nm)] (when (and g (not (contains? seen g))) g))) (:refs (get forms f))))
                                (conj seen f))))))
        kforms (vec (filter (fn [f] (contains? kept f)) order))
        renum (into {} (map-indexed (fn [j f] [f j]) kforms))
        keep-idx (vec (filter (fn [i] (contains? kept (:form (nth recs i)))) (range n)))
        knames (set (keep (fn [i] (let [nm (:name (nth recs i))] (when (not= nm "") nm))) keep-idx))]
    (when (< (count keep-idx) n)
      (doseq [[j i] (map-indexed vector keep-idx)] (wasi/path-rename (cat* dir "/m" (str i) ".wasm") (cat* dir "/m" (str j) ".wasm.k")))
      (doseq [f (or (r/list-dir dir) [])] (when (and (r/starts? f "m") (r/ends? f ".wasm")) (wasi/path-unlink-file (r/join-path dir f))))
      (doseq [j (range (count keep-idx))] (wasi/path-rename (cat* dir "/m" (str j) ".wasm.k") (cat* dir "/m" (str j) ".wasm")))
      (r/write-bytes! prec (prec-entries (mapv (fn [i] (let [x (nth recs i)] (assoc x :form (get renum (:form x))))) keep-idx)
                                         (vec (filter (fn [c] (contains? knames (first c))) clos)) 0))
      (r/write-bytes! (r/join-path dir "forms") (cat* (str (count kforms)) "\n")))
    [(count kforms) (count order)]))

(defn join
  "served-stream join <out.rec> <stream dir> [--drop-forms=<n>] <p.rec>…: the link's stream — the served stream's
   p.rec, then each program run's, its forms numbered after the stream's -> 0"
  [out sdir precs nstub]
  (let [base (r/to-int (r/strip (r/read-bytes (r/join-path sdir "forms"))))
        head (r/read-bytes (r/join-path sdir "p.rec"))]
    (when (and (> nstub 0) (seq precs)) (drop-forms! (first precs) nstub))
    (r/write-bytes! out (b/join-bytes (cons head (map (fn [p] (let [[recs clos] (r/parse-prec (r/read-bytes p))] (prec-entries recs clos base))) precs))))
    0))

;; ── java-closure ────────────────────────────────────────────────────────────────────────────────────────────────

(defn java-closure
  "served-stream java-closure <records root> <tree root> <src>…: the closure sources a Java prelude links against, in
   closure order (its sources and every source their records reference, transitively) -> 0; 1 when a given source is
   outside the closure (the reason on stderr)"
  [vsdir rroot root files]
  (reset! r/vs-dir vsdir)
  (let [order (r/eve-order) oset (set order)
        want (mapv (fn [f] (if (r/starts? f "/") (relpath f root) f)) files)
        bad (first (remove oset want))]
    (if (some? bad)
      (do (binding [*out* *err*] (print (cat* "java-closure: " bad " is outside the closure\n")) (flush)) 1)
      (let [ns-src (reduce (fn [m src] (reduce (fn [m n] (if (contains? m n) m (assoc m n src))) m (ns-names (r/read-bytes (r/join-path root src))))) {} order)
            recs (vec (keep (fn [[_ _ raw]] (let [x (r/read-record raw)] (when (and (contains? oset (:source x)) (not (contains? r/kernel-links (:link x)))) x)))
                            (r/all-defs rroot)))
            va? (fn [nm] (and (>= (count nm) 3) (= (c-at nm 0) 1) (= (subs nm 1 3) "va")))
            name-src (reduce (fn [m x]
                               (let [nm (:name x) k (if (va? nm) (subs nm 3) nm)
                                     m (if (contains? m k) m (assoc m k (:source x)))]
                                 (reduce (fn [m md] (if-let [f (r/present md "fname")] (let [u (r/unesc f)] (if (contains? m u) m (assoc m u (:source x)))) m)) m (:mods x))))
                             {} recs)
            edges (fn [out names]
                    (reduce (fn [out nm]
                              (let [nm (if (va? nm) (subs nm 3) nm)]
                                (cond (r/starts? nm "clo-") (conj out nm)
                                      (contains? name-src nm) (conj out (get name-src nm))
                                      (and (>= (r/index-of-byte nm 47 1) 0) (contains? ns-src (subs nm 0 (r/index-of-byte nm 47 0))))
                                      (conj out (get ns-src (subs nm 0 (r/index-of-byte nm 47 0))))
                                      :else out)))
                            out names))
            refs (reduce (fn [refs x]
                           (let [[roles by] (r/leaf-roles+ x)
                                 refs (assoc refs (:source x) (reduce (fn [o role] (edges o (get by role))) (get refs (:source x) #{}) roles))]
                             (reduce (fn [refs md] (if-let [c (r/present md "cid")]
                                                     (if (contains? refs c) refs (assoc refs c (edges #{} (get by (get md "role") []))))
                                                     refs))
                                     refs (:mods x))))
                         {} recs)
            seen (loop [todo want seen #{}]
                   (if (empty? todo) seen
                       (let [x (peek todo) todo (pop todo)]
                         (if (contains? seen x) (recur todo seen) (recur (into todo (get refs x [])) (conj seen x))))))]
        (doseq [src order] (when (contains? seen src) (println src)))
        0))))

;; ── calls-macro ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- word? "[A-Za-z0-9_.*+!?<>=$-] (and `/` when slash)" [c slash] (or (name-char? c) (and slash (= c 47))))

(defn- find-word
  "the first index of x in s at or after from with no name byte just before it (when lead) and none just after it,
   or -1 (served-stream's `(?<![…])x(?![…])`)"
  [s x from lead slash]
  (let [n (count s) k (count x)]
    (loop [from from]
      (let [i (r/find-bytes s x from)]
        (cond (< i 0) -1
              (and (or (not lead) (= i 0) (not (name-char? (c-at s (dec i)))))
                   (or (>= (+ i k) n) (not (word? (c-at s (+ i k)) slash))))
              i
              :else (recur (inc i)))))))

(defn- calls-head?
  "served-stream's `\\(\\s*` + head + name + `(?![A-Za-z0-9_.*+!?<>=$/-])`: an open paren, spaces, then the name"
  [code target]
  (let [n (count code) k (count target)]
    (loop [from 0]
      (let [i (r/find-bytes code target from)]
        (if (< i 0) false
            (let [j (loop [j (dec i)] (if (and (>= j 0) (ws? (c-at code j))) (recur (dec j)) j))]
              (if (and (>= j 0) (= (c-at code j) 40) (or (>= (+ i k) n) (not (word? (c-at code (+ i k)) true))))
                true
                (recur (inc i)))))))))

(defn- spec-opts
  "every require spec `[ns …]` of ns in code: its options' text (served-stream's `\\[\\s*ns(?=[\\s\\]])`, to its
   own closing bracket)"
  [code ns]
  (let [n (count code) k (count ns)]
    (loop [from 0 out []]
      (let [i (r/find-bytes code "[" from)]
        (if (< i 0) out
            (let [s (loop [s (inc i)] (if (and (< s n) (ws? (c-at code s))) (recur (inc s)) s))]
              (if (and (<= (+ s k) n) (= (subs code s (+ s k)) ns) (< (+ s k) n) (let [c (c-at code (+ s k))] (or (ws? c) (= c 93))))
                (let [m (+ s k)
                      j (loop [j m depth 1] (if (and (< j n) (> depth 0)) (let [c (c-at code j)] (recur (inc j) (cond (= c 91) (inc depth) (= c 93) (dec depth) :else depth))) j))]
                  (recur (inc i) (conj out (subs code m (max m (dec j))))))
                (recur (inc i) out))))))))

(defn- opt-after
  "the text after `<key>\\s+` in opts matching a run of name bytes (`:as`), or nil"
  [opts key]
  (let [n (count opts)]
    (loop [from 0]
      (let [i (r/find-bytes opts key from)]
        (if (< i 0) nil
            (let [s (+ i (count key)) t (loop [t s] (if (and (< t n) (ws? (c-at opts t))) (recur (inc t)) t))
                  e (loop [e t] (if (and (< e n) (name-char? (c-at opts e))) (recur (inc e)) e))]
              (if (and (> t s) (> e t)) (subs opts t e) (recur (inc i)))))))))

(defn- refer-all? [opts]
  (loop [from 0]
    (let [i (r/find-bytes opts ":refer" from)]
      (if (< i 0) false
          (let [n (count opts) t (loop [t (+ i 6)] (if (and (< t n) (ws? (c-at opts t))) (recur (inc t)) t))]
            (if (and (> t (+ i 6)) (r/starts? (subs opts t) ":all")) true (recur (inc i))))))))

(defn- refer-names
  "the names of every `:refer [ … ]` in opts (served-stream reads the first; a later one is what a re-search would
   find only after it) — the first one's, split on whitespace, or nil"
  [opts]
  (let [n (count opts)]
    (loop [from 0]
      (let [i (r/find-bytes opts ":refer" from)]
        (if (< i 0) nil
            (let [t (loop [t (+ i 6)] (if (and (< t n) (ws? (c-at opts t))) (recur (inc t)) t))
                  close (when (and (> t (+ i 6)) (< t n) (= (c-at opts t) 91)) (r/find-bytes opts "]" (inc t)))]
              (if (and (some? close) (>= close 0))
                (set (filter (fn [x] (> (count x) 0)) (map r/strip (r/fields (b/join-bytes (map (fn [k] (let [c (c-at opts k)] (if (ws? c) " " (b/byte-str c)))) (range (inc t) close)))))))
                (recur (inc i)))))))))

(defn calls-macro
  "served-stream calls-macro <stream dir> <file>…: the files ([path label] pairs) whose code calls a served macro
   through an alias or a refer of its namespace, one a line (its label) -> 0, else 1"
  [sdir files]
  (let [macros (reduce (fn [o line] (let [i (r/index-of-byte line 47 0)]
                                      (if (or (< i 0) (= i (dec (count line)))) o
                                          (let [ns (subs line 0 i) nm (subs line (inc i))]
                                            (if (contains? (:m o) ns) (update-in o [:m ns] conj nm) {:k (conj (:k o) ns) :m (assoc (:m o) ns #{nm})})))))
                       {:k [] :m {}} (r/text-lines (or (r/read-bytes (r/join-path sdir "macros")) "")))
        hit (reduce (fn [hit [f label]]
                      (let [t (r/read-bytes f)]
                        (if (nil? t) hit
                            (let [code (strip-noise t)]
                              (reduce (fn [hit ns]
                                        (if (< (find-word code ns 0 true false) 0)
                                          hit
                                          (let [names (get (:m macros) ns)
                                                heads (reduce (fn [heads opts]
                                                                (let [a (opt-after opts ":as")
                                                                      heads (if a (conj heads a) heads)
                                                                      heads (if (refer-all? opts) (conj heads "") heads)
                                                                      rf (refer-names opts)]
                                                                  (if (and rf (some rf names)) (conj heads "") heads)))
                                                              #{ns} (spec-opts code ns))]
                                            (if (some (fn [h] (some (fn [nm] (calls-head? code (if (= h "") nm (cat* h "/" nm)))) names)) heads)
                                              (if (some (fn [x] (= x label)) hit) hit (conj hit label))
                                              hit))))
                                      hit (:k macros))))))
                    [] files)]
    (doseq [f hit] (println f))
    (if (seq hit) 0 1)))

;; ── lib-mint: THE LIBRARY STREAM (served-stream read_forms / cmd_lib_mint) ─────────────────────────────────────

(def ^:private features {"vs" #{"vs" "default"} "clj" #{"clj" "vs" "default"} "cljs" #{"cljs" "vs" "default"}})

(defn- lws? [c] (or (= c 32) (= c 9) (= c 13) (= c 10) (= c 44)))

(defn read-forms
  "served-stream read_forms: the top-level forms of a composed library text as the compile reads them — a list is
   [:l <open byte> items], a string [:q text], a token its bytes; comments, `#_` discards, character literals and
   metadata dropped, a reader conditional resolved by the dialect's features, `#vs/dialect \"d\"` switching them"
  [text]
  (let [n (count text) feats (atom (get features "clj"))
        ws (fn [i] (loop [i i] (cond (>= i n) i
                                     (lws? (c-at text i)) (recur (inc i))
                                     (= (c-at text i) 59) (recur (loop [i i] (if (and (< i n) (not= (c-at text i) 10)) (recur (inc i)) i)))
                                     :else i)))
        str-end (fn [j] (loop [j j] (if (and (< j n) (not= (c-at text j) 34)) (recur (if (= (c-at text j) 92) (+ j 2) (inc j))) j)))
        tok-end (fn [j] (loop [j j] (if (and (< j n) (not (delim? (c-at text j)))) (recur (inc j)) j)))
        form (fn form [i]
               (let [i (ws i)]
                 (if (>= i n) [nil n]
                     (let [c (c-at text i)]
                       (cond
                         (or (= c 40) (= c 91) (= c 123))
                         (let [close (case c 40 41 91 93 123 125)]
                           (loop [i (inc i) items []]
                             (let [i (ws i)]
                               (cond (>= i n) [[:l c items] n]
                                     (= (c-at text i) close) [[:l c items] (inc i)]
                                     (contains? #{41 93 125} (c-at text i)) [[:l c items] (inc i)]
                                     :else (let [[v i] (form i)]
                                             (recur i (cond (nil? v) items
                                                            (and (vector? v) (= (first v) :splice)) (into items (second v))
                                                            :else (conj items v))))))))
                         (contains? #{41 93 125} c) [nil (inc i)]
                         (= c 34) (let [j (str-end (inc i))] [[:q (subs text (inc i) (min j n))] (inc j)])
                         (= c 92) [nil (tok-end (+ i 2))]
                         (= c 94) (let [[_ i] (form (inc i))] (form i))
                         (contains? #{39 96 126 64} c) (form (inc (if (and (= c 126) (< (inc i) n) (= (c-at text (inc i)) 64)) (inc i) i)))
                         (= c 35)
                         (let [d (if (< (inc i) n) (c-at text (inc i)) -1)]
                           (cond
                             (= d 95) (let [[_ i] (form (+ i 2))] [nil i])
                             (= d 34) (let [j (str-end (+ i 2))] [[:q (subs text (+ i 2) (min j n))] (inc j)])
                             (= d 63) (let [j (+ i 2) splice (and (< j n) (= (c-at text j) 64)) j (if splice (inc j) j)
                                            [body j] (form j)
                                            pick (when (and (vector? body) (= (first body) :l))
                                                   (let [items (nth body 2)]
                                                     ;; records.py walks body[1:] in pairs: body[0] is the open bracket
                                                     (loop [k 0]
                                                       (when (< (inc k) (count items))
                                                         (let [f (nth items k)]
                                                           (if (and (string? f) (contains? @feats (let [x (loop [x 0] (if (and (< x (count f)) (= (c-at f x) 58)) (recur (inc x)) x))] (subs f x))))
                                                             (nth items (inc k))
                                                             (recur (+ k 2))))))))]
                                        (cond (nil? pick) [nil j]
                                              (and splice (vector? pick) (= (first pick) :l)) [[:splice (nth pick 2)] j]
                                              :else [pick j]))
                             (or (= d 40) (= d 123) (= d -1)) (form (inc i))
                             (= d 39) (form (+ i 2))
                             (= d 35) (let [j (tok-end (+ i 2))] [(subs text i j) j])
                             :else (let [j (tok-end (inc i)) tag (subs text (inc i) j) [v j] (form j)]
                                     (if (and (= tag "vs/dialect") (vector? v) (= (first v) :q))
                                       (do (reset! feats (get features (second v) (get features "clj"))) [nil j])
                                       [v j]))))
                         :else (let [j (tok-end i)] [(subs text i j) (max j (inc i))]))))))]
    (loop [i 0 out []]
      (let [i (ws i)]
        (if (>= i n) out
            (let [[v i] (form i)]
              (recur i (cond (nil? v) out
                             (and (vector? v) (= (first v) :splice)) (into out (second v))
                             :else (conj out v)))))))))

(defn lib-mint
  "served-stream lib-mint <stream dir> <pre> <lib bytes>: a composed prelude's library part made servable — forms,
   namespaces, macros (none), THE SHAPES -> 0"
  [sdir sdir-label pre libbytes]
  (let [[recs _] (r/parse-prec (or (r/read-bytes (r/join-path sdir "p.rec")) (r/die 1 (cat* "served-stream: no " sdir "/p.rec"))))
        nforms (inc (reduce max -1 (map :form recs)))
        _ (r/write-bytes! (r/join-path sdir "forms") (cat* (str nforms) "\n"))
        text (let [t (or (r/read-bytes pre) (r/die 1 (cat* "served-stream: cannot read " pre)))] (subs t 0 (min (count t) libbytes)))
        lst? (fn [f o] (and (vector? f) (= (first f) :l) (= (second f) o)))
        [nss by-ns]
        (reduce (fn [[nss o ns] f]
                  (let [items (when (lst? f 40) (nth f 2))]
                    (if (not (and items (> (count items) 1) (string? (nth items 0))))
                      [nss o ns]
                      (let [h (nth items 0) a (nth items 1)]
                        (cond
                          (and (= h "ns") (string? a)) [(if (some (fn [x] (= x a)) nss) nss (conj nss a)) o a]
                          (not (and (or (= h "defn") (= h "defn-")) (string? a))) [nss o ns]
                          :else
                          (let [k (loop [k 2] (if (and (< k (count items)) (let [x (nth items k)] (or (and (vector? x) (= (first x) :q)) (lst? x 123)))) (recur (inc k)) k))]
                            (if (or (>= k (count items)) (not (lst? (nth items k) 91)))
                              [nss o ns]
                              (let [ps (filterv (fn [p] (or (string? p) (and (vector? p) (= (first p) :l)))) (nth (nth items k) 2))
                                    amp (first (keep-indexed (fn [i p] (when (= p "&") i)) ps))]
                                (if (nil? amp)
                                  [nss o ns]
                                  [nss (if (contains? (:m o) ns) (update-in o [:m ns] conj [a amp]) {:k (conj (:k o) ns) :m (assoc (:m o) ns [[a amp]])}) ns])))))))))
                [[] {:k [] :m {}} "user"] (read-forms text))
        shape-lines (vec (mapcat (fn [ns] (cons (cat* "(ns " ns ")")
                                                (map (fn [[nm c]] (cat* "(defn " nm " [" (b/join-bytes (interpose " " (map (fn [i] (cat* "p" (str i))) (range 1 (inc c)))))
                                                                        (if (> c 0) " " "") "& r] nil)"))
                                                     (get (:m by-ns) ns))))
                                 (:k by-ns)))
        ;; THE PROGRAM'S NAMESPACE (toolchain/served-stream's shapes writer): the shapes end where a file with no ns form
        ;; begins, `user` — they go in front of the program's first window
        shape-lines (if (seq (:k by-ns)) (conj shape-lines "(ns user)") shape-lines)]
    (r/write-bytes! (r/join-path sdir "namespaces") (b/join-bytes (mapcat (fn [x] [x "\n"]) nss)))
    (r/write-bytes! (r/join-path sdir "macros") "")
    (r/write-bytes! (r/join-path sdir "shapes.vs") (b/join-bytes (mapcat (fn [l] [l "\n"]) shape-lines)))
    (r/write-bytes! (r/join-path sdir "shapes.forms") (cat* (str (count shape-lines)) "\n"))
    (println (cat* "LIB-STREAM: " sdir-label " · records " (str (count recs)) " · forms " (str nforms) " · namespaces " (str (count nss))
                   " · rest shapes " (str (reduce + (map count (vals (:m by-ns)))))))
    0))
