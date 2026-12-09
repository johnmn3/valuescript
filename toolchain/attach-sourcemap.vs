(ns vs.tool.attach-sourcemap
  "attach-sourcemap <linked.wasm> <names> <source> [-o <out.wasm>] [--file <name>] [--content <path>]
                   [--prelude-map <map>] [--records <root>] [--vsroot <dir>] [--embed]
                   [--stream-runs <n> --stream-map <map>] [--unmapped <dir> [--hydrate-window <n>]]
                   [--hydrated <dir>] [--timing] [--wait] <window-dir>… — a linked program with its source map
   embedded (vs/docs/sourcemap.md): the module's bytes, identical, then one custom section `sourceMappingURL` whose URL
   is the map's JSON as a base64 data URL (vs.toolchain.sourcemap). `vs compile` runs it beside THE LINK, with --wait
   (vs/scripts/vs-wasm-leg attach_begin / attach_end).

   The positions come from the compile: every module a `compile pair` window wrote (<window-dir>/m<k>.wasm, record k of
   <window-dir>/p.rec) carries its position marks in its `vs.pos` section, each at a byte offset of that module. THE
   LINK copied each module's functions into the program (named, in <names>, by the def a fn def's record names, else
   `form<k>`), re-encoding call, type and global immediates and turning a direct call's `i32.const <name> · call` into
   one `call` (boot.vs $lk_rewrite, $lk_dsite, $lk_dpatch) — so a mark's offset in the program is found by walking the
   module's body and the program's in step, instruction by instruction, never by arithmetic. THE HOIST (boot.vs
   $lk_prog, U5.1 S3) opens a program body that touches memory 0 with `i32.const 480 · i32.load · if · … · call <twin> ·
   return · end` and writes its keyed TWIN after it under the same name: the walk starts past that prologue, and the
   twin (it runs while the in-RAM keystream is on) is walked with the same marks, its loads and stores the legs it
   calls in their place (`call <leg>`, `i32.const <offset> · i32.add · call <leg>`). A record's module functions are
   found among the program's by their code (window-pass!): THE LINK drops the members no one calls.

   --records <root>: the functions no window covers — the template's (vs.core, the reader, the kernel ports), THE SERVED
   STREAM's (eve's records) — mapped from the records tree they were linked from (vs/docs/build.md: records/<ns>/<def>/):
   a run of functions named `<ns>/<def>` (or a closure's `clo-<cid>`) walks the record's canonical module (each leaf a
   `global.get`) against the program's bodies, its marks the record's `pos` (lines from the form's first line, found in
   <vsroot>/<source> by the record's span digest); a record with no `pos` (eve's, the kernel ports') maps each of its
   functions' entry to its form's first line. A function whose body the walk does not follow keeps no mark.

   --unmapped <dir>: the functions no pass covered — THE LINK's dropped members (`unreachable · end`) left out, one past
   65,536 B of body or 64 deep counted and left out — written as window modules of --hydrate-window <n> functions
   (default 400): <dir>/w<i>.wasm (the functions, their types, the memories, tables and globals; every callee outside the
   window an import named by its label) and <dir>/w<i>.fns (each function's index less the imports, a line). `vs compile`
   reads each back (`wasm2wat` and toolchain/detranspile-wasm.vs `hydrate`: <dir>/h<i>.vs, <dir>/h<i>.idx) and runs the
   tool again with --hydrated <dir>: the read-back text is one more source, `wasm-dsl/<file>.vs`, a `defn` a function;
   its head maps the function's entry, and each body form the instruction its statement starts at when the reading
   kept one statement an instruction (the index's count agrees with the body's), else the head alone. A window with no
   h<i> pair adds nothing. --timing prints `TIMING <phase> <ms> ms` per phase.

   <source> names the compiled file in `sources` (its position marks' file); a mark in the prelude in front of it reads
   through <map> (lines `<first line>\\t<label>`: the prelude's pieces, the launcher's), else as the prelude's own name.
   --form-base <n>: the windows' form records are labelled form<n + k> — the served stream's run 0 (eve's records) is
   not among the windows, and THE LINK numbered the program's forms after its <n> (toolchain/served-stream join).
   MEASURED before (at.vs, served): every form label matched the stream's own form<k> or none — a wrong function's
   offsets (an aset of nil: `unreachable`) after a 992 s backward search. --stream-runs <n> --stream-map <map>: the first
   <n> windows are a served LIBRARY STREAM's runs, minted by an earlier compile — their forms numbered from 0, their
   prelude lines read through that compile's piece map (<stream>/pre.map). --content embeds <path>'s text as the compiled
   file's `sourcesContent` (`vs compile --sourcemap`); --embed embeds every source's text: a prelude piece as the
   prelude holds it (<map>'s .vs beside it), any other by its path under <vsroot> (or its absolute path), `null` where
   none reads. --file is the map's `file` (none without it: the module's bytes never depend on the name it is written
   under). Default out: the linked module, rewritten. A module that already carries a `sourceMappingURL` section is
   refused (exit 1, nothing written). --wait: the windows' records and modules are read first — they are whole before
   THE LINK starts — then the tool waits on its stdin for `go` (the link has written <linked.wasm>; `vs compile` starts
   the tool beside the link); end of input or any other line ends it, nothing written, exit 0. One receipt line:
   `ATTACH-SOURCEMAP: <out> (<functions> functions, <mappings> mappings, <sources> sources, <json> B map, <in> -> <out> B)`." {:vs/lang true}
  (:require [vs.toolchain.wasm :as wasm]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sourcemap :as sm]
            [vs.toolchain.records :as rec]
            [vs.toolchain.sha256 :as h]
            [vs.file :as file])
  ;; a byte tool: the language's count and subs (byte-exact, constant-time on a string), not the default core's char
  ;; walks. MEASURED before (K6, 2026-12-09 ~10:20 AM ET): a six-line program's map attach ran 26+ CPU-minutes in
  ;; `records`, every field read a cohost.core/subs that counts the p.rec text's characters again
  (:refer-clojure :exclude [count subs]))

(defn- refuse [msg] (println (str "attach-sourcemap: " msg)) (System/exit 1))

;; ── the record stream: p.rec (boot.vs $pair_dump) ────────────────────────────────────────────────────────────────

(defn- records
  "the records of window dir d's p.rec, in order: [form kind name] (name the fn def's, \"\" none)"
  [d]
  (let [s (try (file/read-file (str d "/p.rec")) (catch Exception e (refuse (str d "/p.rec: " (ex-message e)))))
        at (int-array 1)
        u (fn [] (let [p (aget at 0)] (aset at 0 (wasm/leb-end s p)) (wasm/uleb s p)))
        ;; a field read never past the text's end: Clojure's subs throws there (StringIndexOutOfBoundsException), and
        ;; this tool runs on THE DEFAULT CORE. MEASURED before (K6, 2026-12-08 ~10 PM ET): vs-build.vs's map attach
        ;; tripped "begin 102720, end 102740, length 102723" at p.rec's tail, which VS's own subs had clamped
        bytes (fn [n] (let [p (aget at 0) e (min (count s) (+ p n))] (aset at 0 (+ p n)) (subs s (min p e) e)))]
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

;; ── the instruction walk, fast ─────────────────────────────────────────────────────────────────────────────────
;; vs.toolchain.wasm/instr-end decides an opcode by `case`, which compares through the generic equality: ~1.8 µs a
;; dispatch against ~0.03 µs for `==` (MEASURED 2026-12-05, a million of each on the native launcher) — the records
;; pass walked every core body at that price. Here an opcode's immediate is one look-up in a table, the rare ones
;; (br_table, select t, the 0xfc / 0xfe prefixes, try_table) left to instr-end.

(def ^:private op-kind
  "each opcode's immediate: 0 none · 1 a LEB · 2 two LEBs · 3 a block type · 4 a memarg · 5 a byte · 6 four bytes ·
   7 eight bytes · 8 instr-end's (rare) · -1 not carried"
  (let [a (int-array 256)
        put (fn [k ops] (doseq [op ops] (aset a op k)))]
    (loop [i 0] (when (< i 256) (aset a i -1) (recur (inc i))))
    (put 0 [0x00 0x01 0x05 0x0b 0x0f 0x1a 0x1b 0xd1 0x0a 0x19])
    (loop [i 0x45] (when (<= i 0xc4) (aset a i 0) (recur (inc i))))
    (put 3 [0x02 0x03 0x04 0x06])
    (put 1 [0x10 0x12 0xd2 0x0c 0x0d 0x07 0x18 0x08 0x09 0x20 0x21 0x22 0x23 0x24 0x25 0x26 0x41 0x42])
    (put 2 [0x11 0x13])
    (put 5 [0x3f 0x40 0xd0])
    (put 6 [0x43])
    (put 7 [0x44])
    (loop [i 0x28] (when (<= i 0x3e) (aset a i 4) (recur (inc i))))
    (put 8 [0x0e 0x1c 0xfc 0xfe 0x1f])
    a))

(defn- instr-end*
  "vs.toolchain.wasm/instr-end's answer — the offset after the instruction at p, or -1 — by op-kind"
  [s p]
  (let [k (aget op-kind (.charCodeAt s p)) q (+ p 1)]
    (cond
      (== k 0) q
      (== k 1) (wasm/leb-end s q)
      (== k 4) (wasm/leb-end s (if (== 0 (bit-and (wasm/uleb s q) 64)) (wasm/leb-end s q) (wasm/leb-end s (wasm/leb-end s q))))
      (== k 3) (let [x (.charCodeAt s q)] (if (or (== x 0x40) (and (>= x 0x6f) (<= x 0x7f))) (+ q 1) (wasm/leb-end s q)))
      (== k 2) (wasm/leb-end s (wasm/leb-end s q))
      (== k 5) (+ q 1)
      (== k 6) (+ q 4)
      (== k 7) (+ q 8)
      (== k 8) (wasm/instr-end s p)
      :else -1)))

;; ── THE HOIST (boot.vs $lk_prog: `i32.const 480 · i32.load 2 0 · if · local.get 0 … np−1 · call <twin> · return · end`)

(defn- hoist-at?
  "does the program code at q0 open with THE HOIST's test of header word 480"
  [ls q0 e1]
  (and (< (+ q0 8) e1)
       (== (.charCodeAt ls q0) 0x41) (== (.charCodeAt ls (+ q0 1)) 0xe0) (== (.charCodeAt ls (+ q0 2)) 0x03)
       (== (.charCodeAt ls (+ q0 3)) 0x28) (== (.charCodeAt ls (+ q0 6)) 0x04) (== (.charCodeAt ls (+ q0 7)) 0x40)))

(defn- hoist-skip
  "the offset past THE HOIST's prologue (its `if` … `end`) at q0, or q0 when the code opens with none"
  [ls q0 e1]
  (if-not (hoist-at? ls q0 e1)
    q0
    (loop [p (+ q0 8) depth 1]
      (if (>= p e1)
        q0
        (let [op (.charCodeAt ls p) pe (instr-end* ls p)]
          (cond (< pe 0) q0
                (or (== op 2) (== op 3) (== op 4) (== op 6) (== op 0x1f)) (recur pe (inc depth))
                (== op 0x0b) (if (== depth 1) pe (recur pe (dec depth)))
                :else (recur pe depth)))))))

(defn- hoist-twin
  "the function THE HOIST's prologue at q0 calls — the body's keyed twin — or -1"
  [ls q0 e1]
  (if-not (hoist-at? ls q0 e1)
    -1
    (loop [p (+ q0 8)]
      (if (>= p e1)
        -1
        (let [op (.charCodeAt ls p)]
          (cond (== op 0x10) (wasm/uleb ls (inc p))
                (== op 0x0b) -1
                :else (let [pe (instr-end* ls p)] (if (< pe 0) -1 (recur pe)))))))))

(defn- twin-flags
  "an int array over the program's functions: 1 at each keyed twin (a function some body's HOIST prologue calls)"
  [L lm nimp nf]
  (let [t (int-array (max 1 nf))]
    (loop [f nimp]
      (when (< f nf)
        (let [x (hoist-twin lm (wasm/code-start L f) (wasm/body-end L f))]
          (when (and (>= x nimp) (< x nf)) (aset t x 1))
          (recur (inc f)))))
    t))

(defn- stub?
  "is the program body of function f the link's dropped member: `unreachable · end`"
  [L lm f]
  (let [q (wasm/code-start L f)] (and (== (.charCodeAt lm q) 0) (<= (- (wasm/body-end L f) q) 2))))

;; ── the walk in step ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- keyed? "a memory access opcode (i32.load … i64.store32): THE HOIST's keyed twin calls a leg in its place" [a]
  (and (>= a 0x28) (<= a 0x3e)))

(defn- keyed-off?
  "a keyed twin's access with an offset, at the program's q: module opcode a a memory access, the program's
   `i32.const <offset> · i32.add · call <leg>` (c its opcode, qe the end of the i32.const)"
  [ls a c qe e1]
  (and (keyed? a) (== c 65) (< (inc qe) e1) (== (.charCodeAt ls qe) 0x6a) (== (.charCodeAt ls (inc qe)) 16)))

(defn- same-body?
  "does the module's function code [p0, e0) walk in step with the program's [q0, e1) to both ends (walk-marks' rules:
   an immediate re-encoded, a leaf as a constant or a global, a dropped direct-call name, a keyed twin's access)"
  [ms p0 e0 ls q0 e1]
  (loop [p p0 q (hoist-skip ls q0 e1)]
    (cond
      (and (>= p e0) (>= q e1)) true
      (or (>= p e0) (>= q e1)) false
      :else
      (let [a (.charCodeAt ms p) c (.charCodeAt ls q) pe (instr-end* ms p) qe (instr-end* ls q)
            leaf? (or (== a 65) (== a 35))]
        (cond
          (or (< pe 0) (< qe 0)) false
          (or (== a c) (and leaf? (or (== c 35) (== c 65)))) (recur pe qe)
          (and leaf? (== c 16) (< pe e0) (== (.charCodeAt ms pe) 16)) (let [pe2 (instr-end* ms pe)] (if (< pe2 0) false (recur pe2 qe)))
          (and (keyed? a) (== c 16)) (recur pe qe)
          (keyed-off? ls a c qe e1) (recur pe (instr-end* ls (inc qe)))
          :else false)))))

(defn- walk-marks
  "module bytes ms, its function's code [p0, e0); the program's bytes ls, the same function's code [q0, e1) (past THE
   HOIST's prologue, if any); the n mark offsets offs (ascending, module offsets) of the function from index i0 -> each
   mark's program offset written to out (-1 where the walk lost step, e1 for a mark at the body's end). A window's
   module holds a leaf as `i32.const <address>`, a record's canonical module as `global.get <leaf>`: either may be the
   program's `global.get` (the leaf's global) or `i32.const`, and either, before a `call`, the direct call's name THE
   LINK dropped"
  [ms p0 e0 ls q0 e1 offs i0 n out]
  (let [hi (+ i0 n)
        take! (fn [i lim q] (loop [i i] (if (and (< i hi) (<= (aget offs i) lim)) (do (aset out i q) (recur (inc i))) i)))]
    (loop [p p0 q (hoist-skip ls q0 e1) i i0]
      (let [i (take! i p q)]
        (cond
          (>= i hi) nil
          (or (>= p e0) (>= q e1))
          (loop [i i] (when (< i hi) (aset out i (if (>= (aget offs i) e0) e1 -1)) (recur (inc i))))
          :else
          (let [a (.charCodeAt ms p) c (.charCodeAt ls q) pe (instr-end* ms p) qe (instr-end* ls q)
                leaf? (or (== a 65) (== a 35))]
            (cond
              (or (< pe 0) (< qe 0))
              (loop [i i] (when (< i hi) (aset out i -1) (recur (inc i))))
              ;; the same instruction (its immediate re-encoded or not), or a leaf as a constant or a global
              (or (== a c) (and leaf? (or (== c 35) (== c 65))))
              (recur pe qe i)
              ;; THE LINK dropped a direct call's name: `<leaf> · call` became `call`
              (and leaf? (== c 16) (< pe e0) (== (.charCodeAt ms pe) 16))
              (let [i (take! i pe q) pe2 (instr-end* ms pe)]
                (if (< pe2 0)
                  (loop [i i] (when (< i hi) (aset out i -1) (recur (inc i))))
                  (recur pe2 qe i)))
              ;; a keyed twin's access: a load or store became `call <leg>`, or `i32.const <offset> · i32.add · call`
              (and (keyed? a) (== c 16)) (recur pe qe i)
              (keyed-off? ls a c qe e1) (recur pe (instr-end* ls (inc qe)) i)
              :else
              (loop [i i] (when (< i hi) (aset out i -1) (recur (inc i)))))))))))

;; ── the segments, a block a function ─────────────────────────────────────────────────────────────────────────────
;; Each program function's segments are written as one block (its code's start with no source, its marks, its body's
;; end with no source); the map lists the blocks in function order, so the windows' functions and the records' may be
;; found in any order.

(defn- segs "an empty segment buffer: [gen src line col name] int arrays and the count" [cap]
  (let [a (make-array 6) c (max 64 cap)]
    (aset a 0 (int-array c)) (aset a 1 (int-array c)) (aset a 2 (int-array c)) (aset a 3 (int-array c))
    (aset a 4 (int-array c)) (aset a 5 (int-array 1))
    a))

(defn- seg-count [sb] (aget (aget sb 5) 0))

(defn- seg-add!
  "a segment appended (the buffer grows by doubling): gen a module offset, src -1 for none"
  [sb g s l c m]
  (let [n (seg-count sb)]
    (when (>= n (alength (aget sb 0)))
      (loop [k 0]
        (when (< k 5)
          (let [old (aget sb k) nw (int-array (* 2 (alength old)))]
            (loop [i 0] (when (< i n) (aset nw i (aget old i)) (recur (inc i))))
            (aset sb k nw))
          (recur (inc k)))))
    (aset (aget sb 0) n g) (aset (aget sb 1) n s) (aset (aget sb 2) n l) (aset (aget sb 3) n c) (aset (aget sb 4) n m)
    (aset (aget sb 5) 0 (inc n))))

;; ── the sources and the macros: an index each ────────────────────────────────────────────────────────────────────

(defn- index-of-name
  "the index of s in the table t ({:v [names] :m {name index}}), added when absent -> [index t]"
  [t s]
  (let [i (get (:m t) s)]
    (if (some? i) [i t] [(count (:v t)) {:v (conj (:v t) s) :m (assoc (:m t) s (count (:v t)))}])))

(defn- name-table [v] {:v v :m (into {} (map-indexed (fn [i x] [x i]) v))})

;; ── the records tree (vs/docs/build.md: records/<ns>/<def>/record, <role>.wasm, pos) ───────────────────────────

(defn- kernel-ns
  "the kernel port namespace a program function's name prefix names (THE LINK names a port's defn `<module>/<name>`)"
  [p]
  (case p
    "program" "vs.kernel.wasm.program-runtime"
    "slab_io" "vs.kernel.wasm.slab-io"
    (str "vs.kernel.wasm." p)))

(defn- label-dir
  "the record directory a function name names: `<ns>/<def>` (records/<esc ns>/<esc def>), a kernel port's
   `<module>/<name>` (its port namespace's), or nil"
  [rroot lab]
  (let [i (loop [k 1] (cond (>= k (count lab)) -1 (= (.charCodeAt lab k) 47) k :else (recur (inc k))))]
    (when (> i 0)
      (let [dir (fn [nm] (let [d (str rroot "/" (rec/def-rel nm))] (when (rec/exists? (str d "/record")) d)))
            pre (subs lab 0 i)]
        (or (dir lab)
            (when (contains? #{"program" "vars" "closures" "slab_io" "boot"} pre)
              (dir (str (kernel-ns pre) (subs lab i)))))))))

(defn- mod-label
  "the name THE LINK gives a record module's functions (records.vs mod-name): a closure's cid, an arity's fname, a
   definition's name; \"\" for a module it names otherwise"
  [m r]
  (cond (rec/present m "cid") (get m "cid")
        (rec/present m "fname") (rec/unesc (get m "fname"))
        (contains? #{1 2 3 4} (get m "kind")) (:name r)
        :else ""))

(defn- record-at "[dir record] of the record directory d, or nil" [d]
  (when-let [raw (rec/read-bytes (str d "/record"))] [d (rec/read-record raw)]))

(defn- cid-carrier
  "[dir record] of the record carrying closure `cid`: the last record resolved (a closure follows its carrier in the
   link's order), else any of its namespace's (indexed once a namespace, in the atom idx), else nil"
  [idx last cid]
  (let [has? (fn [[_ r]] (some (fn [m] (= (get m "cid") cid)) (:mods r)))]
    (cond
      (nil? last) nil
      (has? last) last
      :else
      (let [nsd (let [d (first last)] (subs d 0 (loop [k (dec (count d))] (if (= (.charCodeAt d k) 47) k (recur (dec k))))))
            m (or (get @idx nsd)
                  (let [m (reduce (fn [m n]
                                    (if-let [x (record-at (str nsd "/" n))]
                                      (reduce (fn [m md] (if-let [c (rec/present md "cid")] (assoc m c x) m)) m (:mods (second x)))
                                      m))
                                  {} (or (rec/list-dir nsd) []))]
                    (swap! idx assoc nsd m)
                    m))]
        (get m cid)))))

(defn- form-index
  "{span digest [first line, first column]} (1-based) of every top-level form of the file at p, or nil"
  [p]
  (when-let [t (rec/read-bytes p)]
    (loop [spans (rec/split-forms t) at 0 line 1 bol 0 out {}]
      (if (empty? spans)
        out
        (let [[s e] (first spans)
              ;; newline to newline by index-of: a byte at a time cost ~1 µs a byte (half the records pass, sampled)
              [line bol] (loop [k at line line bol bol]
                           (let [nl (rec/find-bytes t "\n" k)]
                             (if (and (>= nl 0) (< nl s)) (recur (inc nl) (inc line) (inc nl)) [line bol])))]
          (recur (rest spans) s line bol (assoc out (h/hex (subs t s e)) [line (inc (- s bol))])))))))

(defn- pos-of
  "a record's `pos` text, the section of module `role`: [[body offset file line col macro] …] in order (lines relative
   to the form's first line; `c+` / `e+` marks, outside every body, left out)"
  [t role]
  (let [n (count t)
        hd (str "== " role "\n")
        a (loop [p 0] (cond (>= p n) -1
                            (and (<= (+ p (count hd)) n) (= (subs t p (+ p (count hd))) hd)) (+ p (count hd))
                            :else (let [e (rec/find-bytes t "\n" p)] (if (< e 0) -1 (recur (inc e))))))]
    (if (< a 0)
      []
      (loop [p a out []]
        (let [e (let [e (rec/find-bytes t "\n" p)] (if (< e 0) n e))]
          (if (or (>= p n) (and (< (inc p) n) (= (.charCodeAt t p) 61) (= (.charCodeAt t (inc p)) 61)))
            out
            (let [l (subs t p e) f (rec/fields l)]
              (if (and (>= (count f) 6) (= (.charCodeAt (nth f 0) 0) 98))
                (let [t0 (nth f 0) plus (rec/index-of-byte t0 43 0)
                      num (fn [x] (loop [i 0 v 0] (if (< i (count x)) (recur (inc i) (+ (* v 10) (- (.charCodeAt x i) 48))) v)))]
                  (recur (inc e) (conj out [(num (subs t0 1 plus)) (num (subs t0 (inc plus))) (num (nth f 1)) (num (nth f 2))
                                            (num (nth f 3)) (if (> (count f) 6) (nth f 6) nil)])))
                (recur (inc e) out)))))))))

;; ── the prelude's pieces ─────────────────────────────────────────────────────────────────────────────────────────

(defn- prelude-pieces
  "the prelude map's lines `<first line>\\t<label>`, ascending, as [firsts (an int array) labels (a vector)]"
  [path]
  (let [t (try (file/read-file path) (catch Exception e (refuse (str path ": " (ex-message e)))))
        n (count t)]
    (loop [p 0 fs [] ls []]
      (if (>= p n)
        [(let [a (int-array (count fs))] (loop [k 0] (when (< k (count fs)) (aset a k (nth fs k)) (recur (inc k)))) a) ls]
        (let [e (loop [e p] (if (and (< e n) (not= (.charCodeAt t e) 10)) (recur (inc e)) e))
              tab (loop [q p] (cond (>= q e) -1 (= (.charCodeAt t q) 9) q :else (recur (inc q))))]
          (if (< tab 0)
            (recur (inc e) fs ls)
            (recur (inc e) (conj fs (loop [q p v 0] (if (< q tab) (recur (inc q) (+ (* v 10) (- (.charCodeAt t q) 48))) v)))
                   (conj ls (subs t (inc tab) e)))))))))

(defn- piece-of "the index of the last piece whose first line is <= line, or -1" [firsts line]
  (loop [k (dec (alength firsts))] (cond (< k 0) -1 (<= (aget firsts k) line) k :else (recur (dec k)))))

;; ── the names file, indexed once without per-line string allocation ────────────────────────────────────────────

(defn- name-eq?
  "true when b[a..e) equals string lab byte-for-byte"
  [b a e lab]
  (let [n (count lab)]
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
  (let [n (count b)
        nm-a (int-array nf)
        nm-e (int-array nf)
        prev (int-array nf)
        head (int-array 65536)]
    (loop [i 0] (when (< i nf) (aset nm-a i -1) (aset prev i -1) (recur (inc i))))
    (loop [i 0] (when (< i 65536) (aset head i -1) (recur (inc i))))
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
                (aset nm-a f (inc t))
                (aset nm-e f e))))
          (recur (inc e)))))
    (loop [g 0]
      (when (< g nf)
        (let [a (aget nm-a g)]
          (when (>= a 0)
            (let [h (name-hash b a (aget nm-e g))]
              (aset prev g (aget head h))
              (aset head h g))))
        (recur (inc g))))
    (fn [lab max-f]
      (let [h (name-hash lab 0 (count lab))]
        (loop [g (aget head h)]
          (cond (< g 0) -1
                (and (<= g max-f) (name-eq? b (aget nm-a g) (aget nm-e g) lab)) g
                :else (recur (aget prev g))))))))

(defn- funcs-json
  "serializes fc function entries [f-idx, f-off, f-lab] as a JSON array into one byte leaf"
  [fc f-idx f-off f-lab]
  (let [s-idx (make-array fc)
        s-off (make-array fc)
        s-lab (make-array fc)
        total (loop [i 0 tot 2]
                (if (>= i fc)
                  tot
                  (let [si (str (aget f-idx i))
                        so (str (aget f-off i))
                        sl (sm/json-quote (aget f-lab i))]
                    (aset s-idx i si)
                    (aset s-off i so)
                    (aset s-lab i sl)
                    (recur (inc i) (+ tot (if (> i 0) 1 0) 4 (count si) (count so) (count sl))))))
        out (b/leaf total)
        p (b/put8 out 0 91)
        p (loop [i 0 p p]
            (if (>= i fc)
              p
              (let [p (if (> i 0) (b/put8 out p 44) p)
                    p (b/put8 out p 91)
                    p (b/put-str out p (aget s-idx i))
                    p (b/put8 out p 44)
                    p (b/put-str out p (aget s-off i))
                    p (b/put8 out p 44)
                    p (b/put-str out p (aget s-lab i))
                    p (b/put8 out p 93)]
                (recur (inc i) p))))]
    (b/put8 out p 93)
    out))


(defn- label-array
  "the names file b's `<funcidx>\\t<name>` lines as an array over the nf functions (nil where a function has none)"
  [b nf]
  (let [a (make-array (max 1 nf)) n (count b)]
    (loop [p 0]
      (when (< p n)
        (let [e (loop [i p] (if (and (< i n) (not= (.charCodeAt b i) 10)) (recur (inc i)) i))
              t (loop [i p] (if (and (< i e) (not= (.charCodeAt b i) 9)) (recur (inc i)) i))]
          (when (and (> t p) (< t e))
            (let [f (loop [i p v 0] (cond (>= i t) v
                                          (and (>= (.charCodeAt b i) 48) (<= (.charCodeAt b i) 57)) (recur (inc i) (+ (* v 10) (- (.charCodeAt b i) 48)))
                                          :else -1))]
              (when (and (>= f 0) (< f nf)) (aset a f (subs b (inc t) e)))))
          (recur (inc e)))))
    a))

(defn- intern! "the index of s in the name table held by atom a (added when absent)" [a s]
  (let [[i t] (index-of-name @a s)] (reset! a t) i))

(defn- line-starts "an int array: the offset each line of t starts at (line 1 at index 1), then t's length" [t]
  (let [n (count t)
        k (loop [i 0 k 1] (if (< i n) (recur (inc i) (if (= (.charCodeAt t i) 10) (inc k) k)) k))
        a (int-array (+ k 2))]
    (aset a 1 0)
    (loop [i 0 l 2] (when (< i n) (if (= (.charCodeAt t i) 10) (do (aset a l (inc i)) (recur (inc i) (inc l))) (recur (inc i) l))))
    (aset a (inc k) n)
    a))

(defn- func-types
  "an int array over the program's defined functions: each one's type index (its function section)"
  [L lm nimp nf]
  (let [a (int-array (max 1 (- nf nimp))) sp (wasm/section L 3)]
    (when sp
      (loop [p (wasm/leb-end lm (first sp)) k 0]
        (when (< k (- nf nimp)) (aset a k (wasm/uleb lm p)) (recur (wasm/leb-end lm p) (inc k)))))
    a))

(defn- hydratable?
  "can function f be read back whole: its body at most 65,536 bytes and its blocks nested at most 64 deep (a dispatch
   of nested blocks — the kernel's invoke/d1 — prints in WAT with an indentation that grows with its depth: MEASURED
   2026-12-05, aegis's client, invoke/d1 alone 160,751,406 B of the 215,816,220 B of WAT its unmapped functions read
   back as)"
  [L lm f]
  (let [c (wasm/code-start L f) z (wasm/body-end L f)]
    (and (<= (- z c) 65536)
         (loop [p c d 0]
           (cond (>= p z) true
                 (> d 64) false
                 :else (let [op (.charCodeAt lm p) pe (instr-end* lm p)]
                         (cond (< pe 0) false
                               (or (== op 2) (== op 3) (== op 4) (== op 6) (== op 0x1f)) (recur pe (inc d))
                               (== op 0x0b) (recur pe (dec d))
                               :else (recur pe d))))))))

(defn- call-targets!
  "each function function f's body calls, returns-calls or takes a ref.func of, outside the window (wpos -1) and the
   imports, given the next import index in xidx (an int array over the functions, -1 none yet); the count after"
  [L lm f nimp wpos xidx n]
  (let [c (wasm/code-start L f) z (wasm/body-end L f)]
    (loop [p c n n]
      (if (>= p z)
        n
        (let [op (.charCodeAt lm p) pe (instr-end* lm p)]
          (cond (< pe 0) n
                (or (== op 0x10) (== op 0x12) (== op 0xd2))
                (let [x (wasm/uleb lm (inc p))]
                  (if (and (>= x nimp) (< (aget wpos x) 0) (< (aget xidx x) 0))
                    (do (aset xidx x n) (recur pe (inc n)))
                    (recur pe n)))
                :else (recur pe n)))))))

(defn- remap-body
  "function f's body (its locals and code) with each call, return_call and ref.func target t written as (tmap t)"
  [L lm f tmap]
  (let [a (wasm/body-start L f) c (wasm/code-start L f) z (wasm/body-end L f)]
    (loop [p c from a out []]
      (if (>= p z)
        (b/join-bytes (conj out (subs lm from z)))
        (let [op (.charCodeAt lm p) pe (instr-end* lm p)]
          (cond (< pe 0) (b/join-bytes (conj out (subs lm from z)))
                (or (== op 0x10) (== op 0x12) (== op 0xd2))
                (recur pe pe (conj out (subs lm from (inc p)) (b/uleb (tmap (wasm/uleb lm (inc p))))))
                :else (recur pe from out)))))))

(defn- window-module
  "the functions ws (program indices, in order) as a module of their own, the hydrated text's input: the program's
   types, imports, table, memory, tags and globals; ws its defined functions, in order (a call to any other function an
   import `p`.`<its name>` of that function's type, appended); no exports, start, elements or data; a `name` section
   of the names file's labels — what `wasm2wat --generate-names --fold-exprs` reads (each window a few hundred
   functions: the whole program's text was too large to read in a window, MEASURED above)"
  [L lm nimp nf ftypes labels ws]
  (let [wpos (int-array (max 1 nf)) xidx (int-array (max 1 nf))
        _ (loop [f 0] (when (< f nf) (aset wpos f -1) (aset xidx f -1) (recur (inc f))))
        _ (loop [k 0 ws ws] (when (seq ws) (aset wpos (first ws) k) (recur (inc k) (rest ws))))
        nx (loop [ws ws n 0] (if (seq ws) (recur (rest ws) (call-targets! L lm (first ws) nimp wpos xidx n)) n))
        xs (let [a (int-array (max 1 nx))] (loop [f 0] (when (< f nf) (when (>= (aget xidx f) 0) (aset a (aget xidx f) f)) (recur (inc f)))) a)
        tmap (fn [x] (cond (< x nimp) x (>= (aget wpos x) 0) (+ nimp nx (aget wpos x)) (>= (aget xidx x) 0) (+ nimp (aget xidx x)) :else x))
        lab (fn [f] (or (aget labels f) (str "f" f)))
        sec (fn [id content] (b/join-bytes [(b/bytes-of-ints [id]) (b/uleb (count content)) content]))
        imps (let [sp (wasm/section L 2)
                   n0 (if sp (wasm/uleb lm (first sp)) 0)
                   body (if sp (subs lm (wasm/leb-end lm (first sp)) (second sp)) "")]
               (sec 2 (b/join-bytes (concat [(b/uleb (+ n0 nx)) body]
                                            (map (fn [k] (let [f (aget xs k) l (lab f)]
                                                           (b/join-bytes [(b/uleb 1) "p" (b/uleb (count l)) l (b/bytes-of-ints [0])
                                                                          (b/uleb (aget ftypes (- f nimp)))])))
                                                 (range nx))))))
        fsec (sec 3 (b/join-bytes (cons (b/uleb (count ws)) (map (fn [f] (b/uleb (aget ftypes (- f nimp)))) ws))))
        code (sec 10 (b/join-bytes (cons (b/uleb (count ws)) (map (fn [f] (let [body (remap-body L lm f tmap)] (b/join-bytes [(b/uleb (count body)) body]))) ws))))
        names (concat (map (fn [f] [f (lab f)]) (range nimp)) (map (fn [k] [(+ nimp k) (lab (aget xs k))]) (range nx))
                      (map-indexed (fn [k f] [(+ nimp nx k) (lab f)]) ws))
        fnames (b/join-bytes (cons (b/uleb (count names)) (map (fn [[i l]] (b/join-bytes [(b/uleb i) (b/uleb (count l)) l])) names)))
        nsec (sec 0 (b/join-bytes [(b/uleb 4) "name" (b/bytes-of-ints [1]) (b/uleb (count fnames)) fnames]))]
    (b/join-bytes (concat [(subs lm 0 8)]
                          (keep (fn [[sid st e hs]]
                                  (cond (= sid 2) imps (= sid 3) fsec (= sid 10) code
                                        (contains? #{1 4 5 6 13} sid) (subs lm hs e)
                                        :else nil))
                                (:sections L))
                          [nsec]))))

(defn- count-lines "the newlines in t" [t]
  (loop [p 0 c 0] (let [e (rec/find-bytes t "\n" p)] (if (< e 0) c (recur (inc e) (inc c))))))

(defn- int-lines "the non-negative integer each line of t holds, a vector (nil for nil)" [t]
  (when t
    (loop [p 0 v []]
      (let [e (let [e (rec/find-bytes t "\n" p)] (if (< e 0) (count t) e))]
        (if (>= p (count t))
          v
          (recur (inc e) (if (> e p) (conj v (loop [i p x 0] (if (< i e) (recur (inc i) (+ (* x 10) (- (.charCodeAt t i) 48))) x))) v)))))))

(defn- plain-bodies
  "the functions [f, g) but THE HOIST's twins (twin, an int array) and, given the program (L, lm), the link's dropped
   members — a vector, built in this small frame: built in attach's own, each conj cost ~50 ms (MEASURED 2026-12-05,
   aegis's client: the records pass at ~20 records a second, every sampled stack in attach's vconj)"
  [twin L lm f g]
  (loop [k f v []] (if (>= k g) v (recur (inc k) (if (or (= 1 (aget twin k)) (and L (stub? L lm k))) v (conj v k))))))

;; ── the records pass, in frames of its own ───────────────────────────────────────────────────────────────────────
;; Its state is the context map cx (attach builds it): built inside attach's frame, every vector this pass makes cost
;; ~50 ms (MEASURED 2026-12-05, aegis's client: ~20 records a second, every sampled stack attach → conj → rt-vconj);
;; these defns are large enough that THE INLINER leaves them where they are.

(defn- open-block! "function f's block opened: its code's start, no source" [cx f]
  (let [sb (:sb cx)] (aset (:fb0 cx) f (seg-count sb)) (seg-add! sb (wasm/code-start (:L cx) f) -1 0 0 -1)))

(defn- close-block! "function f's block closed: its body's end, no source" [cx f]
  (let [sb (:sb cx)] (seg-add! sb (wasm/body-end (:L cx) f) -1 0 0 -1) (aset (:fb1 cx) f (seg-count sb))))

;; ── the windows' marks ──────────────────────────────────────────────────────────────────────────────────────────

(defn- window-fn!
  "program function g's block from the window module's function fm (ms, M; its marks mk, [i, i1) of them): each mark
   walked into g; a prelude line read through the pieces (firsts, plabels)"
  [cx g ms M mk fm i i1 firsts plabels]
  (let [sb (:sb cx) L (:L cx) srcs (:srcs cx) outp (int-array (max 1 (:n mk)))
        ;; THE SESSION compiles the composed prelude staged whole as vs-session-pre.vs (src/vs/main/build.vs
        ;; compile-session) — its modules' source marks are the prelude's lines, read through the pieces
        pre? (= (:source mk) "vs-session-pre.vs")]
    (walk-marks ms (wasm/code-start M fm) (wasm/body-end M fm) (:lm cx) (wasm/code-start L g) (wasm/body-end L g)
                (:off mk) i (- i1 i) outp)
    (open-block! cx g)
    (loop [x i]
      (when (< x i1)
        (let [q (aget outp x) fl (aget (:file mk) x)]
          (when (>= q 0)
            (if (= fl 0)
              (seg-add! sb q -1 0 0 -1)
              (let [ln (aget (:line mk) x)
                    [si ln] (if (and (= fl 2) (not pre?))
                              [0 ln]
                              (let [pc (piece-of firsts ln)]
                                (if (< pc 0)
                                  [(intern! srcs (if pre? (:source mk) (:prelude mk))) ln]
                                  [(intern! srcs (nth plabels pc)) (inc (- ln (aget firsts pc)))])))
                    mac (aget (:macro mk) x)]
                (seg-add! sb q si (dec ln) (dec (aget (:col mk) x)) (if mac (intern! (:macros cx) mac) -1))))))
        (recur (inc x))))
    (close-block! cx g)))

(defn- window-pass!
  "every window record that carries marks: each of its module's functions found among the program's functions THE
   LINK labelled as it labels the record (label-of) by its code — the highest unmapped one, neither a keyed twin nor a
   dropped member, whose body walks in step with the module's to both ends (same-body?) — and its marks walked into it
   and into its keyed twin. By code, not by place: THE LINK keeps a module's functions in place but drops the members
   no one calls (`unreachable · end`), and orders a session's closures apart from p.rec's (MEASURED 2026-12-05, aegis's
   client: matched by place from the program's end, 26 of the 441 marked modules; by code, 441)"
  [cx recs mods label-of find-name-le nsr [mfirsts mlabels sfirsts slabels]]
  (let [L (:L cx) lm (:lm cx) fb0 (:fb0 cx) twin (:twin cx) flab (:flab cx) nf (:nf cx) nimp-l (:nimp-l cx)
        R (count recs)]
    (loop [r 0]
      (when (< r R)
        (let [md (aget mods r) rec (nth recs r)]
          (when (and md (nth md 1) (nth md 2) (> (:ndef (nth md 1)) 0))
            (let [[ms M mk] md lab (label-of rec) n (:n mk) off (:off mk) nimp (:nimp M) ndef (:ndef M)
                  [firsts plabels] (if (< (nth rec 5) nsr) [sfirsts slabels] [mfirsts mlabels])]
              (loop [j 0 i 0]
                (when (< j ndef)
                  (let [fm (+ nimp j) p0 (wasm/code-start M fm) e0 (wasm/body-end M fm)
                        i1 (loop [i1 i] (if (and (< i1 n) (< (aget off i1) e0)) (recur (inc i1)) i1))
                        g (loop [g (find-name-le lab (dec nf))]
                            (cond (< g nimp-l) -1
                                  (and (< (aget fb0 g) 0) (not= 1 (aget twin g)) (not (stub? L lm g))
                                       (same-body? ms p0 e0 lm (wasm/code-start L g) (wasm/body-end L g))) g
                                  :else (recur (find-name-le lab (dec g)))))]
                    (when (>= g 0)
                      (window-fn! cx g ms M mk fm i i1 firsts plabels)
                      (aset flab g lab)
                      (let [tw (hoist-twin lm (wasm/code-start L g) (wasm/body-end L g))]
                        (when (and (>= tw nimp-l) (< tw nf) (< (aget fb0 tw) 0))
                          (window-fn! cx tw ms M mk fm i i1 firsts plabels)
                          (aset flab tw lab))))
                    (recur (inc j) i1)))))))
        (recur (inc r))))))

(defn- record-body!
  "one plain body k of a run: its block, from the record's canonical module body j (ms, M; its pos marks ps) or, with
   no module or no marks, from its entry (fl0 fc0, the form's first line and column; si its source); then its keyed
   twin's, the same way"
  [cx k si fl0 fc0 ms M j ps]
  (let [sb (:sb cx) L (:L cx) lm (:lm cx) rstat (:rstat cx)
        marks (filterv (fn [x] (= (nth x 0) j)) ps)]
    (open-block! cx k)
    (if (or (nil? M) (empty? marks))
      (do (seg-add! sb (wasm/code-start L k) si (dec fl0) (dec fc0) -1)
          (aset rstat 1 (inc (aget rstat 1))))
      (let [fm (+ (:nimp M) j) bs (wasm/body-start M fm)
            n (count marks) offs (int-array n) outp (int-array n)]
        (loop [x 0 prev -1] (when (< x n) (let [o (max prev (+ bs (nth (nth marks x) 1)))] (aset offs x o) (recur (inc x) o))))
        (walk-marks ms (wasm/code-start M fm) (wasm/body-end M fm) lm (wasm/code-start L k) (wasm/body-end L k) offs 0 n outp)
        (aset rstat 0 (inc (aget rstat 0)))
        (loop [x 0]
          (when (< x n)
            (let [g (aget outp x) mk (nth marks x) fl (nth mk 2)]
              (when (>= g 0)
                (if (= fl 2)
                  (seg-add! sb g si (+ fl0 (nth mk 3) -2) (dec (nth mk 4)) (if (nth mk 5) (intern! (:macros cx) (nth mk 5)) -1))
                  (seg-add! sb g -1 0 0 -1))))
            (recur (inc x))))))
    (close-block! cx k)
    ;; its keyed twin (THE HOIST), the same marks walked into it
    (let [tw (hoist-twin lm (wasm/code-start L k) (wasm/body-end L k))]
      (when (and (>= tw (:nimp-l cx)) (< tw (:nf cx)) (< (aget (:fb0 cx) tw) 0))
        (record-body! cx tw si fl0 fc0 ms M j ps)))))

(defn- record-run!
  "the run [f, g) of one name lab: its plain bodies mapped from the record hit ([dir record]) by its modules in order;
   a kernel port's (no modules a role) by its entry"
  [cx f g lab hit]
  (let [[d r] hit
        at (let [src (:source r) sp (:span r) forms (:forms cx)]
             (when (and src sp)
               (let [fi (if (contains? @forms src) (get @forms src)
                            (let [x (form-index (if (= (.charCodeAt src 0) 47) src (str (:vsroot cx) "/" src)))] (swap! forms assoc src x) x))]
                 (when fi (get fi (subs sp (inc (rec/index-of-byte sp 58 0))))))))
        flab (:flab cx)]
    (when at
      (let [[fl0 fc0] at
            si (intern! (:srcs cx) (:source r))
            ptext (rec/read-bytes (str d "/pos"))
            kernel? (contains? #{"kernel" "kernel-context"} (:link r))
            ms-of (filterv (fn [m] (= (mod-label m r) lab)) (:mods r))
            ;; the run's plain bodies, in order, THE HOIST's twins and the link's dropped members left out
            plain (plain-bodies (:twin cx) (:L cx) (:lm cx) f g)]
        (if kernel?
          (doseq [k plain] (record-body! cx k si fl0 fc0 nil nil 0 []) (aset flab k lab))
          (loop [mods ms-of at 0]
            (when (and (seq mods) (< at (count plain)))
              (let [m (first mods)
                    ms (rec/read-bytes (str d "/" (get m "file")))
                    M (when (and ms (> (count ms) 8)) (try (wasm/parse-code ms) (catch Exception e nil)))
                    nd (if M (:ndef M) 0)
                    ps (if ptext (pos-of ptext (get m "role")) [])]
                (loop [j 0]
                  (when (and (< j nd) (< (+ at j) (count plain)))
                    (let [k (nth plain (+ at j))] (record-body! cx k si fl0 fc0 ms M j ps) (aset flab k lab))
                    (recur (inc j))))
                (recur (rest mods) (+ at nd))))))
        ;; a twin or a dropped member of the run is listed under the run's name
        (loop [k f] (when (< k g) (when (nil? (aget flab k)) (aset flab k lab)) (recur (inc k))))))))

(defn- records-pass!
  "every function no window's marks cover (a window module with no marks — the served eve stream's — among them), a run
   of one name at a time, from the record it names (--records)"
  [cx rroot]
  (let [labels (:labels cx) fb0 (:fb0 cx) twin (:twin cx) nf (:nf cx) rstat (:rstat cx)
        last-rec (atom nil) cid-idx (atom {})]
    (loop [f (:nimp-l cx)]
      (when (< f nf)
        (let [lab (aget labels f)]
          (if (or (nil? lab) (>= (aget fb0 f) 0) (= 1 (aget twin f)))
            (recur (inc f))
            (let [g (loop [g (inc f)] (if (and (< g nf) (= (aget labels g) lab) (< (aget fb0 g) 0)) (recur (inc g)) g))
                  clo? (and (> (count lab) 4) (= (subs lab 0 4) "clo-"))
                  hit (try (if clo? (cid-carrier cid-idx @last-rec lab) (when-let [d (label-dir rroot lab)] (record-at d)))
                           (catch Exception e (println (str "attach-sourcemap: records: " lab ": " (ex-message e))) nil))]
              (if (nil? hit)
                (aset rstat 2 (inc (aget rstat 2)))
                (do (reset! last-rec hit)
                    ;; a record the pass cannot read leaves its run unmapped, said once a run
                    (try (record-run! cx f g lab hit)
                         (catch Exception e (println (str "attach-sourcemap: records: " lab ": " (ex-message e)))))))
              (recur g))))))))

(defn attach [lpath npath source out file content pmap windows wait? fbase opts]
  (let [_ (b/init-bytes!)
        t-start (System/currentTimeMillis)
        nsr (or (:stream-runs opts) 0)
        ;; every record of every window, with its module: [window-dir k form kind name window-index] — the windows are
        ;; whole before THE LINK starts, so with --wait this part runs beside it
        recs (vec (apply concat (map-indexed (fn [wi d] (map-indexed (fn [k r] (conj (into [d k] r) wi)) (records d))) windows)))
        R (count recs)
        label-of (fn [rec] (if (or (= (nth rec 3) 1) (= (nth rec 3) 3) (= (nth rec 3) 4))
                             (nth rec 4)
                             (str "form" (+ (if (< (nth rec 5) nsr) 0 fbase) (nth rec 2)))))
        mods (make-array R)   ;; each record's module bytes and parse, when it carries marks: [ms M marks]
        _ (loop [r 0]
            (when (< r R)
              (let [rec (nth recs r)
                    ms (try (file/read-file (str (nth rec 0) "/m" (nth rec 1) ".wasm")) (catch Exception e nil))]
                ;; only a module that carries marks is parsed (441 of aegis's client's 5,064 records)
                (when (and ms (> (count ms) 8) (>= (rec/find-bytes ms "vs.pos" 8) 0))
                  (let [M (try (wasm/parse-code ms) (catch Exception e nil))
                        mk (when M (sm/pos-marks ms M))]
                    (aset mods r [ms M mk]))))
              (recur (inc r))))
        ;; --wait: the linked module and its names exist once stdin says `go`; end of input or anything else ends it
        _ (when wait?
            (let [go (wasi/fd-read 0 64)]
              (when-not (and go (>= (count go) 2) (= (subs go 0 2) "go")) (System/exit 0))))
        lm (try (file/read-file lpath) (catch Exception e (refuse (ex-message e))))
        L (try (wasm/parse-code lm) (catch Exception e (refuse (str lpath ": " (ex-message e)))))
        _ (when (contains? (:customs L) "sourceMappingURL") (refuse (str lpath " already carries a sourceMappingURL section")))
        nb (try (file/read-file npath) (catch Exception e (refuse (str npath ": no names"))))
        nf (wasm/func-count L)
        nimp-l (:nimp L)
        find-name-le (build-names-finder nb nf)
        labels (label-array nb nf)
        twin (twin-flags L lm nimp-l nf)
        flab (make-array (max 1 nf))           ;; each listed function's name (x_vs_funcs)
        sb (segs 4096)                         ;; the segments, a block a function
        fb0 (int-array (max 1 nf)) fb1 (int-array (max 1 nf))
        _ (loop [f 0] (when (< f nf) (aset fb0 f -1) (recur (inc f))))
        srcs (atom (name-table [source]))
        macros (atom (name-table []))
        ;; a block: the function's code start (no source), the marks, its body's end (no source)
        [mfirsts mlabels] (if pmap (prelude-pieces pmap) [(int-array 0) []])
        [sfirsts slabels] (if (:stream-map opts) (prelude-pieces (:stream-map opts)) [(int-array 0) []])
        vsroot (or (:vsroot opts) (when-let [rr (:records opts)] (str rr "/..")))
        rstat (int-array 3)   ;; functions walked · functions mapped by their entry · runs with no record
        cx {:sb sb :fb0 fb0 :fb1 fb1 :L L :lm lm :labels labels :twin twin :flab flab :nf nf :nimp-l nimp-l
            :srcs srcs :macros macros :rstat rstat :vsroot vsroot :forms (atom {})}
        tick! (let [t0 (atom t-start)]
                (fn [what] (when (:timing opts)
                             (let [t (System/currentTimeMillis)] (println (str "TIMING " what " " (- t @t0) " ms")) (reset! t0 t)))))
        _ (tick! "read")
        ;; the windows' marks, every record that carries them
        _ (window-pass! cx recs mods label-of find-name-le nsr [mfirsts mlabels sfirsts slabels])
        _ (tick! "windows")
        ;; --records: every function no window's marks cover (a window module with no marks — the served eve stream's — among
        ;; them), a run of one name at a time, from the record it names
        _ (when-let [rroot (:records opts)] (records-pass! cx rroot))
        _ (tick! "records")
        ;; a function with no sourced segment: none of the passes above covered it
        sourced? (fn [f] (and (>= (aget fb0 f) 0)
                              (loop [x (aget fb0 f)] (cond (>= x (aget fb1 f)) false (>= (aget (aget sb 1) x) 0) true :else (recur (inc x))))))
        ;; --unmapped <dir>: the functions no pass covered (the link's dropped members, `unreachable`, left out; one too
        ;; large to read back, hydratable?, counted), in windows of --hydrate-window (default 400): <dir>/w<i>.wasm
        ;; (window-module) and <dir>/w<i>.fns, each function's position (its index less the imports) a line
        ustat (int-array 2)   ;; functions to hydrate · left out as too large
        _ (when-let [ud (:unmapped opts)]
            (let [ws (filterv (fn [f] (and (not (sourced? f)) (not (stub? L lm f))
                                           (or (hydratable? L lm f) (do (aset ustat 1 (inc (aget ustat 1))) false))))
                              (range nimp-l nf))
                  w (max 1 (or (:hydrate-window opts) 400))
                  ftypes (func-types L lm nimp-l nf)]
              (aset ustat 0 (count ws))
              (try (rec/mkdirs! ud)
                   (loop [i 0 ws ws]
                     (when (seq ws)
                       (let [part (vec (take w ws))]
                         (file/write-file (str ud "/w" i ".wasm") (window-module L lm nimp-l nf ftypes labels part))
                         (file/write-file (str ud "/w" i ".fns") (apply str (map (fn [f] (str (- f nimp-l) "\n")) part)))
                         (recur (inc i) (drop w ws)))))
                   (catch Exception e (refuse (str ud ": " (ex-message e)))))))
        _ (tick! "unmapped")
        ;; --hydrated <dir>: those functions read back from the module (window i's h<i>.vs, h<i>.idx:
        ;; toolchain/detranspile-wasm.vs hydrate of w<i>.wasm's WAT; w<i>.fns its functions) — one more source, its text
        ;; the module's own: a defn's head maps the function's body, each body form the instruction its WAT statement
        ;; starts at (when the reading kept one a statement and the count agrees)
        hname (str "wasm-dsl/" (or file source))   ;; wasm-dsl/client.vs: the program's own functions no source covers
        hstat (int-array 2)   ;; functions hydrated · of them mapped a body form a line
        htext (when-let [hd (:hydrated opts)]
                (let [head (str ";; " (or file source) ": the functions no source covers, read back from the module as wasm DSL\n"
                                ";; (vs.wasm.parse/wat->vs-hydrate of its WAT; vs/docs/sourcemap.md)\n(wasm/module\n")
                      si (intern! srcs hname)
                      num (fn [x] (if (= (.charCodeAt x 0) 45) -1 (loop [i 0 v 0] (if (< i (count x)) (recur (inc i) (+ (* v 10) (- (.charCodeAt x i) 48))) v))))
                      ninstr (fn [f] (loop [p (wasm/code-start L f) c 0] (let [e (wasm/body-end L f)] (if (>= p e) c (let [q (instr-end* lm p)] (if (< q 0) -1 (recur q (inc c))))))))]
                  (loop [i 0 base 3 texts [head]]
                    (let [fns (int-lines (rec/read-bytes (str hd "/w" i ".fns")))
                          ;; a window that did not read back is an empty pair
                          t (or (rec/read-bytes (str hd "/h" i ".vs")) "") ix (or (rec/read-bytes (str hd "/h" i ".idx")) "")]
                      (if (nil? fns)
                        (apply str (conj texts ")\n"))
                        (let [n (count ix)
                              nl (count-lines t)]
                          ;; the index's lines, in order: a head opens its function, its body forms follow
                          (loop [p 0 cur -1 ok false q 0 c 0]
                            (if (>= p n)
                              (when (>= cur 0) (close-block! cx cur))
                              (let [e (let [e (rec/find-bytes ix "\n" p)] (if (< e 0) n e))
                                    fs (rec/fields (subs ix p e))]
                                (if (< (count fs) 3)
                                  (recur (inc e) cur ok q c)
                                  (let [k (num (nth fs 0)) f (if (and (>= k 0) (< k (count fns))) (+ nimp-l (nth fns k)) nf)
                                        ln (+ base (num (nth fs 1))) ins (num (nth fs 2))]
                                    (cond
                                      (or (>= f nf) (sourced? f) (and (>= ins 0) (not= f cur))) (recur (inc e) cur ok q c)
                                      (< ins 0)
                                      (let [ok (and (> (count fs) 3) (= (num (nth fs 3)) (dec (ninstr f))))]
                                        (when (>= cur 0) (close-block! cx cur))
                                        (aset fb0 f (seg-count sb))
                                        (seg-add! sb (wasm/body-start L f) si ln 2 -1)
                                        (when-not ok (seg-add! sb (wasm/code-start L f) si ln 2 -1))
                                        (when (nil? (aget flab f)) (aset flab f (or (aget labels f) (str "f" f))))
                                        (aset hstat 0 (inc (aget hstat 0)))
                                        (recur (inc e) f ok (wasm/code-start L f) 0))
                                      (not ok) (recur (inc e) cur ok q c)
                                      :else
                                      (let [[q c] (loop [q q c c] (if (and (< c ins) (>= (instr-end* lm q) 0)) (recur (instr-end* lm q) (inc c)) [q c]))]
                                        (when (= ins 0) (aset hstat 1 (inc (aget hstat 1))))
                                        (seg-add! sb q si ln 4 -1)
                                        (recur (inc e) cur ok q c))))))))
                          (recur (inc i) (+ base nl) (conj texts t))))))))
        _ (tick! "hydrated")
        ;; the blocks in function order: a later segment at the same offset replaces the earlier one
        total (seg-count sb)
        gen (int-array (max 1 total)) src (int-array (max 1 total)) line (int-array (max 1 total)) col (int-array (max 1 total)) nmi (int-array (max 1 total))
        k (loop [f 0 k 0]
            (if (>= f nf)
              k
              (if (< (aget fb0 f) 0)
                (recur (inc f) k)
                (recur (inc f)
                       (loop [x (aget fb0 f) k k]
                         (if (>= x (aget fb1 f))
                           k
                           (let [g (aget (aget sb 0) x)
                                 prev (if (> k 0) (aget gen (dec k)) -1)]
                             (if (< g prev)
                               (recur (inc x) k)   ;; a segment behind the last one written (a walk never writes one)
                               (let [k (if (= g prev) (dec k) k)]
                                 (aset gen k g) (aset src k (aget (aget sb 1) x)) (aset line k (aget (aget sb 2) x))
                                 (aset col k (aget (aget sb 3) x)) (aset nmi k (aget (aget sb 4) x))
                                   (recur (inc x) (inc k)))))))))))
        fc (loop [f 0 c 0] (if (>= f nf) c (recur (inc f) (if (some? (aget flab f)) (inc c) c))))
        f-idx (int-array (max 1 fc)) f-off (int-array (max 1 fc)) f-lab (make-array (max 1 fc))
        _ (loop [f 0 c 0]
            (when (< f nf)
              (if (some? (aget flab f))
                (do (aset f-idx c f) (aset f-off c (wasm/code-start L f)) (aset f-lab c (aget flab f)) (recur (inc f) (inc c)))
                (recur (inc f) c))))
        srcs (:v @srcs)
        mappings (sm/mappings-text k gen src line col nmi)
        text (when content (try (file/read-file content) (catch Exception e (refuse (str content ": " (ex-message e))))))
        ;; --embed: every source's text — a prelude piece as the prelude holds it, any other by its path
        ptext (when (and (:embed opts) pmap (> (count pmap) 4) (= (subs pmap (- (count pmap) 4)) ".map"))
                (rec/read-bytes (str (subs pmap 0 (- (count pmap) 4)) ".vs")))
        pstarts (when ptext (line-starts ptext))
        content-of (fn [i nm]
                     (cond
                       (= i 0) text
                       (and htext (= nm hname)) htext
                       (not (:embed opts)) nil
                       :else
                       (let [pc (loop [x 0] (cond (>= x (count mlabels)) -1 (= (nth mlabels x) nm) x :else (recur (inc x))))]
                         (if (and ptext (>= pc 0))
                           (let [nl (dec (alength pstarts))
                                 a (min nl (aget mfirsts pc))
                                 e (if (< (inc pc) (alength mfirsts)) (min nl (aget mfirsts (inc pc))) nl)]
                             (subs ptext (aget pstarts a) (aget pstarts e)))
                           (when (and vsroot (> (count nm) 0) (not= (.charCodeAt nm 0) 60))
                             (rec/read-bytes (if (= (.charCodeAt nm 0) 47) nm (str vsroot "/" nm))))))))
        conts (when (or text (:embed opts) htext) (vec (map-indexed content-of srcs)))
        out (or out lpath)
        json (b/join-bytes
               [(str "{\"version\":3" (if file (str ",\"file\":" (sm/json-quote file)) ""))
                (str ",\"sources\":" (sm/json-array (map sm/json-quote srcs)))
                (if conts (str ",\"sourcesContent\":" (sm/json-array (map (fn [t] (if t (sm/json-quote t) "null")) conts))) "")
                (str ",\"names\":" (sm/json-array (map sm/json-quote (:v @macros))))
                ",\"mappings\":\"" mappings "\""
                ",\"x_vs_funcs\":"
                (funcs-json fc f-idx f-off f-lab)
                "}"])
        _ (tick! "json")
        sec (sm/url-section json)
        result (b/join-bytes [lm sec])]
    (try (file/write-file out result) (catch Exception e (refuse (ex-message e))))
    (println (str "ATTACH-SOURCEMAP: " out " (" fc " functions, " k " mappings, " (count srcs) " sources, "
                  (count json) " B map, " (count lm) " -> " (count result) " B)"
                  (if (:records opts)
                    (str " records: " (aget rstat 0) " walked, " (aget rstat 1) " by entry, " (aget rstat 2) " runs with no record")
                    "")
                  (if (:unmapped opts) (str " unmapped: " (aget ustat 0) " to read back, " (aget ustat 1) " too large") "")
                  (if htext (str " hydrated: " (aget hstat 0) " functions, " (aget hstat 1) " a form a line") "")))))

(let [args (vec *command-line-args*)
      opt (fn [flag] (loop [i 0] (cond (>= i (dec (count args))) nil (= (nth args i) flag) (nth args (inc i)) :else (recur (inc i)))))
      flags #{"-o" "--file" "--content" "--prelude-map" "--form-base" "--records" "--vsroot" "--stream-runs" "--stream-map"
             "--unmapped" "--hydrated" "--hydrate-window"}
      bools #{"--wait" "--embed" "--timing"}
      pos (loop [i 0 out []] (cond (>= i (count args)) out
                                   (contains? flags (nth args i)) (recur (+ i 2) out)
                                   (contains? bools (nth args i)) (recur (inc i) out)
                                   :else (recur (inc i) (conj out (nth args i)))))]
  (if (< (count pos) 3)
    (refuse "usage: attach-sourcemap <linked.wasm> <names> <source> [-o <out.wasm>] [--file <name>] [--content <path>] [--prelude-map <map>] [--records <root>] [--vsroot <dir>] [--embed] [--stream-runs <n> --stream-map <map>] [--unmapped <dir> [--hydrate-window <n>]] [--hydrated <dir>] [--timing] [--wait] <window-dir>…")
    (attach (nth pos 0) (nth pos 1) (nth pos 2) (opt "-o") (opt "--file") (opt "--content") (opt "--prelude-map")
            (subvec pos 3) (some (fn [a] (= a "--wait")) args)
            (let [b (opt "--form-base")] (if b (parse-long b) 0))
            {:records (opt "--records") :vsroot (opt "--vsroot") :embed (some (fn [a] (= a "--embed")) args) :timing (some (fn [a] (= a "--timing")) args)
             :hydrate-window (let [n (opt "--hydrate-window")] (when n (parse-long n)))
             :stream-runs (let [n (opt "--stream-runs")] (when n (parse-long n))) :stream-map (opt "--stream-map")
             :unmapped (opt "--unmapped") :hydrated (opt "--hydrated")})))
