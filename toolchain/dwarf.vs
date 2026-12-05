(ns vs.tool.dwarf
  "dwarf <module.wasm> [-o <out.wasm>] [--comp-dir <dir>] — DWARF derived from a module's embedded source map
   (vs/docs/sourcemap.md): the module's bytes, identical, then three custom sections — `.debug_abbrev`, `.debug_info`
   (one compile unit, a subprogram per program function of the map's `x_vs_funcs`) and `.debug_line` (one sequence,
   a row per mapping) — DWARF 4, 32-bit, addresses as WebAssembly DWARF writes them: an offset from the start of the
   Code section's contents. What a debugger reading DWARF gets from it is what the map holds: each instruction's
   source line and column, and each function's name and range — breakpoints and the source listing, never variables
   (the map has none). Code no source maps reads line 0. The file names are the map's `sources`, under --comp-dir
   (default `.`). Default out: <module stem>.dwarf.wasm. Refused (exit 1, nothing written): a module without an
   embedded map, and one that already carries a `.debug_info` section. One receipt line:
   `DWARF: <out> (<rows> rows, <functions> subprograms, <files> files, <module bytes> -> <out bytes> B)`."
  (:require [System :as System] [vs.toolchain.wasm :as wasm]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sourcemap :as sm]
            [vs.file :as file]))

(defn- refuse [msg] (println (str "dwarf: " msg)) (System/exit 1))

(defn- stem [p] (if (.endsWith p ".wasm") (subs p 0 (- (count p) 5)) p))

;; little-endian fixed-width integers and NUL-terminated strings into a leaf
(defn- put16 [buf p v] (b/put8 buf (b/put8 buf p (bit-and v 255)) (bit-and (bit-shift-right v 8) 255)))
(defn- put32 [buf p v] (b/put-i32 buf p v))
(defn- put-cstr [buf p s] (b/put8 buf (b/put-str buf p s) 0))

(defn- custom
  "a custom section named nm holding payload (a string of bytes)"
  [nm payload]
  (let [body (+ (b/uleb-len (.-length nm)) (.-length nm) (.-length payload))
        out (b/leaf (+ 1 (b/uleb-len body) body))
        p (b/put-uleb out (b/put8 out 0 0) body)
        p (b/put-str out (b/put-uleb out p (.-length nm)) nm)]
    (b/put-str out p payload)
    out))

;; ── .debug_abbrev ────────────────────────────────────────────────────────────────────────────────────────────────
;; 1 DW_TAG_compile_unit, children: producer string · language data2 · name string · stmt_list sec_offset · comp_dir
;;   string · low_pc addr · high_pc data4 (a length)
;; 2 DW_TAG_subprogram, no children: name string · low_pc addr · high_pc data4 · decl_file data1 · decl_line data4 ·
;;   external flag_present
(def abbrev-bytes
  [1 0x11 1   0x25 0x08  0x13 0x05  0x03 0x08  0x10 0x17  0x1b 0x08  0x11 0x01  0x12 0x06  0 0
   2 0x2e 0   0x03 0x08  0x11 0x01  0x12 0x06  0x3a 0x0b  0x3b 0x06  0x3f 0x19  0 0
   0])

;; ── .debug_line: one sequence over the code, a row per mapping ───────────────────────────────────────────────────

(defn- line-program
  "the rows' opcodes (DW_LNS_set_file · set_column · advance_line · advance_pc · copy, after one DW_LNE_set_address,
   closed by advance_pc to `end` and DW_LNE_end_sequence) — rows int arrays addr / file (1-based) / line (0 none) /
   col, ascending by addr"
  [n addr file line col end]
  (let [size (loop [i 0 a (if (> n 0) (vs.core/aget addr 0) 0) f 1 l 1 c 0 k 7]
               (if (>= i n)
                 (+ k 1 (b/uleb-len (max 0 (- end a))) 3)
                 (let [k (if (not= (vs.core/aget file i) f) (+ k 1 (b/uleb-len (vs.core/aget file i))) k)
                       k (if (not= (vs.core/aget col i) c) (+ k 1 (b/uleb-len (vs.core/aget col i))) k)
                       k (if (not= (vs.core/aget line i) l) (+ k 1 (b/sleb-len (- (vs.core/aget line i) l))) k)
                       k (if (not= (vs.core/aget addr i) a) (+ k 1 (b/uleb-len (- (vs.core/aget addr i) a))) k)]
                   (recur (inc i) (vs.core/aget addr i) (vs.core/aget file i) (vs.core/aget line i) (vs.core/aget col i) (+ k 1)))))
        out (b/leaf size)
        a0 (if (> n 0) (vs.core/aget addr 0) 0)
        p (b/put8 out (b/put8 out (b/put8 out 0 0) 5) 2)   ;; DW_LNE_set_address
        p (put32 out p a0)]
    (loop [i 0 a a0 f 1 l 1 c 0 p p]
      (if (>= i n)
        (let [p (b/put-uleb out (b/put8 out p 2) (max 0 (- end a)))]   ;; DW_LNS_advance_pc
          (b/put8 out (b/put8 out (b/put8 out p 0) 1) 1)              ;; DW_LNE_end_sequence
          out)
        (let [p (if (not= (vs.core/aget file i) f) (b/put-uleb out (b/put8 out p 4) (vs.core/aget file i)) p)
              p (if (not= (vs.core/aget col i) c) (b/put-uleb out (b/put8 out p 5) (vs.core/aget col i)) p)
              p (if (not= (vs.core/aget line i) l) (b/put-sleb out (b/put8 out p 3) (- (vs.core/aget line i) l)) p)
              p (if (not= (vs.core/aget addr i) a) (b/put-uleb out (b/put8 out p 2) (- (vs.core/aget addr i) a)) p)
              p (b/put8 out p 1)]                                       ;; DW_LNS_copy
          (recur (inc i) (vs.core/aget addr i) (vs.core/aget file i) (vs.core/aget line i) (vs.core/aget col i) p))))))

(defn- debug-line
  "the .debug_line unit: the v4 header (min_inst 1 · max_ops 1 · default_is_stmt 1 · line_base -5 · line_range 14 ·
   opcode_base 13 and the standard opcodes' operand counts · no include directories · the files) and the program"
  [files prog]
  (let [fbytes (reduce (fn [k f] (+ k (.-length f) 1 3)) 0 files)
        hdr-rest (+ 1 1 1 1 1 1 12 1 fbytes 1)   ;; after header_length, through the files' terminator
        total (+ 4 2 4 hdr-rest (.-length prog))
        out (b/leaf total)
        p (put32 out 0 (- total 4))
        p (put16 out p 4)
        p (put32 out p hdr-rest)
        p (b/put8 out p 1) p (b/put8 out p 1) p (b/put8 out p 1) p (b/put8 out p 0xfb) p (b/put8 out p 14) p (b/put8 out p 13)
        p (reduce (fn [p v] (b/put8 out p v)) p [0 1 1 1 1 0 0 0 1 0 0 1])
        p (b/put8 out p 0)                                         ;; no include directories
        p (reduce (fn [p f] (b/put8 out (b/put8 out (b/put8 out (put-cstr out p f) 0) 0) 0)) p files)
        p (b/put8 out p 0)]
    (b/put-str out p prog)
    out))

;; ── .debug_info: the compile unit and its subprograms ────────────────────────────────────────────────────────────

(defn- debug-info
  "the unit: v4 header (abbrev offset 0, address size 4), the compile unit DIE over [0, code-size), a subprogram DIE
   per function [name low high decl-file decl-line], the children's terminator"
  [name comp-dir code-size subs]
  (let [producer "valuescript (vs dwarf, from the embedded source map)"
        cu (+ 1 (inc (.-length producer)) 2 (inc (.-length name)) 4 (inc (.-length comp-dir)) 4 4)
        sp (reduce (fn [k s] (+ k 1 (inc (.-length (nth s 0))) 4 4 1 4)) 0 subs)
        total (+ 4 2 4 1 cu sp 1)
        out (b/leaf total)
        p (put32 out 0 (- total 4))
        p (put16 out p 4)
        p (put32 out p 0)
        p (b/put8 out p 4)
        p (b/put8 out p 1)
        p (put-cstr out p producer)
        p (put16 out p 0x000c)                                     ;; DW_LANG_C99: a debugger reads lines for it
        p (put-cstr out p name)
        p (put32 out p 0)                                          ;; stmt_list: the line unit at 0
        p (put-cstr out p comp-dir)
        p (put32 out p 0)
        p (put32 out p code-size)
        p (reduce (fn [p s]
                    (let [p (b/put8 out p 2)
                          p (put-cstr out p (nth s 0))
                          p (put32 out p (nth s 1))
                          p (put32 out p (- (nth s 2) (nth s 1)))
                          p (b/put8 out p (nth s 3))]
                      (put32 out p (nth s 4))))
                  p subs)]
    (b/put8 out p 0)
    out))

(defn derive [path out comp-dir]
  (let [_ (b/init-bytes!)
        s (try (file/read-file path) (catch Exception e (refuse (ex-message e))))
        m (try (wasm/parse s) (catch Exception e (refuse (str path ": " (ex-message e)))))
        _ (when (contains? (:customs m) ".debug_info") (refuse (str path " already carries a .debug_info section")))
        j (sm/map-json s m)
        _ (when (nil? j) (refuse (str path " carries no embedded source map")))
        mp (sm/read-map j)
        code (wasm/section m 10)
        _ (when (nil? code) (refuse (str path " has no code section")))
        base (first code) csize (- (second code) (first code))
        n (:n mp)
        addr (vs.core/int-array n) file (vs.core/int-array n) line (vs.core/int-array n) col (vs.core/int-array n)
        ;; a row per segment; a one-field segment (no source) reads line 0 of the file before it
        k (loop [i 0 k 0 f 1]
            (if (>= i n)
              k
              (let [g (- (vs.core/aget (:gen mp) i) base) sidx (vs.core/aget (:src mp) i)]
                (if (< g 0)
                  (recur (inc i) k f)
                  (let [f (if (>= sidx 0) (inc sidx) f)]
                    (vs.core/aset addr k g) (vs.core/aset file k f)
                    (vs.core/aset line k (if (>= sidx 0) (inc (vs.core/aget (:line mp) i)) 0))
                    (vs.core/aset col k (if (>= sidx 0) (inc (vs.core/aget (:col mp) i)) 0))
                    (recur (inc i) (inc k) f))))))
        files (vec (map (fn [x] (if (nil? x) "?" x)) (:sources mp)))
        ;; each program function: [name low high decl-file decl-line] — its code's range, its first mapped line
        nf (vs.core/alength (:fidx mp))
        subs (vec (keep (fn [i]
                          (let [f (vs.core/aget (:fidx mp) i)
                                lo (- (wasm/body-start m f) base) hi (- (wasm/body-end m f) base)
                                si (sm/segment-at mp (vs.core/aget (:fstart mp) i))
                                first-mapped (loop [x (inc si)]
                                               (cond (or (< x 0) (>= x n)) -1
                                                     (>= (vs.core/aget (:gen mp) x) (+ base hi)) -1
                                                     (>= (vs.core/aget (:src mp) x) 0) x
                                                     :else (recur (inc x))))]
                            (when (and (>= f 0) (< f (wasm/func-count m)) (>= f (:nimp m)))
                              [(vs.core/aget (:fname mp) i) lo hi
                               (if (>= first-mapped 0) (inc (vs.core/aget (:src mp) first-mapped)) 1)
                               (if (>= first-mapped 0) (inc (vs.core/aget (:line mp) first-mapped)) 0)])))
                        (range nf)))
        prog (line-program k addr file line col csize)
        info (debug-info (if (> (count files) 0) (nth files 0) (stem path)) comp-dir csize subs)
        result (b/join-bytes [s (custom ".debug_abbrev" (b/bytes-of-ints abbrev-bytes))
                              (custom ".debug_info" info)
                              (custom ".debug_line" (debug-line files prog))])
        out (or out (str (stem path) ".dwarf.wasm"))]
    (try (file/write-file out result) (catch Exception e (refuse (ex-message e))))
    (println (str "DWARF: " out " (" k " rows, " (count subs) " subprograms, " (count files) " files, "
                  (.-length s) " -> " (.-length result) " B)"))))

(let [args (vec *command-line-args*)
      opt (fn [flag] (loop [i 0] (cond (>= i (dec (count args))) nil (= (nth args i) flag) (nth args (inc i)) :else (recur (inc i)))))
      pos (loop [i 0 acc []] (cond (>= i (count args)) acc
                                   (or (= (nth args i) "-o") (= (nth args i) "--comp-dir")) (recur (+ i 2) acc)
                                   :else (recur (inc i) (conj acc (nth args i)))))]
  (if (not= (count pos) 1)
    (refuse "usage: dwarf <module.wasm> [-o <out.wasm>] [--comp-dir <dir>]")
    (derive (nth pos 0) (opt "-o") (or (opt "--comp-dir") "."))))
