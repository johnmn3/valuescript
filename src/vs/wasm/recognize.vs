(ns vs.wasm.recognize
  "vs.wasm.recognize — interop with a wasm module that ships no WIT and no source (LANE INTEROP-2, capability 1): the
   module's text (`wasm2wat --generate-names --fold-exprs`, as `vs detranspile` reads one) is read by vs.wasm.parse
   (`wat->vs-window :plain`: the best-effort reading, no uplift — a form it cannot lift stays `unknown-op`) and the
   reading is matched against NAMED PATTERNS, each a fact about the module with how it was established:

     :exact     the module carries the pattern as declared structure — an export of that name and that type, a data
                segment's bytes, a function whose whole body is that constant. Nothing is guessed.
     :inferred  a shape read off a function's body — a byte load in a loop that stops at NUL, a length that bounds a
                loop, an allocator's result returned. A heuristic; it says what it saw.

   What no pattern recognizes is reported as a GAP and bound at W5's raw level (`:require-wasm`, every export by its
   core type) — never a guessed signature presented as recovered. The report is data (`recognize`) and text
   (`report-text`); `bindings-source` writes a namespace a program requires: the raw `:require-wasm` with `:bind`
   holding every recovered core signature (so the compiler checks each against the module, as :bind is checked
   today), the report as a value, and a wrapper per export that marshals what was recognized (vs.wasm.cabi's C
   conventions). A user namespace (Clojure's model); the module's text is read in the byte
   view (`.-length`, `.charCodeAt`, `.substring`). Solution code (rule 16): no host interop."
  (:require [vs.wasm.parse :as p]
            [vs.wasm.cabi :as cabi]))

;; ── the module's text: its fields, a func cut to its signature ──────────────────────────────────────────────────
;; vs/toolchain/detranspile-wasm.vs's text walk, in the byte view: a module too large for one reading is read with
;; most of its funcs cut to their signatures.

(defn- code-at [s n i] (if (< i n) (.charCodeAt s i) -1))
(defn- ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13)))
(defn- line-end [s n i] (loop [i i] (if (or (>= i n) (= (.charCodeAt s i) 10)) i (recur (inc i)))))
(defn- block-comment-end [s n i]
  (loop [i (+ i 2) depth 1]
    (let [c (code-at s n i) d (code-at s n (inc i))]
      (cond (< c 0) n
            (and (= c 40) (= d 59)) (recur (+ i 2) (inc depth))
            (and (= c 59) (= d 41)) (if (= depth 1) (+ i 2) (recur (+ i 2) (dec depth)))
            :else (recur (inc i) depth)))))
(defn- string-end [s n i]
  (loop [i (inc i)]
    (let [c (code-at s n i)] (cond (< c 0) n (= c 34) (inc i) (= c 92) (recur (+ i 2)) :else (recur (inc i))))))
(defn- skip-blank [s n i]
  (loop [i i]
    (let [c (code-at s n i) d (code-at s n (inc i))]
      (cond (ws? c) (recur (inc i))
            (and (= c 59) (= d 59)) (recur (line-end s n i))
            (and (= c 40) (= d 59)) (recur (block-comment-end s n i))
            :else i))))
(defn- atom-end [s n i]
  (loop [i i] (let [c (code-at s n i)] (if (or (< c 0) (ws? c) (= c 40) (= c 41) (= c 59) (= c 34)) i (recur (inc i))))))
(defn- form-end [s n i]
  (let [c (code-at s n i)]
    (cond
      (= c 40) (loop [j (inc i) depth 1]
                 (let [c (code-at s n j) d (code-at s n (inc j))]
                   (cond (< c 0) n
                         (= c 34) (recur (string-end s n j) depth)
                         (and (= c 59) (= d 59)) (recur (line-end s n j) depth)
                         (and (= c 40) (= d 59)) (recur (block-comment-end s n j) depth)
                         (= c 40) (recur (inc j) (inc depth))
                         (= c 41) (if (= depth 1) (inc j) (recur (inc j) (dec depth)))
                         :else (recur (inc j) depth))))
      (= c 34) (string-end s n i)
      :else (atom-end s n i))))
(defn- starts? "does s begin with prefix x (bytes)" [s x]
  (and (>= (.-length s) (.-length x)) (= x (.substring s 0 (.-length x)))))
(defn- find-from "the byte index of pat in s at or after i, or -1" [s pat i]
  (let [n (.-length s) m (.-length pat) c0 (.charCodeAt pat 0)]
    (loop [i i]
      (cond (> (+ i m) n) -1
            (and (= c0 (.charCodeAt s i)) (= pat (.substring s i (+ i m)))) i
            :else (recur (inc i))))))
(defn- head-at [s n i]
  (when (= (code-at s n i) 40) (let [j (skip-blank s n (inc i))] (.substring s j (atom-end s n j)))))

(defn module-fields
  "the module's fields as [start end] spans of its text, in order — nil when the text is no module"
  [s]
  (let [n (.-length s) m0 (skip-blank s n 0)]
    (when (= "module" (head-at s n m0))
      (let [close (dec (form-end s n m0))]
        (loop [i (skip-blank s n (atom-end s n (skip-blank s n (inc m0)))) out []]
          (cond (or (>= i close) (= (code-at s n i) 41)) out
                (= (code-at s n i) 36) (recur (skip-blank s n (atom-end s n i)) out)
                :else (let [e (form-end s n i)] (recur (skip-blank s n e) (conj out [i e])))))))))

(def ^:private signature-heads #{"export" "import" "param" "result" "type"})

(defn- signature-of [t]
  (let [n (.-length t)]
    (loop [i (skip-blank t n (atom-end t n (skip-blank t n 1)))]
      (let [c (code-at t n i)]
        (if (or (< c 0) (= c 41))
          t
          (if (or (= c 36) (contains? signature-heads (head-at t n i)))
            (recur (skip-blank t n (form-end t n i)))
            (str (.substring t 0 i) ")")))))))

(defn- dollar-name
  "a func's `$name`, or nil"
  [t]
  (let [n (.-length t) i (skip-blank t n (atom-end t n (skip-blank t n 1)))]
    (when (= (code-at t n i) 36) (.substring t i (atom-end t n i)))))

(defn- text-calls
  "the `$names` a func's text calls (`(call $f …)`, `(return_call $f …)`)"
  [t]
  (let [n (.-length t)]
    (loop [i 0 out #{}]
      (let [j (find-from t "call $" i)]
        (if (< j 0)
          out
          (let [k (+ j 5)] (recur (inc k) (conj out (.substring t k (atom-end t n k))))))))))

(defn- text-exported
  "the `$names` of the funcs the module exports: by an `(export \"x\" (func $f))` field or an inline `(export …)`"
  [s fields]
  (let [n (.-length s)]
    (reduce (fn [acc [a e]]
              (let [h (head-at s n a) t (.substring s a e)]
                (cond (= h "export")
                        (let [k (find-from t "(func " 0)]
                          (if (< k 0) acc
                              (let [q (skip-blank t (.-length t) (+ k 6))] (conj acc (.substring t q (atom-end t (.-length t) q))))))
                      (and (= h "func") (>= (find-from t "(export " 0) 0)) (if-let [nm (dollar-name t)] (conj acc nm) acc)
                      :else acc)))
            #{} fields)))

(defn- window-text [s fields keep? keep-field?]
  (let [n (.-length s)]
    (loop [k 0 fi 0 out []]
      (if (>= k (count fields))
        (str "(module " (apply str (interpose " " out)) ")")
        (let [[a e] (nth fields k) h (head-at s n a) t (.substring s a e)]
          (cond (= h "func") (recur (inc k) (inc fi) (conj out (if (keep? fi) t (signature-of t))))
                (keep-field? h) (recur (inc k) fi (conj out t))
                :else (recur (inc k) fi out)))))))

;; ── the reading ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- defn-form? [x] (and (seq? x) (contains? '#{defn defn- wasm/defn wasm/defn-} (first x))))

(def default-budget
  "bytes of func text read with their bodies: the exports, then what they call (a module past it is read in part, the
   rest reported unread)"
  262144)

(defn read-module
  "the module's text read for recognition: {:items <every module item but the funcs> :funcs [{:name sym :k k :exported?
   bool :params [[sym type] …] :result type :export \"x\"? :body forms-or-nil :bytes n} …] :unread [name …]} — every
   func's signature from one reading with all of them cut, the bodies of the exported funcs and of what they call
   (`depth` calls deep, within `budget` bytes of text) from a second"
  ([wat] (read-module wat {}))
  ([wat {:keys [budget depth] :or {budget default-budget depth 3}}]
   (let [fields (module-fields wat)
         _ (when (nil? fields) (throw (ex-info "vs.wasm.recognize: the text is no module" {})))
         n (.-length wat)
         fspans (filterv (fn [[a _]] (= "func" (head-at wat n a))) fields)
         texts (mapv (fn [[a e]] (.substring wat a e)) fspans)
         names (mapv dollar-name texts)
         by-name (into {} (keep-indexed (fn [k nm] (when nm [nm k])) names))
         exported (text-exported wat fields)
         ;; the funcs to read whole: the exports, then their callees, `depth` levels, while the budget lasts
         want (loop [lvl 0 frontier (keep (fn [x] (get by-name x)) exported) chosen #{} used 0 unread []]
                (if (or (empty? frontier) (> lvl depth))
                  {:keep chosen :unread unread}
                  (let [[chosen used unread next]
                        (reduce (fn [[ch u un nx] k]
                                  (if (contains? ch k)
                                    [ch u un nx]
                                    (let [sz (.-length (nth texts k))]
                                      (if (> (+ u sz) budget)
                                        [ch u (conj un k) nx]
                                        [(conj ch k) (+ u sz) un (into nx (keep (fn [x] (get by-name x)) (text-calls (nth texts k))))]))))
                                [chosen used unread []] frontier)]
                    (recur (inc lvl) next chosen used unread))))
         keep (:keep want)
         sigs (vec (rest (p/wat->vs-window (window-text wat fields (fn [_] false) (fn [_] true)) :plain)))
         needed #{"type" "import" "memory" "global" "table" "tag" "export" "rec"}
         whole (vec (rest (p/wat->vs-window (window-text wat fields (fn [k] (contains? keep k)) (fn [h] (contains? needed h)))
                                            :plain)))
         sig-defns (filterv defn-form? sigs)
         body-defns (filterv defn-form? whole)
         parse-params (fn [v]
                        (loop [xs (seq v) out []]
                          (if xs
                            (let [x (first xs)]
                              (if (and (next xs) (= :- (second xs)))
                                (recur (seq (drop 3 xs)) (conj out [x (nth (vec xs) 2)]))
                                (recur (next xs) (conj out [x :i32]))))
                            out)))
         func-of (fn [k d]
                   (let [opts (when (map? (nth d 2 nil)) (nth d 2))
                         pv (nth d (if opts 3 2) [])
                         b (when (contains? keep k)
                             (let [bd (nth body-defns k nil)] (when bd (vec (drop (if (map? (nth bd 2 nil)) 4 3) bd)))))]
                     {:k k
                      :name (nth d 1)
                      :exported? (contains? '#{defn wasm/defn} (first d))
                      :export (:export opts)
                      :params (parse-params (if (vector? pv) pv []))
                      :result (if (contains? opts :return) (:return opts) :i32)
                      :body b
                      :bytes (.-length (nth texts k ""))}))]
     {:items (filterv (fn [x] (not (defn-form? x))) sigs)
      :funcs (vec (map-indexed func-of sig-defns))
      :unread (mapv (fn [k] (str (nth sig-defns k nil))) (:unread want))})))

;; ── the module's declared facts ─────────────────────────────────────────────────────────────────────────────────

(defn- head-sym [x] (when (seq? x) (let [h (first x)] (when (symbol? h) (name h)))))

(defn- items-of [rd h] (filterv (fn [x] (= h (head-sym x))) (:items rd)))

(defn exports
  "every export as {:name \"x\" :kind :func|:memory|:global|:table :target sym}"
  [rd]
  (into (vec (keep (fn [f] (when (:exported? f) {:name (or (:export f) (name (:name f))) :kind :func :target (:name f)}))
                   (:funcs rd)))
        (map (fn [x]
               (let [kw (when (keyword? (nth x 2 nil)) (nth x 2))]
                 {:name (nth x 1) :kind (or kw :func) :target (if kw (nth x 3) (nth x 2))}))
             (items-of rd "export"))))

(defn- func-by-name [rd sym] (first (filter (fn [f] (= (:name f) sym)) (:funcs rd))))

(defn export-sig
  "the core type of exported function \"x\": {:params [type …] :results [type …]}, or nil"
  [rd x]
  (let [e (first (filter (fn [e] (and (= :func (:kind e)) (= x (:name e)))) (exports rd)))
        f (when e (func-by-name rd (:target e)))]
    (when f
      {:params (mapv second (:params f))
       :results (cond (= :none (:result f)) [] (vector? (:result f)) (:result f) :else [(:result f)])})))

(defn- hex-val [c] (cond (<= 48 c 57) (- c 48) (<= 97 c 102) (- c 87) (<= 65 c 70) (- c 55) :else -1))

(defn wat-string-bytes
  "the bytes a WAT string literal's text denotes (its escapes: \\hh, \\n \\t \\r \\\" \\' \\\\, \\u{…})"
  [s]
  (let [n (.-length s)]
    (loop [i 0 out []]
      (if (>= i n)
        out
        (let [c (.charCodeAt s i)]
          (if (not= c 92)
            (recur (inc i) (conj out c))
            (let [d (code-at s n (inc i))]
              (cond
                (and (>= (hex-val d) 0) (>= (hex-val (code-at s n (+ i 2))) 0))
                  (recur (+ i 3) (conj out (+ (* 16 (hex-val d)) (hex-val (code-at s n (+ i 2))))))
                (= d 110) (recur (+ i 2) (conj out 10))
                (= d 116) (recur (+ i 2) (conj out 9))
                (= d 114) (recur (+ i 2) (conj out 13))
                (= d 117) (let [e (find-from s "}" i)
                                cp (reduce (fn [v j] (+ (* v 16) (hex-val (.charCodeAt s j)))) 0 (range (+ i 3) e))]
                            (recur (inc e) (into out (if (< cp 128) [cp] (cabi/string-bytes (str (char cp)))))))
                :else (recur (+ i 2) (conj out d))))))))))

(defn data-segments
  "the active data segments: [{:offset n :bytes [b …]} …] (a segment whose offset is no constant is left out)"
  [rd]
  (vec (keep (fn [x]
               (let [opts (first (filter map? (rest x)))   ;; after the segment's name, when it has one
                     off (:offset opts)
                     strs (filter string? (rest x))]
                 (when (integer? off)
                   {:offset off :bytes (vec (mapcat wat-string-bytes strs))})))
             (items-of rd "data"))))

(defn- printable? [b] (or (<= 32 b 126) (= b 9) (= b 10)))

(defn data-strings
  "the NUL-terminated runs of at least `min-len` printable bytes in the active data segments: [{:addr n :text s} …] — a
   run that ends its segment counts when no segment covers the byte after it (memory starts zeroed, so that byte is a
   NUL when the module is instantiated)"
  ([rd] (data-strings rd 4))
  ([rd min-len]
   (let [segs (data-segments rd)
         covered? (fn [a] (some (fn [{:keys [offset bytes]}] (and (<= offset a) (< a (+ offset (count bytes))))) segs))]
     (vec (mapcat (fn [{:keys [offset bytes]}]
                    (loop [i 0 start 0 out []]
                      (if (>= i (count bytes))
                        (if (and (>= (- i start) min-len) (not (covered? (+ offset i))))
                          (conj out {:addr (+ offset start) :text (cabi/bytes->string (subvec bytes start i))})
                          out)
                        (let [b (nth bytes i)]
                          (cond (printable? b) (recur (inc i) start out)
                                (and (= b 0) (>= (- i start) min-len))
                                  (recur (inc i) (inc i) (conj out {:addr (+ offset start)
                                                                    :text (cabi/bytes->string (subvec bytes start i))}))
                                :else (recur (inc i) (inc i) out))))))
                  segs)))))

;; ── body analysis (the inferred patterns) ──────────────────────────────────────────────────────────────────────

(defn- walk-forms "every form inside x (x included), depth first" [x]
  (tree-seq (fn [y] (or (seq? y) (vector? y))) seq x))

(defn- mentions? "does form x mention one of the symbols in syms" [x syms]
  (boolean (some (fn [y] (and (symbol? y) (contains? syms y))) (walk-forms x))))

(def ^:private byte-loads '#{i32-load8-u i32-load8-s i64-load8-u i64-load8-s wasm/i32-load8-u wasm/i32-load8-s})
(def ^:private loop-heads '#{loop wasm/loop})
(def ^:private set-heads '#{set! local-set local-tee wasm/set! wasm/local-set wasm/local-tee})
(def ^:private cmp-heads '#{< <= > >= <u <=u >u >=u <s >s = not= wasm/< wasm/<= wasm/> wasm/>= wasm/<u wasm/>u
                            wasm/<=u wasm/>=u lt-u lt-s gt-u gt-s le-u le-s ge-u ge-s})

(defn- derived
  "the locals the body derives from syms (a set! / local-tee whose value mentions one), closed over"
  [body syms]
  (let [sets (keep (fn [y] (when (and (seq? y) (contains? set-heads (first y)) (symbol? (second y)))
                             [(second y) (nth (vec y) 2 nil)]))
                   (walk-forms body))
        lets (keep (fn [y] (when (and (seq? y) (contains? '#{let wasm/let} (first y)) (vector? (second y)))
                             (second y)))
                   (walk-forms body))
        let-pairs (fn [v] (loop [xs (seq v) out []]
                            (cond (nil? xs) out
                                  (and (next xs) (= :- (second xs))) (recur (seq (drop 4 xs)) (conj out [(first xs) (nth (vec xs) 3 nil)]))
                                  :else (recur (nnext xs) (conj out [(first xs) (second xs)])))))
        pairs (into (vec sets) (mapcat let-pairs lets))]
    (loop [s (set syms)]
      (let [s' (into s (keep (fn [[l v]] (when (mentions? v s) l)) pairs))]
        (if (= s s') s (recur s'))))))

(defn- loops [body] (filter (fn [y] (and (seq? y) (contains? loop-heads (first y)))) (walk-forms body)))

(defn- byte-load-from? "does a byte load inside x read an address derived from syms" [x syms]
  (boolean (some (fn [y] (and (seq? y) (contains? byte-loads (first y)) (mentions? (second y) syms))) (walk-forms x))))

(def ^:private branch-heads '#{br-if br_if wasm/br-if br-table wasm/br-table})

(defn- cmp-with?
  "does a comparison inside x take one of syms, or a branch inside x test one (a loop counted down to zero)"
  [x syms]
  (boolean (some (fn [y] (and (seq? y)
                              (or (and (contains? cmp-heads (first y)) (mentions? y syms))
                                  (and (contains? branch-heads (first y)) (mentions? (last y) syms))
                                  (and (contains? '#{if when when-not wasm/if wasm/when} (first y))
                                       (mentions? (second y) syms)))))
                 (walk-forms x))))

(defn- calls-of "[callee-sym arg-forms] of every call to a function of the module inside the body" [body fn-syms]
  (keep (fn [y] (when (and (seq? y) (symbol? (first y)) (contains? fn-syms (first y))) [(first y) (vec (rest y))]))
        (walk-forms body)))

(defn- param-shape*
  "how a function's i-th param is read — :c-string, :ptr-len (with the length param's index), or nil — following
   calls into the module's own functions `depth` deep"
  [rd f i depth]
  (let [body (:body f)
        ps (mapv first (:params f))
        p (nth ps i nil)]
    (when (and body p (= :i32 (second (nth (:params f) i))))
      (let [ds (derived body #{p})
            in-loop (filter (fn [lp] (byte-load-from? lp ds)) (loops body))
            others (keep-indexed (fn [j q] (when (and (not= j i) (= :i32 (second (nth (:params f) j)))) [j q])) ps)
            bound (first (keep (fn [[j q]] (when (some (fn [lp] (cmp-with? lp (derived body #{q}))) in-loop) j)) others))]
        (cond
          (and (seq in-loop) bound) {:shape :ptr-len :len bound :via (name (:name f))}
          (seq in-loop) {:shape :c-string :via (name (:name f))}
          (> depth 0)
            (let [fn-syms (set (map :name (:funcs rd)))]
              (first (keep (fn [[callee args]]
                             (let [g (func-by-name rd callee)
                                   j (first (keep-indexed (fn [j a] (when (and (symbol? a) (contains? ds a)) j)) args))]
                               (when (and g j)
                                 (let [r (param-shape* rd g j (dec depth))]
                                   (cond (nil? r) nil
                                         (= :c-string (:shape r)) r
                                         ;; a (ptr, len) callee: its length arg must be one of ours
                                         (= :ptr-len (:shape r))
                                           (let [la (nth args (:len r) nil)
                                                 lj (first (keep (fn [[jj q]] (when (and (symbol? la) (contains? (derived body #{q}) la)) jj)) others))]
                                             (when lj (assoc r :len lj))))))))
                           (calls-of body fn-syms))))
          :else nil)))))

(defn param-shape [rd f i] (param-shape* rd f i 2))

(def ^:private mem-prefixes ["i32-load" "i64-load" "f32-load" "f64-load" "i32-store" "i64-store" "f32-store" "f64-store"
                             "wasm/i32-load" "wasm/i64-load" "wasm/f32-load" "wasm/f64-load" "wasm/i32-store"
                             "wasm/i64-store" "wasm/f32-store" "wasm/f64-store"])

(defn- mem-op? [x] (and (symbol? x) (let [n (str x)] (some (fn [pf] (starts? n pf)) mem-prefixes))))

(defn- integer-param?
  "is a function's i-th i32 param a plain integer — its value (and what the body derives from it) never a memory
   access's address, never an argument to a call, and the body read whole"
  [rd f i]
  (let [body (:body f)
        p (first (nth (:params f) i nil))]
    (when (and body p)
      (let [ds (derived body #{p})
            fn-syms (set (map :name (:funcs rd)))]
        (and (not (some (fn [y] (and (seq? y) (mem-op? (first y)) (mentions? (second y) ds))) (walk-forms body)))
             (not (some (fn [[_ args]] (some (fn [a] (mentions? a ds)) args)) (calls-of body fn-syms)))
             (not (some (fn [y] (and (seq? y) (symbol? (first y)) (not (contains? fn-syms (first y)))
                                     (contains? '#{call-indirect wasm/call-indirect} (first y)) (mentions? y ds)))
                        (walk-forms body))))))))

(defn- allocator-syms
  "the symbols of the module's allocator functions (by the export names the allocator patterns match)"
  [rd]
  (set (keep (fn [e] (when (and (= :func (:kind e)) (contains? #{"malloc" "alloc" "cabi_realloc" "__alloc" "allocate"} (:name e)))
                       (:target e)))
             (exports rd))))

(defn- result-shape
  "how a function's result is made: {:shape :static-string :text s} (its body one constant into a NUL-terminated data
   string — exact), {:shape :c-string} (an allocator's result, a NUL stored into it, returned — inferred),
   {:shape :allocated} (an allocator's result returned — inferred), or nil"
  [rd f]
  (let [body (:body f)
        strs (data-strings rd 1)]
    (when (and body (= :i32 (:result f)))
      (let [last-form (last body)
            const (cond (integer? last-form) last-form
                        (and (seq? last-form) (contains? '#{i32-const wasm/i32-const} (first last-form))) (second last-form)
                        :else nil)
            hit (when (and const (= 1 (count body))) (first (filter (fn [s] (= const (:addr s))) strs)))
            allocs (allocator-syms rd)
            alloc-locals (set (keep (fn [y] (when (and (seq? y) (contains? set-heads (first y)) (symbol? (second y))
                                                     (let [v (nth (vec y) 2 nil)] (and (seq? v) (contains? allocs (first v)))))
                                              (second y)))
                                    (walk-forms body)))
            nul-store (some (fn [y] (and (seq? y) (contains? '#{i32-store8 wasm/i32-store8} (first y))
                                         (= 0 (nth (vec y) 2 nil)) (mentions? (second y) alloc-locals)))
                            (walk-forms body))]
        (cond
          hit {:shape :static-string :text (:text hit) :addr (:addr hit)}
          (and (seq alloc-locals) (mentions? last-form alloc-locals) nul-store) {:shape :c-string}
          (and (seq alloc-locals) (mentions? last-form alloc-locals)) {:shape :allocated}
          :else nil)))))

;; ── recognition: the named patterns ────────────────────────────────────────────────────────────────────────────

(defn- entry [pattern subject confidence evidence & kvs]
  (let [m {:pattern pattern :subject subject :confidence confidence :evidence evidence}]
    (if (seq kvs) (apply assoc m kvs) m)))

(defn- sig-text [{:keys [params results]}]
  (str "(" (apply str (interpose " " (map name params))) ") -> "
       (if (empty? results) "none" (apply str (interpose " " (map name results))))))

(def ^:private runtime-exports
  #{"_initialize" "_start" "setThrew" "_emscripten_stack_restore" "emscripten_stack_get_current" "_emscripten_stack_alloc"
    "__wasm_call_ctors" "__indirect_function_table" "__heap_base" "__data_end" "__dso_handle" "__global_base"
    "__memory_base" "__table_base" "__stack_low" "__stack_high" "__heap_end"})

(defn- wit-name-parts
  "a wit-bindgen export name `<ns>:<pkg>/<iface>[@<ver>]#<fn>` as [iface-path fn], else nil"
  [x]
  (let [h (find-from x "#" 0) c (find-from x ":" 0) sl (find-from x "/" 0)]
    (when (and (> h 0) (> c 0) (> sl c) (< sl h))
      [(.substring x 0 h) (.substring x (inc h))])))

(defn symbol-safe? "can export name x be a :bind key's name and a binding's" [x]
  (and (pos? (.-length x))
       (every? (fn [i] (let [b (.charCodeAt x i)]
                         (or (<= 97 b 122) (<= 65 b 90) (<= 48 b 57) (contains? #{45 95 33 63 42 43 60 62 61} b))))
               (range (.-length x)))
       (not (<= 48 (.charCodeAt x 0) 57))))

(defn recognize
  "the recognition of a module's text: {:report [entry …] :exports [...] :functions {\"x\" {...}} :allocator {...}
   :memory? bool :imports [...]} — every entry {:pattern :subject :confidence (:exact | :inferred) :evidence …}; an entry
   whose :pattern is in the :gap namespace is a thing not recognized"
  ([wat] (recognize wat {}))
  ([wat opts]
   (let [rd (read-module wat opts)
         exs (exports rd)
         fexs (filterv (fn [e] (= :func (:kind e))) exs)
         names (set (map :name fexs))
         sig (fn [x] (export-sig rd x))
         has (fn [x t] (and (contains? names x) (= t (sig x))))
         imports (items-of rd "import")
         mems (filterv (fn [e] (= :memory (:kind e))) exs)
         malloc? (and (has "malloc" {:params [:i32] :results [:i32]}) (has "free" {:params [:i32] :results []}))
         alloc? (and (has "alloc" {:params [:i32] :results [:i32]})
                     (or (has "dealloc" {:params [:i32 :i32] :results []}) (has "dealloc" {:params [:i32] :results []})))
         realloc? (has "cabi_realloc" {:params [:i32 :i32 :i32 :i32] :results [:i32]})
         allocator (cond malloc? {:alloc "malloc" :free "free" :free-arity 1}
                         alloc? {:alloc "alloc" :free "dealloc" :free-arity (count (:params (sig "dealloc")))}
                         realloc? {:alloc "cabi_realloc" :free nil}
                         :else nil)
         wit (vec (keep (fn [e] (when-not (starts? (:name e) "cabi_post_")
                                  (when-let [[ip f] (wit-name-parts (:name e))] [ip f (:name e)])))
                        fexs))
         fn-names (map (fn [f] (name (:name f))) (:funcs rd))
         report (atom [])
         add! (fn [e] (swap! report conj e))
         functions (atom {})]
     ;; module-level patterns
     (doseq [e fexs]
       (add! (entry :export/function (:name e) :exact (str "type section: " (sig-text (sig (:name e))))
                    :signature (sig (:name e)))))
     (doseq [m mems]
       (add! (entry :memory/exported (:name m) :exact "export section: a memory export")))
     (when (empty? mems)
       (add! (entry :gap/no-memory-export "memory" :exact
                    "no memory is exported: a pointer the module answers cannot be read and no string can be passed in")))
     (cond
       malloc? (add! (entry :allocator/malloc-free "malloc, free" :exact "exports malloc (i32) -> i32 and free (i32) -> none"))
       alloc? (add! (entry :allocator/alloc-dealloc "alloc, dealloc" :exact
                           (str "exports alloc (i32) -> i32 and dealloc " (sig-text (sig "dealloc"))))))
     (when realloc?
       (add! (entry :allocator/cabi-realloc "cabi_realloc" :exact "exports cabi_realloc (i32 i32 i32 i32) -> i32 (the Canonical ABI's)")))
     (when (and (seq names) (nil? allocator))
       (add! (entry :gap/no-allocator "allocator" :exact
                    "no allocator export matches a known convention (malloc/free, alloc/dealloc, cabi_realloc): strings and buffers cannot be passed in")))
     (when (has "_initialize" {:params [] :results []})
       (add! (entry :reactor/initialize "_initialize" :exact "exports _initialize () -> none: run once before any other export (the bindings do)")))
     (when (seq wit)
       (add! (entry :abi/wit-bindgen (apply str (interpose ", " (distinct (map first wit)))) :exact
                    (str (count wit) " exports named <ns>:<pkg>/<iface>#<fn> (wit-bindgen's names for an exported interface): "
                         "a Canonical-ABI core module — bind it with :require-wit and its .wit")
                    :functions (mapv second wit))))
     (when (seq imports)
       (add! (entry :gap/imports (apply str (interpose " " (map (fn [i] (str (nth i 1))) imports))) :exact
                    "the module imports these; THE LINK merges no module that imports, so it is recognized but cannot be linked")))
     ;; provenance hints: names the toolchains leave
     (when (some (fn [x] (contains? names x)) ["emscripten_stack_get_current" "_emscripten_stack_restore"])
       (add! (entry :toolchain/emscripten "emscripten_stack_get_current" :exact "emscripten's stack exports")))
     (when (some (fn [n] (or (starts? n "runtime.") (starts? n "syscall."))) (concat names fn-names))
       (add! (entry :toolchain/tinygo "runtime.*" :exact "function names of tinygo's runtime")))
     (when (some (fn [n] (or (starts? n "_ZN") (starts? n "_RN") (starts? n "_RI") (= n "__rust_alloc")
                             (>= (find-from n "rust_" 0) 0)))
                 fn-names)
       (add! (entry :toolchain/rust "mangled names" :exact "Rust's symbol mangling in the name section")))
     (when-let [s (first (filter (fn [g] (= "__stack_pointer" (str (nth g 1 "")))) (items-of rd "global")))]
       (add! (entry :toolchain/wasm-ld "__stack_pointer" :exact "wasm-ld's __stack_pointer global")))
     (doseq [d (data-strings rd)]
       (add! (entry :data/string (str (:addr d)) :exact (str "a NUL-terminated string at " (:addr d) ": " (pr-str (:text d)))
                    :addr (:addr d) :text (:text d))))
     ;; per exported function: its params and result
     (doseq [e fexs]
       (let [x (:name e)
             f (func-by-name rd (:target e))
             s (sig x)
             internal? (or (contains? runtime-exports x) (starts? x "cabi_post_") (starts? x "cabi_realloc")
                           (and allocator (contains? #{(:alloc allocator) (:free allocator)} x)) (wit-name-parts x))
             ;; in order; a param claimed as an earlier (ptr, len)'s length is no pointer of its own
             shapes (when (and f (not internal?))
                      (loop [i 0 claimed #{} out []]
                        (if (>= i (count (:params f)))
                          out
                          (let [sh (when-not (contains? claimed i) (param-shape rd f i))
                                sh (if (and (= :ptr-len (:shape sh)) (< (:len sh) i)) nil sh)]
                            (recur (inc i) (if (= :ptr-len (:shape sh)) (conj claimed (:len sh)) claimed) (conj out sh))))))
             len-of (set (keep (fn [sh] (when (= :ptr-len (:shape sh)) (:len sh))) shapes))
             res (when (and f (not internal?)) (result-shape rd f))]
         (when (some (fn [t] (= :i64 t)) (concat (:params s) (:results s)))
           (add! (entry :signature/i64 x :exact (str "an i64 in " (sig-text s) ": crosses exactly as a long"))))
         (when (and f (nil? (:body f)) (not internal?))
           (add! (entry :gap/body-unread x :exact (str "its body was not read (past the budget): its params stay raw"))))
         (when (and f (not internal?))
           (dotimes [i (count (:params f))]
             (let [sh (nth shapes i)]
               (cond
                 (= :c-string (:shape sh))
                   (add! (entry :param/c-string (str x " param " i) :inferred
                                (str "read a byte at a time in a loop that tests each byte" (when (not= (:via sh) (name (:name f))) (str " (in " (:via sh) ", which it calls)")))
                                :function x :index i))
                 (= :ptr-len (:shape sh))
                   (add! (entry :param/ptr-len (str x " params " i "," (:len sh)) :inferred
                                (str "param " i " is read a byte at a time in a loop bounded by param " (:len sh)
                                     (when (not= (:via sh) (name (:name f))) (str " (in " (:via sh) ")")))
                                :function x :index i :len (:len sh)))
                 (contains? len-of i) nil
                 (and (= :i32 (nth (:params s) i)) (integer-param? rd f i))
                   (add! (entry :param/integer (str x " param " i) :inferred
                                "never a memory address, never passed on: an integer" :function x :index i))
                 (= :i32 (nth (:params s) i)) (add! (entry :gap/unrecognized-param (str x " param " i) :exact
                                                          "an i32 no pattern classifies (a pointer or an integer): bound raw"
                                                          :function x :index i))
                 :else nil)))
           (cond
             (= :static-string (:shape res))
               (add! (entry :result/static-string x :exact (str "its body is the constant " (:addr res) ", a NUL-terminated data string " (pr-str (:text res)))
                            :function x))
             (= :c-string (:shape res))
               (add! (entry :result/c-string x :inferred "returns its allocator's result after storing a NUL into it" :function x))
             (= :allocated (:shape res))
               (add! (entry :result/allocated x :inferred "returns its allocator's result (what it points at is not decided)" :function x))
             (= [:i32] (:results s))
               (add! (entry :gap/unrecognized-result x :exact "an i32 result no pattern classifies: answered raw" :function x))
             :else nil))
         (swap! functions assoc x {:signature s :params shapes :result res :internal? (boolean internal?)})))
     {:report @report
      :exports exs
      :functions @functions
      :allocator allocator
      :memory? (boolean (seq mems))
      :imports (mapv (fn [i] (str (nth i 1))) imports)
      :unread (:unread rd)})))

;; ── the report as text ─────────────────────────────────────────────────────────────────────────────────────────

(defn report-text
  "the report, one line an entry: `<confidence> <pattern> <subject> — <evidence>`, the gaps last"
  [rec]
  (let [r (:report rec)
        gap? (fn [e] (= "gap" (namespace (:pattern e))))
        line (fn [e] (str (name (:confidence e)) "  " (namespace (:pattern e)) "/" (name (:pattern e)) "  " (:subject e)
                          " — " (:evidence e)))]
    (apply str (map (fn [e] (str (line e) "\n")) (concat (remove gap? r) (filter gap? r))))))

;; ── the bindings: a namespace a program requires ───────────────────────────────────────────────────────────────

(defn- vs-type [t] (name t))

(defn bindings-source
  "the source of namespace `ns`: the module at `from` through `:require-wasm` as `<ns>.raw` with `:bind` holding every
   recovered core signature (the compiler checks each against the module), `report` (the recognition, as data),
   `ops` / `alloc` / `release` when the module exports its memory and an allocator, and one wrapper per export that
   marshals its recognized params (a C string from a VS string, a (pointer, length) buffer from a string or a byte
   vector) and its recognized result (a static string read back); everything else passes raw"
  [rec {:keys [ns from]}]
  (let [fns (:functions rec)
        bindable (sort (filter symbol-safe? (keys fns)))
        bind (apply str (interpose "\n                          "
                                   (map (fn [x] (let [s (:signature (get fns x))]
                                                  (str "raw." x " [" (apply str (map (fn [t] (str (vs-type t) " ")) (:params s)))
                                                       "-> " (if (empty? (:results s)) "none" (apply str (interpose " " (map vs-type (:results s))))) "]")))
                                        bindable)))
        al (:allocator rec)
        mem? (:memory? rec)
        can-pass? (and mem? al)
        wrapper (fn [x]
                  (let [{:keys [signature params result internal?]} (get fns x)
                        n (count (:params signature))
                        lens (set (keep (fn [sh] (when (= :ptr-len (:shape sh)) (:len sh))) params))
                        args (vec (keep (fn [i] (when-not (contains? lens i) (str "a" i))) (range n)))
                        ;; per core param: its expression and what to release after the call
                        prep (map (fn [i]
                                    (let [sh (nth params i nil)]
                                      (cond
                                        (and can-pass? (= :c-string (:shape sh)))
                                          {:bind (str "p" i " (cabi/c-string! ops alloc a" i ")") :arg (str "p" i)
                                           :free (str "(cabi/release! release p" i " (inc (.-length a" i ")))")}
                                        (and can-pass? (= :ptr-len (:shape sh)))
                                          {:bind (str "[p" i " n" i "] (cabi/bytes! ops alloc a" i ")") :arg (str "p" i)
                                           :free (str "(cabi/release! release p" i " n" i ")")}
                                        (contains? lens i)
                                          {:arg (str "n" (first (keep-indexed (fn [j sh] (when (and (= :ptr-len (:shape sh)) (= i (:len sh))) j)) params)))}
                                        :else {:arg (str "a" i)})))
                                  (range n))
                        call (str "(raw/" x (apply str (map (fn [pp] (str " " (:arg pp))) prep)) ")")
                        binds (keep :bind prep)
                        frees (keep :free prep)
                        free1? (and al (= 1 (:free-arity al)))
                        res (cond (and mem? (= :static-string (:shape result))) "(cabi/read-c-string ops r)"
                                  (and mem? (= :c-string (:shape result)))
                                    (if free1? "(let [s (cabi/read-c-string ops r)] (cabi/release! release r 0) s)"
                                        "(cabi/read-c-string ops r)")
                                  :else "r")
                        doc (str x ": " (sig-text signature)
                                 (apply str (map-indexed (fn [i sh] (when sh (str "; param " i " " (name (:shape sh))))) params))
                                 (when result (str "; result " (name (:shape result)))))]
                    (str "(defn " x "\n  " (pr-str doc) "\n  [" (apply str (interpose " " args)) "]\n  "
                         (if (and (empty? binds) (= res "r"))
                           call
                           (str "(let [" (apply str (map (fn [b] (str b "\n        ")) binds)) "r " call "]\n    "
                                (apply str (map (fn [f] (str f "\n    ")) frees)) res ")"))
                         ")\n")))]
    (str ";; generated by vs.wasm.recognize from " from " — the recognition report is `report` below; a pattern marked\n"
         ";; :inferred is a heuristic's reading of a function body, :exact is declared structure. Regenerate, never edit.\n"
         "(ns " ns "\n  (:require [vs.wasm.cabi :as cabi])\n"
         "  (:require-wasm [" ns ".raw :as raw :from " (pr-str from) "\n"
         "                  :bind {" bind "}]))\n\n"
         "(def report '" (pr-str (:report rec)) ")\n\n"
         (if mem?
           (str "(def ops (cabi/make-ops {:load-u8 (fn [p] (raw/mem-read-u8 p)) :load-s8 (fn [p] (raw/mem-read-s8 p))\n"
                "                          :load-u16 (fn [p] (raw/mem-read-u16 p)) :load-s16 (fn [p] (raw/mem-read-s16 p))\n"
                "                          :load-i32 (fn [p] (raw/mem-read-i32 p)) :load-f32 (fn [p] (raw/mem-read-f32 p))\n"
                "                          :load-f64 (fn [p] (raw/mem-read-f64 p)) :store-u8 (fn [p v] (raw/mem-write-u8! p v))\n"
                "                          :store-u16 (fn [p v] (raw/mem-write-u16! p v)) :store-i32 (fn [p v] (raw/mem-write-i32! p v))\n"
                "                          :store-f32 (fn [p v] (raw/mem-write-f32! p v)) :store-f64 (fn [p v] (raw/mem-write-f64! p v))\n"
                "                          :realloc nil}))\n\n")
           "")
         (if al
           (str "(defn alloc [n] " (if (= "cabi_realloc" (:alloc al)) "(raw/cabi_realloc 0 0 1 n)" (str "(raw/" (:alloc al) " n)")) ")\n"
                "(def release " (cond (nil? (:free al)) "nil"
                                      (= 1 (:free-arity al)) (str "(fn [p n] (raw/" (:free al) " p))")
                                      :else (str "(fn [p n] (raw/" (:free al) " p n))")) ")\n\n")
           "")
         (apply str (map wrapper (filter (fn [x] (and (symbol-safe? x) (not (:internal? (get fns x))))) bindable))))))
