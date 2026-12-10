(ns vs.tool.kernel-assemble
  "kernel-assemble <k0|k1> records:<ns-dir> <out.wasm> | <k0|k1> <bodies> <out.wasm> <context> — THE FOLD's assembler (U4.4-S1, plan (B)): a kernel port module from its
   per-defn bodies (vs.wasm.encode/write-kernel-fn!'s code-entry bodies, `K <k> <name> <hex>` lines as
   toolchain/kernel-encode prints them) and the port's own module items, in the layout wabt 1.0.39 assembles the port's
   vs-to-wat text into (`wat2wasm --enable-threads --enable-exceptions`, measured on vars.wasm K0 and K1): the type
   section (the declared `wasm/type`s first, in declaration order, then each other signature once, in first-appearance
   order over the imports, the tags, the functions — the WAT's field order) · the imports in
   the module's order (under K1 the fourteen ks.vs shims the module does not bind first, wat-port.vs ks-shim-imports'
   order) · one type index a defn · the tags · the exports (each `wasm/defn`, under its `:export` name or its own, in defn
   order; K1's synthesized `ks_lowered` last) · the bodies, each after its size; between the functions and the tags the
   tables (funcref, `(wasm/table <name> <min> [<max>] :funcref)`) and after them the globals (`(wasm/global <name> [opts]
   [:- <t>] <literal>)`, measured on closures.wasm: table, global, export); no other section. The module must be the
   bytes wabt writes for the same port — toolchain/kernel-assemble's gate is `cmp` against them. Paths relative to vs/,
   preopened as `/`. The port is its CONTEXT (wat-port.vs `plan --context`: every item, every defn cut to its
   signature): under `records:` the text its context record carries (`<ns-dir>/module-form/context`, toolchain/
   kernel-records), else the path given; no port is required by name (U4.4-S2)." {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.file :as file]))

(defn- head [x] (when (seq? x) (first x)))

(defn- idx-of [xs x]
  (loop [i 0 ys (seq xs)] (cond (nil? ys) -1 (= (first ys) x) i :else (recur (inc i) (next ys)))))

(def ks-shims
  [['ks_load8 [:i32] :i32] ['ks_load16 [:i32] :i32] ['ks_load32 [:i32] :i32] ['ks_load64 [:i32] :i64]
   ['ks_load_f64 [:i32] :f64] ['ks_load_f32 [:i32] :f32] ['ks_store8 [:i32 :i32] nil] ['ks_store16 [:i32 :i32] nil]
   ['ks_store32 [:i32 :i32] nil] ['ks_store64 [:i32 :i64] nil] ['ks_store_f64 [:i32 :f64] nil] ['ks_store_f32 [:i32 :f32] nil]
   ['ks_copy [:i32 :i32 :i32] nil] ['ks_fill [:i32 :i32 :i32] nil]])

(defn- vt [t] (cond (= t :i32) 0x7f (= t :i64) 0x7e (= t :f32) 0x7d (= t :f64) 0x7c :else (throw (ex-info (str "value type " t) {}))))

(defn- ascii [s] (b/join-bytes (map (fn [i] (b/byte-str (.charCodeAt s i))) (range (.-length s)))))
(defn- name-bytes [s] (b/join-bytes [(b/uleb (.-length s)) (ascii s)]))
(defn- vec-bytes [items] (b/join-bytes (cons (b/uleb (count items)) items)))
(defn- section [id payload] (b/join-bytes [(b/byte-str id) (b/uleb (.-length payload)) payload]))
(defn- functype [[ps r]]
  (b/join-bytes [(b/byte-str 0x60) (vec-bytes (map (fn [t] (b/byte-str (vt t))) ps)) (vec-bytes (if r [(b/byte-str (vt r))] []))]))

(defn- import-sig
  "a function import's [params ret]: its params vector, its `:-` type (:none → nil), :i32 when it has none"
  [imp]
  (let [xs (vec imp) i (idx-of xs :-) r (if (>= i 0) (nth xs (inc i)) :i32)]
    [(vec (nth xs 2)) (if (= r :none) nil r)]))

(defn- import-sym [imp] (let [xs (vec imp) i (idx-of xs :as)] (if (>= i 0) (nth xs (inc i)) (nth xs 1))))

(defn- defn-opts [d] (let [o (nth d 2)] (if (map? o) o nil)))
(defn- defn-sig
  "a defn's [params ret], as transpile.vs parse-fn reads them"
  [d]
  (let [o (defn-opts d) pv (vec (nth d (if o 3 2))) r (if o (get o :return) nil)
        ps (if (and (> (count pv) 1) (= (nth pv 1) :-)) (vec (map (fn [i] (nth pv (+ 2 (* 3 i)))) (range (quot (count pv) 3))))
               (vec (map (fn [_] :i32) pv)))]
    [ps (cond (nil? r) :i32 (= r :none) nil :else r)]))

(defn- export-name [d] (let [o (defn-opts d) e (when o (get o :export))] (if (string? e) e (str (second d)))))

;; a global's literal (the kernel's: vs-to-wat writes an i64 one as a BigInt, `2654435761N`, and an i32 one past
;; 2^31 unsigned, `3144134277`, as wabt reads both): the i64's signed LEB128 from its decimal text — encode.vs
;; sleb-dec!'s walk over base-10,000 limbs — and the i32 wrapped to its two's complement
(defn- dec-limbs [s]
  (let [a (if (= (.charCodeAt s 0) 45) 1 0)
        n (loop [i a] (if (and (< i (count s)) (<= 48 (.charCodeAt s i) 57)) (recur (inc i)) i))
        h (rem (- n a) 4)]
    (loop [i a lim (+ a (if (= h 0) 4 h)) v 0 ac []]
      (cond (>= i n) (conj ac v)
            (= i lim) (recur i (+ lim 4) 0 (conj ac v))
            :else (recur (inc i) lim (+ (* v 10) (- (.charCodeAt s i) 48)) ac)))))
(defn- limbs-divmod [ls]
  (loop [i 0 r 0 ac []]
    (if (>= i (count ls)) [ac r] (let [x (+ (* r 10000) (nth ls i)) q (quot x 128)] (recur (inc i) (- x (* q 128)) (conj ac q))))))
(defn- limbs-zero? [ls] (every? (fn [x] (= x 0)) ls))
(defn- limbs-one? [ls] (and (= (peek ls) 1) (limbs-zero? (pop ls))))
(defn- limbs-inc [ls]
  (loop [i (dec (count ls)) c 1 out ()]
    (if (< i 0)
      (vec (if (= c 0) out (cons c out)))
      (let [x (+ (nth ls i) c)] (recur (dec i) (if (>= x 10000) 1 0) (cons (if (>= x 10000) (- x 10000) x) out))))))
(defn- sleb-dec [s]
  (loop [neg (= (.charCodeAt s 0) 45) m (dec-limbs s) out []]
    (let [dm (limbs-divmod m) r (nth dm 1) up (and neg (> r 0))
          b (if up (- 128 r) r) q (if up (limbs-inc (nth dm 0)) (nth dm 0))
          sign (not (= (bit-and b 0x40) 0)) qz (limbs-zero? q)]
      (if (or (and qz (not sign)) (and neg sign (limbs-one? q)))
        (b/join-bytes (map b/byte-str (conj out b)))
        (recur (and neg (not qz)) q (conj out (bit-or b 0x80)))))))
(defn- global-init [t v]
  (cond (= t :i32) (b/sleb (if (> v 2147483647) (- v 4294967296) v))
        (= t :i64) (sleb-dec (str v))
        :else (throw (ex-info (str "global type " t) {}))))

(defn- hexval [c] (if (<= c 57) (- c 48) (- c 87)))
(defn- unhex [h] (b/join-bytes (map (fn [i] (b/byte-str (+ (* 16 (hexval (.charCodeAt h (* 2 i)))) (hexval (.charCodeAt h (inc (* 2 i))))))) (range (quot (.-length h) 2)))))

(defn- read-bodies
  "the K lines of a kernel-encode output (`K <k> <name> <hex>`) as {k body-bytes}, read by a char-code scan"
  [path]
  (let [t (file/read-file path) n (.-length t)
        field-end (fn [p] (loop [p p] (if (or (>= p n) (= (.charCodeAt t p) 32) (= (.charCodeAt t p) 10)) p (recur (inc p)))))
        num (fn [p e] (loop [p p v 0] (if (>= p e) v (recur (inc p) (+ (* v 10) (- (.charCodeAt t p) 48))))))]
    (loop [p 0 m {}]
      (if (>= p n)
        m
        (let [eol (loop [q p] (if (or (>= q n) (= (.charCodeAt t q) 10)) q (recur (inc q))))]
          (if (and (= (.charCodeAt t p) 75) (= (.charCodeAt t (inc p)) 32))     ;; "K "
            (let [ke (field-end (+ p 2)) k (num (+ p 2) ke)
                  ne (field-end (inc ke)) hs (inc ne)]
              (recur (inc eol) (assoc m k (unhex (.slice t hs eol)))))
            (recur (inc eol) m)))))))

(b/init-bytes!)
(defn- esc
  "a record directory's name, as toolchain/records.py esc writes it: each byte outside [a-z0-9._-] (and a leading `.`)
   as `%` and two lowercase hex digits (U4.4-S2: boot's and program_runtime's names carry capitals and `!`)"
  [nm]
  (apply str (map (fn [i] (let [x (.charCodeAt nm i)]
                             (if (and (or (<= 97 x 122) (<= 48 x 57) (= x 46) (= x 95) (= x 45)) (not (and (= i 0) (= x 46))))
                               (.slice nm i (inc i))
                               (str "%" (nth "0123456789abcdef" (quot x 16)) (nth "0123456789abcdef" (rem x 16))))))
                  (range (.-length nm)))))

(defn- read-record-bodies
  "the k1.body of each defn's record under <ns-dir> (toolchain/kernel-records' layout, names escaped as records.py
   escapes them) as {k body-bytes}"
  [dir defns]
  (into {} (map-indexed (fn [k d] [k (file/read-file (str dir "/" (esc (str (second d))) "/k1.body"))]) defns)))

(let [args  (vec *command-line-args*)
      k1?   (= (nth args 0) "k1")
      from  (nth args 1)                            ;; a kernel-encode output, or `records:<ns-dir>` (the K1 bodies)
      recs? (= "records:" (subs from 0 (min 8 (count from))))
      items (rest (vs.core/read-string (slurp (if recs? (str (subs from 8) "/module-form/context") (nth args 3)))))
      bodies (if recs?
               (read-record-bodies (subs from 8) (vec (filter (fn [x] (or (= (head x) 'wasm/defn) (= (head x) 'wasm/defn-))) items)))
               (read-bodies from))
      out   (nth args 2)
      imps  (filter (fn [x] (= (head x) 'wasm/import)) items)
      fimps (filter (fn [x] (not (some (fn [y] (= y :memory)) x))) imps)
      defns (vec (filter (fn [x] (or (= (head x) 'wasm/defn) (= (head x) 'wasm/defn-))) items))
      tags  (filter (fn [x] (= (head x) 'wasm/tag)) items)
      bound (set (concat (map import-sym fimps) (map second defns)))
      ksi   (if k1? (vec (filter (fn [r] (not (contains? bound (first r)))) ks-shims)) [])
      nimp  (+ (count ksi) (count fimps))
      fsigs (concat (map (fn [d] (defn-sig d)) defns) (if k1? [[[] :i32]] []))     ;; K1's ks_lowered: () -> i32
      tsigs (map (fn [t] [(vec (nth t 2)) nil]) tags)
      isigs (concat (map (fn [r] [(nth r 1) (nth r 2)]) ksi) (map import-sig fimps))
      ;; each signature once, in the order its field first appears in the WAT wabt assembles — the shims, the imports,
      ;; the tags, the defns, then ks_lowered: the printers write a module's fields in that order (wat-port.vs's
      ;; preamble: types · imports · memory · globals · tags, then the funcs; kernel-rebuild's kernel.wat the same),
      ;; whatever order the port's source declares them in. MEASURED before (P, 2026-12-09, the landing build of
      ;; p-stored 1b7d1a89287, /dev/shm/p-build13.log): the items as written put kernel.vs's tag gap, spliced in
      ;; after 279 of its 1,891 defns, at type 6 where wabt has it at type 0, and KERNEL-PARITY read DIFFERS (425,544 B
      ;; each, 1,613 bytes apart, the same 60 types permuted). The source order and the WAT's agree on every port the
      ;; link assembles (boot's tag follows its first defn, die, of the tag's own signature).
      isig  (fn [x] (cond (= (head x) 'wasm/import) (when-not (some (fn [y] (= y :memory)) x) (import-sig x))
                          (= (head x) 'wasm/tag) [(vec (nth x 2)) nil]
                          (or (= (head x) 'wasm/defn) (= (head x) 'wasm/defn-)) (defn-sig x)
                          :else nil))
      decl  (vec (map (fn [t] (let [xs (vec t) i (idx-of xs :-) r (if (>= i 0) (nth xs (inc i)) :i32)] [(vec (nth xs 2)) (if (= r :none) nil r)]))
                      (filter (fn [x] (= (head x) 'wasm/type)) items)))
      types (reduce (fn [ts s] (if (some (fn [x] (= x s)) ts) ts (conj ts s))) decl
                    (concat (map (fn [r] [(nth r 1) (nth r 2)]) ksi)
                            (keep isig (filter (fn [x] (= (head x) 'wasm/import)) items))
                            (keep isig (filter (fn [x] (= (head x) 'wasm/tag)) items))
                            (keep isig defns)
                            (if k1? [[[] :i32]] [])))
      ;; the tables: funcref, limits min [max] (wasm/table <name> <min> [<max>] :funcref)
      tbls  (map (fn [t] (let [xs (vec t) mx (nth xs 3)]
                           (b/join-bytes (if (number? mx) [(b/byte-str 0x70) (b/byte-str 0x01) (b/uleb (nth xs 2)) (b/uleb mx)]
                                                          [(b/byte-str 0x70) (b/byte-str 0x00) (b/uleb (nth xs 2))]))))
                 (filter (fn [x] (= (head x) 'wasm/table)) items))
      ;; the globals: type, mutability (an opts map with :mut), an i32 / i64 literal init
      glbs  (map (fn [g] (let [xs (vec g) o (if (map? (nth xs 2)) (nth xs 2) nil) i (idx-of xs :-)
                               t (if (>= i 0) (nth xs (inc i)) :i32) v (last xs)]
                           (b/join-bytes [(b/byte-str (vt t)) (b/byte-str (if (and o (get o :mut)) 1 0))
                                          (b/byte-str (cond (= t :i32) 0x41 (= t :i64) 0x42 :else (throw (ex-info (str "global type " t) {}))))
                                          (global-init t v) (b/byte-str 0x0b)])))
                 (filter (fn [x] (= (head x) 'wasm/global)) items))
      tix   (fn [s] (idx-of types s))
      ;; the imports in the module's order: the ks shims first (wat-port prepends them), then each item as written
      imp-entry (fn [x]
                  (if (some (fn [y] (= y :memory)) x)
                    (let [xs (vec x) mn (nth xs 3) mx (nth xs 4)]   ;; (wasm/import env/memory :memory min max :shared)
                      (b/join-bytes [(name-bytes "env") (name-bytes "memory") (b/byte-str 0x02) (b/byte-str 0x03) (b/uleb mn) (b/uleb mx)]))
                    (let [s (nth x 1)]
                      (b/join-bytes [(name-bytes (namespace s)) (name-bytes (name s)) (b/byte-str 0x00) (b/uleb (tix (import-sig x)))]))))
      ks-entry (fn [r] (b/join-bytes [(name-bytes "kernel") (name-bytes (str (first r))) (b/byte-str 0x00) (b/uleb (tix [(nth r 1) (nth r 2)]))]))
      nd    (count defns)
      exps  (concat (keep (fn [k] (let [d (nth defns k)] (when (= (head d) 'wasm/defn) (b/join-bytes [(name-bytes (export-name d)) (b/byte-str 0x00) (b/uleb (+ nimp k))]))))
                          (range nd))
                    (if k1? [(b/join-bytes [(name-bytes "ks_lowered") (b/byte-str 0x00) (b/uleb (+ nimp nd))])] []))
      tail  (b/join-bytes (map b/byte-str [0x00 0x41 0x01 0x0b]))                   ;; ks_lowered's body: (i32.const 1)
      code  (concat (map (fn [k] (let [bd (get bodies k)] (when (nil? bd) (throw (ex-info (str "no body for defn " k) {}))) (b/join-bytes [(b/uleb (.-length bd)) bd])))
                         (range nd))
                    (if k1? [(b/join-bytes [(b/uleb (.-length tail)) tail])] []))
      module (b/join-bytes
               (remove nil? [(b/join-bytes (map b/byte-str [0x00 0x61 0x73 0x6d 0x01 0x00 0x00 0x00]))
                (section 1 (vec-bytes (map functype types)))
                (section 2 (vec-bytes (concat (map ks-entry ksi) (map imp-entry imps))))
                (section 3 (vec-bytes (map (fn [s] (b/uleb (tix s))) fsigs)))
                (when (seq tbls) (section 4 (vec-bytes tbls)))
                (when (seq tsigs) (section 13 (vec-bytes (map (fn [s] (b/join-bytes [(b/byte-str 0x00) (b/uleb (tix s))])) tsigs))))
                (when (seq glbs) (section 6 (vec-bytes glbs)))
                (section 7 (vec-bytes exps))
                (section 10 (vec-bytes code))]))]
  (file/write-file out module)
  ;; two calls of at most 8 args: a call of a cohost split defn past its fixed arms trips THE LINK's spread
  ;; (MEASURED 2026-12-09, the dev image's link on the cohost default core: `RUN-TRIP form 6029 cohost.core/str &13`)
  (println (str (str "KERNEL-ASSEMBLE: " out " " (.-length module) " B · types " (count types))
                (str " · imports " (+ (count ksi) (count imps)) " · funcs " (count fsigs) " · exports " (count exps)
                     (if k1? " · K1" " · K0")))))
