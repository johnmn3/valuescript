(ns vs.toolchain.served
  "vs.toolchain.served — THE SERVED STREAM's bookkeeping (toolchain/served-stream, ported verb by verb, each held
   byte-identical to the Python's output; docs/build-as-library.md §8): a closed set of library sources compiled once
   into a record stream, which a program that requires them links as run 0 instead of compiling them in front of
   itself. The stream directory's files and every verb's contract are served-stream's docstring; this file re-encodes
   them over vs.toolchain.records and decides nothing new. Paths are absolute; each verb prints its report to *out* and
   answers its exit code; a refusal throws ex-info {:records/exit 1}." {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.records :as r]
            [vs.toolchain.wasm :as wasm]))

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

(declare write-index! closure-reach)

(defn- shape-text "THE SHAPES' lines: by-ns {:k [namespace …] :m {namespace [[name arity] …]}}" [by-ns]
  (let [shape-lines (vec (mapcat (fn [ns]
                                   (cons (cat* "(ns " ns ")")
                                         (map (fn [[nm c]]
                                                (cat* "(defn " nm " [" (b/join-bytes (interpose " " (map (fn [i] (cat* "p" (str i))) (range 1 c))))
                                                      (if (> c 1) " " "") "& r] nil)"))
                                              (get (:m by-ns) ns))))
                                 (:k by-ns)))]
    ;; THE PROGRAM'S NAMESPACE (toolchain/served-stream's shapes writer): the shapes end where a file with no ns form
    ;; begins, `user` — they go in front of the program's first window
    (if (seq (:k by-ns)) (conj shape-lines "(ns user)") shape-lines)))

(defn records
  "served-stream records <records root> <stream dir> <tree root> [<srcs>]: the stream from eve's vendored records
   (records evestream), then files.sha256, namespaces, THE SHAPES and eve.vsrb -> 0. With no srcs the whole closure's, and
   THE INDEX a program's own stream is selected by (select)"
  [vsdir rroot sdir sdir-label root srcs]
  ;; evestream and bundle share each module's session form (records.vs sform-memo): set here, cleared at the end
  (reset! r/sform-memo {})
  (let [mk (when-not (seq srcs) (atom {}))
        _ (r/evestream vsdir rroot sdir sdir-label srcs mk)
        srcs (if (seq srcs) srcs (r/served-order))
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
        shape-lines (shape-text by-ns)]
    (write-lines! (r/join-path sdir "shapes.vs") shape-lines)
    (r/write-bytes! (r/join-path sdir "shapes.forms") (cat* (str (count shape-lines)) "\n"))
    (r/bundle vsdir rroot (r/join-path sdir "eve.vsrb") (r/join-path sdir-label "eve.vsrb") names {:keep-order true :keep-drophc true :base (when mk (:base @mk))})
    ;; what each of its definitions names (plan.vs stream-part), so no launch reads it out of the bundle
    (let [f (r/join-path sdir "eve.vsrb")] (r/write-bytes! (cat* f ".deps") (r/bundle-deps (r/read-bytes f))))
    (reset! r/sform-memo nil)
    (when mk (write-index! {:vsdir vsdir :rroot rroot :sdir sdir :root root :mk @mk :shas shas :names names :shapes (:m by-ns)}))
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

(defn join
  "served-stream join <out.rec> <stream dir> [--drop-forms=<n>] <p.rec>…: the link's stream — the served stream's
   p.rec, then each program run's, its forms numbered after the stream's -> 0"
  [out sdir precs nstub]
  (let [base (r/to-int (r/strip (r/read-bytes (r/join-path sdir "forms"))))
        head (r/read-bytes (r/join-path sdir "p.rec"))]
    (when (and (> nstub 0) (seq precs)) (drop-forms! (first precs) nstub))
    (r/write-bytes! out (b/join-bytes (cons head (map (fn [p] (let [[recs clos] (r/parse-prec (r/read-bytes p))] (prec-entries recs clos base))) precs))))
    0))

;; ── THE INDEX and the selection ────────────────────────────────────────────
;; A program links the served sources it reaches, not the whole closure's: its stream is a SELECTION of the whole stream's
;; rows, cut by byte ranges. No record is read, no form compiled, no module written. Every file of a source's part is the
;; same in the whole stream and in any selection, but for the numbers of its forms and modules and for the lifted closures
;; a selection links ahead of the rest (evestream). The numbers stay the whole stream's, so a selection's have gaps; what
;; is linked ahead takes 0, 1, …. MEASURED before (2026-12-27, instaparse: 148 of the 282 sources): each program with a
;; set of its own made its stream from the records, 3 min 18 s before its first form.
;; THE INDEX (`index`), words parted by one space:
;;   vs-stream-index 1 <base>
;;   s <source> <sha256> <form> <module> <p.rec byte> <closure> <p.rec byte of its row> <eve.vsrb byte> <run byte> <eve.vsrb.deps byte>   where the
;;     source's part begins; the last s row, of the source -, is where the last ends. After a source's s row:
;;   n <namespace> · m <macro> · h <namespace> <name> <arity>, a shape · r <source's number>…, what it reaches, itself too ·
;;   w <cid>…, the lifted closures it names and does not carry · k <cid>…, those it carries that another names
;;   x <cid> <module> <p.rec byte> <end> <closure row's byte> <end> <eve.vsrb byte> <end> <record> <cid>…   a closure another
;;     source names, and those it names itself; then its run lines, each `l <line>`
;; `mods` names a stream's modules, for the link that reads each as a file: <the whole stream>, then `<from> <to>` a line.

(defn- u "a uleb at p -> [value end]" [s p] [(wasm/uleb s p) (wasm/leb-end s p)])
(defn- skip "past the n ulebs at p" [s p n] (loop [n n p p] (if (= n 0) p (recur (dec n) (wasm/leb-end s p)))))
(defn- past "past a length at p and its bytes" [s p] (let [[n p] (u s p)] (+ p n)))
(defn- times "f over the position p, n times" [f p n] (loop [n n p p] (if (= n 0) p (recur (dec n) (f p)))))

(defn- prec-places
  "a p.rec's rows -> {:recs [[form at end] …], a record's typed row in none; :clos [at …] each closure's row and the last's end}"
  [s]
  (loop [p 0 recs [] clos []]
    (let [[t q] (if (< p (count s)) (u s p) [0 p])]
      (case t
        1 (let [[form q] (u s q) q (past s (skip s q 1)) [n q] (u s q) q (skip s (times (fn [q] (past s (skip s q 1))) q n) 1)]
            (recur q (conj recs [form p q]) clos))
        12 (let [[n q] (u s (past s q))] (recur (times (fn [q] (past s (past s (skip s q 1)))) q n) recs clos))
        2 (let [[n q] (u s q)]
            (recur (count s) recs (loop [n n q q out [q]] (if (= n 0) out (let [q (skip s (past s q) 2)] (recur (dec n) q (conj out q)))))))
        {:recs recs :clos clos}))))

(defn- bundle-places
  "a bundle's entries -> {:at {form its first byte} :end the last's end :mods [[at bytes] …], each record's module}"
  [s]
  (loop [p 5 at {} mods []]
    (let [[t q] (u s p)]
      (case t
        0 {:at at :end p :mods mods}
        1 (let [[form q] (u s q) q (past s (skip s q 1)) [n q] (u s q)
                q (times (fn [q] (let [[k q] (u s (past s q))] (skip s q k))) q n) [n q] (u s q)]
            (recur (+ q n) (if (contains? at form) at (assoc at form p)) (conj mods [q n])))
        2 (recur (skip s (past s q) 2) at mods)
        8 (let [q (past s (past s q)) [nrec q] (u s q) [n q] (u s q)]
            ;; a definition's place is its first record's: one with none would stand in the part before it
            (when (= nrec 0) (r/die 1 (cat* "served-stream: eve.vsrb: an entry without a record at " (str p))))
            (recur (times (fn [q] (past s q)) q n) at mods))
        9 (recur (past s q) at mods)
        10 (recur (skip s q 1) at mods)
        (r/die 1 (cat* "served-stream: eve.vsrb: tag " (str t) " at " (str p)))))))

(defn- line [xs] (b/join-bytes (interpose " " (map (fn [x] (if (number? x) (str x) x)) xs))))
(defn- words [& xs] (line xs))

(defn- first-from "rows ([form …] by rising form): {form of forms (rising) -> the first row at or after it, or none}" [rows forms none]
  (loop [fs forms rows rows out {}]
    (cond (empty? fs) out
          (and (seq rows) (< (first (first rows)) (first fs))) (recur fs (rest rows) out)
          :else (recur (rest fs) rows (assoc out (first fs) (if (seq rows) (second (first rows)) none))))))

(defn- last-of-each "xs, of equal ones the last" [xs]
  (loop [xs (vec xs) seen #{} out ()] (if (empty? xs) out (let [x (peek xs)] (recur (pop xs) (conj seen x) (if (contains? seen x) out (cons x out)))))))

(defn- write-index!
  "THE INDEX and `mods` of the whole stream in sdir: mk evestream's marks, shas the files.sha256 lines, names the records in
   form order, shapes {namespace [[name arity] …]}"
  [{:keys [vsdir rroot sdir root mk shas names shapes]}]
  (let [{:keys [recs clos]} (prec-places (r/read-bytes (r/join-path sdir "p.rec")))
        bun (bundle-places (r/read-bytes (r/join-path sdir "eve.vsrb")))
        base (:base mk)
        srcs (conj (:srcs mk) {:src "-" :form (:form mk) :k (:k mk) :clo (:clo mk) :run nil})
        _ (when (or (not= (count recs) (:k mk)) (not= (count (:mods bun)) (:k mk)) (not= (count clos) (inc (:clo mk))))
            (r/die 1 (cat* "served-stream: the stream's files disagree: " (words (count recs) "records," (count (:mods bun)) "installed modules," (:k mk) "modules,"
                                                                                  (dec (count clos)) "closures of" (:clo mk)))))
        prec-end (if (seq clos) (- (first clos) 1 (count (b/uleb (:clo mk)))) 0)
        prec-at (first-from recs (map :form srcs) prec-end)
        bun-at (first-from (sort-by first (:at bun)) (map :form srcs) (:end bun))
        run-ends (loop [ls (r/text-lines (r/read-bytes (r/join-path sdir "run"))) at 0 out [0]]
                   (if (empty? ls) out (let [at (+ at 1 (count (first ls)))] (recur (rest ls) at (conj out at)))))
        run-at (fn [n] (if (nil? n) (peek run-ends) (nth run-ends n)))
        ;; each definition's place in the bundle's deps-part, a definition a form, and the part's end
        deps (r/read-bytes (r/join-path sdir "eve.vsrb.deps"))
        dep-at (loop [p 0 out [0]] (let [i (r/find-bytes deps "\nN\t" p)] (if (< i 0) (conj out (count deps)) (recur (inc i) (conj out (inc i))))))
        _ (when (not= (count dep-at) (inc (count names)))
            (r/die 1 (cat* "served-stream: eve.vsrb.deps has " (words (dec (count dep-at)) "definitions of" (count names)))))
        num (zipmap (map :src srcs) (range))
        reach (closure-reach vsdir rroot root (r/served-order))
        by-cid (reduce (fn [m c] (update m (:cid c) (fn [v] (conj (or v []) c)))) {} (:clos mk))
        want (into {} (map (fn [s] (let [have (set (get (:have mk) (:src s)))] [(:src s) (last-of-each (remove have (get (:want mk) (:src s))))])) srcs))
        named (loop [todo (vec (mapcat val want)) seen #{}]
                (if (empty? todo) seen
                    (let [c (peek todo) todo (pop todo)]
                      (if (contains? seen c) (recur todo seen) (recur (into todo (mapcat :want (get by-cid c))) (conj seen c))))))
        lines (mapcat
               (fn [s sha next]
                 (let [src (:src s)
                       row (words "s" src (if sha (subs sha 0 64) "-") (:form s) (:k s) (get prec-at (:form s)) (:clo s) (nth clos (:clo s))
                                  (get bun-at (:form s)) (run-at (:run s)) (nth dep-at (- (:form s) base)))]
                   (if (nil? next)
                     [row]
                     (let [own (subvec names (- (:form s) base) (- (:form next) base))
                           some-of (fn [k xs] (when (seq xs) [(line (cons k xs))]))]
                       (concat [row]
                               (map (fn [n] (words "n" n)) (ns-names (r/read-bytes (r/join-path root src))))
                               (map (fn [n] (words "m" n)) (distinct (get (:macros mk) src)))
                               (mapcat (fn [n] (let [i (r/index-of-byte n 47 0) ns (when (> i 0) (subs n 0 i)) nm (when ns (subs n (inc i)))
                                                     a (when (contains? shapes ns) (some (fn [[x a]] (when (= x nm) a)) (get shapes ns)))]
                                                 (when a [(words "h" ns nm a)])))
                                       own)
                               (some-of "r" (map num (get reach src)))
                               (some-of "w" (get want src))
                               (some-of "k" (distinct (filter named (get (:have mk) src)))))))))
               srcs (concat shas [nil]) (concat (rest srcs) [nil]))
        xs (mapcat (fn [c] (let [[_ at end] (nth recs (:k c))
                                 fs (get (:at bun) (:form c))
                                 fe (or (get (:at bun) (first (filter (fn [f] (contains? (:at bun) f)) (range (inc (:form c)) (:form mk))))) (:end bun))]
                             (cons (line (into ["x" (:cid c) (:k c) at end (nth clos (:n c)) (nth clos (inc (:n c))) fs fe (:name c)] (distinct (:want c))))
                                   (map (fn [l] (words "l" l)) (:run c)))))
                   (filter (fn [c] (contains? named (:cid c))) (:clos mk)))]
    (write-lines! (r/join-path sdir "index") (concat [(words "vs-stream-index" 1 base)] lines xs))
    (write-lines! (r/join-path sdir "places") (map (fn [[at n]] (words at n)) (:mods bun)))
    (write-lines! (r/join-path sdir "mods") ["." (words 0 (:k mk))])))

(defn- read-index
  "THE INDEX s -> {:srcs [{:src :sha :form :k :rec :clo :clo-at :bun :run :dep :n :m :h :r :w :c} …], the last where they end; :x {cid
   [{:k :rec :clo :bun :name :want :l} …]}}"
  [s]
  (let [[h & ls] (r/text-lines s)
        num (fn [x] (r/to-int x))]
    (when-not (and h (r/starts? h "vs-stream-index 1 ")) (r/die 1 "served-stream: no index of this version"))
    (loop [ls ls srcs [] cur nil x {}]
      (if (empty? ls)
        {:srcs srcs :x x}
        (let [l (first ls) c (c-at l 0) f (if (= c 108) nil (r/fields l)) more (if f (subvec f 1) nil)
              add (fn [k v] (assoc-in srcs [(dec (count srcs)) k] (into (or (get (peek srcs) k) []) v)))]
          (case c
            115 (recur (rest ls) (let [[src sha form k rec clo clo-at bun run dep] more]
                                   (conj srcs {:src src :sha sha :form (num form) :k (num k) :rec (num rec) :clo (num clo) :clo-at (num clo-at) :bun (num bun) :run (num run) :dep (num dep)}))
                       cur x)
            110 (recur (rest ls) (add :n more) cur x)
            109 (recur (rest ls) (add :m more) cur x)
            104 (recur (rest ls) (add :h [more]) cur x)
            114 (recur (rest ls) (add :r (map num more)) cur x)
            119 (recur (rest ls) (add :w more) cur x)
            107 (recur (rest ls) (add :c more) cur x)
            120 (let [[cid k a z ca cz ba bz nm & want] more]
                  (recur (rest ls) srcs cid (assoc x cid (conj (get x cid []) {:k (num k) :rec [(num a) (num z)] :clo [(num ca) (num cz)] :bun [(num ba) (num bz)] :name nm :want want :l []}))))
            108 (recur (rest ls) srcs cur (let [v (get x cur) i (dec (count v))] (assoc x cur (assoc v i (update (nth v i) :l conj (subs l 2))))))
            (r/die 1 (cat* "served-stream: an index row of kind " (subs l 0 1)))))))))

(defn- moved "the definitions [a z) of an install bundle's deps-part d (records bundle-deps), the places of their entries n bytes on"
  [d a z n]
  (let [on (fn [i j] (str (+ n (r/to-int (subs d i j)))))]
    (loop [p a out []]
      (if (>= p z)
        out
        (let [i (+ 3 (r/find-bytes d "\t-\t" p)) j (r/index-of-byte d 45 i) k (r/index-of-byte d 9 j)
              e (r/find-bytes d "\nN\t" k) e (if (or (< e 0) (>= e z)) z (inc e))]
          (recur e (conj out (subs d p i) (on i j) "-" (on (inc j) k) (subs d k e))))))))

(defn- renumber "the entries s of one definition (a p.rec's or a bundle's), their form number n: the records' (tag 1) alone hold it"
  [s n]
  (loop [p 0 from 0 out []]
    (if (>= p (count s))
      (b/join-bytes (conj out (subs s from (count s))))
      (let [[t q] (u s p)]
        (case t
          1 (let [z (skip s q 1) q (past s (skip s z 1)) [k q] (u s q)
                  q (times (fn [q] (let [[k q] (u s (past s q))] (skip s q k))) q k)]
              (recur (past s q) z (into out [(subs s from (inc p)) (b/uleb n)])))
          2 (recur (skip s (past s q) 2) from out)
          8 (let [[k q] (u s (skip s (past s (past s q)) 1))] (recur (times (fn [q] (past s q)) q k) from out))
          9 (recur (past s q) from out)
          10 (recur (skip s q 1) from out)
          (r/die 1 (cat* "served-stream: tag " (str t) " in a closure's entry")))))))

(defn- spans "[[a z] …] with those that meet made one" [ps]
  (reduce (fn [out [a z]] (cond (= a z) out (and (seq out) (= (second (peek out)) a)) (conj (pop out) [(first (peek out)) z]) :else (conj out [a z]))) [] ps))

(defn- ahead-of
  "[entries have]: the lifted closures the sources srcs (THE INDEX's) name and neither carry nor have (a set of closures'
   ids), linked ahead of them, in evestream's own order; and all that is had with them"
  [ix srcs have]
  (loop [want (into [] (mapcat :w) srcs) have (into have (mapcat :c) srcs) out []]
    (if (empty? want) [out have]
        (let [cid (peek want) want (pop want)]
          (if (contains? have cid) (recur want have out)
              (let [xs (or (get (:x ix) cid) (r/die 1 (cat* "evestream: no closure record carries " cid)))]
                (recur (into want (mapcat :want) xs) (conj have cid) (into out xs))))))))

(defn rest-bundle
  "the install bundle of what a selection of the sources srcs holds past the one of the sources core, both as select
   answered them from the whole stream in full: a session given core's bundle, then this, has the definitions of
   srcs' own. The ready-made core's selection is one for every program (vs.main.build core-bundle), so a session installs it
   while the program's is still being chosen. nil when srcs lack one of core's: that session has what the program does not.
   The closures linked ahead are numbered after core's, below every source's"
  [full srcs core]
  (let [ix (read-index (or (r/read-bytes (r/join-path full "index")) (r/die 1 (cat* "served-stream: no index in " full))))
        all (:srcs ix) in (set srcs) had (set core)
        of (fn [in?] (filterv (fn [i] (in? (:src (nth all i)))) (range (dec (count all)))))]
    (when (every? in core)
      (let [[first-ahead have] (ahead-of ix (mapv (fn [i] (nth all i)) (of had)) #{})
            at (of (fn [s] (and (contains? in s) (not (contains? had s)))))
            [ahead _] (ahead-of ix (mapv (fn [i] (nth all i)) at) have)
            bun (r/read-bytes (r/join-path full "eve.vsrb")) n (count first-ahead)]
        (b/join-bytes (concat [(subs bun 0 5)] (map-indexed (fn [i x] (renumber (apply subs bun (:bun x)) (+ n i))) ahead)
                              (map (fn [[a z]] (subs bun a z)) (spans (map (fn [i] [(:bun (nth all i)) (:bun (nth all (inc i)))]) at)))
                              [(b/uleb 0)]))))))

(defn select
  "the stream of the closure sources wants (paths under the tree) and of all they reach, selected from the whole stream in
   full into sdir -> its sources, in closure order; ex-info when one is outside the closure. sdir's files are what
   `records` writes for those sources, with the whole stream's numbers, and `mods` in the modules' place"
  [full sdir wants]
  (let [ix (read-index (or (r/read-bytes (r/join-path full "index")) (r/die 1 (cat* "served-stream: no index in " full))))
        all (:srcs ix) end (peek all)
        num (zipmap (map :src all) (range))
        _ (when-let [bad (first (remove num wants))] (r/die 1 (cat* "java-closure: " bad " is outside the closure")))
        in (into #{} (mapcat (fn [w] (:r (nth all (num w)))) wants))
        at (filterv in (range (dec (count all))))
        srcs (mapv (fn [i] (nth all i)) at)
        ahead (first (ahead-of ix srcs #{}))
        ranges (fn [k] (spans (map (fn [i] [(get (nth all i) k) (get (nth all (inc i)) k)]) at)))
        cut (fn [s ps] (map (fn [[a z]] (subs s a z)) ps))
        read! (fn [n] (or (r/read-bytes (r/join-path full n)) (r/die 1 (cat* "served-stream: no " full "/" n))))
        put! (fn [n parts] (r/write-bytes! (r/join-path sdir n) (b/join-bytes parts)))
        lines! (fn [n ls] (write-lines! (r/join-path sdir n) ls))
        prec (read! "p.rec") run (read! "run") bun (read! "eve.vsrb") names (r/text-lines (read! "names"))
        nclo (reduce (fn [n i] (+ n (- (:clo (nth all (inc i))) (:clo (nth all i))))) (count ahead) at)
        base (:form (first all))
        head (b/join-bytes (into [(subs bun 0 5)] (map-indexed (fn [i x] (renumber (apply subs bun (:bun x)) i))) ahead))
        deps (read! "eve.vsrb.deps")
        shapes (reduce (fn [o [ns nm a]] (if (contains? (:m o) ns) (update-in o [:m ns] conj [nm (r/to-int a)]) {:k (conj (:k o) ns) :m (assoc (:m o) ns [[nm (r/to-int a)]])}))
                       {:k [] :m {}} (mapcat :h srcs))]
    (put! "p.rec" (concat (map-indexed (fn [i x] (let [e (apply subs prec (:rec x))] (cat* (b/uleb 1) (b/uleb i) (subs e (skip e 0 2))))) ahead) (cut prec (ranges :rec))
                          [(b/uleb 2) (b/uleb nclo)] (map (fn [x] (apply subs prec (:clo x))) ahead) (cut prec (ranges :clo-at)) [(b/uleb 0)]))
    (put! "eve.vsrb" (concat [head] (cut bun (ranges :bun)) [(b/uleb 0)]))
    (put! "eve.vsrb.deps" (loop [is at o (count head) out [(r/bundle-deps (cat* head (b/uleb 0)))]]
                            (if (empty? is) out
                                (let [x (nth all (first is)) y (nth all (inc (first is)))]
                                  (recur (rest is) (+ o (- (:bun y) (:bun x))) (into out (moved deps (:dep x) (:dep y) (- o (:bun x)))))))))
    (put! "run" (concat (mapcat (fn [l] [l "\n"]) (distinct (mapcat :l ahead))) (cut run (ranges :run))))
    (lines! "names" (concat (map :name ahead) (mapcat (fn [[a z]] (subvec names (- a base) (- z base))) (ranges :form))))
    (lines! "macros" (distinct (mapcat :m srcs)))
    (lines! "namespaces" (distinct (mapcat :n srcs)))
    (lines! "files.sha256" (map (fn [s] (cat* (:sha s) "  " (:src s))) srcs))
    (lines! "srcs" (map :src srcs))
    (let [ls (shape-text shapes)] (lines! "shapes.vs" ls) (lines! "shapes.forms" [(str (count ls))]))
    (lines! "forms" [(str (:form end))])
    (lines! "mods" (cons full (map (fn [[a z]] (words a z)) (concat (map (fn [x] [(:k x) (inc (:k x))]) ahead) (ranges :k)))))
    (println (cat* "SERVED-STREAM: selected from " full " · files " (str (count srcs)) " · closures ahead " (str (count ahead))))
    (mapv :src srcs)))

(defn stage-modules!
  "the modules of the stream in d (`mods`) written into to as the link reads them, m0.wasm … in the stream's order"
  [d to]
  (when-let [ms (r/read-bytes (r/join-path d "mods"))]
    (let [[full & rs] (r/text-lines ms) full (if (= full ".") d full)
          places (r/text-lines (r/read-bytes (r/join-path full "places"))) bun (r/read-bytes (r/join-path full "eve.vsrb"))]
      (when (or (nil? bun) (empty? places)) (r/die 1 (cat* "served-stream: no whole stream in " full)))
      (reduce (fn [n l] (let [[a z] (map r/to-int (r/fields l))]
                          (doseq [k (range a z)]
                            (let [[at len] (map r/to-int (r/fields (nth places k)))] (r/write-bytes! (cat* to "/m" (str (+ n (- k a))) ".wasm") (subs bun at (+ at len)))))
                          (+ n (- z a))))
              0 rs))))

;; ── java-closure ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- closure-refs
  "what the closure's sources (order) and the lifted closures their records carry reference: {source or cid #{source or cid …}}"
  [rroot root order]
  (let [oset (set order)
        ns-src (reduce (fn [m src] (reduce (fn [m n] (if (contains? m n) m (assoc m n src))) m (ns-names (r/read-bytes (r/join-path root src))))) {} order)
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
                     {} recs)]
    refs))

(defn- reached "what is reached from the sources want over refs, they among it" [refs want]
  (loop [todo (vec want) seen #{}]
    (if (empty? todo) seen
        (let [x (peek todo) todo (pop todo)]
          (if (contains? seen x) (recur todo seen) (recur (into todo (get refs x [])) (conj seen x)))))))

(defn- closure-reach "{source [every source it reaches, in closure order]}" [vsdir rroot root order]
  (reset! r/vs-dir vsdir)
  (let [refs (closure-refs rroot root order)]
    (into {} (map (fn [s] [s (filterv (reached refs [s]) order)]) order))))

(defn java-closure
  "served-stream java-closure <records root> <tree root> <src>…: the closure sources a Java prelude links against, in
   closure order (its sources and every source their records reference, transitively) -> 0; 1 when a given source is
   outside the closure (the reason on stderr)"
  [vsdir rroot root files]
  (reset! r/vs-dir vsdir)
  (let [order (r/served-order) oset (set order)
        want (mapv (fn [f] (if (r/starts? f "/") (relpath f root) f)) files)
        bad (first (remove oset want))]
    (if (some? bad)
      (do (binding [*out* *err*] (print (cat* "java-closure: " bad " is outside the closure\n")) (flush)) 1)
      (let [seen (reached (closure-refs rroot root order) want)]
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
