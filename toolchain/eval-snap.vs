(ns vs.tool.eval-snap
  "eval-snap — THE -e EVALUATOR'S SNAPSHOT (John 3:20 AM ET 2026-12-01: a pre-initialised evaluator per commit, so an
   unseen `vs -e` form skips the ~180 ms of instantiation and namespace init). Wizer's method, in the language, on the
   module the leg or the front compiled from toolchain/eval-any.vs:

     eval-snap instrument <in.wasm> <in.names> <out.wasm>
       the same module, its snap point (eval-any/eval-any-snap-point: the top-level form called after every namespace's
       init and before the form is read) rewritten to DUMP: linear memory [0, memory.size) then every mutable global
       (8 bytes each, in index order) to stdout through the module's own fd_write, then proc_exit 0. Run once on
       wasmtime with the run's environment: its stdout is the dump.
     eval-snap bake <in.wasm> <in.names> <dump> <out.wasm>
       the same module whose _start first restores the dump — its nonzero 4 KiB runs and the globals block as PASSIVE
       segments (memory.init, then data.drop: a thread's instance never re-applies them; session-copy's rule) and
       every mutable global loaded back — then runs _start from the form after the snap point: nothing before it runs.

   Indices stay the module's; segments are appended (the passive ones its _start inits keep their numbers). The memory's
   minimum covers the dump and the globals block. Refuses (exit 1) a module without the snap point, a mutable global
   that is not i32 / i64, or a dump of the wrong length. Exit 2: usage. Provenance: John 3:07 AM ET (an unseen
   expression took 3.5 s on his Mac), 3:20 AM ET (SNAPSHOT); jolt-clj-body." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]))

(defn- fail [msg] (binding [*out* *err*] (println (str "eval-snap: " msg))) (System/exit 1))

(defn- by [& xs] (b/join-bytes (map (fn [x] (if (number? x) (b/byte-str x) x)) xs)))
(defn- u [n] (b/uleb n))
(defn- s* [n] (b/sleb n))
(defn- section-bytes [id payload] (b/join-bytes [(b/byte-str id) (b/uleb (count payload)) payload]))

(defn- name-index
  "the function index the .names file gives `nm` (`<index>\\t<name>` a line)"
  [names nm]
  (some (fn [l] (let [i (str/index-of l "\t")]
                  (when (and i (= (subs l (+ i 1)) nm)) (parse-long (subs l 0 i)))))
        (str/split-lines names)))

(defn- export-func [m nm]
  (some (fn [i] (when (and (= 0 (wasm/export-kind m i)) (= nm (wasm/export-name m i))) (wasm/export-index m i)))
        (range (:nexports m))))

(defn- func-import
  "the function index of import mod.nm"
  [m mod nm]
  (let [s (:bytes m)]
    (loop [xs (:imports m) f 0]
      (when (seq xs)
        (let [x (first xs)]
          (if (= 0 (:kind x))
            (let [[a b] (:module x) [c d] (:name x)]
              (if (and (= (subs s a b) mod) (= (subs s c d) nm)) f (recur (rest xs) (+ f 1))))
            (recur (rest xs) f)))))))

(defn- mutable-globals
  "[[global valtype] …] of every mutable global; refuses one that is not i32 / i64"
  [m]
  (let [s (:bytes m) nimp-g (count (filter (fn [x] (= 3 (:kind x))) (:imports m)))]
    (when (some (fn [x] (and (= 3 (:kind x)) (= 1 (:mut x)))) (:imports m)) (fail "a mutable imported global"))
    (vec (keep (fn [i]
                 (let [[st _] (wasm/global-range m i) t (.charCodeAt s st) mu (.charCodeAt s (+ st 1))]
                   (when (= mu 1)
                     (when-not (or (= t 0x7f) (= t 0x7e)) (fail (str "mutable global " (+ nimp-g i) " of type " t)))
                     [(+ nimp-g i) t])))
               (range (:nglobals m))))))

(defn- cut-points
  "_start's [header-end cut]: header-end past its first try_table; cut the first i32.const after the call of the
   top-level form whose body calls the snap point p"
  [m st p]
  (let [s (:bytes m) e (wasm/body-end m st) nimp (:nimp m)]
    (loop [q (wasm/code-start m st) hdr nil seen false]
      (when (>= q e) (fail "the snap point's form is not called from _start"))
      (let [op (.charCodeAt s q) r (wasm/instr-end s q)]
        (when (< r 0) (fail (str "_start: an instruction the walk does not carry at " q)))
        (cond
          (and seen (= op 0x41)) [hdr q]
          (and (nil? hdr) (= op 0x1f)) (recur r r seen)
          (and (= op 0x10) (not seen) hdr)
          (let [x (wasm/uleb s (+ q 1))]
            (recur r hdr (and (>= x nimp) (boolean (some (fn [f] (= f p)) (:funcs (wasm/refs m x)))))))
          :else (recur r hdr seen))))))

(defn- gblock [gs] (* 8 (count gs)))
(defn- pages [n] (quot (+ n 65535) 65536))

(def WRITE-CHUNK 67108864)

(defn- write-region
  "the instructions that write [buf, buf+len) to stdout whole: fd_write on one iovec (at B+gb) of at most WRITE-CHUNK
   bytes, the rest at B+gb+12, until it is 0, each short write resumed (MEASURED 2026-12-01 3:28 AM ET: one fd_write of
   two iovecs wrote only the first, 59,834,368 B). MEASURED before (2026-12-20 12:53 AM ET, K6 f80dd55ad42): the K6
   evaluator's snap point stands at 2,081 pages, the region was its whole memory in one iovec, and wasmtime's fd_write
   answered Err(Nomem) (WASMTIME_LOG=wasmtime_wasi=trace: fd=Fd(1) iovs=*guest 0x82437c8/1) — nothing written, the
   loop's unreachable, `vs -e`'s snapshot never built"
  [B gb fdw buf len]
  (let [ld (fn [off] (by 0x20 (u B) 0x28 2 (u off)))
        st (fn [off & xs] (b/join-bytes (concat [(by 0x20 (u B))] xs [(by 0x36 2 (u off))])))]
    [(st gb buf) (st (+ gb 12) len)
     (by 0x03 0x40
         ;; the iovec's length: min(rest, WRITE-CHUNK) — select(rest, chunk, rest <u chunk)
         (st (+ gb 4) (ld (+ gb 12)) (by 0x41 (s* WRITE-CHUNK)) (ld (+ gb 12)) (by 0x41 (s* WRITE-CHUNK) 0x49 0x1b))
         0x41 (s* 1) 0x20 (u B) 0x41 (s* gb) 0x6a 0x41 (s* 1) 0x20 (u B) 0x41 (s* (+ gb 8)) 0x6a 0x10 (u fdw) 0x1a
         (ld (+ gb 8)) 0x45 0x04 0x40 0x00 0x0b
         (st gb (ld gb) (ld (+ gb 8)) (by 0x6a))
         (st (+ gb 12) (ld (+ gb 12)) (ld (+ gb 8)) (by 0x6b))
         (ld (+ gb 12)) 0x0d 0 0x0b)]))

;; THE DUMP'S MEMORY IS ONE SIZE ON EVERY MACHINE (John 2026-12-07 ~6:30 PM ET: "stop forcing users to compile what can
;; already be pre-compiled, other than the expression or file itself, before they try on the first time"). The baked
;; module depends on the dump only through its memory length (bake: the globals' restore offsets and the memory
;; minimum), and the memory a snap point reaches differs by machine: the engine pack's evaluator was baked for 993
;; pages on its builder, this box's dump was 1009 (MEASURED 2026-12-07, main 8062c6b678), so vs.c's exact-length match
;; missed, the user's machine baked its own snap.wasm, found no prebuilt object for it and fell back to a 106 s wasmtime
;; build. So the snap point first grows memory to SNAP-PAGES: every dump is SNAP-PAGES pages + the globals, the pack's
;; snap.wasm and snap.dumplen fit every machine, and the image stays sparse (vs.c snap_write_image: the grown pages are
;; holes). A snap point already past SNAP-PAGES grows nothing and dumps its own length (that machine bakes locally, as
;; before); test/vs/eval_snap_pages_test.vs fails when the installed pack's evaluator dumped past it.
;; K6 (2026-12-20 12:53 AM ET, f80dd55ad42): the evaluator refers cohost.core's publics before the snap point
;; (eval-any.vs core-surface), and its snap point stands at 2,081 pages — past 1,536, so every machine dumped its own
;; length. 3,072 holds it with room for the machines' spread (993 vs 1,009 pages, above).
(def SNAP-PAGES 3072)

(defn- dump-body
  "the snap point's new body: memory grown to SNAP-PAGES, then memory and the globals to stdout, proc_exit 0"
  [m p gs]
  (let [np (wasm/nparams m p) L np B (+ np 1) gb (gblock gs)
        fdw (or (func-import m "wasi_snapshot_preview1" "fd_write") (fail "no fd_write import"))
        pex (or (func-import m "wasi_snapshot_preview1" "proc_exit") (fail "no proc_exit import"))
        st32 (fn [off] (by 0x36 2 (u off)))
        code (b/join-bytes
              (concat
               [(by 0x41 (s* SNAP-PAGES) 0x3f 0 0x6b 0x40 0 0x1a)   ; memory.grow (SNAP-PAGES - memory.size); drop
                (by 0x3f 0 0x21 (u L))
                (by 0x41 (s* (pages (+ gb 32))) 0x40 0 0x1a)
                (by 0x20 (u L) 0x41 (s* 16) 0x74 0x21 (u B))]
               (map-indexed (fn [k [g t]]
                              (by 0x20 (u B) 0x23 (u g) (if (= t 0x7e) (by 0x37 3 (u (* 8 k))) (st32 (* 8 k)))))
                            gs)
               (write-region B gb fdw (by 0x41 (s* 0)) (by 0x20 (u B)))
               (write-region B gb fdw (by 0x20 (u B)) (by 0x41 (s* gb)))
               [
                (by 0x41 (s* 0) 0x10 (u pex) 0x00 0x0b)]))
        body (b/join-bytes [(by 1 2 0x7f) code])]
    (b/join-bytes [(u (count body)) body])))

(defn- code-section
  "the code section with function f's entry replaced by `entry` (its size LEB included)"
  [m f entry]
  (let [s (:bytes m) [cst ce] (wasm/section m 10) nimp (:nimp m)
        [es _ ee] (wasm/body m f)]
    (section-bytes 10 (b/join-bytes [(subs s cst es) entry (subs s ee ce)]))))

(defn- rebuild
  "the module with sections id -> payload bytes (whole sections) replaced"
  [m repl]
  (let [s (:bytes m)]
    (b/join-bytes (cons (subs s 0 8)
                        (map (fn [[id st e hd]] (or (get repl id) (subs s hd e))) (:sections m))))))

(defn- nonzero-runs
  "[[offset length] …]: the 4 KiB pages of d over [0, n) that are not all zero, adjacent ones merged"
  [d n]
  (let [z (b/zeros 4096)]
    (loop [p 0 cur nil out []]
      (if (>= p n)
        (if cur (conj out cur) out)
        (let [nz (not= (subs d p (min n (+ p 4096))) (if (< (+ p 4096) n) z (subs z 0 (- n p))))]
          (cond (and nz cur) (recur (+ p 4096) [(first cur) (+ (second cur) (- (min n (+ p 4096)) p))] out)
                nz (recur (+ p 4096) [p (- (min n (+ p 4096)) p)] out)
                cur (recur (+ p 4096) nil (conj out cur))
                :else (recur (+ p 4096) nil out)))))))

(defn- bake
  "the baked module and its counts. image? (bake-image, the native -e snapshot): no segments for the dump
   and no memory.init — the loader maps the dump itself over memory 0 copy-on-write (vs-load --image)."
  ([m p d] (bake m p d false))
  ([m p d image?]
  (let [s (:bytes m) gs (mutable-globals m) gb (gblock gs)
        n (- (count d) gb)
        _ (when (or (< n 0) (not= 0 (rem n 65536))) (fail (str "the dump's length " (count d) " is not pages + " gb)))
        st (or (export-func m "_start") (fail "no _start"))
        [hdr cut] (cut-points m st p)
        [dst de] (or (wasm/section m 11) (fail "no data section"))
        nseg0 (wasm/uleb s dst)
        _ (when-not (wasm/section m 12) (fail "no data count section"))
        runs (conj (nonzero-runs d n) [n gb])
        segs (map-indexed (fn [j [off len]] [(+ nseg0 j) off len]) runs)
        ;; ACTIVE segments when the module spawns no threads: wasmtime then maps the image copy-on-write (touched pages
        ;; only) instead of memory.init copying every run (14 MB anonymous + the file pages read) at _start. A module
        ;; with wasi:thread-spawn keeps PASSIVE ones: a thread's instance would re-apply an active segment to the
        ;; shared memory.
        active? (nil? (func-import m "wasi" "thread-spawn"))
        init (if (or image? active?)
               ""
               (b/join-bytes (map (fn [[k off len]]
                                    (by 0x41 (s* off) 0x41 (s* 0) 0x41 (s* len) 0xfc (u 8) (u k) 0 0xfc (u 9) (u k)))
                                  segs)))
        restore (b/join-bytes (map-indexed (fn [k [g t]]
                                             (by 0x41 (s* 0) (if (= t 0x7e) (by 0x29 3) (by 0x28 2)) (u (+ n (* 8 k))) 0x24 (u g)))
                                           gs))
        [_ bs _] (wasm/body m st) cs (wasm/code-start m st) be (wasm/body-end m st)
        body (b/join-bytes [(subs s bs cs) init restore (subs s cs hdr) (subs s cut be)])
        entry (b/join-bytes [(u (count body)) body])
        [mst me] (wasm/section m 5)
        mp (wasm/leb-end s mst) fl (.charCodeAt s mp) mn (wasm/uleb s (+ mp 1)) mxp (wasm/leb-end s (+ mp 1))
        mx (when (= 1 (bit-and fl 1)) (wasm/uleb s mxp))
        need (+ (quot n 65536) (pages gb))
        _ (when (and mx (> need mx)) (fail "the dump does not fit the memory's maximum"))
        mem (section-bytes 5 (b/join-bytes [(u 1) (b/byte-str fl) (u (max mn need)) (if mx (u mx) "")]))
        data (section-bytes 11 (b/join-bytes (concat [(u (+ nseg0 (count runs))) (subs s (wasm/leb-end s dst) de)]
                                                     (map (fn [[off len]] (b/join-bytes (if active?
                                                                                    [(u 0) (by 0x41 (s* off) 0x0b) (u len) (subs d off (+ off len))]
                                                                                    [(u 1) (u len) (subs d off (+ off len))])))
                                                          runs))))
        dcount (section-bytes 12 (u (+ nseg0 (count runs))))]
    (if image?
      [(rebuild m {5 mem 10 (code-section m st entry)}) (count runs) n]
      [(rebuild m {5 mem 10 (code-section m st entry) 11 data 12 dcount}) (count runs) n]))))

;; the snap point: the qualified name of the top-level fn called at it, eval-any's unless given (the REPL's host and engine
;; name their own: src/repl/repl.vs, src/repl/host.vs)
(defn- snap-point [args i] (or (get args i) "eval-any/eval-any-snap-point"))

(let [args (vec *command-line-args*) mode (get args 0)]
  (b/init-bytes!)
  (cond
    (and (= mode "instrument") (or (= 4 (count args)) (= 5 (count args))))
    (let [m (wasm/parse (slurp (get args 1)))
          p (or (name-index (slurp (get args 2)) (snap-point args 4)) (fail "no snap point in the names"))
          gs (mutable-globals m)]
      (spit (get args 3) (rebuild m {10 (code-section m p (dump-body m p gs))}))
      (println (str "eval-snap instrument: snap point " p " · " (count gs) " mutable globals")))
    (and (= mode "bake") (or (= 5 (count args)) (= 6 (count args))))
    (let [m (wasm/parse (slurp (get args 1)))
          p (or (name-index (slurp (get args 2)) (snap-point args 5)) (fail "no snap point in the names"))
          [out nruns n] (bake m p (slurp (get args 3)))]
      (spit (get args 4) out)
      (println (str "eval-snap bake: " (quot n 65536) " pages · " nruns " segments · " (count out) " B")))
    (and (= mode "bake-image") (or (= 5 (count args)) (= 6 (count args))))
    (let [m (wasm/parse (slurp (get args 1)))
          p (or (name-index (slurp (get args 2)) (snap-point args 5)) (fail "no snap point in the names"))
          [out nruns n] (bake m p (slurp (get args 3)) true)]
      (spit (get args 4) out)
      (println (str "eval-snap bake-image: " (quot n 65536) " pages · " nruns " nonzero runs left to the image · " (count out) " B")))
    :else (do (println "usage: eval-snap instrument <in.wasm> <in.names> <out.wasm> [point] | bake <in.wasm> <in.names> <dump> <out.wasm> [point] | bake-image <in.wasm> <in.names> <dump> <out.wasm> [point]")
              (System/exit 2))))
