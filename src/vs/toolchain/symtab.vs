(ns vs.toolchain.symtab
  "vs.toolchain.symtab — a module's sealed symbol table, `<stem>.symtab` beside it (the reader the toolchain shares,
   the symtab tool's among them; vs/docs/abi.md). Every symbol fact a tool needs about a cut or a generation comes
   from here, never from the module's export, `name` or custom sections (I5).

   The sidecar: `VSYMSEAL` · version 1 (u32) · the module's size (u32) · the module's sha256 (32 bytes) · the image's
   size n (u32) · the image (n bytes). The image (all little-endian): `VSYM` · version 1 · flags · its size · nrows ·
   rows off · nalias · alias off · pool off · pool size · nfunc · nimp · ntype · own segment (u32 each, at 4…52) · digest
   (@56) · slots 0-14 (i32, @64) · nstub (@124) · trampolines[9] (i32, @128) · stubs off (@164) · slots 15-18 (@168);
   rows of 24 bytes: key off (u32, into the pool) · key len (u16) · kind (u8) · n (u8) · funcidx (i32) · typeidx (u16) ·
   params (u8) · sig (u8) · flags (u32) · extra (u32). A table here is the sidecar's bytes and the offsets the
   accessors read through; a row is its index.

   A sidecar and a names file are read as binaries (`slurp-bytes`, the core's value), each through ONE string view
   (`view`): the core has no binary sub-range row yet, and a row's key is a cut of the pool, so the accessors read the
   view in place (`.charCodeAt` one byte, `.slice` a key), as vs.base.wire's decode does.")

(defn- view "a binary's one string view (rt-bin-str, one copy); a byte string as it is" [b]
  (if (binary? b) (vs.core/rt-bin-str b) b))

(defn- u8 [s o] (.charCodeAt s o))
(defn- u16 [s o] (+ (u8 s o) (* 256 (u8 s (+ o 1)))))
(defn- u32 [s o] (+ (u16 s o) (* 65536 (u16 s (+ o 2)))))
(defn- i32 [s o] (let [v (u32 s o)] (if (>= v 2147483648) (- v 4294967296) v)))

(def kind-names
  "the row kinds by code (I7's closed list)"
  ["0" "member" "closure" "override" "ground" "leg" "arm" "var" "arity"])

(def slot-names
  "the slots, in the table's order"
  ["boot-init" "link.main" "link.init" "trip" "leaf.buf" "leaf.intern" "rest.new" "rest.conj" "fnth" "leafeq"
   "clo-cap-at" "invoke.d0" "invoke.d1" "invoke.d2" "invoke.d3" "clo-new" "clo-cid" "var.value" "core.main"])

(def ^:private hex-digits "0123456789abcdef")

(defn- hex-range [s a b]
  (let [out (vs.core/make-array (* 2 (- b a)))]
    (loop [i a]
      (when (< i b)
        (let [c (.charCodeAt s i) o (* 2 (- i a))]
          (vs.core/aset out o (.slice hex-digits (quot c 16) (+ (quot c 16) 1)))
          (vs.core/aset out (+ o 1) (.slice hex-digits (rem c 16) (+ (rem c 16) 1))))
        (recur (+ i 1))))
    (apply str out)))

(defn- refuse [msg] (throw (ex-info msg {})))

(defn read-table
  "the sealed sidecar at path -> the table: {:bytes :sha (the module sha256 it was sealed for, hex) :msize :nrows
   :rows (the rows' offset) :pool (the pool's offset) :nfunc :nimp :slots :tramps}. Refused (ex-info) when it is not a
   sealed sidecar of version 1, or its image is not a VSYM image of version 1 and its own size"
  [path]
  (let [b (view (try (slurp-bytes path) (catch Exception e (refuse (str path ": cannot be read")))))]
    (when (or (< (.-length b) 52) (not= (.slice b 0 8) "VSYMSEAL")) (refuse (str path ": not a sealed sidecar (no VSYMSEAL magic)")))
    (when (not= 1 (u32 b 8)) (refuse (str path ": sidecar version " (u32 b 8) " is not 1")))
    (when (not= (.-length b) (+ 52 (u32 b 48))) (refuse (str path ": the sidecar is " (.-length b) " B, its header says 52 + " (u32 b 48))))
    (let [o 52 n (u32 b 48)]
      (when (or (< n 192) (not= (.slice b o (+ o 4)) "VSYM")) (refuse "not a vs-symtab image (no VSYM magic)"))
      (when (not= 1 (u32 b (+ o 4))) (refuse (str "vs-symtab version " (u32 b (+ o 4)) " is not 1")))
      (when (not= n (u32 b (+ o 12))) (refuse (str "the image is " n " B, its header says " (u32 b (+ o 12)))))
      (let [slots (vs.core/int-array 19) tramps (vs.core/int-array 9)]
        (loop [i 0] (when (< i 19) (vs.core/aset slots i (i32 b (+ o (if (< i 15) 64 108) (* 4 i)))) (recur (+ i 1))))
        (loop [i 0] (when (< i 9) (vs.core/aset tramps i (i32 b (+ o 128 (* 4 i)))) (recur (+ i 1))))
        {:bytes b :sha (hex-range b 16 48) :msize (u32 b 12) :nrows (u32 b (+ o 16)) :rows (+ o (u32 b (+ o 20)))
         :pool (+ o (u32 b (+ o 32))) :nfunc (u32 b (+ o 40)) :nimp (u32 b (+ o 44)) :slots slots :tramps tramps}))))

(defn sidecar-path "the sealed sidecar beside module path: `<stem>.symtab`" [path]
  (str (if (.endsWith path ".wasm") (.slice path 0 (- (.-length path) 5)) path) ".symtab"))

(defn table-of
  "the table of the module at path whose sha256 is sha (hex), from its sidecar — refused when the sidecar records
   another module's sha256 (a tool trusts a sidecar only for the module it was sealed against)"
  [path sha]
  (let [sp (sidecar-path path) t (read-table sp)]
    (when (not= (:sha t) sha) (refuse (str sp " was sealed for another module (sha256), not " path)))
    t))

(defn- row-at [t r] (+ (:rows t) (* 24 r)))

(defn row-kind "row r's kind (1 member · 2 closure · 3 override · 4 ground · 5 leg · 6 arm · 7 var · 8 arity)" [t r] (u8 (:bytes t) (+ (row-at t r) 6)))
(defn row-n "row r's n" [t r] (u8 (:bytes t) (+ (row-at t r) 7)))
(defn row-fi "row r's function index (-1: none)" [t r] (i32 (:bytes t) (+ (row-at t r) 8)))
(defn row-params "row r's params" [t r] (u8 (:bytes t) (+ (row-at t r) 14)))
(defn row-sig "row r's signature: 0 plain · 1 rest · 2 multi (vs/docs/abi.md)" [t r] (u8 (:bytes t) (+ (row-at t r) 15)))

(defn row-key "row r's key" [t r]
  (let [b (:bytes t) o (row-at t r) a (+ (:pool t) (u32 b o))] (.slice b a (+ a (u16 b (+ o 4))))))

(defn kind-name "a row kind's name" [k] (if (< k (count kind-names)) (nth kind-names k) (str k)))

(defn trampolines
  "the trampolines' function indices the table names (its nine fields, -1 none) -> a set"
  [t]
  (loop [i 0 out #{}] (if (< i 9) (recur (+ i 1) (if (>= (vs.core/aget (:tramps t) i) 0) (conj out (vs.core/aget (:tramps t) i)) out)) out)))

;; ── a names file (`<stem>.names`: `<funcidx>\t<name>` lines), read for messages only (I9) ─────────────────

(defn- last-lines
  "over the indices the first n lines of idx hold: each index's last line, -1 none"
  [idx n]
  (let [mx (loop [k 0 m -1] (if (< k n) (recur (+ k 1) (max m (vs.core/aget idx k))) m))
        last (vs.core/int-array (max (+ mx 1) 1))]
    (loop [f 0] (when (< f (vs.core/alength last)) (vs.core/aset last f -1) (recur (+ f 1))))
    (loop [k 0] (when (< k n) (when (>= (vs.core/aget idx k) 0) (vs.core/aset last (vs.core/aget idx k) k)) (recur (+ k 1))))
    last))

(defn read-names
  "the names file at path -> {:bytes :n :idx :at :end :last} (every line whose head is an index: its index and its
   name's range; :last over the indices, each one's last line), or nil when there is none"
  [path]
  (let [b (try (view (slurp-bytes path)) (catch Exception e nil))]
    (when b
      (let [n (.-length b)
            lines (loop [i 0 k 0] (if (< i n) (recur (+ i 1) (if (= 10 (.charCodeAt b i)) (+ k 1) k)) (+ k 1)))
            idx (vs.core/int-array lines) at (vs.core/int-array lines) end (vs.core/int-array lines)]
        (loop [i 0 k 0]
          (if (>= i n)
            {:bytes b :n k :idx idx :at at :end end :last (last-lines idx k)}
            (let [e (loop [j i] (if (and (< j n) (not= 10 (.charCodeAt b j))) (recur (+ j 1)) j))
                  t (loop [j i] (if (and (< j e) (not= 9 (.charCodeAt b j))) (recur (+ j 1)) j))
                  digits (and (> t i) (loop [j i] (cond (= j t) true (and (>= (.charCodeAt b j) 48) (<= (.charCodeAt b j) 57)) (recur (+ j 1)) :else false)))]
              (if digits
                (do (vs.core/aset idx k (loop [j i v 0] (if (< j t) (recur (+ j 1) (+ (* v 10) (- (.charCodeAt b j) 48))) v)))
                    (vs.core/aset at k (min e (+ t 1))) (vs.core/aset end k e)
                    (recur (+ e 1) (+ k 1)))
                (recur (+ e 1) k)))))))))

(defn- name-of-read
  "f's last line, by the :last index. A scan of the lines from the end (a keyword read and an aget a line, ~10,000
   lines) cost ~1.3 MB of slab a lookup: the 126 reasons of dropdel's drop list on the rename wave's gen-1, ~160 MB"
  [names f]
  (if (nil? names)
    "?"
    (let [last (:last names)]
      (if (or (< f 0) (>= f (vs.core/alength last)))
        "?"
        (let [k (vs.core/aget last f)]
          (if (< k 0) "?" (.slice (:bytes names) (vs.core/aget (:at names) k) (vs.core/aget (:end names) k))))))))

(defn lazy-names
  "the names file at path, read on its first `name-of` (a names file is for messages, most runs print none)"
  [path]
  (atom {:path path}))

(defn name-of
  "function f's name in a names file (its last line for f), or `?`; names from `read-names`, or `lazy-names`"
  [names f]
  (let [names (if (and (some? names) (not (map? names)))
                (let [v @names] (if (contains? v :path) (let [r (read-names (:path v))] (reset! names {:read r}) r) (:read v)))
                names)]
    (name-of-read names f)))

