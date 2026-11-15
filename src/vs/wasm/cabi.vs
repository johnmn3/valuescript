(ns vs.wasm.cabi
  "vs.wasm.cabi — the Component Model's Canonical ABI, as the host side of a call into a core module's export: W6's
   marshaling (docs/vs-wasm-interop/phase-w6-shared-memory.md W6.c / W6.d) under W7's bindings
   (phase-w7-require-wit.md W7.c / W7.d). The rules are the Canonical ABI's (component-model CanonicalABI.md,
   `canon lift` from the caller's side): sizes and alignments, flattening (MAX_FLAT_PARAMS 16, MAX_FLAT_RESULTS 1),
   UTF-8 strings and lists allocated through the module's `cabi_realloc`, a result wider than one flat value read
   through the pointer the export returns, and the export's `cabi_post_<name>` called once the result is read.

   A WIT type is data:
     :bool :u8 :u16 :u32 :u64 :s8 :s16 :s32 :s64 :f32 :f64 :char :string
     [:list T] [:option T] [:result T E] (T or E nil for `_`) [:tuple [T …]] [:record [[:field T] …]]
     [:variant [[:case T-or-nil] …]] [:enum [:a …]] [:flags [:a …]]
   A function is {:name \"f\" :params [T …] :result T-or-nil}.

   The VS value of each (W7.b): bool a boolean · integers a long (u64 past 2^63 a bigint) · floats a double · char a
   char · string a string · list and tuple a vector · record a map of keyword fields · variant [:case payload] or
   [:case] · enum a keyword · flags a set of keywords · option nil or the value · result [:ok v] or [:err e] — except a
   function's own result<T, E>, which answers v and throws its err payload as (ex-info … {:tag :err :payload e}).

   The module is reached through OPS, a map of functions over its memory and its allocator (make-ops): the loads
   :load-u8 :load-s8 :load-u16 :load-s16 :load-i32 :load-f32 :load-f64, the stores :store-u8 :store-u16 :store-i32
   :store-f32 :store-f64, and :realloc (old-ptr old-size align new-size -> ptr). A 64-bit integer crosses memory as two
   32-bit halves and a value crosses the store accessors as a signed 32-bit integer, so no i64 and no unsigned value
   rides a boxed boundary it would be narrowed at. A USER namespace (vs/docs/semantics.md: no {:vs/lang true}), for
   Clojure's numeric tower — 64-bit bit operations, longs, bigints past them; `.-length` and `.charCodeAt` stay the byte
   view in every namespace. Solution code (rule 16): no host interop.")

;; ── integers ──────────────────────────────────────────────────────────────────────────────────────────────

(def two32 4294967296)
(def two63 9223372036854775808N)
(def two64 18446744073709551616N)

(defn u32 "x's low 32 bits, unsigned" [x] (bit-and x 0xffffffff))
(defn s32 "x's low 32 bits, signed" [x] (let [u (bit-and x 0xffffffff)] (if (>= u 2147483648) (- u two32) u)))
(defn u16 [x] (bit-and x 0xffff))
(defn s16 [x] (let [u (bit-and x 0xffff)] (if (>= u 32768) (- u 65536) u)))
(defn u8 [x] (bit-and x 0xff))
(defn s8 [x] (let [u (bit-and x 0xff)] (if (>= u 128) (- u 256) u)))

(defn s64-of-halves "the signed 64-bit integer of two 32-bit halves" [lo hi]
  (+ (u32 lo) (bit-shift-left (s32 hi) 32)))

(defn u64-of-s64 "an i64 read as unsigned (a bigint past 2^63)" [v]
  (if (< v 0) (+' v two64) v))

(defn s64-of-u64 "a u64 value (a long, or a bigint past 2^63) as the signed i64 of its bits" [v]
  (if (>= v two63) (long (- v two64)) (long v)))

(defn halves "the [lo hi] signed 32-bit halves of an i64 value" [v]
  (let [v (s64-of-u64 v)]
    [(s32 v) (s32 (bit-shift-right v 32))]))

;; ── float bits (a joined flat slot carries a float's bits in an integer, CanonicalABI.md `join`) ────────────

(defn- pow2 "2^k as a double, exact over the f64 exponent range" [k]
  (if (>= k 0)
    (loop [r 1.0 k k] (if (= k 0) r (recur (* r 2.0) (- k 1))))
    (loop [r 1.0 k k] (if (= k 0) r (recur (* r 0.5) (+ k 1))))))

(defn- exponent-of "e with 2^e <= a < 2^(e+1), for a positive finite a" [a]
  (if (>= a 1.0)
    (loop [e 0 p 2.0] (if (< a p) e (recur (+ e 1) (* p 2.0))))
    (loop [e -1 p 0.5] (if (>= a p) e (recur (- e 1) (* p 0.5))))))

(defn- nan? [x] (not (= x x)))
(defn- inf? [x] (and (= x x) (or (> x 1.7976931348623157E308) (< x -1.7976931348623157E308))))

(defn- round-half-even [y]
  (let [f (long y) d (- y f)]
    (cond (> d 0.5) (+ f 1)
          (< d 0.5) f
          (= 0 (rem f 2)) f
          :else (+ f 1))))

(defn bits32->float "the f32 whose IEEE-754 bits are b (as a double)" [b]
  (let [b (u32 b)
        sign (if (>= b 2147483648) -1.0 1.0)
        e (bit-and (unsigned-bit-shift-right b 23) 0xff)
        m (bit-and b 0x7fffff)]
    (cond (= e 255) (if (= m 0) (* sign (/ 1.0 0.0)) (/ 0.0 0.0))
          (= e 0) (* sign m (pow2 -149))
          :else (* sign (+ 1.0 (* m (pow2 -23))) (pow2 (- e 127))))))

(defn float->bits32 "the IEEE-754 bits of x rounded to f32 (NaN as 0x7fc00000)" [x]
  (cond
    (nan? x) 0x7fc00000
    (inf? x) (if (> x 0) 0x7f800000 0xff800000)
    (= x 0) 0
    :else
    (let [sign (if (< x 0) 0x80000000 0)
          a (if (< x 0) (- x) x)
          e (exponent-of a)]
      (if (< e -126)
        (let [m (round-half-even (* a (pow2 149)))]
          (bit-or sign (if (>= m 0x800000) (bit-or 0x800000 (bit-and m 0x7fffff)) m)))
        (let [m (round-half-even (* (- (/ a (pow2 e)) 1.0) 8388608.0))
              [m e] (if (>= m 8388608) [0 (+ e 1)] [m e])]
          (if (> e 127)
            (bit-or sign 0x7f800000)
            (bit-or sign (bit-shift-left (+ e 127) 23) m)))))))

(defn bits64->double "the f64 whose IEEE-754 bits are the i64 v" [v]
  (let [v (s64-of-u64 v)
        sign (if (< v 0) -1.0 1.0)
        e (bit-and (bit-shift-right v 52) 0x7ff)
        m (bit-and v 0xfffffffffffff)]
    (cond (= e 2047) (if (= m 0) (* sign (/ 1.0 0.0)) (/ 0.0 0.0))
          (= e 0) (* sign (* m (pow2 -537)) (pow2 -537))
          :else (* sign (+ 1.0 (* m (pow2 -52))) (pow2 (- e 1023))))))

(defn double->bits64 "the IEEE-754 bits of x as a signed i64 (NaN as 0x7ff8000000000000)" [x]
  (cond
    (nan? x) 9221120237041090560
    (inf? x) (if (> x 0) 9218868437227405312 -4503599627370496)
    (= x 0) 0
    :else
    (let [neg (< x 0)
          a (if neg (- x) x)
          e (exponent-of a)
          bits (if (< e -1022)
                 (long (* (* a (pow2 537)) (pow2 537)))
                 (bit-or (bit-shift-left (+ e 1023) 52) (long (* (- (/ a (pow2 e)) 1.0) 4503599627370496.0))))]
      (if neg (bit-or bits (bit-shift-left 1 63)) bits))))

;; ── types ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn kind "a type's kind: the keyword itself, or the head of a compound" [t] (if (keyword? t) t (first t)))

(defn- cases-of
  "a variant-shaped type's cases as [[name payload-type-or-nil] …]: variant, enum, option (none, some), result
   (ok, err)"
  [t]
  (case (kind t)
    :variant (second t)
    :enum (mapv (fn [k] [k nil]) (second t))
    :option [[:none nil] [:some (second t)]]
    :result [[:ok (nth t 1)] [:err (nth t 2)]]))

(defn- field-types [t]
  (case (kind t)
    :record (mapv second (second t))
    :tuple (vec (second t))))

(defn align-to [p a] (* (quot (+ p (- a 1)) a) a))

(defn disc-size "the discriminant's byte size for n cases" [n] (cond (<= n 256) 1 (<= n 65536) 2 :else 4))

(defn flag-words "the 32-bit words a flags type of n labels flattens to" [n] (quot (+ n 31) 32))

(declare size-align)

(defn record-layout
  "[offsets size align] of fields laid out in order (a record's, a tuple's, a parameter list's)"
  [ts]
  (loop [ts (seq ts) off 0 mx 1 offs []]
    (if ts
      (let [[s a] (size-align (first ts))
            o (align-to off a)]
        (recur (next ts) (+ o s) (if (> a mx) a mx) (conj offs o)))
      [offs (align-to off mx) mx])))

(defn variant-layout
  "[disc-size payload-offset size align] of a variant-shaped type"
  [t]
  (let [cs (cases-of t)
        ds (disc-size (count cs))
        sas (keep (fn [[_ pt]] (when pt (size-align pt))) cs)
        pa (reduce (fn [m [_ a]] (if (> a m) a m)) 1 sas)
        ps (reduce (fn [m [s _]] (if (> s m) s m)) 0 sas)
        al (if (> pa ds) pa ds)
        po (align-to ds pa)]
    [ds po (align-to (+ po ps) al) al]))

(defn size-align "[size align] of a type in memory" [t]
  (case (kind t)
    (:bool :u8 :s8) [1 1]
    (:u16 :s16) [2 2]
    (:u32 :s32 :f32 :char) [4 4]
    (:u64 :s64 :f64) [8 8]
    (:string :list) [8 4]
    (:record :tuple) (let [[_ s a] (record-layout (field-types t))] [s a])
    (:variant :enum :option :result) (let [[_ _ s a] (variant-layout t)] [s a])
    :flags (let [n (count (second t))]
             (cond (<= n 8) [1 1] (<= n 16) [2 2] :else [(* 4 (flag-words n)) 4]))
    (throw (ex-info (str "vs.wasm.cabi: unknown WIT type " (pr-str t)) {:wit/type t}))))

(defn- join [a b]
  (cond (= a b) a
        (or (and (= a :i32) (= b :f32)) (and (= a :f32) (= b :i32))) :i32
        :else :i64))

(declare flatten-type)

(defn- variant-flat [t]
  (loop [cs (seq (cases-of t)) flat []]
    (if cs
      (let [[_ pt] (first cs)
            pf (if pt (flatten-type pt) [])]
        (recur (next cs)
               (reduce (fn [acc i]
                         (if (< i (count acc))
                           (assoc acc i (join (nth acc i) (nth pf i)))
                           (conj acc (nth pf i))))
                       flat (range (count pf)))))
      (into [:i32] flat))))

(defn flatten-type "the core value types a type flattens to" [t]
  (case (kind t)
    (:bool :u8 :u16 :u32 :s8 :s16 :s32 :char) [:i32]
    (:u64 :s64) [:i64]
    :f32 [:f32]
    :f64 [:f64]
    (:string :list) [:i32 :i32]
    (:record :tuple) (vec (mapcat flatten-type (field-types t)))
    (:variant :enum :option :result) (variant-flat t)
    :flags (vec (repeat (flag-words (count (second t))) :i32))))

(defn flatten-types [ts] (vec (mapcat flatten-type ts)))

(def max-flat-params 16)
(def max-flat-results 1)

;; ── ops ───────────────────────────────────────────────────────────────────────────────────────────────────

(def op-keys
  [:load-u8 :load-s8 :load-u16 :load-s16 :load-i32 :load-f32 :load-f64
   :store-u8 :store-u16 :store-i32 :store-f32 :store-f64 :realloc])

(defn make-ops
  "the ops map of a module, checked: every key of op-keys present (:realloc may be nil for a module that never
   receives a string or a list; a call that needs it throws, naming it)"
  [m]
  (doseq [k op-keys]
    (when (and (not= k :realloc) (nil? (get m k)))
      (throw (ex-info (str "vs.wasm.cabi/make-ops: missing " k) {:missing k}))))
  m)

(defn- op [ops k] (get ops k))

(defn- realloc! [ops align size]
  (let [r (op ops :realloc)]
    (when (nil? r)
      (throw (ex-info "vs.wasm.cabi: the module exports no cabi_realloc, so a string, a list or a spilled argument list cannot be passed to it"
                      {:missing :cabi_realloc})))
    (if (= size 0) align (u32 (r 0 0 align size)))))

(defn- ld-u8 [ops p] (u8 ((op ops :load-u8) p)))
(defn- ld-u16 [ops p] (u16 ((op ops :load-u16) p)))
(defn- ld-i32 [ops p] ((op ops :load-i32) p))
(defn- ld-u32 [ops p] (u32 ((op ops :load-i32) p)))
(defn- ld-i64 [ops p] (s64-of-halves ((op ops :load-i32) p) ((op ops :load-i32) (+ p 4))))
(defn- st-u8 [ops p v] ((op ops :store-u8) p (s8 v)))
(defn- st-u16 [ops p v] ((op ops :store-u16) p (s16 v)))
(defn- st-i32 [ops p v] ((op ops :store-i32) p (s32 v)))
(defn- st-i64 [ops p v] (let [[lo hi] (halves v)] (st-i32 ops p lo) (st-i32 ops (+ p 4) hi)))

;; ── strings (UTF-8: a VS string's bytes are its UTF-8, vs/docs/abi.md "Bytes") ───────────────────────────────

(defn string-bytes "the UTF-8 bytes of a string, a vector" [s] (mapv (fn [i] (.charCodeAt s i)) (range (.-length s))))

(defn bytes->string "the string of a seq of UTF-8 byte values" [bs]
  (let [n (count bs)]
    (if (= n 0)
      ""
      (let [buf (__vs-rt-strleaf n)]
        (reduce (fn [p b] (__vs-rt-strput buf p (vs.core/byte b))) 0 bs)
        (vs.core/rt-strleaf-done buf)))))   ;; V17: sealed by its builder

(defn- store-string! [ops s]
  (when-not (string? s)
    (throw (ex-info (str "vs.wasm.cabi: expected a string, got " (pr-str s)) {:wit/type :string :value s})))
  (let [n (.-length s)
        p (realloc! ops 1 n)]
    (loop [i 0] (when (< i n) (st-u8 ops (+ p i) (.charCodeAt s i)) (recur (+ i 1))))
    [p n]))

(defn- load-string [ops p n]
  (bytes->string (mapv (fn [i] (ld-u8 ops (+ p i))) (range n))))

;; ── values: store into / load from memory ────────────────────────────────────────────────────────────────

(declare store! load-val lower-flat lift-flat)

(defn- case-index [t v]
  (let [cs (cases-of t)
        tag (cond (keyword? v) v
                  (and (sequential? v) (keyword? (first v))) (first v)
                  :else nil)
        i (first (keep-indexed (fn [i [k _]] (when (= k tag) i)) cs))]
    (when (nil? i)
      (throw (ex-info (str "vs.wasm.cabi: " (pr-str v) " is no case of " (pr-str t)) {:wit/type t :value v})))
    i))

(defn- variant-case
  "[case-index payload] of a VS value for a variant-shaped type"
  [t v]
  (case (kind t)
    :option (if (nil? v) [0 nil] [1 v])
    :enum [(case-index t v) nil]
    (let [i (case-index t v)] [i (when (sequential? v) (second v))])))

(defn- variant-value
  "the VS value of case i with payload x"
  [t i x]
  (let [[k pt] (nth (cases-of t) i)]
    (case (kind t)
      :option (if (= i 0) nil x)
      :enum k
      :result [k x]
      (if pt [k x] [k]))))

(defn- flag-set->words [t v]
  (let [labels (second t)
        n (count labels)
        s (set v)]
    (doseq [x s]
      (when-not (some (fn [l] (= l x)) labels)
        (throw (ex-info (str "vs.wasm.cabi: " (pr-str x) " is no flag of " (pr-str t)) {:wit/type t :value v}))))
    (reduce (fn [ws i]
              (if (contains? s (nth labels i))
                (update ws (quot i 32) (fn [w] (bit-or w (bit-shift-left 1 (rem i 32)))))
                ws))
            (vec (repeat (flag-words n) 0))
            (range n))))

(defn- words->flag-set [t ws]
  (let [labels (second t)]
    (set (keep (fn [i] (when (not= 0 (bit-and (nth ws (quot i 32)) (bit-shift-left 1 (rem i 32))))
                         (nth labels i)))
               (range (count labels))))))

(defn- char-code [v]
  (cond (char? v) (int v)
        (integer? v) v
        (and (string? v) (= 1 (count (seq v)))) (int (first (seq v)))
        :else (throw (ex-info (str "vs.wasm.cabi: expected a char, got " (pr-str v)) {:wit/type :char :value v}))))

(defn- check-int [t v lo hi]
  (when-not (integer? v)
    (throw (ex-info (str "vs.wasm.cabi: expected an integer for " t ", got " (pr-str v)) {:wit/type t :value v})))
  (when (or (< v lo) (> v hi))
    (throw (ex-info (str "vs.wasm.cabi: " v " is out of range for " t) {:wit/type t :value v})))
  v)

(defn- int-range [t]
  (case t
    :u8 [0 255] :s8 [-128 127] :u16 [0 65535] :s16 [-32768 32767]
    :u32 [0 4294967295] :s32 [-2147483648 2147483647]
    :u64 [0 18446744073709551615N] :s64 [-9223372036854775808 9223372036854775807]))

(defn- as-int [t v] (let [[lo hi] (int-range t)] (check-int t v lo hi)))

(defn- as-num [t v]
  (when-not (number? v)
    (throw (ex-info (str "vs.wasm.cabi: expected a number for " t ", got " (pr-str v)) {:wit/type t :value v})))
  (double v))

(defn- elems [t v]
  (cond (and (string? v) (= :u8 (second t))) (string-bytes v)
        (or (nil? v) (sequential? v) (set? v)) (vec v)
        :else (throw (ex-info (str "vs.wasm.cabi: expected a sequence for " (pr-str t) ", got " (pr-str v))
                              {:wit/type t :value v}))))

(defn- store-list! [ops t v]
  (let [xs (elems t v)
        et (second t)
        [es ea] (size-align et)
        n (count xs)
        p (realloc! ops ea (* n es))]
    (loop [i 0] (when (< i n) (store! ops et (nth xs i) (+ p (* i es))) (recur (+ i 1))))
    [p n]))

(defn- record-values [t v]
  (case (kind t)
    :record (mapv (fn [[k _]]
                    (when-not (and (map? v) (contains? v k))
                      (throw (ex-info (str "vs.wasm.cabi: record " (pr-str v) " has no field " k) {:wit/type t :value v})))
                    (get v k))
                  (second t))
    :tuple (do (when-not (and (sequential? v) (= (count v) (count (second t))))
                 (throw (ex-info (str "vs.wasm.cabi: expected a " (count (second t)) "-tuple, got " (pr-str v))
                                 {:wit/type t :value v})))
               (vec v))))

(defn- fields-value [t xs]
  (case (kind t)
    :record (zipmap (mapv first (second t)) xs)
    :tuple (vec xs)))

(defn store!
  "writes value v of type t at p of the module's memory"
  [ops t v p]
  (case (kind t)
    :bool (st-u8 ops p (if v 1 0))
    (:u8 :s8) (st-u8 ops p (as-int t v))
    (:u16 :s16) (st-u16 ops p (as-int t v))
    (:u32 :s32) (st-i32 ops p (as-int t v))
    (:u64 :s64) (st-i64 ops p (as-int t v))
    :f32 ((op ops :store-f32) p (as-num t v))
    :f64 ((op ops :store-f64) p (as-num t v))
    :char (st-i32 ops p (char-code v))
    :string (let [[sp n] (store-string! ops v)] (st-i32 ops p sp) (st-i32 ops (+ p 4) n))
    :list (let [[lp n] (store-list! ops t v)] (st-i32 ops p lp) (st-i32 ops (+ p 4) n))
    (:record :tuple) (let [[offs _ _] (record-layout (field-types t))
                           fts (field-types t)
                           xs (record-values t v)]
                       (dotimes [i (count fts)] (store! ops (nth fts i) (nth xs i) (+ p (nth offs i)))))
    (:variant :enum :option :result)
      (let [[ds po _ _] (variant-layout t)
            [i x] (variant-case t v)
            pt (second (nth (cases-of t) i))]
        (case ds 1 (st-u8 ops p i) 2 (st-u16 ops p i) (st-i32 ops p i))
        (when pt (store! ops pt x (+ p po))))
    :flags (let [ws (flag-set->words t v)
                 n (count (second t))]
             (cond (<= n 8) (st-u8 ops p (first ws))
                   (<= n 16) (st-u16 ops p (first ws))
                   :else (dotimes [i (count ws)] (st-i32 ops (+ p (* 4 i)) (nth ws i)))))))

(defn load-val
  "the value of type t at p of the module's memory"
  [ops t p]
  (case (kind t)
    :bool (not= 0 (ld-u8 ops p))
    :u8 (ld-u8 ops p)
    :s8 (s8 (ld-u8 ops p))
    :u16 (ld-u16 ops p)
    :s16 (s16 (ld-u16 ops p))
    :u32 (ld-u32 ops p)
    :s32 (s32 (ld-i32 ops p))
    :u64 (u64-of-s64 (ld-i64 ops p))
    :s64 (ld-i64 ops p)
    :f32 ((op ops :load-f32) p)
    :f64 ((op ops :load-f64) p)
    :char (char (ld-u32 ops p))
    :string (load-string ops (ld-u32 ops p) (ld-u32 ops (+ p 4)))
    :list (let [lp (ld-u32 ops p)
                n (ld-u32 ops (+ p 4))
                et (second t)
                [es _] (size-align et)]
            (mapv (fn [i] (load-val ops et (+ lp (* i es)))) (range n)))
    (:record :tuple) (let [[offs _ _] (record-layout (field-types t))
                           fts (field-types t)]
                       (fields-value t (mapv (fn [i] (load-val ops (nth fts i) (+ p (nth offs i)))) (range (count fts)))))
    (:variant :enum :option :result)
      (let [[ds po _ _] (variant-layout t)
            i (case ds 1 (ld-u8 ops p) 2 (ld-u16 ops p) (ld-u32 ops p))
            cs (cases-of t)]
        (when (>= i (count cs))
          (throw (ex-info (str "vs.wasm.cabi: discriminant " i " is out of range for " (pr-str t)) {:wit/type t})))
        (let [pt (second (nth cs i))]
          (variant-value t i (when pt (load-val ops pt (+ p po))))))
    :flags (let [n (count (second t))]
             (words->flag-set t (cond (<= n 8) [(ld-u8 ops p)]
                                      (<= n 16) [(ld-u16 ops p)]
                                      :else (mapv (fn [i] (ld-u32 ops (+ p (* 4 i)))) (range (flag-words n))))))))

;; ── flat values: lowering into, and lifting out of, a core function's params and results ────────────────────

(defn- coerce-in
  "a flat value of core type have, placed in a slot of core type want (the join): its bits carried over"
  [x have want]
  (cond (= have want) x
        (and (= have :f32) (= want :i32)) (s32 (float->bits32 x))
        (and (= have :i32) (= want :i64)) (u32 x)
        (and (= have :f32) (= want :i64)) (float->bits32 x)
        (and (= have :f64) (= want :i64)) (double->bits64 x)
        :else x))

(defn- coerce-out
  "a slot of core type have read back as the payload's core type want"
  [x have want]
  (cond (= have want) x
        (and (= have :i32) (= want :f32)) (bits32->float x)
        (and (= have :i64) (= want :i32)) (s32 x)
        (and (= have :i64) (= want :f32)) (bits32->float (u32 x))
        (and (= have :i64) (= want :f64)) (bits64->double x)
        :else x))

(defn- zero-of [ct] (if (or (= ct :f32) (= ct :f64)) 0.0 0))

(defn lower-flat
  "the flat core values of value v of type t, a vector"
  [ops t v]
  (case (kind t)
    :bool [(if v 1 0)]
    (:u8 :s8 :u16 :s16 :u32 :s32) [(s32 (as-int t v))]
    (:u64 :s64) [(s64-of-u64 (as-int t v))]
    (:f32 :f64) [(as-num t v)]
    :char [(char-code v)]
    :string (store-string! ops v)
    :list (store-list! ops t v)
    (:record :tuple) (let [fts (field-types t) xs (record-values t v)]
                       (vec (mapcat (fn [i] (lower-flat ops (nth fts i) (nth xs i))) (range (count fts)))))
    (:variant :enum :option :result)
      (let [flat (flatten-type t)
            [i x] (variant-case t v)
            pt (second (nth (cases-of t) i))
            pv (if pt (lower-flat ops pt x) [])
            pft (if pt (flatten-type pt) [])
            slots (rest flat)]
        (into [i] (map-indexed (fn [j want]
                                 (if (< j (count pv)) (coerce-in (nth pv j) (nth pft j) want) (zero-of want)))
                               slots)))
    :flags (flag-set->words t v)))

(defn- lift-flat*
  "[value rest-of-vals] of type t lifted from the flat values vals"
  [ops t vals]
  (case (kind t)
    :bool [(not= 0 (first vals)) (rest vals)]
    :u8 [(u8 (first vals)) (rest vals)]
    :s8 [(s8 (first vals)) (rest vals)]
    :u16 [(u16 (first vals)) (rest vals)]
    :s16 [(s16 (first vals)) (rest vals)]
    :u32 [(u32 (first vals)) (rest vals)]
    :s32 [(s32 (first vals)) (rest vals)]
    :u64 [(u64-of-s64 (first vals)) (rest vals)]
    :s64 [(first vals) (rest vals)]
    (:f32 :f64) [(double (first vals)) (rest vals)]
    :char [(char (u32 (first vals))) (rest vals)]
    :string [(load-string ops (u32 (first vals)) (u32 (second vals))) (drop 2 vals)]
    :list (let [lp (u32 (first vals)) n (u32 (second vals)) et (second t) [es _] (size-align et)]
            [(mapv (fn [i] (load-val ops et (+ lp (* i es)))) (range n)) (drop 2 vals)])
    (:record :tuple) (loop [fts (seq (field-types t)) vals vals xs []]
                       (if fts
                         (let [[x r] (lift-flat* ops (first fts) vals)] (recur (next fts) r (conj xs x)))
                         [(fields-value t xs) vals]))
    (:variant :enum :option :result)
      (let [flat (flatten-type t)
            n (count flat)
            i (u32 (first vals))
            cs (cases-of t)
            slots (vec (take (- n 1) (rest vals)))]
        (when (>= i (count cs))
          (throw (ex-info (str "vs.wasm.cabi: discriminant " i " is out of range for " (pr-str t)) {:wit/type t})))
        (let [pt (second (nth cs i))
              pft (if pt (flatten-type pt) [])
              pv (map-indexed (fn [j want] (coerce-out (nth slots j) (nth flat (+ j 1)) want)) pft)
              x (when pt (first (lift-flat* ops pt pv)))]
          [(variant-value t i x) (drop n vals)]))
    :flags (let [k (flag-words (count (second t)))]
             [(words->flag-set t (mapv u32 (take k vals))) (drop k vals)])))

(defn lift-flat "the value of type t lifted from the flat values vals" [ops t vals] (first (lift-flat* ops t vals)))

;; ── the call ──────────────────────────────────────────────────────────────────────────────────────────────

(defn lower-args
  "the core arguments of a call: the flat values of every argument, or — past MAX_FLAT_PARAMS — one pointer to the
   arguments stored as a tuple in memory allocated through :realloc"
  [ops param-types args]
  (if (> (count (flatten-types param-types)) max-flat-params)
    (let [tt [:tuple (vec param-types)]
          [s a] (size-align tt)
          p (realloc! ops a s)]
      (store! ops tt (vec args) p)
      [p])
    (vec (mapcat (fn [i] (lower-flat ops (nth param-types i) (nth args i))) (range (count param-types))))))

(defn lift-result
  "the VS value of a call's core result r (nil when the function has no result): the flat value itself, or — past
   MAX_FLAT_RESULTS — the value read through the pointer r"
  [ops result-type r]
  (cond (nil? result-type) nil
        (> (count (flatten-type result-type)) max-flat-results) (load-val ops result-type (u32 r))
        :else (lift-flat ops result-type [r])))

(defn call-export
  "calls a core export the Canonical ABI's way: args lowered (lower-args), (core-fn flat…) called, its result lifted
   (lift-result), then (post-fn result) when the export has a cabi_post_ (post-fn nil when not). A function's own
   result<T, E> answers T and throws E as (ex-info \"<name>: err\" {:tag :err :payload e})."
  [ops fdesc core-fn post-fn args]
  (let [pts (:params fdesc)
        rt (:result fdesc)]
    (when-not (= (count args) (count pts))
      (throw (ex-info (str (:name fdesc) ": expected " (count pts) " argument(s), got " (count args))
                      {:wit/function (:name fdesc) :args args})))
    (let [r (apply core-fn (lower-args ops pts args))
          v (lift-result ops rt r)]
      (when post-fn (if (nil? rt) (post-fn) (post-fn r)))
      (if (and rt (= :result (kind rt)))
        (if (= :ok (first v))
          (second v)
          (throw (ex-info (str (:name fdesc) ": err") {:tag :err :payload (second v)})))
        v))))

;; ── C conventions (the bindings vs.wasm.recognize generates for a module with no WIT) ───────────────────────────────
;; A module compiled from C, Rust or Go with plain exports takes a string as a pointer to NUL-terminated bytes, a buffer
;; as (pointer, length), and hands out memory through an allocator it exports (malloc / free, alloc / dealloc,
;; cabi_realloc). `alloc` here is a fn of one argument, the byte count, answering a pointer; `release` a fn of the
;; pointer and the byte count (nil when the module exports nothing that frees).

(def c-string-limit 16777216)

(defn c-string!
  "s's UTF-8 bytes and a NUL, written to memory alloc answers for them; the pointer"
  [ops alloc s]
  (when-not (string? s)
    (throw (ex-info (str "vs.wasm.cabi: expected a string, got " (pr-str s)) {:value s})))
  (let [n (.-length s)
        p (u32 (alloc (+ n 1)))]
    (loop [i 0] (when (< i n) (st-u8 ops (+ p i) (.charCodeAt s i)) (recur (+ i 1))))
    (st-u8 ops (+ p n) 0)
    p))

(defn read-c-string
  "the string of the NUL-terminated bytes at p (nil for the null pointer)"
  [ops p]
  (let [p (u32 p)]
    (if (= p 0)
      nil
      (loop [i 0 bs []]
        (let [b (ld-u8 ops (+ p i))]
          (cond (= b 0) (bytes->string bs)
                (>= i c-string-limit) (throw (ex-info "vs.wasm.cabi: no NUL within 16 MiB of a C string" {:ptr p}))
                :else (recur (+ i 1) (conj bs b))))))))

(defn bytes!
  "the bytes of v (a string's UTF-8, or a sequence of byte values), written to memory alloc answers; [pointer length]"
  [ops alloc v]
  (let [bs (if (string? v) (string-bytes v) (vec v))
        n (count bs)
        p (u32 (alloc (if (= n 0) 1 n)))]
    (dotimes [i n] (st-u8 ops (+ p i) (nth bs i)))
    [p n]))

(defn read-bytes "the n bytes at p, a vector" [ops p n] (mapv (fn [i] (ld-u8 ops (+ (u32 p) i))) (range n)))

(defn release!
  "frees what c-string! / bytes! allocated, when the module can (release nil: it cannot, and nothing is freed)"
  [release p n]
  (when release (release p n))
  nil)
