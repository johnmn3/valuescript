(ns vs.cost.pin
  "vs.cost.pin — the pin harness (type-system unit 7, docs/type-system/U7-cost-certificates.md §2.7): every claim a
   certificate proves is also MEASURED, on vs.memstat's laps, and a measurement over a proved bound fails — as a
   soundness defect in an axiom row, the rules or the checker (PLAN §6), never as noise to tolerate.

   THE WINDOW. vs.memstat/lap! answers the blocks allocated and freed in each class since the last lap, and class 15's
   net change in bytes. The lap is part of what it counts: a window between two laps holds the first lap's own tail
   (it conj's two entries after the kernel's counters restart) and the second lap's receipt block (MEASURED
   2026-12-11: an empty window reads 8 blocks allocated, 4 freed — classes 4, 5 and 7 — the same every time). So
   `measure` takes two windows of one shape, the first around a thunk that does nothing and the second around one that
   calls the caller's and drops its value, and answers their difference: an empty thunk reads exactly 0. The caller's
   thunk is called once before, for its value.

   Before each window the laps are run until they are QUIET (`settle!`): what an earlier call let go is reclaimed at
   a later flush, a lap reports a class-15 change past 65,535 as a boxed number, and either would land in the window
   (MEASURED: the window after a 40,000-element vector was dropped read 3 more blocks and 381,008 B of class 15
   shrunk, and the next one nothing). Quiet laps are not enough: right after a certificate was inferred and checked in
   the same caller, the thunk's window read 5 blocks of the lap's own classes more than the empty one ([4 2 2] [5 3 3],
   all freed), for a call that read none at top level (MEASURED 2026-12-11 ET, U7 §5 probe 19). So `measure` takes the
   pair of windows again until two pairs in a row agree, and answers that difference: the steady state a bound is of.

   What a measurement is. `:blocks` counts classes 0-14, the kernel's own per-thread counters; class 15 is not
   counted in blocks, so it is answered in BYTES, and as a net change — an extent allocated and released inside the
   window does not show. The counters are this thread's: a call that allocates on another thread is not measured.

   The counters are the ALLOCATOR's, so a window holds every block the runtime allocated for the call, not only the
   blocks of the values it made. MEASURED 2026-12-11 (shipped pair of 118cc688a), each the same on every repeat:
   - THE TALLY's scope log: a scope's log opens with one chunk (class 5, 28 entries) when the scope first owns
     something (tally.vs:3212 tl_scope_mat -> :2700 tl_log_open_raw -> :768 tl_chunk). The window's own scope is
     one: a window that holds a new vector, a new closure or a var's vector reads that chunk — `(fn [] [])` 2 blocks,
     the root and the chunk, and 1 when the window drops it (MEASURED 2026-12-11) — so `measure` drops the value,
     and the chunk is the window's, not the call's; a thunk that answers nil, a boolean or a number in its permanent
     box reads none either way;
   - THE TALLY's keep block: a scope keeps its first value in its frame and makes a block (class 5, 26 slots) for
     its second (tally.vs:309, :328), freed when the scope closes. A window around two calls reads one more
     class-5 block, allocated and freed, than a window around one; a window around three, or nine, reads no more
     than the one around two;
   - a loop that carries a heap value keeps it: a class-5 keep block at its entry, freed at its exit
     (jit_wasm.vs:11819); one whose accumulator the analyzer builds in place pays its transient builder besides,
     classes 3 and 4 (analyzer.vs:12318 ZH, program_runtime.vs:20759 accnew);
   - a number answered through a fn value is boxed by the generic entry: a long past -1024..65535 1 block, a long
     past 32 bits 1 to 3, a double 1 or 2 (`call-shape` reads each from the code);
   - the call's own shape: a loop over raw longs that answers a boolean read 0 blocks at 140,000 trips called as
     `(f a)` from a closure that holds f — how `pin!` calls — and 4 (class 3, all freed) through a defn that calls
     its parameter, at 2,000 trips as at 140,000, and through `apply`: the 4 are that call's, not read from the code.
     Called BY NAME on a var's value the same loop boxed a number a trip (74,465 blocks at 140,000 trips): the
     arithmetic rung's, unit 2's.
   `measure` reports all of it: that is what the call cost the allocator. `pin!` reports it less the call shape's
   own row (`call-shape`) for a definition that answers raw: a claim covers the body only (U7 §7 Q10, the
   coordinator's ruling (ii)). `marginal` answers what ONE MORE
   call costs — three calls in a window less two calls in a window — so what a scope pays once, its log's chunk and
   its keep block, is in both and cancels; the primitives' axiom rows are pinned with it. The scope's blocks have
   rows of their own (scope/…, rules S1-S6, U7 §2.4b), pinned with `measure`, and the box a number answered raw is
   put in is the call shape's. What no row covers is named in vs.cost.axioms: a bound is a steady state's.

   `pin-balanced!` reads what a call leaves LIVE instead (vs.memstat/classes, the bitmaps' set bits): a free is
   deferred to a flush, and a flush inside lap! runs while the counters are stopped, so allocated-less-freed of a
   window is not what the call kept. The census has a RESOLUTION: a block that reached zero stays set until a later
   flush frees it, and how many are waiting changes from one reading to the next (MEASURED: a call of nothing read
   -204, -100 and -169 blocks, a call that built and dropped a 1,000-element vector 162, 236 and 349, over readings
   of about 93,800). So the balanced pin answers for a kept set that grows past `resolution` blocks, and for no less."
  (:require [vs.memstat :as m]
            [vs.cost.axioms :as axioms]
            [vs.cost.check :as check]
            [vs.cost.infer :as infer]
            [clojure.string]))

(def ^:private nothing (fn [] nil))

(defn- settle!
  "laps until two in a row are equal with no class-15 change, at least four: the instrument is then all a window
   holds. Throws when 32 laps do not get there"
  []
  (loop [k 0 last nil]
    (let [l (m/lap!)]
      (cond (and (>= k 3) (= l last) (= 0 (nth l 32)) (= 0 (nth l 33))) nil
            (>= k 32) (throw (ex-info "vs.cost.pin: the laps do not settle" {:vs.cost/unsteady {:lap l :before last}}))
            :else (recur (inc k) l)))))

(defn- window
  "[(thunk)'s value, the lap that closes its window]"
  [thunk]
  (settle!)
  (let [v (thunk) l (m/lap!)] [v l]))

(defn measure
  "what (thunk) allocates: {:value v :blocks a :freed f :c15-grown g :c15-shrunk s :classes [[class allocated freed] …]}
   — a the blocks of classes 0-14 allocated, f freed, g and s class 15's bytes grown and shrunk, each the thunk's
   window less an empty one's, the pair taken again until two in a row agree (at most ten; else it throws
   :vs.cost/unsteady); :classes the same by class, the classes that moved. The thunk is called once before its
   window, for :value and for what a first call makes once and keeps (a number's permanent box, program_runtime.vs:21809:
   the process's, not the call's), and in its window its value is dropped: a window that held the value would keep it,
   and that keep is the window's (the namespace's docstring), so it must answer the same on both calls"
  [thunk]
  (let [v (thunk)
        dropped (fn [] (thunk) nil)
        pair (fn [] (let [e (nth (window nothing) 1) r (nth (window dropped) 1)] (mapv - r e)))
        d (loop [k 0 last (pair)]                           ;; two pairs in a row that agree: the namespace's docstring
            (let [d (pair)]
              (cond (= d last) d
                    (>= k 8) (throw (ex-info "vs.cost.pin: the windows do not agree" {:vs.cost/unsteady {:window d :before last}}))
                    :else (recur (inc k) d))))
        sum (fn [from to] (reduce + 0 (subvec d from to)))]
    {:value v
     :blocks (sum 0 15)
     :freed (sum 16 31)
     :c15-grown (max 0 (nth d 32))
     :c15-shrunk (max 0 (nth d 33))
     :classes (vec (keep (fn [c] (let [a (nth d c) f (nth d (+ 16 c))] (when-not (and (= 0 a) (= 0 f)) [c a f])))
                         (range 15)))}))

(defn marginal
  "what ONE MORE call of (thunk) allocates: {:blocks a :freed f :c15-grown g :classes [[class allocated freed] …]},
   measure's window around three calls less its window around two. Two and three, not one and two: a scope that keeps
   a second value makes its keep block, so the second call costs the scope a block the third does not (MEASURED
   2026-12-11: one call against two, three and nine read the same extra class-5 block, allocated and freed).
   measure calls each once before its window, so (thunk) is called ten times in all: it must answer the same on every
   call"
  [thunk]
  (let [twice (fn [] (thunk) (thunk) nil)
        thrice (fn [] (thunk) (thunk) (thunk) nil)
        a (measure twice)
        b (measure thrice)
        by (fn [m] (into {} (map (fn [[c x f]] [c [x f]]) (:classes m))))
        ca (by a)
        cb (by b)]
    {:blocks (- (:blocks b) (:blocks a))
     :freed (- (:freed b) (:freed a))
     :c15-grown (max 0 (- (:c15-grown b) (:c15-grown a)))
     :classes (vec (keep (fn [c] (let [[x1 f1] (get ca c [0 0]) [x2 f2] (get cb c [0 0])]
                                   (when-not (and (= x1 x2) (= f1 f2)) [c (- x2 x1) (- f2 f1)])))
                         (range 15)))}))

(defn size-of
  "|x|, the size the rules give a value (§2.4): a counted value's count; a string's count, as `count` answers it
   (UTF-16 units: a character past U+FFFF counts 2; a string is not counted?); an integer's max(0, x); any other
   finite number's max(0, x) rounded up, the trips of a loop that counts up to it; else nil"
  [x]
  (cond (integer? x) (if (neg? x) 0 x)
        (number? x) (when (and (= x x) (< -9.0E18 x 9.0E18))
                      (let [q (long x)] (cond (neg? x) 0 (< q x) (inc q) :else q)))
        (counted? x) (count x)
        (string? x) (count x)
        :else nil))

(defn- size-at [sizes k]   ;; a parameter's size, or a monomial's ("l,n", vs.cost.infer mono): its factors' product
  (reduce (fn [p f]
            (let [s (get sizes f)]
              (when (nil? s) (throw (ex-info (str "vs.cost.pin: no size for " f) {:vs.cost/no-size {:param f :sizes sizes}})))
              (* p s)))
          1 (clojure.string/split k #",")))
(defn bound-at
  "the linear form at these sizes ({\"n\" 1000 …}) -> [num den]. Throws when a term's parameter has no size"
  [lf sizes]
  (reduce (fn [acc [k c]] (check/r+ acc (check/r* c (check/rat (size-at sizes k) 1))))
          (:const lf) (:coef lf)))

(defn- over? [x r] (and (some? r) (> (* x (second r)) (first r))))

(defn- thunk-of
  "(f arg …) as a thunk that builds nothing itself: the arguments are taken apart here, before any window. Up to
   eight arguments, the most a definition takes fixed, are a plain call; more go through apply, which allocates
   for itself (MEASURED 2026-12-11: 4 blocks of class 3, freed, around a call that allocates none)"
  [f args]
  (let [[a b c d e g h i] args]
    (case (count args)
      0 (fn [] (f))
      1 (fn [] (f a))
      2 (fn [] (f a b))
      3 (fn [] (f a b c))
      4 (fn [] (f a b c d))
      5 (fn [] (f a b c d e))
      6 (fn [] (f a b c d e g))
      7 (fn [] (f a b c d e g h))
      8 (fn [] (f a b c d e g h i))
      (fn [] (apply f args)))))

;; ── the call shape's own row (U7 §2.7; §7 Q10, the coordinator's ruling (ii)) ───────────────────────────────────
(defn- permanent? [x] (<= -1024 x 65535))   ;; a long the box table holds for the process (program_runtime.vs:21809)

(defn call-shape
  "the call shape's own row at v, the value a call answered: what boxing v cost on its way back through a fn value,
   {:blocks a :freed f :classes [[3 a f]]}, or nil for a value that is not a number. A claim covers the body only: pin!
   subtracts this row from what it reads of a definition every result of which is a number made in raw flight
   (vs.cost.check/raw-result?), and no rule charges it — the coordinator's ruling (ii), U7 §7 Q10.
   The row is the generic entry's box, read from the code that makes it (jit_wasm.vs:4874 w5-emit-box-local), all of
   it class 3 (MEASURED, U7 §5 probes 14-16, a definition's answer through a fn value against its row at that value):
   - a long that fits 32 bits: r.bi (program_runtime.vs:21809 cbox_i32), none in -1024..65535, else one block;
   - a wider long: vs.core/rt-lng-bits over r.bi of each 32-bit word, one block, and one more for each word outside
     -1024..65535, freed in the call;
   - a double: r.bf (:21849 box-f64; a cached box for an integral value in [0, 4096)), else one block, freed, then
     vs.core/num-double's box, one block (-0.0 is not cached, and is read here as 0.0: one block under, never over).
   A box the memo answers (program_runtime.vs:21827, filled only outside every scope) costs none, and `less` takes no
   more from a class than the window read there."
  [v]
  (let [row (fn [t] {:blocks (inc t) :freed t :classes [[3 (inc t) t]]})
        none {:blocks 0 :freed 0 :classes []}]
    (cond
      (integer? v) (let [lo (bit-and v 4294967295)
                         hi (quot (- v lo) 4294967296)
                         lo (if (> lo 2147483647) (- lo 4294967296) lo)]
                     (cond (permanent? v) none
                           (<= -2147483648 v 2147483647) (row 0)
                           :else (row (+ (if (permanent? hi) 0 1) (if (permanent? lo) 0 1)))))
      (number? v) (row (if (and (>= v 0.0) (< v 4096.0) (== v (double (long v)))) 0 1))
      :else nil)))

(defn- less
  "measurement m less the row r, class by class, never more in a class than m read there"
  [m r]
  (let [d (into {} (map (fn [[c a f]] [c [a f]]) (:classes r)))
        taken (map (fn [[c a f]] (let [[x y] (get d c [0 0])] [c (min a x) (min f y)])) (:classes m))]
    (assoc m
           :blocks (- (:blocks m) (reduce + 0 (map second taken)))
           :freed (- (:freed m) (reduce + 0 (map (fn [t] (nth t 2)) taken)))
           :classes (vec (keep (fn [[[c a f] [_ x y]]] (when-not (and (= a x) (= f y)) [c (- a x) (- f y)]))
                               (map vector (:classes m) taken))))))

(defn- answers-raw? [c] (try (check/raw-result? (:cir c)) (catch :default _ false)))

(defn- sizes-of [params args] (zipmap params (map size-of args)))

(defn- unboxed-bound
  "the blocks bound of the certificate's CIR with every row that takes a \"box\" at 0 (§2.7), or nil when it has none"
  [c]
  (let [table (into {} (map (fn [[[op reps :as k] row]]
                              [k (if (some #{"box"} reps) (assoc row :blocks 0 :size (mapv (fn [_] 0) reps)) row)])
                            axioms/rows))
        lp (infer/constraints (:cir c) table (:callees c) (:dom c))]
    (when-not (:none lp) (get (infer/solve lp) "c.1"))))

(defn pin!
  "the certificate's bounds and claims against one measured call (apply f args): {:ok bool :def q :measured blocks
   :bound [num den]-or-nil :c15-grown bytes :c15-bound [num den]-or-nil :claims […] :failed […] :sizes {…}
   :call-shape blocks}. A claim covers the body only: of a definition that answers raw (vs.cost.check/raw-result?),
   :measured is the call less the call shape's own row at its value (`call-shape`, the blocks :call-shape names).
   :failed names what the measurement contradicts, the claims first — :no-alloc (a block, or a class-15 byte),
   :alloc (over the declared form), :unboxed (over the bound with every \"box\" row at 0) — then :bound (over the
   certificate's blocks bound) and :c15 (over its class-15 bound). Sizes are the arguments', by parameter name.
   :balanced is pin-balanced!'s and :sigma pin-sigma!'s"
  [cert f args]
  (let [c (check/parse cert)
        [_ _ q params] (:cir c)
        sizes (sizes-of params args)
        at (fn [lf] (when lf (bound-at lf sizes)))
        b (at (get (:bounds c) "blocks"))
        b15 (at (get (:bounds c) "c15"))
        m0 (measure (thunk-of f args))
        sh (when (answers-raw? c) (call-shape (:value m0)))
        mm (if sh (less m0 sh) m0)
        a (:blocks mm)
        g (:c15-grown mm)
        failed (vec (concat
                      (keep (fn [[k x]]
                              (case k
                                :no-alloc (when (or (pos? a) (pos? g)) :no-alloc)
                                :alloc (when (over? a (at x)) :alloc)
                                :unboxed (when (over? a (at (unboxed-bound c))) :unboxed)
                                nil))
                            (:claims c))
                      (when (over? a b) [:bound])
                      (when (over? g b15) [:c15])))]
    {:ok (empty? failed) :def q :measured a :bound b :c15-grown g :c15-bound b15 :claims (:claims c) :failed failed
     :sizes sizes :freed (:freed mm) :classes (:classes mm) :call-shape (- (:blocks m0) a)}))

(defn assert-pin!
  "pin!, throwing {:vs.cost/pin-exceeded {:def :measured :bound :claim …}} when it is not ok — :claim the first thing
   the measurement contradicts"
  [cert f args]
  (let [p (pin! cert f args)]
    (when-not (:ok p)
      (throw (ex-info (str "vs.cost.pin: " (:def p) " measured " (:measured p) " blocks and " (:c15-grown p)
                           " B of class 15 at " (pr-str (:sizes p)) ", over its " (name (first (:failed p))))
                      {:vs.cost/pin-exceeded (assoc (select-keys p [:def :measured :bound :c15-grown :c15-bound :sizes :failed])
                                                    :claim (first (:failed p)))})))
    p))

;; ── balanced: what a call leaves live ───────────────────────────────────────────────────────────────────────────
(defn- live
  "the live blocks of classes 0-14 now, the laps settled first so that what was let go has been reclaimed"
  []
  (settle!)
  (reduce + 0 (subvec (:live (m/classes)) 0 15)))

(defn- left
  "[the blocks (thunk) leaves live, its value held; the value]"
  [thunk]
  (let [a (live) v (thunk) b (live)] [(- b a) v]))

(def resolution
  "the blocks the live census cannot tell apart from none (the namespace's docstring: the largest reading of a call
   that kept nothing was 402, of nine; this is the next power of two over twice that)"
  1024)

(defn kept
  "the live blocks of classes 0-14 (thunk) leaves behind while its value is held, less what an empty thunk's reads —
   to within `resolution`, either way"
  [thunk]
  (let [e (nth (left nothing) 0)
        r (left thunk)]                ;; r holds the value until both censuses are read
    (- (nth r 0) e)))

(defn pin-balanced!
  "the `balanced` claim, measured: {:ok bool :def q :kept-small k :kept-large k :bound-small r :bound-large r :grew d
   :resolution n}. Not ok when the certificate has no `cost kept` bound, or when a call leaves more than `resolution`
   blocks live over that bound at its arguments' sizes, at either size (so a kept set that grows under a constant
   bound fails at the larger, once the larger is large enough). A kept set within `resolution` of its bound is not
   told from one that meets it. f is called once at the larger arguments first: a permanent box is made at a value's
   first boxing (program_runtime.vs:21809) and stays, which is the process's and not the call's"
  [cert f small large]
  (let [c (check/parse cert)
        [_ _ q params] (:cir c)
        kb (:kept c)
        _ ((thunk-of f large))
        shape (fn [args] (let [r (when (answers-raw? c) (call-shape ((thunk-of f args))))] (if r (- (:blocks r) (:freed r)) 0)))
        ks (- (kept (thunk-of f small)) (shape small))
        kl (- (kept (thunk-of f large)) (shape large))
        bs (when kb (bound-at kb (sizes-of params small)))
        bl (when kb (bound-at kb (sizes-of params large)))]
    {:ok (and (some? kb) (not (over? (- ks resolution) bs)) (not (over? (- kl resolution) bl)))
     :def q :kept-small ks :kept-large kl :bound-small bs :bound-large bl :grew (- kl ks) :resolution resolution}))

(def ^:private unlimited 9223372036854775807)   ;; meter_left with no budget set (program_runtime.vs THE METER)
(def ^:private budget 4611686018427387904)      ;; 2^62: more than a pin spends, so no pin exhausts it

(defn spent
  "the σ (thunk) spends in metered modules: σ v1 (docs/metering.md), the S0 weights and S2 entry fees vs.toolchain.meter
   charges where a definition whose certificate bounds σ is emitted. Read from this thread's meter word: a budget set
   (vs.core/rt-meter-set!), the call, what is left (vs.core/rt-meter-left); the meter is unlimited again after, also
   when the thunk throws. A thunk that runs no metered module spends 0"
  [thunk]
  (vs.core/rt-meter-set! budget)
  (let [left (try (thunk) (vs.core/rt-meter-left)
                  (finally (vs.core/rt-meter-set! unlimited)))]
    (- budget left)))

(defn pin-sigma!
  "the σ pin (§3 step 9): {:ok bool :def q :measured σ :bound [num den]-or-nil :sizes {…} :failed […]}, the σ one call
   (apply f args) spends (`spent`) against the certificate's `cost bound sigma` at the arguments' sizes. :failed names
   :no-bound (the certificate bounds no σ), :unmetered (the call spent none: f's module is not metered, so nothing was
   measured) and :bound (over the bound), and each :sigma claim the measurement is over"
  [cert f args]
  (let [c (check/parse cert)
        [_ _ q params] (:cir c)
        sizes (sizes-of params args)
        b (when-let [x (get (:bounds c) "sigma")] (bound-at x sizes))
        m (spent (thunk-of f args))
        failed (vec (concat (when (nil? b) [:no-bound])
                            (when (= 0 m) [:unmetered])
                            (when (over? m b) [:bound])
                            (keep (fn [[k x]] (when (and (= :sigma k) (over? m (bound-at x sizes))) :sigma)) (:claims c))))]
    {:ok (empty? failed) :def q :measured m :bound b :sizes sizes :failed failed}))
