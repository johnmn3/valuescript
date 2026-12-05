(ns vs.tool.attach-sourcemap
  "attach-sourcemap <linked.wasm> <names> <source> [-o <out.wasm>] [--file <name>] [--content <path>]
                   [--prelude-map <map>] [--wait] <window-dir>… — a linked program with its source map embedded
   (vs/docs/sourcemap.md): the module's bytes, identical, then one custom section `sourceMappingURL` whose URL is the
   map's JSON as a base64 data URL (vs.toolchain.sourcemap). `vs compile` runs it beside THE LINK, with --wait
   (vs/scripts/vs-wasm-leg attach_begin / attach_end).

   The positions come from the compile: every module a `compile pair` window wrote (<window-dir>/m<k>.wasm, record k of
   <window-dir>/p.rec) carries its position marks in its `vs.pos` section, each at a byte offset of that module. THE
   LINK copied each module's functions into the program (named, in <names>, by the def a fn def's record names, else
   `form<k>`), re-encoding call, type and global immediates and turning a direct call's `i32.const <name> · call` into
   one `call` (boot.vs $lk_rewrite, $lk_dsite, $lk_dpatch) — so a mark's offset in the program is found by walking the
   module's body and the program's in step, instruction by instruction, never by arithmetic.

   <source> names the compiled file in `sources` (its position marks' file); a mark in the prelude in front of it reads
   through <map> (lines `<first line>\\t<label>`: the prelude's pieces, the launcher's), else as the prelude's own name.
   --form-base <n>: the windows' form records are labelled form<n + k> — the served stream's run 0 (eve's records) is
   not among the windows, and THE LINK numbered the program's forms after its <n> (toolchain/served-stream join).
   MEASURED before (at.vs, served): every form label matched the stream's own form<k> or none — a wrong function's
   offsets (an aset of nil: `unreachable`) after a 992 s backward search. --content embeds <path>'s text as the compiled file's `sourcesContent` (`vs compile --sourcemap`). --file is the
   map's `file` (none without it: the module's bytes never depend on the name it is written under). Default out: the linked module, rewritten. A module that already carries a
   `sourceMappingURL` section is refused (exit 1, nothing written). --wait: the windows' records and modules are read
   first — they are whole before THE LINK starts — then the tool waits on its stdin for `go` (the link has written
   <linked.wasm>; `vs compile` starts the tool beside the link); end of input or any other line ends it, nothing
   written, exit 0. One receipt line:
   `ATTACH-SOURCEMAP: <out> (<functions> functions, <mappings> mappings, <sources> sources, <json> B map, <in> -> <out> B)`."
  (:require [vs.toolchain.wasm :as wasm]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sourcemap :as sm]
            [vs.file :as file]
            [System :as System]))

(defn- refuse [msg] (println (str "attach-sourcemap: " msg)) (System/exit 1))

;; ── the record stream: p.rec (boot.vs $pair_dump) ────────────────────────────────────────────────────────────────

(defn- records
  "the records of window dir d's p.rec, in order: [form kind name] (name the fn def's, \"\" none)"
  [d]
  (let [s (try (file/read-file (str d "/p.rec")) (catch Exception e (refuse (str d "/p.rec: " (ex-message e)))))
        at (vs.core/int-array 1)
        u (fn [] (let [p (vs.core/aget at 0)] (vs.core/aset at 0 (wasm/leb-end s p)) (wasm/uleb s p)))
        bytes (fn [n] (let [p (vs.core/aget at 0)] (vs.core/aset at 0 (+ p n)) (.slice s p (+ p n))))]
    (loop [out []]
      (let [tag (u)]
        (cond
          (= tag 0) out
          (= tag 1) (let [form (u) kind (u) nm (bytes (u)) nl (u)]
                      (loop [k 0] (when (< k nl) (u) (bytes (u)) (recur (inc k))))
                      (u)   ;; modlen
                      (recur (conj out [form kind nm])))
          (= tag 2) (let [n (u)] (loop [k 0] (when (< k n) (bytes (u)) (u) (u) (recur (inc k)))) (recur out))
          :else (refuse (str d "/p.rec: record tag " tag)))))))

;; ── the walk in step ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- walk-marks
  "module bytes ms, its function's code [p0, e0); the program's bytes ls, the same function's code [q0, e1); the n mark
   offsets offs (ascending, module offsets) of the function from index i0 -> each mark's program offset written to out
   (-1 where the walk lost step, e1 for a mark at the body's end)"
  [ms p0 e0 ls q0 e1 offs i0 n out]
  (let [hi (+ i0 n)
        take! (fn [i lim q] (loop [i i] (if (and (< i hi) (<= (vs.core/aget offs i) lim)) (do (vs.core/aset out i q) (recur (inc i))) i)))]
    (loop [p p0 q q0 i i0]
      (let [i (take! i p q)]
        (cond
          (>= i hi) nil
          (or (>= p e0) (>= q e1))
          (loop [i i] (when (< i hi) (vs.core/aset out i (if (>= (vs.core/aget offs i) e0) e1 -1)) (recur (inc i))))
          :else
          (let [a (.charCodeAt ms p) c (.charCodeAt ls q) pe (wasm/instr-end ms p) qe (wasm/instr-end ls q)]
            (cond
              (or (< pe 0) (< qe 0))
              (loop [i i] (when (< i hi) (vs.core/aset out i -1) (recur (inc i))))
              ;; the same instruction (its immediate re-encoded or not), or a leaf constant relocated to its global
              (or (= a c) (and (= a 65) (= c 35)))
              (recur pe qe i)
              ;; THE LINK dropped a direct call's name constant ($lk_dpatch): `i32.const <leaf> · call` became `call`
              (and (= a 65) (= c 16) (< pe e0) (= (.charCodeAt ms pe) 16))
              (let [i (take! i pe q) pe2 (wasm/instr-end ms pe)]
                (if (< pe2 0)
                  (loop [i i] (when (< i hi) (vs.core/aset out i -1) (recur (inc i))))
                  (recur pe2 qe i)))
              :else
              (loop [i i] (when (< i hi) (vs.core/aset out i -1) (recur (inc i)))))))))))

;; ── the prelude's pieces ─────────────────────────────────────────────────────────────────────────────────────────

(defn- prelude-pieces
  "the prelude map's lines `<first line>\\t<label>`, ascending, as [firsts (an int array) labels (a vector)]"
  [path]
  (let [t (try (file/read-file path) (catch Exception e (refuse (str path ": " (ex-message e)))))
        n (.-length t)]
    (loop [p 0 fs [] ls []]
      (if (>= p n)
        [(let [a (vs.core/int-array (count fs))] (loop [k 0] (when (< k (count fs)) (vs.core/aset a k (nth fs k)) (recur (inc k)))) a) ls]
        (let [e (loop [e p] (if (and (< e n) (not= (.charCodeAt t e) 10)) (recur (inc e)) e))
              tab (loop [q p] (cond (>= q e) -1 (= (.charCodeAt t q) 9) q :else (recur (inc q))))]
          (if (< tab 0)
            (recur (inc e) fs ls)
            (recur (inc e) (conj fs (loop [q p v 0] (if (< q tab) (recur (inc q) (+ (* v 10) (- (.charCodeAt t q) 48))) v)))
                   (conj ls (.slice t (inc tab) e)))))))))

(defn- piece-of "the index of the last piece whose first line is <= line, or -1" [firsts line]
  (loop [k (dec (vs.core/alength firsts))] (cond (< k 0) -1 (<= (vs.core/aget firsts k) line) k :else (recur (dec k)))))

;; ── the tool ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- index-of-name "the index of s in the vector v, conj'd when absent -> [index v]" [v s]
  (let [i (loop [k 0] (cond (>= k (count v)) -1 (= (nth v k) s) k :else (recur (inc k))))]
    (if (>= i 0) [i v] [(count v) (conj v s)])))

;; ── the names file, indexed once without per-line string allocation ────────────────────────────────────────────

(defn- name-eq?
  "true when b[a..e) equals string lab byte-for-byte"
  [b a e lab]
  (let [n (.-length lab)]
    (if (= (- e a) n)
      (loop [i 0]
        (cond (>= i n) true
              (not= (.charCodeAt b (+ a i)) (.charCodeAt lab i)) false
              :else (recur (inc i))))
      false)))

(defn- name-hash
  "16-bit hash of b[a..e)"
  [b a e]
  (loop [p a h 0]
    (if (< p e)
      (recur (inc p) (bit-and (+ (* h 31) (.charCodeAt b p)) 65535))
      h)))

(defn- build-names-finder
  "indexes the names file b (`<funcidx>\\t<name>` lines, ascending — THE LINK writes them in index order; last line
   wins per funcidx) without allocating per-line substrings. Returns a fn [lab max-f] -> the largest g <= max-f whose
   name equals lab, or -1."
  [b nf]
  (let [n (.-length b)
        nm-a (vs.core/int-array nf)
        nm-e (vs.core/int-array nf)
        prev (vs.core/int-array nf)
        head (vs.core/int-array 65536)]
    (loop [i 0] (when (< i nf) (vs.core/aset nm-a i -1) (vs.core/aset prev i -1) (recur (inc i))))
    (loop [i 0] (when (< i 65536) (vs.core/aset head i -1) (recur (inc i))))
    (loop [p 0]
      (when (< p n)
        (let [e (loop [i p] (if (and (< i n) (not= (.charCodeAt b i) 10)) (recur (inc i)) i))
              t (loop [i p] (if (and (< i e) (not= (.charCodeAt b i) 9)) (recur (inc i)) i))
              ok (and (> t p) (< t e)
                      (loop [i p] (cond (>= i t) true
                                        (and (>= (.charCodeAt b i) 48) (<= (.charCodeAt b i) 57)) (recur (inc i))
                                        :else false)))]
          (when ok
            (let [f (loop [i p v 0] (if (< i t) (recur (inc i) (+ (* v 10) (- (.charCodeAt b i) 48))) v))]
              (when (and (>= f 0) (< f nf))
                (vs.core/aset nm-a f (inc t))
                (vs.core/aset nm-e f e))))
          (recur (inc e)))))
    (loop [g 0]
      (when (< g nf)
        (let [a (vs.core/aget nm-a g)]
          (when (>= a 0)
            (let [h (name-hash b a (vs.core/aget nm-e g))]
              (vs.core/aset prev g (vs.core/aget head h))
              (vs.core/aset head h g))))
        (recur (inc g))))
    (fn [lab max-f]
      (let [h (name-hash lab 0 (.-length lab))]
        (loop [g (vs.core/aget head h)]
          (cond (< g 0) -1
                (and (<= g max-f) (name-eq? b (vs.core/aget nm-a g) (vs.core/aget nm-e g) lab)) g
                :else (recur (vs.core/aget prev g))))))))

(defn- funcs-json
  "serializes fc function entries [f-idx, f-off, f-lab] as a JSON array into one byte leaf"
  [fc f-idx f-off f-lab]
  (let [s-idx (vs.core/make-array fc)
        s-off (vs.core/make-array fc)
        s-lab (vs.core/make-array fc)
        total (loop [i 0 tot 2]
                (if (>= i fc)
                  tot
                  (let [si (str (vs.core/aget f-idx i))
                        so (str (vs.core/aget f-off i))
                        sl (sm/json-quote (vs.core/aget f-lab i))]
                    (vs.core/aset s-idx i si)
                    (vs.core/aset s-off i so)
                    (vs.core/aset s-lab i sl)
                    (recur (inc i) (+ tot (if (> i 0) 1 0) 4 (.-length si) (.-length so) (.-length sl))))))
        out (b/leaf total)
        p (b/put8 out 0 91)
        p (loop [i 0 p p]
            (if (>= i fc)
              p
              (let [p (if (> i 0) (b/put8 out p 44) p)
                    p (b/put8 out p 91)
                    p (b/put-str out p (vs.core/aget s-idx i))
                    p (b/put8 out p 44)
                    p (b/put-str out p (vs.core/aget s-off i))
                    p (b/put8 out p 44)
                    p (b/put-str out p (vs.core/aget s-lab i))
                    p (b/put8 out p 93)]
                (recur (inc i) p))))]
    (b/put8 out p 93)
    out))

(defn attach [lpath npath source out file content pmap windows wait? fbase]
  (let [_ (b/init-bytes!)
        ;; every record of every window, with its module: [window-dir k form kind name] — the windows are whole before
        ;; THE LINK starts, so with --wait this part runs beside it
        recs (vec (mapcat (fn [d] (map-indexed (fn [k r] (into [d k] r)) (records d))) windows))
        R (count recs)
        mods (vs.core/make-array R)   ;; each record's module bytes and parse, when it carries marks: [ms M marks]
        _ (loop [r 0]
            (when (< r R)
              (let [rec (nth recs r)
                    ms (try (file/read-file (str (nth rec 0) "/m" (nth rec 1) ".wasm")) (catch Exception e nil))]
                (when (and ms (> (.-length ms) 8))
                  (let [M (try (wasm/parse-code ms) (catch Exception e nil))
                        mk (when M (sm/pos-marks ms M))]
                    (vs.core/aset mods r [ms M mk]))))
              (recur (inc r))))
        ;; --wait: the linked module and its names exist once stdin says `go`; end of input or anything else ends it
        _ (when wait?
            (let [go (wasi/fd-read 0 64)]
              (when-not (and go (>= (.-length go) 2) (= (.slice go 0 2) "go")) (System/exit 0))))
        lm (try (file/read-file lpath) (catch Exception e (refuse (ex-message e))))
        L (try (wasm/parse-code lm) (catch Exception e (refuse (str lpath ": " (ex-message e)))))
        _ (when (contains? (:customs L) "sourceMappingURL") (refuse (str lpath " already carries a sourceMappingURL section")))
        nb (try (file/read-file npath) (catch Exception e (refuse (str npath ": no names"))))
        nf (wasm/func-count L)
        nimp-l (:nimp L)
        find-name-le (build-names-finder nb nf)
        ;; each record's program functions: the run of its module's ndef functions ending at the last function of the
        ;; program labelled as THE LINK labels it, matched from the program's end backward (the template's functions
        ;; precede every appended one; a module's functions share its label)
        first-f (vs.core/int-array R)
        nfun (vs.core/int-array R)
        _ (loop [r (dec R) f (dec nf)]
            (when (>= r 0)
              (let [rec (nth recs r)
                    lab (if (or (= (nth rec 3) 1) (= (nth rec 3) 3) (= (nth rec 3) 4)) (nth rec 4) (str "form" (+ fbase (nth rec 2))))
                    md (vs.core/aget mods r)
                    ndef (if (and md (nth md 1)) (:ndef (nth md 1)) 1)]
                (if (<= ndef 0)
                  (do (vs.core/aset first-f r -1) (recur (dec r) f))
                  (let [g (find-name-le lab f)
                        f0 (if (>= g 0) (inc (- g ndef)) -1)]
                    (if (or (< g 0) (< f0 nimp-l) (> (+ f0 ndef) nf))
                      (do (vs.core/aset first-f r -1) (recur (dec r) f))
                      (do (vs.core/aset first-f r f0) (vs.core/aset nfun r ndef) (recur (dec r) (- g ndef)))))))))
        ;; every function of record r's module: [funcidx, its code's offset, the record's label]
        fcap (max 1 nf)
        f-idx (vs.core/int-array fcap)
        f-off (vs.core/int-array fcap)
        f-lab (vs.core/make-array fcap)
        add-funcs (fn [fc f0 nd lab]
                    (loop [j 0 fc fc]
                      (if (or (>= j nd) (< (+ f0 j) nimp-l) (>= (+ f0 j) nf) (>= fc fcap))
                        fc
                        (do (vs.core/aset f-idx fc (+ f0 j))
                            (vs.core/aset f-off fc (wasm/code-start L (+ f0 j)))
                            (vs.core/aset f-lab fc lab)
                            (recur (inc j) (inc fc))))))
        total (loop [r 0 t 0] (if (< r R) (recur (inc r) (let [md (vs.core/aget mods r) mk (when md (nth md 2))] (+ t (if mk (:n mk) 0) 2)))
                                   t))
        gen (vs.core/int-array total) src (vs.core/int-array total) line (vs.core/int-array total) col (vs.core/int-array total) nmi (vs.core/int-array total)
        [firsts plabels] (if pmap (prelude-pieces pmap) [(vs.core/int-array 0) []])
        ;; the walk, every record with marks: the segments in program order (records ascend in the program)
        state (loop [r 0 k 0 srcs [source] macros [] fc 0]
                (if (>= r R)
                  [k srcs macros fc]
                  (let [md (vs.core/aget mods r) f0 (vs.core/aget first-f r) rec (nth recs r)
                        lab (if (or (= (nth rec 3) 1) (= (nth rec 3) 3) (= (nth rec 3) 4)) (nth rec 4) (str "form" (+ fbase (nth rec 2))))]
                    (if (or (nil? md) (< f0 nimp-l) (nil? (nth md 2)) (<= (:ndef (nth md 1)) 0) (> (+ f0 (:ndef (nth md 1))) nf))
                      (recur (inc r) k srcs macros
                             (if (>= f0 nimp-l) (add-funcs fc f0 (vs.core/aget nfun r) lab) fc))
                      (let [[ms M mk] md n (:n mk) off (:off mk) outp (vs.core/int-array n) nimp (:nimp M) ndef (:ndef M)]
                        ;; each defined function j of the module: its marks walked against the program's f0 + j
                        (loop [j 0 i 0]
                          (when (and (< j ndef) (< i n))
                            (let [fm (+ nimp j) p0 (wasm/code-start M fm) e0 (wasm/body-end M fm)
                                  i1 (loop [i1 i] (if (and (< i1 n) (< (vs.core/aget off i1) e0)) (recur (inc i1)) i1))
                                  lf (+ f0 j)]
                              (when (> i1 i)
                                (if (and (>= lf nimp-l) (< lf nf))
                                  (walk-marks ms p0 e0 lm (wasm/code-start L lf) (wasm/body-end L lf) off i (- i1 i) outp)
                                  (loop [x i] (when (< x i1) (vs.core/aset outp x -1) (recur (inc x))))))
                              (recur (inc j) i1))))
                        ;; the function's code start: no source until its first mark; its end: none after it
                        (let [cs (wasm/code-start L f0) ce (wasm/body-end L (+ f0 (dec ndef)))]
                          (vs.core/aset gen k cs) (vs.core/aset src k -1) (vs.core/aset nmi k -1)
                          (let [[k srcs macros]
                                (loop [i 0 k (inc k) srcs srcs macros macros]
                                  (if (>= i n)
                                    [k srcs macros]
                                    (let [g (vs.core/aget outp i) fl (vs.core/aget (:file mk) i)]
                                      (if (< g 0)
                                        (recur (inc i) k srcs macros)
                                        (let [;; a later mark at the same offset replaces the earlier one
                                              k (if (and (> k 0) (= (vs.core/aget gen (dec k)) g)) (dec k) k)]
                                          (vs.core/aset gen k g)
                                          (if (= fl 0)
                                            (do (vs.core/aset src k -1) (vs.core/aset nmi k -1) (recur (inc i) (inc k) srcs macros))
                                            (let [ln (vs.core/aget (:line mk) i)
                                                  [si ln srcs] (if (= fl 2)
                                                                 [0 ln srcs]
                                                                 (let [pc (piece-of firsts ln)]
                                                                   (if (< pc 0)
                                                                     (let [[si srcs] (index-of-name srcs (:prelude mk))] [si ln srcs])
                                                                     (let [[si srcs] (index-of-name srcs (nth plabels pc))]
                                                                       [si (inc (- ln (vs.core/aget firsts pc))) srcs]))))
                                                  mac (vs.core/aget (:macro mk) i)
                                                  [mi macros] (if mac (index-of-name macros mac) [-1 macros])]
                                              (vs.core/aset src k si) (vs.core/aset line k (dec ln)) (vs.core/aset col k (dec (vs.core/aget (:col mk) i)))
                                              (vs.core/aset nmi k mi)
                                              (recur (inc i) (inc k) srcs macros))))))))]
                            (let [k (if (and (> k 0) (= (vs.core/aget gen (dec k)) ce)) (dec k) k)]
                              (vs.core/aset gen k ce) (vs.core/aset src k -1) (vs.core/aset nmi k -1)
                              (recur (inc r) (inc k) srcs macros (add-funcs fc f0 ndef lab))))))))))
        [k srcs macros fc] state
        mappings (sm/mappings-text k gen src line col nmi)
        text (when content (try (file/read-file content) (catch Exception e (refuse (str content ": " (ex-message e))))))
        out (or out lpath)
        json (b/join-bytes
               [(str "{\"version\":3" (if file (str ",\"file\":" (sm/json-quote file)) ""))
                (str ",\"sources\":" (sm/json-array (map sm/json-quote srcs)))
                (if text (str ",\"sourcesContent\":" (sm/json-array (cons (sm/json-quote text) (map (fn [_] "null") (rest srcs))))) "")
                (str ",\"names\":" (sm/json-array (map sm/json-quote macros)))
                ",\"mappings\":\"" mappings "\""
                ",\"x_vs_funcs\":"
                (funcs-json fc f-idx f-off f-lab)
                "}"])
        sec (sm/url-section json)
        result (b/join-bytes [lm sec])]
    (try (file/write-file out result) (catch Exception e (refuse (ex-message e))))
    (println (str "ATTACH-SOURCEMAP: " out " (" fc " functions, " k " mappings, " (count srcs) " sources, "
                  (.-length json) " B map, " (.-length lm) " -> " (.-length result) " B)"))))

(let [args (vec *command-line-args*)
      opt (fn [flag] (loop [i 0] (cond (>= i (dec (count args))) nil (= (nth args i) flag) (nth args (inc i)) :else (recur (inc i)))))
      flags #{"-o" "--file" "--content" "--prelude-map" "--form-base"}
      pos (loop [i 0 out []] (cond (>= i (count args)) out
                                   (contains? flags (nth args i)) (recur (+ i 2) out)
                                   (= (nth args i) "--wait") (recur (inc i) out)
                                   :else (recur (inc i) (conj out (nth args i)))))]
  (if (< (count pos) 3)
    (refuse "usage: attach-sourcemap <linked.wasm> <names> <source> [-o <out.wasm>] [--file <name>] [--content <path>] [--prelude-map <map>] [--wait] <window-dir>…")
    (attach (nth pos 0) (nth pos 1) (nth pos 2) (opt "-o") (opt "--file") (opt "--content") (opt "--prelude-map")
            (subvec pos 3) (some (fn [a] (= a "--wait")) args)
            (let [b (opt "--form-base")] (if b (parse-long b) 0)))))
