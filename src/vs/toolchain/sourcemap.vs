(ns vs.toolchain.sourcemap
  "The embedded source map — what the tools that make one and read one share (vs/toolchain/attach-sourcemap.vs,
   detranspile.vs, dwarf.vs, symbolize.vs):

   * a compile's position marks: the custom section `vs.pos` every module the compile emits carries (program-runtime
     $srcflush; vs/docs/sourcemap.md) — `pos-marks`;
   * the source map itself: source-map v3 JSON, embedded in a linked module as the custom section `sourceMappingURL`
     whose URL is `data:application/json;base64,<the JSON>` — the section Chrome reads a WebAssembly module's source
     map from. A module has one generated line; the generated column is a byte offset into the module. `names` holds
     the macros whose expansions code came from (a mapping's fifth field — the breadcrumb). The extension
     `x_vs_funcs` lists each of the program's functions as [funcidx, the offset of its code, its name], so a mapping
     reads as (funcidx, offset in the function) whatever bytes precede the function;
   * base64 and the base64 VLQ the mappings are written in.
   Every table a tool builds per mark or per mapping is an int array: on the compiled path a vector conj costs ~6-11 KB
   and nothing is reclaimed (vs/toolchain/README.md, \"Memory\")."
  (:require [vs.toolchain.wasm :as wasm]
            [vs.toolchain.bytes :as b]))

;; ── base64 (RFC 4648, padded) ───────────────────────────────────────────────────────────────────────────────────

(def b64-alphabet "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")

(defn b64-digit "the alphabet's character of value v (0..63), as a byte" [v] (.charCodeAt b64-alphabet v))

(defn b64-value "the value (0..63) of the base64 character c, -1 when c is none" [c]
  (cond (and (>= c 65) (<= c 90)) (- c 65)
        (and (>= c 97) (<= c 122)) (- c 71)
        (and (>= c 48) (<= c 57)) (+ c 4)
        (= c 43) 62
        (= c 47) 63
        :else -1))

(defn b64-len "the length of the base64 text of n bytes" [n] (* 4 (quot (+ n 2) 3)))

(defn put-b64
  "the base64 text of s's bytes [a, e), written into buf at p; the next position"
  [buf p s a e]
  (loop [i a p p]
    (if (>= i e)
      p
      (let [k (- e i)
            v (+ (* (.charCodeAt s i) 65536)
                 (* (if (> k 1) (.charCodeAt s (+ i 1)) 0) 256)
                 (if (> k 2) (.charCodeAt s (+ i 2)) 0))
            p (b/put8 buf p (b64-digit (bit-and (bit-shift-right v 18) 63)))
            p (b/put8 buf p (b64-digit (bit-and (bit-shift-right v 12) 63)))
            p (b/put8 buf p (if (> k 1) (b64-digit (bit-and (bit-shift-right v 6) 63)) 61))
            p (b/put8 buf p (if (> k 2) (b64-digit (bit-and v 63)) 61))]
        (recur (+ i 3) p)))))

(defn b64-decode
  "the bytes the base64 text s[a, e) spells; padding and any character outside the alphabet are skipped"
  [s a e]
  (let [k (loop [i a k 0] (if (< i e) (recur (inc i) (if (>= (b64-value (.charCodeAt s i)) 0) (inc k) k)) k))
        out (b/leaf (quot (* k 6) 8))]
    (loop [i a acc 0 bits 0 p 0]
      (if (>= i e)
        out
        (let [v (b64-value (.charCodeAt s i))]
          (if (< v 0)
            (recur (inc i) acc bits p)
            (let [acc (+ (* (bit-and acc 65535) 64) v) bits (+ bits 6)]
              (if (>= bits 8)
                (recur (inc i) acc (- bits 8) (b/put8 out p (bit-and (bit-shift-right acc (- bits 8)) 255)))
                (recur (inc i) acc bits p)))))))))

;; ── base64 VLQ (the mappings' digits: 5 bits a digit, least significant first, bit 5 = more, the sign the low bit) ──

(defn- vlq-u [v] (if (< v 0) (+ (* (- 0 v) 2) 1) (* v 2)))

(defn vlq-len "the digits of v" [v] (loop [u (vlq-u v) k 1] (if (< u 32) k (recur (quot u 32) (inc k)))))

(defn put-vlq "v's digits written into buf at p; the next position" [buf p v]
  (loop [u (vlq-u v) p p]
    (if (< u 32)
      (b/put8 buf p (b64-digit u))
      (recur (quot u 32) (b/put8 buf p (b64-digit (+ 32 (mod u 32))))))))

(defn read-vlq
  "the VLQ at p of s; the position after it is written to (vs.core/aget at 0)"
  [s p at]
  (loop [q p shift 1 u 0]
    (let [d (b64-value (.charCodeAt s q)) u (+ u (* (bit-and d 31) shift))]
      (if (>= d 32)
        (recur (inc q) (* shift 32) u)
        (do (vs.core/aset at 0 (inc q))
            (if (= (bit-and u 1) 1) (- 0 (quot u 2)) (quot u 2)))))))

;; ── JSON strings ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- json-escape? [c] (or (< c 32) (= c 34) (= c 92)))

(defn json-quote
  "s as a JSON string: `\"`, `\\` and the C0 controls escaped (\\n \\r \\t named, the rest \\u00xx), every other byte
   as it is — a source's UTF-8 passes through"
  [s]
  (let [n (.-length s)
        extra (loop [i 0 k 0]
                (if (< i n)
                  (let [c (.charCodeAt s i)]
                    (recur (inc i) (cond (not (json-escape? c)) k
                                         (or (= c 34) (= c 92) (= c 10) (= c 13) (= c 9)) (+ k 1)
                                         :else (+ k 5))))
                  k))]
    (if (= extra 0)
      (str "\"" s "\"")
      (let [out (b/leaf (+ n extra 2))]
        (loop [i 0 p (b/put8 out 0 34)]
          (if (>= i n)
            (do (b/put8 out p 34) out)
            (let [c (.charCodeAt s i)]
              (recur (inc i)
                     (cond (not (json-escape? c)) (b/put8 out p c)
                           (= c 34) (b/put8 out (b/put8 out p 92) 34)
                           (= c 92) (b/put8 out (b/put8 out p 92) 92)
                           (= c 10) (b/put8 out (b/put8 out p 92) 110)
                           (= c 13) (b/put8 out (b/put8 out p 92) 114)
                           (= c 9) (b/put8 out (b/put8 out p 92) 116)
                           :else (let [p (b/put-str out p "\\u00")
                                       p (b/put8 out p (.charCodeAt "0123456789abcdef" (quot c 16)))]
                                   (b/put8 out p (.charCodeAt "0123456789abcdef" (mod c 16)))))))))))))

;; ── a compile's position marks: the `vs.pos` section ─────────────────────────────────────────────────────────────

(defn- rd-uleb "the ULEB at (vs.core/aget at 0) of s; the position moves past it" [s at]
  (let [p (vs.core/aget at 0)] (vs.core/aset at 0 (wasm/leb-end s p)) (wasm/uleb s p)))

(defn- rd-name "the name (ULEB length, bytes) at (vs.core/aget at 0) of s; the position moves past it" [s at]
  (let [n (rd-uleb s at) p (vs.core/aget at 0)] (vs.core/aset at 0 (+ p n)) (.slice s p (+ p n))))

(defn pos-marks
  "the position marks module bytes s (parsed: m) carry in their `vs.pos` section, or nil when they carry none:
   {:prelude :source (the names of the compile's two files) :n
    :off :file :line :col :eline :ecol (int arrays; :file 0 = no source from that mark on, 1 the prelude, 2 the source)
    :macro (an array: each mark's macro name, nil none)}"
  [s m]
  (let [c (get (:customs m) "vs.pos")]
    (when c
      (let [at (vs.core/int-array 1)
            _ (vs.core/aset at 0 (first c))
            version (rd-uleb s at)]
        (when (not= version 1) (wasm/refuse (str "vs.pos version " version " (this reader reads 1)") {}))
        (let [nf (rd-uleb s at)
              prelude (rd-name s at)
              source (rd-name s at)
              _ (loop [k 2] (when (< k nf) (rd-name s at) (recur (inc k))))
              n (rd-uleb s at)
              off (vs.core/int-array n) file (vs.core/int-array n) line (vs.core/int-array n) col (vs.core/int-array n)
              eline (vs.core/int-array n) ecol (vs.core/int-array n) macro (vs.core/make-array n)]
          (loop [i 0]
            (when (< i n)
              (vs.core/aset off i (rd-uleb s at))
              (vs.core/aset file i (rd-uleb s at))
              (vs.core/aset line i (rd-uleb s at))
              (vs.core/aset col i (rd-uleb s at))
              (vs.core/aset eline i (rd-uleb s at))
              (vs.core/aset ecol i (rd-uleb s at))
              (let [nm (rd-name s at)] (vs.core/aset macro i (if (= (.-length nm) 0) nil nm)))
              (recur (inc i))))
          {:prelude prelude :source source :n n :off off :file file :line line :col col :eline eline :ecol ecol
           :macro macro})))))

;; ── the map: write ───────────────────────────────────────────────────────────────────────────────────────────────

(defn mappings-text
  "the v3 `mappings` of n segments in generated-column order (int arrays): gen, the generated column (a module
   offset); src, the source's index (-1: no source from here on — a one-field segment); line and col, 0-based; name,
   the index into `names` (-1 none). A module has one generated line, so no `;`."
  [n gen src line col name]
  (let [size (loop [i 0 g 0 s 0 l 0 c 0 nm 0 k 0]
               (if (>= i n)
                 k
                 (let [k (+ k (if (> i 0) 1 0) (vlq-len (- (vs.core/aget gen i) g)))]
                   (if (< (vs.core/aget src i) 0)
                     (recur (inc i) (vs.core/aget gen i) s l c nm k)
                     (let [k (+ k (vlq-len (- (vs.core/aget src i) s)) (vlq-len (- (vs.core/aget line i) l)) (vlq-len (- (vs.core/aget col i) c)))
                           k (if (>= (vs.core/aget name i) 0) (+ k (vlq-len (- (vs.core/aget name i) nm))) k)]
                       (recur (inc i) (vs.core/aget gen i) (vs.core/aget src i) (vs.core/aget line i) (vs.core/aget col i)
                              (if (>= (vs.core/aget name i) 0) (vs.core/aget name i) nm) k))))))
        out (b/leaf size)]
    (loop [i 0 g 0 s 0 l 0 c 0 nm 0 p 0]
      (if (>= i n)
        out
        (let [p (if (> i 0) (b/put8 out p 44) p)
              p (put-vlq out p (- (vs.core/aget gen i) g))]
          (if (< (vs.core/aget src i) 0)
            (recur (inc i) (vs.core/aget gen i) s l c nm p)
            (let [p (put-vlq out p (- (vs.core/aget src i) s))
                  p (put-vlq out p (- (vs.core/aget line i) l))
                  p (put-vlq out p (- (vs.core/aget col i) c))
                  p (if (>= (vs.core/aget name i) 0) (put-vlq out p (- (vs.core/aget name i) nm)) p)]
              (recur (inc i) (vs.core/aget gen i) (vs.core/aget src i) (vs.core/aget line i) (vs.core/aget col i)
                     (if (>= (vs.core/aget name i) 0) (vs.core/aget name i) nm) p))))))))

(defn json-array "a JSON array of already written items" [items] (str "[" (apply str (interpose "," items)) "]"))

(def url-prefix "data:application/json;base64,")

(defn url-section
  "the custom section `sourceMappingURL` (id, size, name, URL) whose URL is the data URL of the JSON text j"
  [j]
  (let [ul (+ (.-length url-prefix) (b64-len (.-length j)))
        nm "sourceMappingURL"
        body (+ (b/uleb-len (.-length nm)) (.-length nm) (b/uleb-len ul) ul)
        out (b/leaf (+ 1 (b/uleb-len body) body))
        p (b/put-uleb out (b/put8 out 0 0) body)
        p (b/put-str out (b/put-uleb out p (.-length nm)) nm)
        p (b/put-str out (b/put-uleb out p ul) url-prefix)
        p (put-b64 out p j 0 (.-length j))]
    (when (not= p (.-length out)) (wasm/refuse (str "sourceMappingURL: " p " B written, " (.-length out) " sized") {}))
    out))

;; ── the map: read ────────────────────────────────────────────────────────────────────────────────────────────────

(defn map-json
  "the source map's JSON text module bytes s (parsed: m) embed — their `sourceMappingURL` section's data URL decoded —
   or nil when they carry none, or a URL that is not a base64 JSON data URL"
  [s m]
  (let [c (get (:customs m) "sourceMappingURL")]
    (when c
      (let [at (vs.core/int-array 1) _ (vs.core/aset at 0 (first c)) url (rd-name s at) k (.-length url-prefix)]
        (when (and (>= (.-length url) k) (= (.slice url 0 k) url-prefix))
          (b64-decode url k (.-length url)))))))

(defn- str-array "the JSON array of strings (or nulls) at p of j, as an array" [j p]
  (let [ps (b/json-array-positions j p) a (vs.core/make-array (count ps))]
    (loop [i 0] (when (< i (count ps))
                  (let [q (nth ps i)] (vs.core/aset a i (if (= (.charCodeAt j q) 34) (b/json-str j q) nil)))
                  (recur (inc i))))
    a))

(defn read-map
  "the v3 JSON text j -> {:sources :contents (arrays; a content nil when not embedded) :names (an array) :n
   :gen :src :line :col :name (int arrays, gen ascending; src -1 a one-field segment, name -1 none)
   :funcs (int arrays :fidx :fstart, and :fname an array) :file}"
  [j]
  (let [mp (b/json-field-at j 0 "mappings")
        mt (if mp (b/json-str j mp) "")
        n (if (= (.-length mt) 0) 0 (inc (loop [i 0 k 0] (if (< i (.-length mt)) (recur (inc i) (if (= (.charCodeAt mt i) 44) (inc k) k)) k))))
        gen (vs.core/int-array n) src (vs.core/int-array n) line (vs.core/int-array n) col (vs.core/int-array n) name (vs.core/int-array n)
        at (vs.core/int-array 1)]
    (loop [i 0 p 0 g 0 s 0 l 0 c 0 nm 0]
      (when (< i n)
        (let [g (+ g (read-vlq mt p at)) p (vs.core/aget at 0)]
          (vs.core/aset gen i g)
          (if (or (>= p (.-length mt)) (= (.charCodeAt mt p) 44))
            (do (vs.core/aset src i -1) (vs.core/aset name i -1) (recur (inc i) (inc p) g s l c nm))
            (let [s (+ s (read-vlq mt p at)) p (vs.core/aget at 0)
                  l (+ l (read-vlq mt p at)) p (vs.core/aget at 0)
                  c (+ c (read-vlq mt p at)) p (vs.core/aget at 0)]
              (vs.core/aset src i s) (vs.core/aset line i l) (vs.core/aset col i c)
              (if (or (>= p (.-length mt)) (= (.charCodeAt mt p) 44))
                (do (vs.core/aset name i -1) (recur (inc i) (inc p) g s l c nm))
                (let [nm (+ nm (read-vlq mt p at)) p (vs.core/aget at 0)]
                  (vs.core/aset name i nm)
                  (recur (inc i) (inc p) g s l c nm))))))))
    (let [sp (b/json-field-at j 0 "sources")
          cp (b/json-field-at j 0 "sourcesContent")
          np (b/json-field-at j 0 "names")
          fp (b/json-field-at j 0 "x_vs_funcs")
          ip (b/json-field-at j 0 "file")
          fs (if fp (b/json-array-positions j fp) [])
          fidx (vs.core/int-array (count fs)) fstart (vs.core/int-array (count fs)) fname (vs.core/make-array (count fs))]
      (loop [i 0]
        (when (< i (count fs))
          (let [e (b/json-read j (nth fs i))]
            (vs.core/aset fidx i (nth e 0)) (vs.core/aset fstart i (nth e 1)) (vs.core/aset fname i (nth e 2)))
          (recur (inc i))))
      {:sources (if sp (str-array j sp) (vs.core/make-array 0))
       :contents (if (and cp (= (.charCodeAt j cp) 91)) (str-array j cp) nil)
       :names (if np (str-array j np) (vs.core/make-array 0))
       :n n :gen gen :src src :line line :col col :name name
       :fidx fidx :fstart fstart :fname fname
       :file (if ip (b/json-str j ip) nil)})))

(defn segment-at
  "the index of the segment that covers module offset off — the last whose generated column is <= off — or -1"
  [mp off]
  (let [gen (:gen mp)]
    (loop [lo 0 hi (:n mp)]
      (if (>= lo hi)
        (dec lo)
        (let [mid (quot (+ lo hi) 2)]
          (if (<= (vs.core/aget gen mid) off) (recur (inc mid) hi) (recur lo mid)))))))

(defn func-at
  "the index into :fidx / :fstart / :fname of the program function whose code holds module offset off, or -1 (the
   functions are listed in module order; one holds off when its code starts at or before it)"
  [mp off]
  (let [st (:fstart mp)]
    (loop [lo 0 hi (vs.core/alength st)]
      (if (>= lo hi)
        (dec lo)
        (let [mid (quot (+ lo hi) 2)]
          (if (<= (vs.core/aget st mid) off) (recur (inc mid) hi) (recur lo mid)))))))
