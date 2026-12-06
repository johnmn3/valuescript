(ns vs.tool.eve-kernel
  "eve-kernel.vs — eve's cljc compiled INTO the kernel (core down): the generator of a kernel child module from the
   compiler's own output for eve namespaces. Compiled by the artifact, run under wasmtime with `/` preopened:

     eve-kernel.wasm plan <pair-dir> <targets> <omit> <roots>               the records it emits, one index a line
     eve-kernel.wasm forms <pair-dir> <targets> <omit> <roots> <k>,… <out-dir>  record k's kernel forms → <out-dir>/f<k>.vs,
                                                                              the constants they hold → <out-dir>/c<k>.vs
     eve-kernel.wasm module <pair-dir> <targets> <omit> <roots> <out-dir> <out.vs> <ns>   the kernel child module <ns> →
                                          <out.vs>: every f<k>.vs in plan order, every constant once, then the dispatch

   One process reads a few modules (`forms`, a batch the driver names): nothing is reclaimed in one process, and the
   reading of every module of a namespace like eve.net.xxh3 passes the slab's end in one (MEASURED: `out of memory …
   building a vector` at the 94 modules of eve.net.u64 + eve.net.xxh3) — vs/toolchain/detranspile-wasm.vs's windows.

   <pair-dir> is what `valuescript.wasm compile pair` wrote for a program requiring the targets — the record stream
   p.rec and one m<k>.wasm a record, every m<k>.wasm also as m<k>.wat (`wasm2wat --generate-names --fold-exprs`, the
   driver's step). THE COMPILER IS THE ONE THAT RAN: the reader, the analyzer, the IR, the UNI frame through
   vs.wasm.backend, and stage 4's closure lift (program_runtime.vs clolift — each value-position fn a def named by its
   content hash, its captures prepended to its params) all happened in `compile pair`; the record stream says what
   each module is (a fn def, a value def, a lifted closure) and names every STRING_LEAF constant it holds (boot.vs
   pair_dump). <targets> is a comma-separated list of the eve namespaces whose defs go into the kernel; <omit> a
   comma-separated list of their defs, qualified, left out (`-`: none) — a kept def that calls one is refused by name;
   <roots> a comma-separated list of entry defs (`-`: every def): when given, only what they reach through the record
   stream's leaves is kept.

   THE REWRITE — the only step of its own, and it names, never lowers. Each module is read back as wasm DSL by the
   compiler's WAT reader (vs.wasm.parse/wat->vs-raw, the faithful reading: vs-to-wat writes it again byte for byte), and
   its `$entry` becomes a kernel defn:
     · a fn def `<ns>/<name>` → `<ns>__<name>`; a lifted closure `clo-<hash>` → `<ns>__clo_<hash>` (the ns of the def
       whose form lifted it); a value def → `<ns>__<name>__init`, read through `<ns>__<name>`, which runs it once and
       keeps the value in a per-instance global (ThreadUnsafe_EC_V_…);
     · each host leg the module calls becomes its eve-core function (kernel/wasm/eve_core.vs);
     · each direct call `(u/d<n> args… leaf)` becomes a call BY NAME of the leaf's string: a kept def's kernel name, or
       the eve-core function the callee table names — `lookup-value` of a value def is that def's reader, and
       `make-fn-value` of a fn def a fn value (a closure of no captures over the def);
     · a leaf the module holds AS DATA becomes the value the link would make of it: a keyword constant (`\x02:…`) or a
       string constant built once into a kernel KEYWORD / STRING_LEAF block (a getter named by the text's FNV-1a hash,
       so every process of the run agrees), a kept fn def's name a fn value, an eve-core function's name a core-fn
       value (ec_cfn: core-fn-table);
     · each closure mint `(u/C<n> cid caps…)` becomes `(ec_clo<n> <index> caps…)`, the index the closure's place in
       this run's dispatch table, and the table itself is written as `ec_dispatch0`…`ec_dispatch3`: the function a
       closure of that index calls, its captures first, then the args — the link's invoke.d<k> chain, in the kernel.
   A module, a leg, a callee or a leaf the tables do not carry is refused by name: nothing is guessed, nothing falls
   back."
  (:require [vs.wasm.parse :as p]
            [clojure.string :as str]))

;; ── the record stream (boot.vs pair_dump): tag 1 · form · kind · name · leaves · modlen | tag 2 · closures | tag 0 ──

(defn- u8 [s i] (.charCodeAt s i))

(defn- uleb
  "[value next-position] of the ULEB at i of the byte string s"
  [s i]
  (loop [i i r 0 sh 1]
    (let [x (u8 s i) r (+ r (* (bit-and x 127) sh))]
      (if (< x 128) [r (inc i)] (recur (inc i) r (* sh 128))))))

(defn read-records
  "{:recs [{:k :form :kind :name :leaves {address string}} …] :clos {cid [capc argc]}} of <dir>/p.rec"
  [dir]
  (let [s (slurp (str dir "/p.rec")) n (.-length s)]
    (loop [i 0 k 0 recs [] clos {}]
      (if (>= i n)
        {:recs recs :clos clos}
        (let [[tag i] (uleb s i)]
          (cond
            (= tag 0) {:recs recs :clos clos}
            (= tag 1)
            (let [[form i] (uleb s i) [kind i] (uleb s i) [nl i] (uleb s i)
                  name (.slice s i (+ i nl)) i (+ i nl)
                  [nlv i] (uleb s i)
                  [leaves i] (loop [j 0 i i m {}]
                               (if (< j nlv)
                                 (let [[a i] (uleb s i) [ln i] (uleb s i)]
                                   (recur (inc j) (+ i ln) (assoc m a (.slice s i (+ i ln)))))
                                 [m i]))
                  [_ i] (uleb s i)]
              (recur i (inc k) (conj recs {:k k :form form :kind kind :name name :leaves leaves}) clos))
            (= tag 2)
            (let [[nc i] (uleb s i)
                  [clos i] (loop [j 0 i i m clos]
                             (if (< j nc)
                               (let [[cl i] (uleb s i) cid (.slice s i (+ i cl)) i (+ i cl)
                                     [capc i] (uleb s i) [argc i] (uleb s i)]
                                 (recur (inc j) i (assoc m cid [capc argc])))
                               [m i]))]
              (recur i k recs clos))
            :else (throw (ex-info (str "eve-kernel: p.rec tag " tag " at " i) {:tag tag}))))))))

(defn- clo-name? [nm] (and (>= (.-length nm) 4) (= (.slice nm 0 4) "clo-")))
(defn- def-kind? [r] (or (= 1 (:kind r)) (= 2 (:kind r)) (= 3 (:kind r)) (= 4 (:kind r))))   ;; 3 / 4: a routed fn def (D10-19, D10-59)
(defn- ns-of [nm] (let [i (str/last-index-of nm "/")] (when (and i (pos? i)) (subs nm 0 i))))
(defn- short-of [nm] (subs nm (inc (str/last-index-of nm "/"))))

;; ── kernel names and the eve-core tables ────────────────────────────────────────────────────────────────────────

(defn kname
  "a kernel defn's name for eve's ns/name: dots and dashes as underscores, `?` as _p, `!` as _b, `*` as _s, the ns and
   the name joined by a double underscore (eve.hamt-util/has-bit? → eve_hamt_util__has_bit_p)"
  [ns nm]
  (let [m (fn [s] (-> s (str/replace "." "_") (str/replace "-" "_") (str/replace "?" "_p") (str/replace "!" "_b")
                      (str/replace "*" "_s") (str/replace ">" "_gt") (str/replace "<" "_lt") (str/replace "=" "_eq")))]
    (str (m ns) "__" (m nm))))

;; leg → eve-core function (the host legs a module calls: leg-names.json; u/C<n> and u/d<n> have their own rules)
(def leg-table
  {"r/bi" "ec_box_i32"
   "r/bf" "ec_box_f64"
   "r/bb" "ec_box_bool"
   "r/bn" "ec_box_nil"
   "r/h" "ec_hold"
   "r/l" "ec_release"
   "u/tr" "ec_truthy"
   "k/vc" "ec_vc"
   "k/vj" "ec_vj"
   "u/W0" "ec_apply0"
   "u/W1" "ec_apply1"
   "u/W2" "ec_apply2"
   "u/W3" "ec_apply3"
   ;; L24 the scope per form: the counted holds, the scope open / close, the frame-store rule, the loop carry
   ;; (program_runtime.vs leg:r.hs … leg:r.cy; eve-core serves them over the kernel tally)
   "r/hs" "ec_hold_sc"
   "r/ls" "ec_release_sc"
   "r/so" "ec_scope_open"
   "r/sc" "ec_scope_close"
   "r/ss" "ec_frame_store"
   "r/cy" "ec_keep_set"})

;; a direct callee's name/arity → eve-core function. vs.core's numeric names are the rows THE LINK's alias rows bind
;; them to (bake.vs); eve.int32 is the kernel's int32 adapter: eve gives each host its 32-bit primitives
;; (eve/adapters/int32), and on a wasm kernel they are instructions.
(def callee-table
  {"vs.core/num-add/2" "ec_num_add" "vs.core/num-add/3" "ec_num_add3" "vs.core/num-add/4" "ec_num_add4"
   "vs.core/num-sub/2" "ec_num_sub" "vs.core/num-sub/3" "ec_num_sub3" "vs.core/num-mul/2" "ec_num_mul"
   "vs.core/num-quot/2" "ec_num_quot" "vs.core/num-mod/2" "ec_num_mod"
   "vs.core/num-inc/1" "ec_num_inc" "vs.core/num-dec/1" "ec_num_dec"
   "vs.core/num-band/2" "ec_num_band" "vs.core/num-bor/2" "ec_num_bor" "vs.core/num-bxor/2" "ec_num_bxor"
   "vs.core/num-shl/2" "ec_num_shl" "vs.core/num-shr/2" "ec_num_shr" "vs.core/num-ushr/2" "ec_num_ushr"
   "vs.core/num-lt/2" "ec_num_lt" "vs.core/num-gt/2" "ec_num_gt" "vs.core/num-le/2" "ec_num_le" "vs.core/num-ge/2" "ec_num_ge"
   "==/2" "ec_num_equiv" "vs.core/num-zero?/1" "ec_num_zerop" "vs.core/num-pos?/1" "ec_num_posp" "vs.core/num-neg?/1" "ec_num_negp"
   "vs.core/rt-lng-bits/2" "ec_lng_bits"
   ;; L21 the analyzer's last-use frees (analyzer.vs A2 / C2): retire.vs's own in the kernel
   "vs.core/rt-supersede/2" "ec_supersede" "vs.core/rt-drop-own/1" "ec_drop_own"
   ;; clojure.core's atom on the kernel host (eve-core: the tally's kernel-level atom) and defonce
   "atom/1" "ec_atom" "deref/1" "ec_deref" "reset!/2" "ec_reset" "vs.core/prog-h-defonce/2" "ec_defonce" "vs.core/rt-var-of/1" "ec_var_of"
   ;; the mmap legs eve's :vs adapters call (eve-core: program_runtime's prog:mmap/* bodies over the kernel)
   "mmap/reserve!/1" "ec_mm_reserve" "mmap/u8/1" "ec_mm_u8" "mmap/u8!/2" "ec_mm_u8_set" "mmap/i32/1" "ec_mm_i32"
   "mmap/i32!/2" "ec_mm_i32_set" "mmap/store-i32!/2" "ec_mm_store_i32" "mmap/i64/1" "ec_mm_i64" "mmap/f64!/2" "ec_mm_f64_set"
   "mmap/bytes!/2" "ec_mm_bytes_set"
   ;; KE-3 (the types set): the rest of clojure.core eve's type layer calls
   "hash-map/0" "ec_hash_map0" "identical?/2" "ec_identical" "swap!/2" "ec_swap" "partial/2" "ec_partial2"
   "update-in/4" "ec_update_in4" "repeatedly/2" "ec_repeatedly2" "object-array/1" "ec_object_array" "rand-int/1" "ec_rand_int"
   "ratio?/1" "ec_ratiop" "decimal?/1" "ec_decimalp" "inst?/1" "ec_instp" "inst-ms/1" "ec_inst_ms"
   "vs.core/char-index-of/2" "ec_char_index_of" "vs.core/char-starts-with?/2" "ec_char_starts_with"
   ;; the exact numbers (eve-core over numtower.vs, the kernel's one definition of the tower)
   "vs.core/num-bigint/1" "ec_num_bigint" "vs.core/num-addp/2" "ec_num_addp" "vs.core/num-mulp/2" "ec_num_mulp"
   "vs.core/num-subp/1" "ec_num_subp1" "vs.core/num-numerator/1" "ec_num_numerator" "vs.core/num-denominator/1" "ec_num_denominator"
   "clojure.core/aget/2" "ec_aget" "clojure.core/alength/1" "ec_alength"
   "eve.int32/i32/1" "ec_i32_i32" "eve.int32/imul/2" "ec_i32_imul" "eve.int32/rotl/2" "ec_i32_rotl"
   "eve.int32/ushr/2" "ec_i32_ushr" "eve.int32/popcount/1" "ec_i32_popcount"
   "identity/1" "ec_identity" "vs.core/char-count/1" "ec_count" "count/1" "ec_count"
   "nth/2" "ec_nth" "nth/3" "ec_nth3" "first/1" "ec_first" "second/1" "ec_second"
   "vec/1" "ec_vec" "into/2" "ec_into" "update/4" "ec_update4" "mapv/3" "ec_mapv2" "reduce/3" "ec_reduce"
   "range/1" "ec_range" "iterate/2" "ec_iterate" "take/2" "ec_take" "take-while/2" "ec_take_while" "mapcat/2" "ec_mapcat"
   ;; Phase 2: what eve.net.codec/encode reaches (text, maps, sequences, the crypto adapter)
   "vs.core/num-sub/1" "ec_num_neg1" "vs.core/num-div/2" "ec_num_div" "vs.core/num-equals/2" "ec_equals"
   "vs.core/num-float?/1" "ec_floatp" "vs.core/num-integer?/1" "ec_integerp" "vs.core/num-long/1" "ec_num_long"
   "vs.core/num-odd?/1" "ec_oddp" "vs.core/rt-dbl-bits/2" "ec_dbl_bits" "double/1" "ec_num_double"
   "number?/1" "ec_numberp" "true?/1" "ec_truep" "false?/1" "ec_falsep" "string?/1" "ec_stringp_v"
   "keyword?/1" "ec_keywordp_v" "symbol?/1" "ec_symbolp_v" "char?/1" "ec_charp_v" "map?/1" "ec_mapp_v"
   "vector?/1" "ec_vectorp" "seq?/1" "ec_seqp" "set?/1" "ec_setp"
   "str/1" "ec_str1" "str/2" "ec_str2" "str/3" "ec_str3" "name/1" "ec_name" "namespace/1" "ec_namespace"
   "pr-str/1" "ec_pr_str" "ex-info/2" "ec_ex_info" "throw-error/1" "ec_throw_error"
   "eve.encoding/utf16-units/1" "ec_utf16_units"
   "assoc/3" "ec_assoc3" "get/2" "ec_get2" "get/3" "ec_get3" "keys/1" "ec_keys" "zipmap/2" "ec_zipmap"
   "group-by/2" "ec_group_by" "seq/1" "ec_seq" "conj/2" "ec_conj" "conj/3" "ec_conj3" "transient/1" "ec_transient" "conj!/2" "ec_conj_b"
   "persistent!/1" "ec_persistent_b" "map/2" "ec_map2" "mapv/2" "ec_mapv1" "map-indexed/2" "ec_map_indexed"
   "filter/2" "ec_filter" "concat/2" "ec_concat2" "concat/4" "ec_concat4" "reverse/1" "ec_reverse" "repeat/2" "ec_repeat"
   "subvec/2" "ec_subvec2" "subvec/3" "ec_subvec3" "partition/2" "ec_partition" "partition-all/2" "ec_partition_all"
   "sort/1" "ec_sort" "apply/2" "ec_apply_coll"
   ;; KE-1: the kinds eve-core trapped on — seqs and lazy seqs, lists, sets, more of maps, the throw path
   "rest/1" "ec_rest" "next/1" "ec_next" "cons/2" "ec_cons" "lazy-seq*/1" "ec_lazy_seq" "drop/2" "ec_drop"
   "list/0" "ec_list0" "list/1" "ec_list1" "list/2" "ec_list2" "list/3" "ec_list3" "list/4" "ec_list4"
   "list?/1" "ec_listp_v" "sequential?/1" "ec_sequentialp_v" "coll?/1" "ec_collp" "empty?/1" "ec_emptyp"
   "vals/1" "ec_vals" "contains?/2" "ec_containsp" "dissoc/2" "ec_dissoc2" "disj/2" "ec_disj2" "set/1" "ec_set1"
   "hash-set/0" "ec_hash_set0" "hash-set/1" "ec_hash_set1" "hash-set/2" "ec_hash_set2" "hash-set/3" "ec_hash_set3"
   "ex-info/3" "ec_ex_info3" "ex-message/1" "ec_ex_message" "ex-data/1" "ec_ex_data"
   "vs.core/num-even?/1" "ec_evenp" "even?/1" "ec_evenp" "odd?/1" "ec_oddp"
   ;; KE-1 · the names KE-0 measured eve's resident code calling (ARCHITECTURE §10.1.4): numbers, predicates, strings,
   ;; arrays, fns as values, collection fns, host exceptions
   "vs.core/num-not-equals/2" "ec_not_equals" "vs.core/num-int/1" "ec_num_int" "vs.core/num-uint/1" "ec_num_uint"
   "vs.core/num-ulong/1" "ec_num_ulong" "vs.core/num-ubyte/1" "ec_num_ubyte" "vs.core/num-umul-int/2" "ec_num_umul_int"
   "vs.core/num-max/2" "ec_num_max" "vs.core/num-min/2" "ec_num_min" "vs.core/num-int?/1" "ec_integerp"
   "vs.core/num-double/1" "ec_num_double" "parse-long/1" "ec_parse_long"
   "vs.core/num-add/5" "ec_num_add5" "vs.core/num-add/6" "ec_num_add6" "vs.core/num-add/7" "ec_num_add7" "vs.core/num-add/8" "ec_num_add8"
   "vs.core/num-mul/3" "ec_num_mul3" "vs.core/num-mul/4" "ec_num_mul4" "vs.core/num-mul/5" "ec_num_mul5" "vs.core/num-mul/6" "ec_num_mul6"
   "vs.core/num-bor/3" "ec_num_bor3" "vs.core/num-bor/4" "ec_num_bor4" "vs.core/num-bor/5" "ec_num_bor5"
   "vs.core/num-bor/6" "ec_num_bor6" "vs.core/num-bor/7" "ec_num_bor7" "vs.core/num-bor/8" "ec_num_bor8"
   "compare/2" "ec_compare_v"
   "nil?/1" "ec_nilp_v" "some?/1" "ec_somep" "boolean?/1" "ec_booleanp" "boolean/1" "ec_boolean" "fn?/1" "ec_fnp"
   "vs.core/rt-map?/1" "ec_mapp_v" "vs.core/rt-regex?/1" "ec_regexp" "every?/2" "ec_every" "some/2" "ec_some"
   "reduced/1" "ec_reduced" "reduced?/1" "ec_reducedp" "uuid?/1" "ec_uuidp" "parse-uuid/1" "ec_parse_uuid" "uuid/1" "ec_uuid"
   "str/4" "ec_str4" "str/5" "ec_str5" "str/6" "ec_str6" "str/7" "ec_str7" "str/8" "ec_str8"
   "vs.core/char-subs/2" "ec_subs2" "vs.core/char-subs/3" "ec_subs3" "char/1" "ec_char" "vs.core/char-replace/3" "ec_str_replace"
   "aget/2" "ec_aget" "alength/1" "ec_alength" "aset/3" "ec_aset" "byte-array/1" "ec_byte_array"
   "map/1" "ec_map1" "filter/1" "ec_filter1" "comp/2" "ec_comp2" "make-variadic-fn/2" "ec_make_variadic_fn"
   "vs.core/rt-dyn/2" "ec_rt_dyn"
   "concat/3" "ec_concat3" "keep-indexed/2" "ec_keep_indexed" "reduce/2" "ec_reduce2" "into/3" "ec_into3"
   "sort/2" "ec_sort2" "sort-by/2" "ec_sort_by2" "sort-by/3" "ec_sort_by3" "doall/1" "ec_doall" "dorun/1" "ec_dorun"
   "seq-to-map-for-destructuring/1" "ec_seq_to_map" "rseq/1" "ec_rseq"
   "vs.core/prog-h-throwable/2" "ec_throwable" "vs.interop/construct/1" "ec_construct1" "vs.interop/construct/2" "ec_construct2"
   "vs.interop/instance-of?/2" "ec_instance_of" "vs.core/prog-h-type-object/1" "ec_type_object"
   ;; str where a Java-marked namespace routes it (analyzer.vs java-core-name): each argument's toString — an eve-core
   ;; value's is str's
   "vs.interop/java-str/1" "ec_str1" "vs.interop/java-str/2" "ec_str2" "vs.interop/java-str/3" "ec_str3"
   "vs.interop/java-str/4" "ec_str4" "vs.interop/java-str/5" "ec_str5" "vs.interop/java-str/6" "ec_str6"
   "vs.interop/java-str/7" "ec_str7" "vs.interop/java-str/8" "ec_str8"
   "eve.crypto/sha256/1" "ec_crypto_sha256" "eve.crypto/xxh3-128/1" "ec_crypto_xxh3_128"})

;; ── the selection: which records go in, under which kernel names ────────────────────────────────────────────────

(defn- reachable
  "the names (defs) and cids (closures) of mods the roots reach through the records' leaves"
  [mods roots]
  (let [by (into {} (map (fn [r] [(:name r) r]) mods))]
    (loop [todo (vec roots) seen #{}]
      (if (empty? todo)
        seen
        (let [x (peek todo) todo (pop todo)]
          (if (or (contains? seen x) (nil? (get by x)))
            (recur todo seen)
            (recur (into todo (filter (fn [l] (and (get by l) (not (contains? seen l)))) (vals (:leaves (get by x)))))
                   (conj seen x))))))))

(defn select
  "the run's plan over the records: {:mods [{:k :kind :kn :ns :leaves} …] :kn {qualified-name kernel-name} :vars #{…}
   :clo-index {cid index} :entries [{:fn :capc :argc} …]} — every fn def and value def of a target namespace not left
   out, every closure its forms lifted (by form: a lifted closure's record shares its owner's form number)"
  [rs targets omits roots]
  (let [recs (:recs rs) clos (:clos rs)
        owner (reduce (fn [m r] (if (and (def-kind? r) (not (clo-name? (:name r))))
                                  (assoc m (:form r) (:name r)) m))
                      {} recs)
        kept? (fn [nm] (and nm (contains? targets (ns-of nm)) (not (contains? omits nm))))
        mods (reduce (fn [acc r]
                       (let [nm (:name r)]
                         (cond
                           (not (def-kind? r)) acc
                           (clo-name? nm)
                           (let [o (get owner (:form r))]
                             (if (kept? o)
                               (conj acc (assoc r :ns (ns-of o) :kn (kname (ns-of o) (str/replace nm "clo-" "clo_")) :clo true))
                               acc))
                           (kept? nm) (conj acc (assoc r :ns (ns-of nm) :kn (kname (ns-of nm) (short-of nm))))
                           :else acc)))
                     [] recs)
        ;; a name defined twice is the later definition ((declare band) … (defn band …)): Clojure's def replaces the var
        last-k (reduce (fn [m r] (if (:clo r) m (assoc m (:name r) (:k r)))) {} mods)
        mods (vec (filter (fn [r] (or (:clo r) (= (:k r) (get last-k (:name r))))) mods))
        mods (if (empty? roots) mods (let [seen (reachable mods roots)] (vec (filter (fn [r] (contains? seen (:name r))) mods))))
        clo-mods (filter :clo mods)
        clo-index (into {} (map-indexed (fn [i r] [(:name r) i]) clo-mods))
        entries (mapv (fn [r] (let [[capc argc] (or (get clos (:name r))
                                                     (throw (ex-info (str "eve-kernel: " (:name r) " has no closure row") {})))]
                                {:fn (:kn r) :capc capc :argc argc}))
                      clo-mods)]
    {:mods mods
     :kn (into {} (map (fn [r] [(:name r) (:kn r)]) (remove :clo mods)))
     :vars (set (map :name (filter (fn [r] (= 2 (:kind r))) mods)))
     :clo-index clo-index
     :entries entries}))

(defn- wat-arity
  "the parameter count of the module's $entry, read off its WAT signature line (no parse)"
  [dir k]
  (let [t (slurp (str dir "/m" k ".wat"))
        i (str/index-of t "(func $$entry")
        e (str/index-of t "\n" i)
        line (subs t i e)]
    (loop [j 0 n 0]
      (let [x (str/index-of line "(param " j)]
        (if (nil? x) n (recur (inc x) (inc n)))))))

(defn with-fn-values
  "the plan with one dispatch entry a kept fn def taken as a value (make-fn-value), after the closures: every kept fn
   def has one, so a def's index is fixed by the records alone and every process of the run agrees on it"
  [plan dir]
  (let [defs (filter (fn [r] (and (= 1 (:kind r)) (not (:clo r)))) (:mods plan))
        base (count (:entries plan))]
    (assoc plan
           :fnvals (into {} (map-indexed (fn [i r] [(:name r) (+ base i)]) defs))
           :entries (into (:entries plan) (map (fn [r] {:fn (:kn r) :capc 0 :argc (wat-arity dir (:k r))}) defs)))))

;; ── THE REWRITE ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- dcall? [h] (and (symbol? h) (= (namespace h) "u") (re-matches #"d[0-9]" (name h))))
(defn- mint? [h] (and (symbol? h) (= (namespace h) "u") (re-matches #"C[0-9]" (name h))))
(defn- leg? [h] (and (symbol? h) (contains? #{"u" "h" "k" "r"} (namespace h))))

(defn- leaf-str [leaves x who]
  (or (and (number? x) (get leaves x))
      (throw (ex-info (str "eve-kernel: " who ": operand " (pr-str x) " is no leaf of the module") {}))))

;; each module's [params body…], read once
(def entries-read (atom {}))

;; ── a leaf held as data: the value the link would make of it ──────────────────────────────────────────────────

;; an eve-core function's name → its core-fn id (eve_core.vs ec_cfn: what a core fn taken as a value calls by arity)
(def core-fn-table
  {"str" 1 "concat" 2 "conj" 3 "into" 4 "mapv" 5 "vs.core/char-count" 6 "count" 6 "vs.core/num-add" 7 "+" 7
   "vs.core/num-equals" 8 "=" 8 "vs.core/num-lt" 9 "<" 9 "vs.core/num-mul" 10 "*" 10 "vs.core/num-quot" 11 "quot" 11
   "identity" 12 "vec" 13 "first" 14 "second" 15 "vs.core/num-sub" 16 "-" 16 "list" 17 "vector" 18
   ;; KE-1
   "vs.core/num-inc" 19 "inc" 19 "vs.core/num-dec" 20 "dec" 20 "vs.core/num-odd?" 21 "odd?" 21
   "vs.core/num-even?" 22 "even?" 22 "rest" 23 "next" 24 "seq" 25 "vs.core/num-gt" 26 ">" 26})

;; the constants the module being read holds: getter name → its forms (a run of `forms` writes them beside its forms)
(def consts (atom {}))

(defn- fnv32
  "FNV-1a 32-bit of the byte string s, as 8 hex digits"
  [s]
  (let [h (loop [i 0 h 2166136261]
            (if (< i (.-length s)) (recur (inc i) (bit-and (* (bit-xor h (.charCodeAt s i)) 16777619) 4294967295)) h))
        d "0123456789abcdef"]
    (apply str (map (fn [k] (subs d (bit-and (bit-shift-right h (* 4 (- 7 k))) 15) (inc (bit-and (bit-shift-right h (* 4 (- 7 k))) 15)))) (range 8)))))

(defn- utf8-unit
  "the char a char literal's leaf names: its UTF-8 bytes from byte 1 (.charCodeAt and .-length read bytes in every
   namespace) decoded — one, two or three bytes, as Clojure's char is one UTF-16 unit; 0 for any other count"
  [l]
  (let [n (dec (.-length l)) b (fn [k] (.charCodeAt l k))]
    (cond (and (= n 1) (< (b 1) 128)) (b 1)
          (= n 2) (bit-or (bit-shift-left (bit-and (b 1) 31) 6) (bit-and (b 2) 63))
          (= n 3) (bit-or (bit-shift-left (bit-and (b 1) 15) 12) (bit-shift-left (bit-and (b 2) 63) 6) (bit-and (b 3) 63))
          :else 0)))

(defn- const-forms
  "the forms of a constant's cached getter: a kernel block of kind (ec_kw_new / ec_sym_new / ec_str_new) holding text's
   bytes (a leaf's text is its UTF-8 bytes: .charCodeAt reads a byte and .-length counts them, in every namespace)"
  [nm g ctor text]
  [(list 'wasm/global g {:mut :i32} 0)
   (list 'wasm/defn nm []
         (list 'wasm/let ['v 0]
               (list 'wasm/set! 'v (list 'wasm/global-get g))
               (apply list 'wasm/when (list 'wasm/zero? 'v)
                      (concat [(list 'wasm/set! 'v (list ctor (.-length text)))]
                              (map (fn [j] (list 'wasm/i32-store8 (list 'wasm/+ 'v (+ 24 j)) (.charCodeAt text j))) (range (.-length text)))
                              [(list 'wasm/global-set g 'v)]))
               'v))])

;; the names a run's forms reach that have no kernel function: each refusal is recorded and the run goes on, so one
;; run of a batch names every one (a refused call is written as unreachable; `forms` fails when any was recorded)
(def refusals (atom []))
(defn- refuse [msg] (swap! refusals conj msg) (list 'wasm/unreachable))

(defn data-value
  "the form a leaf string held as data becomes (above)"
  [plan l who]
  (cond
    (and (> (.-length l) 1) (= (.charCodeAt l 0) 2) (= (.charCodeAt l 1) 58))      ;; \x02: — a keyword literal
    (let [text (.slice l 1) h (fnv32 text) nm (symbol (str "ec_k_" h))]
      (swap! consts assoc nm (const-forms nm (symbol (str "ThreadUnsafe_EC_K_" h)) 'ec_kw_new text))
      (list nm))
    ;; \x04c — a char literal (jit_wasm.vs -w1-lit-mark: the char's UTF-8 bytes after the mark): the codec's CHLF block
    (and (> (.-length l) 1) (= (.charCodeAt l 0) 4) (pos? (utf8-unit l))) (list 'ec_char_new (utf8-unit l))
    (get (:fnvals plan) l) (list 'ec_clo0 (get (:fnvals plan) l))
    ;; \x03… — a string literal whose first byte is a mark, escaped: the string past the 0x03
    (and (> (.-length l) 1) (= (.charCodeAt l 0) 3))
    (let [text (.slice l 1) h (fnv32 text) nm (symbol (str "ec_s_" h))]
      (swap! consts assoc nm (const-forms nm (symbol (str "ThreadUnsafe_EC_S_" h)) 'ec_str_new text))
      (list nm))
    ;; \x01… — a symbol literal: its block's own payload, the lead byte 0x01 (string.vs SYMBOL_LEAD_BYTE) then the name
    (and (> (.-length l) 1) (= (.charCodeAt l 0) 1))
    (let [h (fnv32 l) nm (symbol (str "ec_y_" h))]
      (swap! consts assoc nm (const-forms nm (symbol (str "ThreadUnsafe_EC_Y_" h)) 'ec_sym_new l))
      (list nm))
    ;; a lead byte (a symbol's 0x01, -w1-lit-mark's 0x02 0x03 0x04) with no text of its kind; any other is a string's own
    (and (> (.-length l) 0) (contains? #{1 2 3 4} (.charCodeAt l 0)))
    (refuse (str who " holds the leaf " (pr-str l) " as data: no value for its kind"))
    :else
    (let [h (fnv32 l) nm (symbol (str "ec_s_" h))]
      (swap! consts assoc nm (const-forms nm (symbol (str "ThreadUnsafe_EC_S_" h)) 'ec_str_new l))
      (list nm))))


(defn rewrite
  "the module form f with every leg, direct call, closure mint, var read and fn value named"
  [f leaves plan who]
  (cond
    (seq? f)
    (let [h (first f) args (rest f)
          rw (fn [x] (rewrite x leaves plan who))]
      (cond
        (dcall? h)
        (let [nm (leaf-str leaves (last f) who)
              as (butlast args)
              argc (count as)]
          (cond
            (= nm "lookup-value")
            (let [v (leaf-str leaves (first as) who)]
              (cond
                (contains? (:vars plan) v) (list (symbol (get (:kn plan) v)))
                (get (:fnvals plan) v) (list 'ec_clo0 (get (:fnvals plan) v))   ;; a kept fn def read as a var: its fn value
                (contains? core-fn-table v) (list 'ec_cfn (get core-fn-table v))   ;; an eve-core fn read as a var
                :else (refuse (str who " reads " v ", no value def of the run"))))
            (= nm "make-fn-value")
            (let [d (leaf-str leaves (first as) who)]
              (when-not (get (:kn plan) d)
                (throw (ex-info (str "eve-kernel: " who " takes " d " as a value, no fn def of the run") {})))
              (list 'ec_clo0 (get (:fnvals plan) d)))
            (get (:kn plan) nm) (apply list (symbol (get (:kn plan) nm)) (map rw as))
            (contains? callee-table (str nm "/" argc)) (apply list (symbol (get callee-table (str nm "/" argc))) (map rw as))
            :else (refuse (str who " calls " nm "/" argc ": no kernel function (eve-core's callee-table)"))))
        (mint? h)
        (let [cid (leaf-str leaves (first args) who)
              i (or (get (:clo-index plan) cid)
                    (throw (ex-info (str "eve-kernel: " who " mints " cid ", no closure of the run") {})))]
          (apply list (symbol (str "ec_clo" (subs (name h) 1))) i (map rw (rest args))))
        (leg? h)
        (let [k (get leg-table (str h))]
          (if (nil? k)
            (refuse (str who " calls the leg " h ": no eve-core function (leg-table)"))
            (apply list (symbol k) (map rw args))))
        :else (apply list (map rw f))))
    (vector? f) (mapv (fn [x] (rewrite x leaves plan who)) f)
    (map? f) (into {} (map (fn [[k v]] [k (rewrite v leaves plan who)]) f))
    (and (number? f) (get leaves f)) (data-value plan (get leaves f) who)
    :else f))

(defn entry-of
  "[params body…] of the module's `$entry` defn, read back by vs.wasm.parse/wat->vs-raw from <dir>/m<k>.wat"
  [dir k who]
  (or (get @entries-read k)
      (let [m (try (p/wat->vs-raw (slurp (str dir "/m" k ".wat")))
                   (catch Exception e (throw (ex-info (str "eve-kernel: " who " (m" k ".wat): " (ex-message e)) {}))))
            ds (filter (fn [x] (and (seq? x) (= (first x) 'wasm/defn))) m)]
        (when-not (= 1 (count ds)) (throw (ex-info (str "eve-kernel: " who "'s module holds " (count ds) " functions, not 1") {})))
        (let [[_ _ & more] (first ds)
              more (if (map? (first more)) (rest more) more)
              e [(first more) (rest more)]]
          (swap! entries-read assoc k e)
          e))))

(defn kernel-forms
  "the kernel forms of one selected module: its defn (and a value def's reader and global)"
  [dir plan r]
  (let [who (:name r)
        [params body] (entry-of dir (:k r) who)
        body (map (fn [x] (rewrite x (:leaves r) plan who)) body)]
    (if (= 2 (:kind r))
      (let [g (symbol (str "ThreadUnsafe_EC_V_" (:kn r))) init (symbol (str (:kn r) "__init"))]
        [(list 'wasm/global g {:mut :i32} 0)
         (apply list 'wasm/defn init params body)
         (list 'wasm/defn (symbol (:kn r)) []
               (list 'wasm/let ['v 0]
                     (list 'wasm/set! 'v (list 'wasm/global-get g))
                     (list 'wasm/when (list 'wasm/zero? 'v)
                           (list 'wasm/set! 'v (list init))
                           (list 'wasm/global-set g 'v))
                     'v))])
      [(apply list 'wasm/defn (symbol (:kn r)) params body)])))

(defn dispatch-forms
  "ec_dispatch0 … ec_dispatch3: a closure of index i (its block's word @+4) calls entry i's function, the closure's
   captures first, then the args; an index no entry of this arity serves traps"
  [entries]
  (mapv (fn [k]
          (let [as (mapv (fn [j] (symbol (str "a" j))) (range k))
                arms (loop [i 0 out []]
                       (if (< i (count entries))
                         (let [e (nth entries i)]
                           (recur (inc i)
                                  (if (= k (:argc e))
                                    (conj out (list 'wasm/when (list 'wasm/= 'i i)
                                                    (list 'wasm/return
                                                          (apply list (symbol (:fn e))
                                                                 (concat (map (fn [c] (list 'ec_clo_cap 'f c)) (range (:capc e))) as)))))
                                    out)))
                         out))]
            (list 'wasm/defn (symbol (str "ec_dispatch" k)) (into ['f] as)
                  (apply list 'wasm/let ['i 0]
                         (list 'wasm/set! 'i (list 'ec_clo_idx 'f))
                         (concat arms ['(wasm/unreachable)])))))
        (range 4)))

(defn- form-text [f] (str "    " (pr-str f)))

(let [[mode dir targets-arg omit-arg roots-arg a4 a5 a6] *command-line-args*
      targets (set (str/split targets-arg #","))
      omits (if (and omit-arg (not= omit-arg "-")) (set (str/split omit-arg #",")) #{})
      roots (if (and roots-arg (not= roots-arg "-")) (str/split roots-arg #",") [])
      plan (with-fn-values (select (read-records dir) targets omits roots) dir)
      mods (:mods plan)]
  (cond
    (= mode "plan")
    (doseq [r mods] (println (:k r)))
    (= mode "forms")
    (let [ks (set (map (fn [x] (long (js/parseInt x 10))) (str/split a4 #",")))]
      (doseq [r mods]
        (when (contains? ks (:k r))
          (reset! consts {})
          (spit (str a5 "/f" (:k r) ".vs") (str (str/join "\n" (map form-text (kernel-forms dir plan r))) "\n"))
          (spit (str a5 "/c" (:k r) ".vs")
                (apply str (map (fn [nm] (str (str/join "\n" (map form-text (get @consts nm))) "\n")) (sort (keys @consts)))))))
      (when (seq @refusals)
        (doseq [m (distinct @refusals)] (println "eve-kernel:" m))
        (throw (ex-info (str "eve-kernel: " (count (distinct @refusals)) " refusals") {})))
      (println "forms" (count ks)))
    (= mode "module")
    (let [body (apply str (map (fn [r] (slurp (str a4 "/f" (:k r) ".vs"))) mods))
          ;; every constant once: a constant's two lines (its global, its getter) are the same text in every module
          clines (reduce (fn [acc r] (into acc (remove str/blank? (str/split-lines (slurp (str a4 "/c" (:k r) ".vs"))))))
                         [] mods)
          clines (loop [ls clines seen #{} out []]
                   (if (empty? ls) out
                     (let [l (first ls)] (recur (rest ls) (conj seen l) (if (contains? seen l) out (conj out l))))))
          body (str body (apply str (map (fn [l] (str l "\n")) clines)))
          text (str ";; GENERATED by vs/toolchain/eve-kernel — the kernel defns of " targets-arg
                    (if (seq roots) (str " reached from " (str/join ", " roots)) "")
                    ", from `valuescript.wasm compile pair`'s modules (" (count mods) "; "
                    (count (:entries plan)) " dispatch entries)\n"
                    (if (seq omits) (str ";; left out: " (str/join ", " (sort omits)) "\n") "")
                    ";; each module's $entry read back by vs.wasm.parse/wat->vs-raw, renamed, its legs and callees named\n"
                    ";; (eve-kernel.vs THE REWRITE). Do not edit: regenerate.\n\n"
                    "(ns " a6 " {:vs/lang true})\n\n(def body\n  '[\n"
                    body
                    (str/join "\n" (map form-text (dispatch-forms (:entries plan))))
                    "\n   ])\n")]
      (spit a5 text)
      (println "wrote" a5 (count mods) "modules" (count (:entries plan)) "dispatch entries" (.-length text) "bytes"))
    :else (throw (ex-info (str "eve-kernel: unknown mode " mode) {:mode mode}))))
