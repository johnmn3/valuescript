;; modc_surface.vs — the short spelling the module translator (src/engine/emit-c/modc-vs) is written in, expanded to the wasm DSL of vs.wasm.transpile.
;;
;; The translator (wasm.vs, check.vs, emit.vs, ir.vs …) is one wasm module in the DSL the kernel is written in
;; (`(wasm/module …)`, src/vs/wasm/transpile.vs): numbers, linear memory, no heap values. It writes C and register
;; code, so nearly every line of it says "append this text, this number, this name"; the DSL has no strings. This file is
;; that spelling and nothing else: a rewrite of forms to `wasm/` forms, every type written out (`:- T`).
;;
;; A source file is an `(ns …)` and then these forms, read as data (never compiled as a program):
;;
;;   (const NAME n)                 a literal; NAME stands for it everywhere. n may be (+ …) (* …) (- …) of literals
;;   (fields P A B C)               consts PA PB PC = 0 4 8 … and PSIZE: the word offsets of a record
;;   (global NAME n)                a mutable i32 · (global NAME :i64 n) · n = HEAP0 is the first address after the data
;;   (bytes NAME "ascii" …)         static bytes, NAME their address · (words NAME n …) static i32s; an n may be a text
;;   (texts NAME "a" "b" …)         static texts, NAME the address of the array of their addresses
;;   (text NAME "line" …)           one static text, each line with its line end
;;   (rows NAME n w [i a b …] …)    a table of n rows of w words, row i given, the rest 0
;;   (defn name [a b :i64 c] …)     → i32; a keyword types the one name after it (i32 without one)
;;   (defn name :none [..] …)       no result · (defn name :i64 [..] …) · (defn name :never [..] …) never returns
;;                                  a docstring may stand before the parameters
;;   (tag NAME)                     an exception without a payload
;;   (export name …)                the functions the module exports; every other one is private
;;   (memory NAME min max)          the module's own memory, exported as "memory"
;;
;; In a body:
;;
;;   "text"           the address of a static text: its byte length (i32), then its bytes
;;   \a               the character's code
;;   (e x …)          append to the output: a text (or a name bound to one) is (puts x), a call is that call
;;   (ld p off) ld8 ld16 ld8s ld16s ld64 · (st p off v) st8 st16 st64     off a literal or a const; (ld p) is (ld p 0)
;;   + - * div rem shl shr bit-and bit-or bit-xor = not= < <= > >=        unsigned, as addresses and sizes are;
;;   divs rems shrs <s <=s >s >=s                                         the signed ones
;;   (and …) (or …)   short-circuit, 0 or 1 · (not x) · (inc x) (dec x)
;;   (let [x e :i64 y e] …) (if c a b) (when c …) (when-not c …) (cond … :else …) (do …)
;;   (set! x e) (inc! x) (add! x e)     a local or a global
;;   (while c …) (for [i a b] …) (break) (continue)     i from a while i < b
;;   (switch x (1 …) ([2 3] …) (else …)) · (switch :i32 x …) as a value    a br_table; no fall-through
;;   (throw t) · (guard t …)       1 when t was thrown out of the body, else 0
;;   any other head is a function of the module
;;
;; Every let-bound name is its own local (a name bound again is renamed), since the DSL's locals are the function's.

(ns vs.toolchain.modc-surface {:vs/lang true})

(def ^:private arith
  '{+ wasm/+, - wasm/-, * wasm/*, div wasm/div-u, rem wasm/rem-u, divs wasm/div, rems wasm/rem,
    bit-and wasm/bit-and, bit-or wasm/bit-or, bit-xor wasm/bit-xor, shl wasm/shl, shr wasm/shr-u, shrs wasm/shr,
    rotl wasm/rotl, rotr wasm/rotr})

(def ^:private compare
  '{= wasm/=, not= wasm/not=, < wasm/<u, <= wasm/<=u, > wasm/>u, >= wasm/>=u, <s wasm/<, <=s wasm/<=, >s wasm/>, >=s wasm/>=})

(def ^:private loads
  '{ld wasm/i32-load, ld8 wasm/i32-load8-u, ld8s wasm/i32-load8-s, ld16 wasm/i32-load16-u, ld16s wasm/i32-load16-s,
    ld64 wasm/i64-load})

(def ^:private stores
  '{st wasm/i32-store, st8 wasm/i32-store8, st16 wasm/i32-store16, st64 wasm/i64-store})

(def ^:private direct
  "head → [the DSL's head, its operand types, its type]"
  '{not [wasm/not [:i32] :i32], copy [wasm/memory-copy [:i32 :i32 :i32] nil], fill [wasm/memory-fill [:i32 :i32 :i32] nil],
    memory-size [wasm/memory-size [] :i32], memory-grow [wasm/memory-grow [:i32] :i32],
    wrap [wasm/i32-wrap-i64 [:i64] :i32], u64 [wasm/i64-extend-i32-u [:i32] :i64], s64 [wasm/i64-extend-i32-s [:i32] :i64]})

(def ^:private folded '#{+ * bit-and bit-or bit-xor})

(defn- fail [m form]
  (throw (ex-info (str "modc-surface: " m ": " (let [t (pr-str form)] (subs t 0 (min 300 (count t))))) {})))

;; ── static data ───────────────────────────────────────────────────────────────────────────────────────────────
;; One segment at data-base. `st` (an atom) holds :at the next free address, :text the segment's WAT text pieces,
;; :pool text → address.

(def data-base 1024)

(def ^:private hexd "0123456789abcdef")
(defn- hex2 [b] (str "\\" (subs hexd (quot b 16) (inc (quot b 16))) (subs hexd (rem b 16) (inc (rem b 16)))))
(defn- word-text [n]
  (let [n (if (neg? n) (+ n 4294967296) n)]
    (str (hex2 (rem n 256)) (hex2 (rem (quot n 256) 256)) (hex2 (rem (quot n 65536) 256)) (hex2 (quot n 16777216)))))

(defn- wat-text
  "[a text's bytes as WAT string text, their number]: a string is its UTF-8 bytes, and `.charCodeAt` answers byte i"
  [s]
  (let [n (count s)]
    (loop [i 0 from 0 out []]
      (if (= i n)
        [(apply str (conj out (subs s from i))) n]
        (let [c (.charCodeAt s i)]
          (if (and (>= c 32) (< c 127) (not= c 34) (not= c 92))
            (recur (inc i) from out)
            (recur (inc i) (inc i) (conj out (subs s from i) (hex2 c)))))))))

(defn- place! [st text n]
  (let [at (:at @st) pad (rem (- 4 (rem n 4)) 4)]
    (swap! st assoc :at (+ at n pad) :text (conj (:text @st) text (subs "\\00\\00\\00" 0 (* 3 pad))))
    at))

(defn- text-at! [st s]
  (or (get (:pool @st) s)
      (let [[t n] (wat-text s)
            at (place! st (str (word-text n) t) (+ 4 n))]
        (swap! st assoc :pool (assoc (:pool @st) s at))
        at)))

;; ── expressions ───────────────────────────────────────────────────────────────────────────────────────────────
;; `ex` answers [type form]: the type :i32 or :i64, nil for no value, :never when control does not come out of it.
;; `env` {:st the data · :consts name → number · :globals name → type · :fns name → [type [param type …]]}, `f` the
;; function's state (an atom: :names the local names used, :types local → type, :n the label counter), `sc`
;; {:locals name → its local, :brk :cont the innermost loop's labels}; `hint` the type a literal takes.

(declare ex)

(defn- const-of [env x]
  (cond (integer? x) x
        (char? x) (int x)
        (symbol? x) (get (:consts env) x)
        (and (seq? x) (contains? '#{+ * -} (first x)))
        (let [vs (map (fn [y] (const-of env y)) (rest x))]
          (when (every? some? vs) (reduce (case (first x) + + * * - -) vs)))
        :else nil))

(defn- literal [v ty] (if (= ty :i64) (list 'wasm/i64-const (str v)) v))

(defn- fresh-label [f p] (swap! f update :n inc) (symbol (str p (:n @f))))

(defn- fresh-local [f nm ty]
  (loop [k 0]
    (let [cand (if (= k 0) nm (symbol (str (name nm) "_" k)))]
      (if (contains? (:types @f) cand)
        (recur (inc k))
        (do (swap! f assoc :types (assoc (:types @f) cand ty)) cand)))))

(defn- value
  "the form as an operand of type `ty`; one that never returns stands anywhere"
  [f ty [t x] form]
  (cond (= t ty) x
        (= t :never) (list 'wasm/do x '(wasm/unreachable))
        :else (fail (str "in " (:fn @f) ": wanted " ty ", got " (or t "nothing")) form)))

(defn- need [env f sc ty x] (value f ty (ex env f sc x ty) x))

(defn- void
  "a typed form as a statement"
  [[t x]]
  (if (or (= t :i32) (= t :i64)) (list 'wasm/drop x) x))

(defn- stmts [env f sc xs] (doall (map (fn [x] (void (ex env f sc x nil))) xs)))

(defn- body
  "[the last form's type, the forms]: a sequence whose last form is its value"
  [env f sc xs hint]
  (if (empty? xs)
    [nil []]
    (let [front (stmts env f sc (butlast xs))
          [t x] (ex env f sc (last xs) hint)]
      [t (concat front [x])])))

(defn- as-one [xs]
  (cond (empty? xs) '(wasm/nop) (nil? (next xs)) (first xs) :else (apply list 'wasm/do xs)))

(defn- bindings-of
  "[[type name init]…] of a let vector: a keyword types the name after it"
  [v form]
  (loop [xs (seq v) ty nil acc []]
    (cond (nil? xs) acc
          (keyword? (first xs)) (recur (next xs) (first xs) acc)
          (nil? (next xs)) (fail "a binding without a value" form)
          :else (recur (nnext xs) nil (conj acc [ty (first xs) (second xs)])))))

;; No value handed to the DSL holds a let: one that is a let gives its bindings to the vector around it, one with a let
;; further in is set in the body. Every name is its own local, so neither moves what a name means. And a first value of 0
;; inside a loop is set in the body. Until 2026-12-26 the DSL needed both: it declared no local for a let in a value, and
;; left out the set of a 0 in a loop, which is the last turn's value there. It does both itself now (transpile.vs,
;; test/vs/wasm/transpile_let_test.vs); this stays as it is, since the seed is what it makes.

(defn- holds-let? [x]
  (cond (seq? x) (or (= 'wasm/let (first x)) (some holds-let? x))
        (vector? x) (some holds-let? x)
        :else false))

(defn- let-form [env f sc form hint]
  (let [go (fn go [bs sc out]
             (if (nil? bs)
               (let [[t xs] (body env f sc (drop 2 form) hint)]
                 [t (if (empty? out) (as-one xs) (apply list 'wasm/let out xs))])
               (let [[ty nm init] (first bs)
                     _ (when (or (contains? (:consts env) nm) (contains? (:globals env) nm)) (fail "a local named as a const or a global" form))
                     [t x] (if ty [ty (need env f sc ty init)] (ex env f sc init nil))
                     _ (when-not (or (= t :i32) (= t :i64)) (fail (str "in " (:fn @f) ": a binding of nothing") form))
                     l (fresh-local f nm t)
                     sc (assoc sc :locals (assoc (:locals sc) nm l))
                     let? (and (seq? x) (= 'wasm/let (first x)))
                     out (if let? (into out (second x)) out)
                     x (if let? (as-one (drop 2 x)) x)]
                 (if (or (holds-let? x) (and (:brk sc) (= x (literal 0 t))))
                   (let [[t2 y] (go (next bs) sc [])]
                     [t2 (list 'wasm/let (conj out l :- t (literal 0 t)) (list 'wasm/set! l x) y)])
                   ;; not a recur: main's pair of 2026-12-24 compiles one in a fn that closes over locals to overwrite those
                   (go (next bs) sc (conj out l :- t x))))))]
    (go (seq (bindings-of (second form) form)) sc [])))

(defn- if-form [env f sc c a b hint]
  (let [c (need env f sc :i32 c)
        [ta xa :as ra] a
        [tb xb :as rb] b
        ty (cond (= ta tb) ta (= ta :never) tb (= tb :never) ta :else nil)
        val? (or (= ty :i32) (= ty :i64))]
    [ty (list 'wasm/if :- (if val? ty :none) c
              (if val? (value f ty ra c) (void ra))
              (if val? (value f ty rb c) (void rb)))]))

(defn- uses?
  "whether a (continue) of this loop, not of one inside it, is among the forms"
  [xs head]
  (some (fn u [x] (cond (seq? x) (cond (= head (first x)) true
                                       (contains? '#{while for for*} (first x)) false
                                       :else (some u x))
                        (vector? x) (some u x)
                        :else false))
        xs))

(defn- while-form [env f sc c xs step]
  (let [top (fresh-label f "top") brk (fresh-label f "brk") cont (fresh-label f "cont")
        bd (stmts env f (assoc sc :brk brk :cont cont) xs)
        bd (if (uses? xs 'continue) [(apply list 'wasm/block cont bd)] bd)
        test (if (= 1 c) [] [(list 'wasm/br-if brk (list 'wasm/not (need env f sc :i32 c)))])
        steps (if step (stmts env f sc [step]) [])]
    [nil (list 'wasm/block brk (apply list 'wasm/loop top (concat test bd steps [(list 'wasm/br top)])))]))

(defn- for-form [env f sc form]
  (let [[i a b] (second form)
        n? (or (integer? b) (symbol? b))
        end (if n? b (symbol (str (name i) "_end")))]
    (let-form env f sc
              (list 'let (if n? [i a] [i a end b])
                    (apply list 'for* (list '< i end) (list 'set! i (list '+ i 1)) (drop 2 form)))
              nil)))

(defn- switch-form [env f sc form]
  (if (keyword? (second form))
    ;; a value: through a local of its own
    (let [v (symbol (str "sw" (:n (swap! f update :n inc))))]
      (let-form env f sc
                (list 'let [(second form) v 0]
                      (apply list 'switch (nth form 2)
                             (map (fn [c] (apply list (first c) (concat (butlast (rest c)) [(list 'set! v (last c))]))) (drop 3 form)))
                      v)
                nil))
    (let [cls (drop 2 form)
          else? (= 'else (first (last cls)))
          ecl (if else? (rest (last cls)) [])
          cls (vec (if else? (butlast cls) cls))
          keys (mapv (fn [c] (mapv (fn [k] (or (const-of env k) (fail "a case is a constant" c)))
                                   (if (vector? (first c)) (first c) [(first c)])))
                     cls)
          all (vec (mapcat identity keys))
          _ (when-not (= (count all) (count (set all))) (fail "a case twice" form))
          lo (reduce min all) hi (reduce max all)
          _ (when (> (- hi lo) 330) (fail "a switch over a range past 330" form))
          done (fresh-label f "done") els (fresh-label f "else")
          labs (mapv (fn [_] (fresh-label f "case")) cls)
          tab (loop [i 0 t (vec (repeat (inc (- hi lo)) els))]
                (if (= i (count cls))
                  t
                  (recur (inc i) (reduce (fn [t k] (assoc t (- k lo) (nth labs i))) t (nth keys i)))))
          sel (need env f sc :i32 (second form))
          inner (list 'wasm/br-table tab els (if (= lo 0) sel (list 'wasm/- sel lo)))
          nest (loop [i 0 in [inner]]
                 (if (= i (count cls))
                   in
                   (recur (inc i)
                          (concat [(apply list 'wasm/block (nth labs i) in)]
                                  (stmts env f sc (rest (nth cls i)))
                                  [(list 'wasm/br done)]))))]
      [nil (apply list 'wasm/block done (apply list 'wasm/block els nest) (stmts env f sc ecl))])))

(defn- guard-form [env f sc form]
  (let [oops (fresh-label f "oops") t (fresh-local f 'thrown :i32)]
    [:i32 (list 'wasm/let [t :- :i32 1]
                (list 'wasm/block oops
                      (apply list 'wasm/try-table [[:catch (second form) oops]] (stmts env f sc (drop 2 form)))
                      (list 'wasm/set! t 0))
                t)]))

(defn- binary [env f sc x h hint]
  (let [args (vec (rest x)) n (count args)]
    (if (and (> n 2) (contains? folded h))
      (ex env f sc (apply list h (list h (nth args 0) (nth args 1)) (subvec args 2)) hint)
      (let [_ (when-not (= n 2) (fail (str "two operands, in " (:fn @f)) x))
            [a b] args
            cmp? (contains? compare h)
            hint (if cmp? nil hint)
            lit? (fn [y] (and (some? (const-of env y)) (not (contains? (:locals sc) y))))
            flip? (and (lit? a) (not (lit? b)))
            [t1 x1] (ex env f sc (if flip? b a) hint)
            _ (when-not (or (= t1 :i32) (= t1 :i64)) (fail (str "an operand of no value, in " (:fn @f)) x))
            x2 (need env f sc t1 (if flip? a b))]
        [(if cmp? :i32 t1) (list (get (if cmp? compare arith) h) (if flip? x2 x1) (if flip? x1 x2))]))))

(defn- set-form [env f sc v x form]
  (cond (contains? (:locals sc) v) (let [l (get (:locals sc) v)] [nil (list 'wasm/set! l (need env f sc (get (:types @f) l) x))])
        (contains? (:globals env) v) [nil (list 'wasm/global-set v (need env f sc (get (:globals env) v) x))]
        :else (fail (str "set! of no local or global in " (:fn @f)) form)))

(defn- call-form [env f sc h args x]
  (let [[ty ps] (or (get (:fns env) h) (fail (str "no function " h " (in " (:fn @f) ")") x))]
    (when-not (= (count ps) (count args)) (fail (str "arguments of " h " in " (:fn @f)) x))
    (let [call (apply list h (doall (map (fn [a t] (need env f sc t a)) args ps)))]
      (case ty :none [nil call] :never [:never (list 'wasm/do call '(wasm/unreachable))] [ty call]))))

(defn- ex [env f sc x hint]
  (let [c (when-not (and (symbol? x) (contains? (:locals sc) x)) (const-of env x))]
    (cond
      (some? c) (let [ty (or hint :i32)] [ty (literal c ty)])
      (string? x) [:i32 (text-at! (:st env) x)]
      (symbol? x) (cond (contains? (:locals sc) x) (let [l (get (:locals sc) x)] [(get (:types @f) l) l])
                        (contains? (:globals env) x) [(get (:globals env) x) (list 'wasm/global-get x)]
                        :else (fail (str "unbound " x " in " (:fn @f)) x))
      (and (seq? x) (symbol? (first x)))
      (let [h (first x) args (vec (rest x)) n (count args)
            a0 (if (> n 0) (nth args 0) nil)]
        (cond
          (or (contains? arith h) (contains? compare h)) (binary env f sc x h hint)
          (contains? loads h)
          (let [off (if (= n 1) 0 (const-of env (nth args 1))) p (need env f sc :i32 a0)]
            (when (or (nil? off) (> n 2)) (fail "a load's offset is a constant" x))
            [(if (= h 'ld64) :i64 :i32) (if (= 0 off) (list (get loads h) p) (list (get loads h) p :offset off))])
          (contains? stores h)
          (let [off (when (= n 3) (const-of env (nth args 1)))
                _ (when (nil? off) (fail "(st p constant-offset v)" x))
                p (need env f sc :i32 a0) v (need env f sc (if (= h 'st64) :i64 :i32) (nth args 2))]
            [nil (if (= 0 off) (list (get stores h) p v) (list (get stores h) p v :offset off))])
          (contains? direct h)
          (let [[w ps ty] (get direct h)]
            (when-not (= n (count ps)) (fail (str "arguments in " (:fn @f)) x))
            [ty (apply list w (doall (map (fn [a t] (need env f sc t a)) args ps)))])
          (contains? (:fns env) h) (call-form env f sc h args x)
          :else
          (case h
            let (let-form env f sc x hint)
            do (let [[t xs] (body env f sc args hint)] [t (as-one xs)])
            if (let [a (ex env f sc (nth args 1) hint)
                     b (if (> n 2) (ex env f sc (nth args 2) (or hint (let [t (first a)] (when (= t :i64) t)))) [nil '(wasm/nop)])]
                 (if-form env f sc a0 a b hint))
            when [nil (apply list 'wasm/when (need env f sc :i32 a0) (stmts env f sc (rest args)))]
            when-not [nil (apply list 'wasm/when (list 'wasm/not (need env f sc :i32 a0)) (stmts env f sc (rest args)))]
            cond (cond (= n 0) [nil '(wasm/nop)]
                       (= :else a0) (ex env f sc (nth args 1) hint)
                       (= n 1) (fail "cond: a test without a value" x)
                       :else (if-form env f sc a0 (ex env f sc (nth args 1) hint)
                                      (ex env f sc (apply list 'cond (subvec args 2)) hint) hint))
            and (if (= n 1)
                  [:i32 (need env f sc :i32 a0)]
                  [:i32 (list 'wasm/if :- :i32 (need env f sc :i32 a0) (need env f sc :i32 (apply list 'and (rest args))) 0)])
            or (if (= n 1)
                 [:i32 (list 'wasm/not= (need env f sc :i32 a0) 0)]
                 [:i32 (list 'wasm/if :- :i32 (need env f sc :i32 a0) 1 (need env f sc :i32 (apply list 'or (rest args))))])
            zero? (let [[t y] (ex env f sc a0 nil)] [:i32 (list 'wasm/zero? y)])
            inc (ex env f sc (list '+ a0 1) hint)
            dec (ex env f sc (list '- a0 1) hint)
            select (let [[t a] (ex env f sc a0 hint)]
                     [t (list 'wasm/select a (need env f sc t (nth args 1)) (need env f sc :i32 (nth args 2)))])
            set! (set-form env f sc a0 (nth args 1) x)
            inc! (set-form env f sc a0 (list '+ a0 1) x)
            add! (set-form env f sc a0 (list '+ a0 (nth args 1)) x)
            while (while-form env f sc a0 (rest args) nil)
            for (for-form env f sc x)
            for* (while-form env f sc a0 (drop 2 args) (nth args 1))
            break [:never (list 'wasm/br (or (:brk sc) (fail "break outside a loop" x)))]
            continue [:never (list 'wasm/br (or (:cont sc) (fail "continue outside a loop" x)))]
            return [:never (if (= n 0) '(wasm/return) (list 'wasm/return (need env f sc (:ret @f) a0)))]
            throw [:never (list 'wasm/throw a0)]
            unreachable [:never '(wasm/unreachable)]
            drop [nil (void (ex env f sc a0 nil))]
            guard (guard-form env f sc x)
            switch (switch-form env f sc x)
            e [nil (as-one (stmts env f sc (map (fn [y] (if (or (string? y) (symbol? y)) (list 'puts y) y)) args)))]
            i64 [:i64 (list 'wasm/i64-const (str a0))]
            (call-form env f sc h args x))))
      :else (fail (str "not an expression, in " (:fn @f)) x))))

;; ── the module ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- defn-parts
  "[name type [[param type]…] body]"
  [d]
  (let [nm (nth d 1)
        ty (when (keyword? (nth d 2)) (nth d 2))
        r (drop (if ty 3 2) d)
        r (if (string? (first r)) (rest r) r)]
    [nm (or ty :i32)
     (loop [xs (seq (first r)) ty nil acc []]
       (cond (nil? xs) acc
             (keyword? (first xs)) (recur (next xs) (first xs) acc)
             :else (recur (next xs) nil (conj acc [(first xs) (or ty :i32)]))))
     (rest r)]))

(defn- expand-defn [env exports d]
  (let [[nm ty ps bd] (defn-parts d)
        val? (or (= ty :i32) (= ty :i64))
        f (atom {:types (into {} ps) :n 0 :fn nm :ret ty})
        sc {:locals (into {} (map (fn [p] [(first p) (first p)]) ps))}
        opts {:return (if val? ty :none)}
        _ (doseq [p ps] (when (or (contains? (:consts env) (first p)) (contains? (:globals env) (first p)))
                          (fail (str "a parameter named as a const or a global in " nm) (first p))))
        bd (if val?
             (let [[t xs] (body env f sc bd ty)] (concat (butlast xs) [(value f ty [t (last xs)] nm)]))
             (stmts env f sc bd))]
    (apply list (if (contains? exports nm) 'wasm/defn 'wasm/defn-) nm opts
           (vec (mapcat (fn [p] [(first p) :- (second p)]) ps)) bd)))

(defn read-forms
  "the forms of a source file's text, its (ns …) dropped"
  [text]
  (let [fs (read-string (str "[" text "\n]"))]
    (if (and (seq? (first fs)) (= 'ns (first (first fs)))) (subvec fs 1) fs)))

(defn- top-form
  "the module's environment after one top-level form"
  [env x]
  (let [st (:st env)
        nm (second x)
        const (fn [v] (when (contains? (:consts env) nm) (fail "a const twice" nm)) (assoc env :consts (assoc (:consts env) nm v)))
        word (fn [y] (if (string? y) (text-at! st y) (or (const-of env y) (fail "a word" y))))
        words (fn [ns] (place! st (apply str (map word-text ns)) (* 4 (count ns))))]
    (case (first x)
      const (const (or (const-of env (nth x 2)) (fail "a const's value" x)))
      fields (let [p (name nm)]
               (loop [fs (seq (drop 2 x)) off 0 cs (:consts env)]
                 (if (nil? fs)
                   (assoc env :consts (assoc cs (symbol (str p "SIZE")) off))
                   (let [k (symbol (str p (name (first fs))))]
                     (when (contains? cs k) (fail "a const twice" k))
                     (recur (next fs) (+ off 4) (assoc cs k off))))))
      bytes (let [[t n] (wat-text (apply str (drop 2 x)))] (const (place! st t n)))
      text (const (text-at! st (apply str (mapcat (fn [l] [l "\n"]) (drop 2 x)))))
      words (const (words (mapv word (drop 2 x))))
      texts (const (words (mapv word (drop 2 x))))
      rows (let [n (word (nth x 2)) w (word (nth x 3))
                 given (reduce (fn [m r] (when (> (count r) (inc w)) (fail "a row too wide" r))
                                 (assoc m (first r) (mapv word (rest r))))
                               {} (drop 4 x))]
             (const (words (mapcat (fn [i] (let [r (get given i [])] (concat r (repeat (- w (count r)) 0)))) (range n)))))
      global (assoc env :globals (assoc (:globals env) nm (if (keyword? (nth x 2)) (nth x 2) :i32)))
      defn (let [[_ ty ps _] (defn-parts x)]
             (when (contains? (:fns env) nm) (fail "a function twice" nm))
             (assoc env :fns (assoc (:fns env) nm [ty (mapv second ps)])))
      (tag export memory) env
      (fail "no such top-level form" x))))

(defn expand
  "{:head the items before the functions · :defns the expanded functions, in order · :data the static data} of a
   module's forms, given in the order of its files"
  [forms]
  (let [st (atom {:at data-base :text [] :pool {}})
        of (fn [h] (filter (fn [x] (= h (first x))) forms))
        env (reduce top-form {:st st :consts {} :globals {} :fns {}} forms)
        exports (set (mapcat rest (of 'export)))
        _ (doseq [x exports] (when-not (contains? (:fns env) x) (fail "an export of no function" x)))
        defns (doall (map (fn [d] (expand-defn env exports d)) (of 'defn)))
        heap (* 16 (quot (+ (:at @st) 15) 16))]
    {:head (concat (mapcat (fn [x] [(apply list 'wasm/memory (rest x)) (list 'wasm/export "memory" :memory (second x))]) (of 'memory))
                   (map (fn [x] (list 'wasm/tag (second x) [])) (of 'tag))
                   (map (fn [x] (let [ty (get (:globals env) (second x))
                                      v (if (= 'HEAP0 (last x)) heap (const-of env (last x)))]
                                  (list 'wasm/global (second x) {:mut true} :- ty (literal v ty))))
                        (of 'global)))
     :defns defns
     :heap heap
     :data (list 'wasm/data {:offset data-base} (apply str (:text @st)))}))

(defn module-form [x]
  (apply list 'wasm/module (concat (:head x) (:defns x) [(:data x)])))
