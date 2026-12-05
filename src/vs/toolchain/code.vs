(ns vs.toolchain.code
  "vs.toolchain.code — a record module's code as `wasm-objdump -d` prints it, compared and scanned without printing it.

   objdump's disassembly is the code section only: for every defined function its local groups (`local[i..j] type=t`,
   i counted from the function's parameters) and then every instruction with its immediates, `call`, `call_indirect`,
   `local.*`, `global.*`, `throw` and `catch` naming their function, type, table, local, global or tag where a name is
   known (an import's `module.field`, an export's name, the `name` section's — the last of these in file order), and
   `i32.const` printing its immediate as an unsigned 32-bit value. Function headers carry no code and are not compared;
   the instruction stream runs across function boundaries. At an instruction it cannot read, objdump stops; so does the
   walk here (`vs.toolchain.wasm/instr-end`'s set).

   `same-code?` is equality of that text with each `i32.const` naming one of the record's own leaves read as the leaf's
   bytes (`vs/scripts/the-link/streamdiff.py`'s mask). Immediates compare by value; `i64.const`, the float constants,
   `select`'s types, `try_table`'s catches and the 0xfc / 0xfe sub-opcodes' immediates compare by their bytes (the
   emitter writes canonical LEB128). `reduce-i32` folds over the `i32.const` values in the same order."
  (:require [vs.toolchain.wasm :as wasm]
            [vs.toolchain.stream :as stream]))

;; ── names, as objdump resolves them ─────────────────────────────────────────────────────────────────────

(defn- space-count [m sid] (if-let [r (wasm/section m sid)] (wasm/uleb (:bytes m) (first r)) 0))

(defn- section-index
  "the index (file order) of the first section with id sid, or -1"
  [m sid]
  (loop [i 0 xs (:sections m)]
    (cond (empty? xs) -1 (= (first (first xs)) sid) i :else (recur (+ i 1) (rest xs)))))

(defn- name-map!
  "a name section namemap at p (count; index, name) into arr -> the offset after it"
  [s p arr]
  (let [n (wasm/uleb s p)]
    (loop [i 0 q (wasm/leb-end s p)]
      (if (< i n)
        (let [x (wasm/uleb s q) a (wasm/leb-end s q) l (wasm/uleb s a) b (wasm/leb-end s a)]
          (when (< x (vs.core/alength arr)) (vs.core/aset arr x (.slice s b (+ b l))))
          (recur (+ i 1) (+ b l)))
        q))))

(defn- name-section!
  "the name section's function, type, table, global and tag names into their arrays -> the local subsection's
   [start end], or nil"
  [m arrs]
  (let [s (:bytes m) r (get (:customs m) "name")]
    (when r
      (loop [p (first r) locals nil]
        (if (< p (second r))
          (let [sid (.charCodeAt s p) q (wasm/leb-end s (+ p 1)) e (+ q (wasm/uleb s (+ p 1)))
                arr (get arrs sid)]
            (when arr (name-map! s q arr))
            (recur e (if (= sid 2) [q e] locals)))
          locals)))))

(defn names
  "module m's names as objdump prints them -> {:arrays {1 funcs 4 types 5 tables 7 globals 11 tags} :locals [start
   end] | nil} (keyed by the name section's subsection ids); an entry with no name is nil"
  [m]
  (let [s (:bytes m)
        imports (:imports m)
        count-kind (fn [k] (count (filter (fn [x] (= k (:kind x))) imports)))
        funcs (vs.core/make-array (wasm/func-count m))
        tables (vs.core/make-array (+ (count-kind 1) (space-count m 4)))
        globals (vs.core/make-array (+ (count-kind 3) (:nglobals m)))
        tags (vs.core/make-array (+ (count-kind 4) (space-count m 13)))
        types (vs.core/make-array (:ntypes m))
        by-kind {0 funcs 1 tables 3 globals 4 tags}
        arrs {1 funcs 4 types 5 tables 7 globals 11 tags}
        ns-index (if (get (:customs m) "name") (nth (get (:customs m) "name") 2) -1)
        exports! (fn []
                   (loop [i 0]
                     (when (< i (:nexports m))
                       (let [x (wasm/export m i) arr (get by-kind (:kind x))]
                         (when (and arr (< (:index x) (vs.core/alength arr)))
                           (vs.core/aset arr (:index x) (wasm/export-name m i))))
                       (recur (+ i 1)))))]
    (reduce (fn [seen x]
              (let [arr (get by-kind (:kind x)) i (get seen (:kind x) 0)]
                (when arr
                  (let [[ma mb] (:module x) [na nb] (:name x)]
                    (vs.core/aset arr i (str (.slice s ma mb) "." (.slice s na nb)))))
                (assoc seen (:kind x) (+ i 1))))
            {} imports)
    (let [exports-first (< (section-index m 7) ns-index)]
      (when exports-first (exports!))
      (let [locals (name-section! m arrs)]
        (when-not exports-first (exports!))
        {:arrays arrs :locals locals}))))

(defn- name-of [nm sub i]
  (let [arr (get (:arrays nm) sub)] (if (and (>= i 0) (< i (vs.core/alength arr))) (vs.core/aget arr i) nil)))

(defn- local-name
  "local i of function f, from the name section's local subsection, or nil"
  [s nm f i]
  (when-let [[p e] (:locals nm)]
    (let [n (wasm/uleb s p)]
      (loop [k 0 q (wasm/leb-end s p)]
        (when (and (< k n) (< q e))
          (let [x (wasm/uleb s q) a (wasm/leb-end s q) cnt (wasm/uleb s a)]
            (if (= x f)
              (loop [j 0 b (wasm/leb-end s a)]
                (when (< j cnt)
                  (let [y (wasm/uleb s b) c (wasm/leb-end s b) l (wasm/uleb s c) d (wasm/leb-end s c)]
                    (if (= y i) (.slice s d (+ d l)) (recur (+ j 1) (+ d l))))))
              (recur (+ k 1) (loop [j 0 b (wasm/leb-end s a)]
                               (if (< j cnt)
                                 (let [c (wasm/leb-end s b) l (wasm/uleb s c)] (recur (+ j 1) (+ (wasm/leb-end s c) l)))
                                 b))))))))))

;; ── a module's view ─────────────────────────────────────────────────────────────────────────────────────

(defn view
  "the module at path, as read for the comparison: {:m :names :stream :record}, the stream and record whose leaves mask
   its i32.consts; nil when the file is missing, empty or not a module (objdump prints no code for it). The file is
   read as a binary (slurp-bytes); wasm/parse reads it through one view"
  [path st k]
  (let [b (try (slurp-bytes path) (catch Exception e (binary)))]
    (when (> (count b) 0)
      (let [m (try (wasm/parse b) (catch Exception e nil))]
        (when m {:m m :names (names m) :stream st :record k})))))

;; ── one instruction against another ─────────────────────────────────────────────────────────────────────

(defn- same-bytes? [x xa xe y ya ye]
  (and (= (- xe xa) (- ye ya))
       (loop [i 0] (cond (= i (- xe xa)) true
                         (= (.charCodeAt x (+ xa i)) (.charCodeAt y (+ ya i))) (recur (+ i 1))
                         :else false))))

(defn- same-u? [x p y q] (= (wasm/uleb x p) (wasm/uleb y q)))

(defn- same-named?
  "the index at p / q equal, and the names objdump prints for it (subsection sub of the views' names) equal"
  [va p vb q sub]
  (let [x (:bytes (:m va)) y (:bytes (:m vb)) i (wasm/uleb x p)]
    (and (= i (wasm/uleb y q)) (= (name-of (:names va) sub i) (name-of (:names vb) sub i)))))

(defn- same-memarg? [x p y q]
  (let [fa (wasm/uleb x p) fb (wasm/uleb y q) p2 (wasm/leb-end x p) q2 (wasm/leb-end y q)]
    (and (= fa fb)
         (if (= 0 (bit-and fa 64))
           (same-u? x p2 y q2)
           (and (same-u? x p2 y q2) (same-u? x (wasm/leb-end x p2) y (wasm/leb-end y q2)))))))

(defn- same-labels? [x p y q n]
  (loop [i 0 p p q q]
    (cond (= i n) true
          (same-u? x p y q) (recur (+ i 1) (wasm/leb-end x p) (wasm/leb-end y q))
          :else false)))

(defn- leaf-of
  "the stream leaf an i32.const value names in the view's record, or -1"
  [v x]
  (if (:stream v) (stream/leaf-at-address (:stream v) (:record v) x) -1))

(defn- same-i32? [va p vb q]
  (let [x (bit-or (wasm/sleb (:bytes (:m va)) p) 0) y (bit-or (wasm/sleb (:bytes (:m vb)) q) 0)
        ja (leaf-of va x) jb (leaf-of vb y)]
    (cond (and (< ja 0) (< jb 0)) (= x y)
          (or (< ja 0) (< jb 0)) false
          :else (stream/same-leaf? (:stream va) ja (:stream vb) jb))))

(defn- same-instr?
  "the instruction at p of va (in function fa) and at q of vb (function fb) print the same; ea / eb their ends"
  [va p ea fa vb q eb fb]
  (let [x (:bytes (:m va)) y (:bytes (:m vb)) op (.charCodeAt x p) p1 (+ p 1) q1 (+ q 1)]
    (and (= op (.charCodeAt y q))
         (cond (= op 0x41) (same-i32? va p1 vb q1)
               (= op 0x10) (same-named? va p1 vb q1 1)
               (or (= op 0x23) (= op 0x24)) (same-named? va p1 vb q1 7)
               (or (= op 0x07) (= op 0x08)) (same-named? va p1 vb q1 11)
               (= op 0x11) (and (same-named? va p1 vb q1 4)
                                (same-named? va (wasm/leb-end x p1) vb (wasm/leb-end y q1) 5))
               (or (= op 0x20) (= op 0x21) (= op 0x22))
               (let [i (wasm/uleb x p1)]
                 (and (= i (wasm/uleb y q1)) (= (local-name x (:names va) fa i) (local-name y (:names vb) fb i))))
               (or (= op 0x02) (= op 0x03) (= op 0x04) (= op 0x06)) (= (wasm/sleb x p1) (wasm/sleb y q1))
               (= op 0x0e) (and (same-u? x p1 y q1)
                                (same-labels? x (wasm/leb-end x p1) y (wasm/leb-end y q1) (+ (wasm/uleb x p1) 1)))
               (and (>= op 0x28) (<= op 0x3e)) (same-memarg? x p1 y q1)
               (or (= op 0x0c) (= op 0x0d) (= op 0x09) (= op 0x18) (= op 0x12) (= op 0xd2) (= op 0x25) (= op 0x26))
               (same-u? x p1 y q1)
               (= op 0x13) (and (same-u? x p1 y q1) (same-u? x (wasm/leb-end x p1) y (wasm/leb-end y q1)))
               (= op 0xfe) (and (same-u? x p1 y q1)
                                (if (= 3 (wasm/uleb x p1))
                                  (same-bytes? x (wasm/leb-end x p1) ea y (wasm/leb-end y q1) eb)
                                  (same-memarg? x (wasm/leb-end x p1) y (wasm/leb-end y q1))))
               (= op 0xfc) (and (same-u? x p1 y q1) (same-bytes? x (wasm/leb-end x p1) ea y (wasm/leb-end y q1) eb))
               :else (same-bytes? x p1 ea y q1 eb)))))

;; ── the walk: a cursor over the local groups and instructions of every defined function ────────────────
;; A cursor is four integers: the function f, the offset p, g (local groups still to read; -1 once p is in the
;; instructions) and li (the index of the group's first local). f past the last function is the end.

(defn- func-end [m f] (nth (wasm/body m f) 2))

(defn same-code?
  "whether views va and vb (nil: no code) print the same disassembly, leaf immediates masked"
  [va vb]
  (let [ma (if va (:m va) nil) mb (if vb (:m vb) nil)
        na (if ma (wasm/func-count ma) 0) nb (if mb (wasm/func-count mb) 0)
        xa (if ma (:bytes ma) "") xb (if mb (:bytes mb) "")]
    (loop [fa (if ma (- (:nimp ma) 1) 0) pa 0 ga -1 la 0
           fb (if mb (- (:nimp mb) 1) 0) pb 0 gb -1 lb 0]
      (cond
        ;; past a function's last instruction (or before the first function): enter the next one
        (and (< fa na) (= ga -1) (or (< fa (:nimp ma)) (>= pa (func-end ma fa))))
        (let [f (+ fa 1)]
          (if (< f na)
            (let [b (second (wasm/body ma f)) g (wasm/uleb xa b)]
              (recur f (wasm/leb-end xa b) (if (= g 0) -1 g) (wasm/nparams ma f) fb pb gb lb))
            (recur na 0 -1 0 fb pb gb lb)))
        (and (< fb nb) (= gb -1) (or (< fb (:nimp mb)) (>= pb (func-end mb fb))))
        (let [f (+ fb 1)]
          (if (< f nb)
            (let [b (second (wasm/body mb f)) g (wasm/uleb xb b)]
              (recur fa pa ga la f (wasm/leb-end xb b) (if (= g 0) -1 g) (wasm/nparams mb f)))
            (recur fa pa ga la nb 0 -1 0)))
        (and (>= fa na) (>= fb nb)) true
        (or (>= fa na) (>= fb nb)) false
        ;; a local group: its first index, its count and its type
        (and (>= ga 0) (>= gb 0))
        (let [ca (wasm/uleb xa pa) cb (wasm/uleb xb pb) ta (wasm/leb-end xa pa) tb (wasm/leb-end xb pb)]
          (if (and (= la lb) (= ca cb) (= (.charCodeAt xa ta) (.charCodeAt xb tb)))
            (recur fa (+ ta 1) (if (= ga 1) -1 (- ga 1)) (+ la ca) fb (+ tb 1) (if (= gb 1) -1 (- gb 1)) (+ lb cb))
            false))
        (or (>= ga 0) (>= gb 0)) false
        :else
        (let [ea (wasm/instr-end xa pa) eb (wasm/instr-end xb pb)]
          (cond (and (< ea 0) (< eb 0)) true                    ; objdump stops at both
                (or (< ea 0) (< eb 0)) false
                (same-instr? va pa ea fa vb pb eb fb) (recur fa ea -1 la fb eb -1 lb)
                :else false))))))

(defn reduce-i32
  "folds (g acc value) over every i32.const objdump prints for module m, in order, its immediate read as an unsigned
   32-bit value, from init"
  [m g init]
  (let [x (:bytes m) n (wasm/func-count m)]
    (loop [f (:nimp m) p -1 acc init]
      (cond (>= f n) acc
            (< p 0) (recur f (wasm/code-start m f) acc)
            (>= p (func-end m f)) (recur (+ f 1) -1 acc)
            :else (let [q (wasm/instr-end x p)]
                    (cond (< q 0) acc                         ; objdump stops here
                          (= (.charCodeAt x p) 0x41)
                          (recur f q (g acc (let [v (wasm/sleb x (+ p 1))] (if (< v 0) (+ v 4294967296) v))))
                          :else (recur f q acc)))))))
