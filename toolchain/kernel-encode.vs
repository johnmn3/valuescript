(ns vs.tool.kernel-encode
  "kernel-encode — THE FOLD's census and parity source (U4.4-S1, design M1): every defn of a kernel port's
   `module-form` written by vs.wasm.encode/write-kernel-fn! in the port module's own index space (its function imports,
   then its defns, in order; its tags), one line per defn: `K <k> <name> <hex of the code entry's body>` (the local
   declarations, the instructions, end), or `R <k> <name> <why>` where encode refuses it. toolchain/kernel-encode-parity
   holds the K lines to the code section wabt assembles from the same port's vs-to-wat text. Run compiled, vs/
   preopened as `/`: `kernel-encode <context> <defns> <start> [k1]` — <context> the port's CONTEXT (wat-port.vs `plan
   --context`: every module item, every defn cut to its signature, which is everything a defn's index space reads),
   <defns> a vector of the texts of the defns <start>, <start>+1, … in full (toolchain/kernel-census writes it from
   `plan --defns`' spans); every port THE FOLD takes (U4.4-S2), none required by name."
  (:require [vs.wasm.encode :as enc]
            [vs.wasm.backend :as be]
            [vs.jit.wasm-builder :as wb]
            [vs.compiler-utils :as cu]
            [vs.toolchain.bytes :as b]))

(defn- head [x] (when (seq? x) (first x)))

(defn- ->form
  "x as the reader hands a compiler member its forms: every list a list form, every vector a vector form (a quoted
   constant in a program is a core list, which vs.compiler-utils/form-nth cannot read)"
  [x]
  (cond (seq? x) (cu/acc-list (reduce (fn [a y] (cu/acc+ a (->form y))) (cu/acc) x))
        (vector? x) (cu/acc-vec (reduce (fn [a y] (cu/acc+ a (->form y))) (cu/acc) x))
        :else x))

(defn- idx-of "the index of x in the seq xs, -1 when none" [xs x]
  (loop [i 0 ys (seq xs)] (cond (nil? ys) -1 (= (first ys) x) i :else (recur (inc i) (next ys)))))

(defn- import-sym
  "a function import's callee symbol: its `:as` alias, else its mod/name symbol"
  [imp]
  (let [xs (vec imp) i (idx-of xs :as)] (if (>= i 0) (nth xs (inc i)) (nth xs 1))))

(defn- import-sig
  "a function import's [params ret]: its params vector, its `:-` type (:none → nil), :i32 when it has none"
  [imp]
  (let [xs (vec imp) i (idx-of xs :-) r (if (>= i 0) (nth xs (inc i)) :i32)]
    [(nth xs 2) (if (= r :none) nil r)]))

(defn- mem-import? [imp] (some (fn [x] (= x :memory)) imp))

(defn- mb-hex
  "mb's bytes as hex: copied into a byte string at once, as toolchain/dsl-backend's mb-bytes copies them, then read"
  [mb]
  (let [n (wb/wasm-buffer-length mb)
        buf (b/leaf n)
        _ (loop [i 0] (when (< i n) (b/put8 buf i (wb/-wasm-buffer-slab-byte-at mb i)) (recur (inc i))))
        d "0123456789abcdef"]
    (loop [i 0 acc ""]
      (if (>= i n)
        acc
        (let [x (.charCodeAt buf i)]
          (recur (inc i) (str acc (nth d (bit-shift-right x 4)) (nth d (bit-and x 15)))))))))

(def ks-shims
  "K1: the fourteen ks.vs shims a `--keystream` emit declares as kernel imports, in wat-port.vs ks-shim-imports' order
   (name, params, ret); wat-port prepends the ones the module does not bind, before its own items"
  [['ks_load8 [:i32] :i32] ['ks_load16 [:i32] :i32] ['ks_load32 [:i32] :i32] ['ks_load64 [:i32] :i64]
   ['ks_load_f64 [:i32] :f64] ['ks_load_f32 [:i32] :f32] ['ks_store8 [:i32 :i32] nil] ['ks_store16 [:i32 :i32] nil]
   ['ks_store32 [:i32 :i32] nil] ['ks_store64 [:i32 :i64] nil] ['ks_store_f64 [:i32 :f64] nil] ['ks_store_f32 [:i32 :f32] nil]
   ['ks_copy [:i32 :i32 :i32] nil] ['ks_fill [:i32 :i32 :i32] nil]])

(let [args  (vec *command-line-args*)
      start (vs.core/read-string (nth args 2))             ;; the index of the first defn in <defns>, read as wat-port.vs reads its args
      k1?   (= "k1" (nth args 3 nil))              ;; the K1 build (`--keystream`)
      items (rest (vs.core/read-string (slurp (nth args 0))))
      full  (vs.core/read-string (slurp (nth args 1)))     ;; the defns to write, in full
      fimps (filter (fn [x] (and (= (head x) 'wasm/import) (not (mem-import? x)))) items)
      defns (filter (fn [x] (or (= (head x) 'wasm/defn) (= (head x) 'wasm/defn-))) items)
      tags  (filter (fn [x] (= (head x) 'wasm/tag)) items)
      bound (set (concat (map import-sym fimps) (map second defns)))
      ksi   (if k1? (filter (fn [r] (not (contains? bound (first r)))) ks-shims) [])
      isigs (concat (map (fn [x] [(nth x 1) (nth x 2)]) ksi) (map import-sig fimps))
      nimp  (count isigs)
      fs    (cu/acc-list (reduce cu/acc+ (cu/acc) (concat (map first ksi) (map import-sym fimps) (map second defns))))
      rows  (concat (map-indexed (fn [i [ps r]] (cu/dsl-list3 i (cu/acc-vec (reduce cu/acc+ (cu/acc) ps)) r)) isigs)
                    (map-indexed (fn [k d] (let [f (->form d)] (cu/dsl-list3 (+ nimp k) (enc/kernel-fn-params f) (enc/kernel-fn-ret f)))) defns))
      fr    (cu/acc-list (reduce cu/acc+ (cu/acc) rows))
      tg    (cu/acc-list (reduce cu/acc+ (cu/acc) (map second tags)))
      ;; the module context (U4.4-S2): globals ((name type)), declared types ((name typeidx params ret): wabt 1.0.39 puts
      ;; the explicit `wasm/type`s first, in declaration order — MEASURED on closures.wasm, K0 and K1), tables by name
      lst   (fn [xs] (cu/acc-list (reduce cu/acc+ (cu/acc) xs)))
      gs    (lst (map (fn [g] (let [xs (vec g) i (idx-of xs :-)] (cu/dsl-list2 (nth xs 1) (if (>= i 0) (nth xs (inc i)) :i32))))
                      (filter (fn [x] (= (head x) 'wasm/global)) items)))
      ts    (lst (map-indexed (fn [k t] (let [xs (vec t) i (idx-of xs :-) r (if (>= i 0) (nth xs (inc i)) :i32)]
                                          (lst [(nth xs 1) k (->form (nth xs 2)) (if (= r :none) nil r)])))
                              (filter (fn [x] (= (head x) 'wasm/type)) items)))
      tbs   (lst (map second (filter (fn [x] (= (head x) 'wasm/table)) items)))
      tgp   (cu/acc-list (reduce cu/acc+ (cu/acc) (map (fn [t] (cu/acc-vec (reduce cu/acc+ (cu/acc) (nth t 2)))) tags)))
      mx    (lst [gs ts tbs tg tgp])]
  (b/init-bytes!)
  (reset! be/gap-mode 1)
  (println (str "PORT " (nth args 0) " imports=" nimp " defns=" (count defns) " tags=" (count tags) (if k1? " K1" " K0")))
  (doseq [[k d] (map-indexed (fn [i d] [(+ start i) d]) full)]
    (let [mb (wb/wasm-buf-new)
          r (try (enc/write-kernel-fn-mx! mb fs fr k1? mx (->form d)) (catch :default e (str (or (get e :encode) (get e :dsl-gap) e))))]
      (if (= r :emitted)
        (println (str "K " k " " (second d) " " (mb-hex mb)))
        (println (str "R " k " " (second d) " " r))))))
