(ns vs.tool.symtab
  "symtab — a module's sealed symbol table (vs/docs/abi.md), the tool every reader of it runs: a table's rows and
   counts, its flags, the table sealed beside its module, and a sealed sidecar verified. rows, stats, seal and verify
   print byte for byte what the verbs of those names of vs/scripts/the-link/symtab.py printed; flags is check-abi's.
   The table image is the module's own `symtab -` verb's output, which the driver captures
   (`wasmtime run <module> symtab - > <image>`): a program cannot start another.
     symtab rows <symtab>                                       one row a line, tab-separated: kind key n funcidx typeidx
                                                                params sig flags extra
     symtab stats <symtab>                                      the rows per kind, the aliases, the legs per binding,
                                                                the `sig-source=default` count (I8), the flags, the size
     symtab flags <symtab> [<module sha256>]                    `SYMTAB-FLAGS: <n> <names>` (gen-0, probe, joined by `+`;
                                                                none) — given a sha256, exit 1 unless the sidecar was
                                                                sealed for that module
     symtab seal <module> <image> <module sha256> [-o <out>]    writes <stem>.symtab (or <out>)
     symtab verify <module> <sidecar> <image> <module sha256>    the sidecar records this module, its image is
                                                                the verb's output, the table's digest is the
                                                                module's (§4.5)
   A <symtab> is a sealed sidecar, or a module (`<stem>.wasm`) for the sidecar beside it (`<stem>.symtab`).
   Exit 0 OK · 1 a disagreement (each printed) · 2 usage / unreadable input."
  (:require [vs.toolchain.seal :as st]
            [vs.toolchain.symtab :as tab]
            [vs.toolchain.bytes :as b]
            [vs.file :as file]))

(defn- die [msg] (println (str "symtab: " msg)) (System/exit 2))

(defn- basename [p] (let [i (.lastIndexOf p "/")] (if (< i 0) p (vs.core/byte-subs p (inc i)))))   ;; a byte index, a byte cut (UN §2.6)

(defn- stem [p] (if (.endsWith p ".wasm") (subs p 0 (- (count p) 5)) p))

(defn- read-or-die [p] (try (file/read-file p) (catch Exception e (die (ex-message e)))))

;; ── reading a table: rows · stats · flags ─────────────────────────────────────────────────────────────────────────

(defn- sidecar-of "a <symtab> argument's sidecar: the path itself, or a module's `<stem>.symtab`" [p]
  (if (.endsWith p ".wasm") (str (stem p) ".symtab") p))

(defn- table-or-die [p] (try (tab/read-table (sidecar-of p)) (catch Exception e (die (ex-message e)))))

;; the image begins 52 bytes into the sidecar (its header: magic, version, flags @8, size @12, nrows, rows off, nalias
;; @24, …); a row is 24 bytes, its typeidx u16 @12, sig u8 @15, flags u32 @16 and extra u32 @20 read here, the rest
;; through vs.toolchain.symtab
(defn- image-u32 [t o] (b/u32-at (:bytes t) (+ 52 o)))
(defn- row-at [t r] (+ (:rows t) (* 24 r)))
(defn- row-ti [t r] (b/u16-at (:bytes t) (+ (row-at t r) 12)))
(defn- row-sig [t r] (.charCodeAt (:bytes t) (+ (row-at t r) 15)))
(defn- row-flags [t r] (b/u32-at (:bytes t) (+ (row-at t r) 16)))
(defn- row-extra [t r] (b/u32-at (:bytes t) (+ (row-at t r) 20)))

(def ^:private sig-names ["plain" "rest" "multi"])

(defn- sig-name [s] (if (< s (count sig-names)) (nth sig-names s) (str s)))

(defn rows [path]
  (let [t (table-or-die path) n (:nrows t)]
    (loop [r 0]
      (when (< r n)
        (println (str (tab/kind-name (tab/row-kind t r)) "\t" (tab/row-key t r) "\t" (tab/row-n t r) "\t" (tab/row-fi t r)
                      "\t" (row-ti t r) "\t" (tab/row-params t r) "\t" (sig-name (row-sig t r)) "\t" (row-flags t r)
                      "\t" (row-extra t r)))
        (recur (+ r 1))))))

(def ^:private bind-order
  "a leg row's binding (its flags' bits 16-23) by code, in the order the names sort: call-by-name · call-direct ·
   dispatcher · none · program-leg (a code past 4 has no name, and prints as its number after them)"
  [[3 "call-by-name"] [4 "call-direct"] [2 "dispatcher"] [0 "none"] [1 "program-leg"]])

(defn- zeroed [n] (let [a (int-array n)] (loop [i 0] (when (< i n) (aset a i 0) (recur (+ i 1)))) a))

(defn- bump [a i] (aset a i (+ (aget a i) 1)))

(defn stats [path]
  (let [t (table-or-die path) n (:nrows t)
        kinds (zeroed 256) binds (zeroed 256) member (zeroed 2)]   ;; member: sig-source=default · origin=pair
    (loop [r 0]
      (when (< r n)
        (let [k (tab/row-kind t r) f (row-flags t r)]
          (bump kinds k)
          (when (= k 5) (bump binds (rem (quot f 65536) 256)))
          (when (= k 1)
            (when (= 2 (rem (quot f 2) 4)) (bump member 0))
            (when (= 0 (rem (quot f 8) 2)) (bump member 1))))
        (recur (+ r 1))))
    (let [named (map (fn [e] (str (second e) " " (aget binds (first e)))) (filter (fn [e] (> (aget binds (first e)) 0)) bind-order))
          other (map (fn [c] (str c " " (aget binds c))) (filter (fn [c] (> (aget binds c) 0)) (range 5 256)))]
      (println (str "SYMTAB-STATS: rows " n " ("
                    (apply str (interpose " · " (map (fn [k] (str (tab/kind-name k) " " (aget kinds k))) (range 1 9))))
                    ") · alias " (image-u32 t 24) " · legs " (apply str (interpose " · " (concat named other)))
                    " · sig-source=default " (aget member 0) " (I8) · origin=pair " (aget member 1)
                    " · flags " (st/flag-names (image-u32 t 8)) " · " (image-u32 t 12) " B")))))

(defn flags
  "the table's flags; given sha (the module's sha256), only from a sidecar sealed for that module: another module's
   exits 1, before its image is read"
  [path sha]
  (let [sp (sidecar-of path)
        s (try (st/read-sidecar sp (read-or-die sp)) (catch Exception e (die (ex-message e))))]
    (when (and sha (not= (:sha256 s) sha))
      (println (str "SYMTAB-FLAGS: " sp " was sealed for module " (subs (:sha256 s) 0 16) "…, not " sha))
      (System/exit 1))
    (when-let [why (st/image-refusal (:img s))] (die why))
    (let [f (st/image-flags (:img s))]
      (println (str "SYMTAB-FLAGS: " f " " (st/flag-names f))))))

;; ── the seal ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn seal [module image sha out]
  (let [img (read-or-die image) mb (read-or-die module) out (or out (str (stem module) ".symtab"))]
    (when-let [why (st/image-refusal img)] (die why))
    (file/write-file out (st/seal-bytes (vs.core/byte-count mb) sha img))
    (println (str "SYMTAB-SEAL: " out " (" (vs.core/byte-count img) " B table of " (basename module) ")"))))

(defn verify [module sidecar image sha]
  (let [mb (read-or-die module)
        s (try (st/read-sidecar sidecar (read-or-die sidecar)) (catch Exception e (die (ex-message e))))
        live (read-or-die image)
        _ (when-let [why (st/image-refusal live)] (die why))
        d (st/module-digest mb)
        td (vs.core/byte-subs live 56 64)
        fails (concat
               (if (not= (:sha256 s) sha) [(str "the sidecar records module " (subs (:sha256 s) 0 16) "…, the module is " (subs sha 0 16) "…")] [])
               (if (not= (:msize s) (vs.core/byte-count mb)) [(str "the sidecar records " (:msize s) " B, the module is " (vs.core/byte-count mb) " B")] [])
               (if (not= live (:img s)) [(str "the sidecar's table (" (vs.core/byte-count (:img s)) " B) is not `symtab -` of the module (" (vs.core/byte-count live) " B)")] [])
               (if (not= td d) [(str "the table's digest " (st/digest-hex td) " is not the module's " (st/digest-hex d))] []))]
    (println (str "SYMTAB-VERIFY: " (basename module) " " (subs sha 0 16) " · " (st/image-rows live) " rows · flags "
                  (st/flag-names (st/image-flags live)) " -> " (if (empty? fails) "OK" "FAILED")))
    (doseq [f fails] (println (str "  " f)))
    (when (seq fails) (System/exit 1))))

(let [args (vec *command-line-args*) n (count args) verb (first args)]
  (cond
    (and (= verb "rows") (= n 2)) (rows (nth args 1))
    (and (= verb "stats") (= n 2)) (stats (nth args 1))
    (and (= verb "flags") (= n 2)) (flags (nth args 1) nil)
    (and (= verb "flags") (= n 3)) (flags (nth args 1) (nth args 2))
    (and (= verb "seal") (= n 4)) (seal (nth args 1) (nth args 2) (nth args 3) nil)
    (and (= verb "seal") (= n 6) (= (nth args 4) "-o")) (seal (nth args 1) (nth args 2) (nth args 3) (nth args 5))
    (and (= verb "verify") (= n 5)) (verify (nth args 1) (nth args 2) (nth args 3) (nth args 4))
    :else (die (str "usage: symtab rows|stats <symtab> | flags <symtab> [<module sha256>] | seal <module> <image> "
                    "<module sha256> [-o <out>] | verify <module> <sidecar> <image> <module sha256>"))))
