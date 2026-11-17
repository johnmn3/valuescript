;; ── RACE-NK VSF: THE CURSOR SITES over a flat def (race-nk/flat/DESIGN.md; LOG 2026-11-16 "change list FROZEN") ──
;; A ROW site's def is recorded deferred, kind "flat" (rd-fc-record!), when no earlier form may read its name: its
;; helpers' __row-flat answers a vs.core/FlatMap (else the map the ROW path built). A later root form whose EVERY read
;; of the name is one of these sites reads it with no force; each site is guarded, (if (vs.core/flat-map? c) <cursor>
;; <the site as written over c>), so a map reads as written:
;;   (mapv (fn [[k v]] body…) M)        rows in the HAMT's own order (the order leaf); k the key, v the row
;;   (reduce F INIT (vals M))           F on each row's vector; reduced honoured; F, INIT and M evaluated once, in order
;;   (reduce F INIT (map G (vals M)))   G a one-parameter fn literal (#(…) included) of pure core calls, inlined
;;   (count M) · (get M K) · (get M K NF)
;; (nth v J) of a row, J an integer literal 0-63, is one load (below the tuple width; past it, nth over the row vector,
;; which throws as the vector would) unless v may be rebound in the body (a vector or map form names it, an as->, a
;; macro that is not clojure.core's); any other use binds v to the row vector. A site whose user forms name M, hold
;; recur, or hold a symbol ending __fc is no site; every name the cursor binds ends __fc. Any read that is no site
;; leaves the whole form to the force (rd-force-form's flat arm: vs.core/flat-map->map), as for every deferred var.
(def rd-fc-on (atom false))
(def rd-tpl-vsf-off "(defn __row-flat [w0] nil) ")
;; every bare name a cursor site spells means clojure.core's here (rd-core-ok?'s and these)
(defn rd-fc-ok? [ns]
  (if (rd-core-ok? ns)
    (if (rd-ok4? ns "conj!" "mapv" "reduce" "vals") (rd-ok4? ns "get" "reduced?" "map" "if") false)
    false))
;; a ROW site's def: recorded flat (and its helpers given the flat builder) when no earlier form may read its name
(defn rd-fc-record! [form plan nsn]
  ;; R7.1: every planned ROW site — the per-row plan (rd-site-form-row) and the chunk plan (rd-site-form-chunk, the one
  ;; vanilla's fold takes) both bind the helpers and answer __row-run's map (R7 armed the per-row plan only: MEASURED,
  ;; the product never built a flat map — race-nk LOG "CORRECTION: R7's flat path never ran")
  (let [nm (reader-symbol-name (form-nth form 1))
        on (not (rd-earlier-reads? nm))]
    (reset! rd-fc-on on)
    (if on
      (do (rd-record! nm "flat" nsn)
          (rd-trace! (str "VSF: " nm " is a flat def (the ROW site answers a flat map; its readers are cursor sites or force it)")))
      nil)))
(defn rd-fc-qh [x ns]
  (if (if (form-list? x) (if (< 0 (form-count x)) (reader-symbol? (form-nth x 0)) false) false)
    (f1-qname (form-nth x 0) ns)
    nil))
(defn rd-fc-taboo? [x]
  (cond
    (reader-symbol? x) (let [n (reader-symbol-name x)] (or (= n "recur") (string-ends-with? n "__fc")))
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
    (let [n (form-count x)] (loop [i 0] (if (< i n) (if (rd-fc-taboo? (form-nth x i)) true (recur (+ i 1))) false)))
    :else false))
(defn rd-fc-plain? [s]
  (if (reader-symbol? s) (if (nil? (reader-symbol-ns s)) (not (= (reader-symbol-name s) "&")) false) false))
(defn rd-fc-map-kids [x f]
  (let [n (form-count x)
        a (loop [i 0 a (reader-accum-new)] (if (< i n) (recur (+ i 1) (reader-accum-push a (f (form-nth x i)))) a))]
    (if (form-list? x) (make-list a) (make-vector a))))
(defn rd-fc-read [s] (form-nth (vs.reader/read-string-all s nil) 0))
;; [params body] of (fn [p…] b…) — one arity, no name; body one form (several as (do …)); else nil
(defn rd-fc-fn [x]
  (if (if (form-list? x) (< 2 (form-count x)) false)
    (let [h (form-nth x 0)]
      (if (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (or (= (reader-symbol-name h) "fn") (= (reader-symbol-name h) "fn*")) false) false)
        (if (form-vector? (form-nth x 1))
          (make-vector (accumulator-2 (form-nth x 1)
                                      (if (= (form-count x) 3)
                                        (form-nth x 2)
                                        (make-list (loop [i 2 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
                                                     (if (< i (form-count x)) (recur (+ i 1) (reader-accum-push a (form-nth x i))) a))))))
          nil)
        nil))
    nil))
;; #(…)'s reading, (fn [%1] (let [% %1] B)): [% B] when the let's one binding aliases the parameter p and B does not
;; read p itself; else [p body]
(defn rd-fc-unalias [p body ns]
  (if (if (form-list? body) (= (form-count body) 3) false)
    (if (or (= (f6-row-hn body) "let") (= (f6-row-hn body) "let*"))   ;; the bare head (rd-fc-ok? holds let unshadowed)
      (let [bv (form-nth body 1)]
        (if (if (form-vector? bv) (= (form-count bv) 2) false)
          (if (if (rd-fc-plain? (form-nth bv 0)) (f6-direct-is-sym? (form-nth bv 1) (reader-symbol-name p)) false)
            (if (= 0 (rd-count (form-nth body 2) (reader-symbol-name p)))
              (make-vector (accumulator-2 (form-nth bv 0) (form-nth body 2)))
              (make-vector (accumulator-2 p body)))
            (make-vector (accumulator-2 p body)))
          (make-vector (accumulator-2 p body))))
      (make-vector (accumulator-2 p body)))
    (make-vector (accumulator-2 p body))))
;; may the bare name nm be rebound inside x (read conservatively)
(declare rd-fc-rebind-kids?)
(defn rd-fc-rebind? [x nm ns]
  (cond
    (form-vector? x) (if (< 0 (rd-count x nm)) true (rd-fc-rebind-kids? x nm ns))
    (form-map? x) (< 0 (rd-count x nm))
    (form-set? x) (rd-fc-rebind-kids? x nm ns)
    (form-list? x)
    (if (= (form-count x) 0)
      false
      (let [h (form-nth x 0)]
        (if (reader-symbol? h)
          (if (= (reader-symbol-name h) "as->")
            true
            (if (= (reader-symbol-name h) "quote")
              false
              (let [q (f1-qname h ns)]
                (if (if (nil? q) false (not (string-starts-with? q "clojure.core/")))
                  (if (nil? (mx-macro-for-head h ns)) (rd-fc-rebind-kids? x nm ns) true)
                  (rd-fc-rebind-kids? x nm ns)))))
          (rd-fc-rebind-kids? x nm ns))))
    :else false))
(defn rd-fc-rebind-kids? [x nm ns]
  (let [n (form-count x)] (loop [i 0] (if (< i n) (if (rd-fc-rebind? (form-nth x i) nm ns) true (recur (+ i 1))) false))))
;; J of an integer literal 0-63, else -1
(defn rd-fc-jlit [x]
  (if (__vs-isNumberForm x)
    (let [s (str x)] (loop [j 0] (if (< j 64) (if (= s (str j)) j (recur (+ j 1))) -1)))
    -1))
;; x with every (nth V J) read as the row's load (d__fc, nc__fc, i__fc, g__fc are the cursor's)
(defn rd-fc-loads [x vnm ns]
  (cond
    (form-list? x)
    (if (= (form-count x) 0)
      x
      (if (if (= (form-count x) 3) (if (= (rd-fc-qh x ns) "clojure.core/nth") (if (f6-direct-is-sym? (form-nth x 1) vnm) (<= 0 (rd-fc-jlit (form-nth x 2))) false) false) false)
        (let [j (rd-fc-jlit (form-nth x 2))]
          (rd-fc-read (str "(if (< " j " nc__fc) (mmap/i64 (unchecked-add d__fc " (* 8 j) ")) (nth (vs.core/flat-map-row-g i__fc g__fc) " j "))")))
        (if (= (rd-fc-qh x ns) "clojure.core/quote") x (rd-fc-map-kids x (fn [k] (rd-fc-loads k vnm ns))))))
    (form-vector? x) (rd-fc-map-kids x (fn [k] (rd-fc-loads k vnm ns)))
    :else x))
;; [V-binding-form body'] for row name v over body: the loads in, and v bound to the row vector while body' still reads it
(defn rd-fc-row-body [v body ns]
  (let [vn (reader-symbol-name v)
        b2 (if (rd-fc-rebind? body vn ns) body (rd-fc-loads body vn ns))]
    (make-vector (accumulator-2 (if (< 0 (rd-count b2 vn)) (rd-fc-read "(vs.core/flat-map-row-g i__fc g__fc)") false) b2))))
;; the pure core calls a reduce's map step may make (inlined, so no call of it is observable)
(defn rd-fc-pure-head? [q]
  (or (= q "clojure.core/nth") (= q "clojure.core/get") (= q "clojure.core/+") (= q "clojure.core/-")
      (= q "clojure.core/*") (= q "clojure.core/inc") (= q "clojure.core/dec") (= q "clojure.core/quot")
      (= q "clojure.core/rem") (= q "clojure.core/mod") (= q "clojure.core/min") (= q "clojure.core/max")
      (= q "clojure.core/=") (= q "clojure.core/<") (= q "clojure.core/>") (= q "clojure.core/<=")
      (= q "clojure.core/>=") (= q "clojure.core/not") (= q "clojure.core/zero?") (= q "clojure.core/pos?")
      (= q "clojure.core/neg?") (= q "clojure.core/identity") (= q "clojure.core/abs") (= q "clojure.core/long")))
(defn rd-fc-pure? [x ns]
  (cond
    (form-list? x)
    (if (= (form-count x) 0)
      false
      (let [q (rd-fc-qh x ns)]
        (if (nil? q)
          false
          (if (rd-fc-pure-head? q)
            (loop [i 1] (if (< i (form-count x)) (if (rd-fc-pure? (form-nth x i) ns) (recur (+ i 1)) false) true))
            false))))
    (form-vector? x) (loop [i 0] (if (< i (form-count x)) (if (rd-fc-pure? (form-nth x i) ns) (recur (+ i 1)) false) true))
    (or (form-map? x) (form-set? x)) false
    :else true))
;; the templates: the cursor's geometry (one vs.core/flat-map-geom a site), then each site's loop
(def rd-fc-tpl-geo "g__fc (vs.core/flat-map-geom c__fc) b__fc (long (nth g__fc 0)) n__fc (long (nth g__fc 1)) ko__fc (long (nth g__fc 2)) kb__fc (long (nth g__fc 3)) vo__fc (long (nth g__fc 4)) ow__fc (long (nth g__fc 5)) ob__fc (long (nth g__fc 6)) nc__fc (long (nth g__fc 7))")
(def rd-fc-tpl-row "i__fc (long (mmap/i32 (unchecked-add ob__fc (bit-shift-left j__fc 2)))) d__fc (unchecked-add (unchecked-add b__fc (long (if (= ow__fc 4) (mmap/i32 (unchecked-add vo__fc (bit-shift-left i__fc 2))) (mmap/u16 (unchecked-add vo__fc (bit-shift-left i__fc 1)))))) 8)")
(defn rd-fc-tpl-mapv []
  (str "(let [c__fc M__fc] (if (vs.core/flat-map? c__fc) (let [" rd-fc-tpl-geo "] (loop [j__fc 0 out__fc (transient [])] "
       "(if (< j__fc n__fc) (let [" rd-fc-tpl-row " a__fc (long (mmap/i32 (unchecked-add ko__fc (bit-shift-left i__fc 2)))) "
       "K__fc (mmap/bytes (unchecked-add kb__fc a__fc) (unchecked-subtract (long (mmap/i32 (unchecked-add ko__fc (bit-shift-left (unchecked-inc i__fc) 2)))) a__fc)) "
       "V__fc ROW__fc] (recur (unchecked-inc j__fc) (conj! out__fc BODY__fc))) (persistent! out__fc)))) (mapv F__fc c__fc)))"))
(defn rd-fc-tpl-reduce []
  (str "(let [f__fc F__fc init__fc INIT__fc c__fc M__fc] (if (vs.core/flat-map? c__fc) (let [" rd-fc-tpl-geo "] "
       "(loop [j__fc 0 acc__fc init__fc] (if (< j__fc n__fc) (let [" rd-fc-tpl-row " V__fc ROW__fc r__fc (f__fc acc__fc X__fc)] "
       "(if (reduced? r__fc) (deref r__fc) (recur (unchecked-inc j__fc) r__fc))) acc__fc))) (reduce f__fc init__fc COLL__fc)))"))
(def rd-fc-tpl-count "(let [c__fc M__fc] (if (vs.core/flat-map? c__fc) (vs.core/flat-map-count c__fc) (count c__fc)))")
(def rd-fc-tpl-get "(let [c__fc M__fc k__fc K__fc nf__fc NF__fc] (if (vs.core/flat-map? c__fc) (vs.core/flat-map-get c__fc k__fc nf__fc) (get c__fc k__fc nf__fc)))")
;; the template's placeholders (bare symbols NAME__fc) replaced from ps, a vector [name form name form …]
(defn rd-fc-subst [x ps]
  (cond
    (reader-symbol? x)
    (if (nil? (reader-symbol-ns x))
      (let [nm (reader-symbol-name x)
            k (loop [i 0] (if (< i (form-count ps)) (if (= (form-nth ps i) nm) i (recur (+ i 2))) -1))]
        (if (< k 0) x (form-nth ps (+ k 1))))
      x)
    (or (form-list? x) (form-vector? x)) (rd-fc-map-kids x (fn [k] (rd-fc-subst k ps)))
    :else x))
(defn rd-fc-ps [kvs] (make-vector (loop [i 0 a (reader-accum-new)] (if (< i (count kvs)) (recur (+ i 1) (reader-accum-push a (nth kvs i))) a))))
;; does x name nm or hold a taboo (its forms are spliced into the cursor or evaluated inside its let)
(defn rd-fc-clean? [x nm] (if (= 0 (rd-count x nm)) (not (rd-fc-taboo? x)) false))
;; (vals M)
(defn rd-fc-vals-of? [x ns nm]
  (if (if (form-list? x) (= (form-count x) 2) false)
    (if (= (rd-fc-qh x ns) "clojure.core/vals") (f6-direct-is-sym? (form-nth x 1) nm) false)
    false))
(defn rd-fc-mapv [x ns nm]
  (let [fp (rd-fc-fn (form-nth x 1))]
    (if (nil? fp)
      nil
      (let [ps (form-nth fp 0)
            body (form-nth fp 1)]
        (if (if (= (form-count ps) 1) (if (form-vector? (form-nth ps 0)) (= (form-count (form-nth ps 0)) 2) false) false)
          (let [k (form-nth (form-nth ps 0) 0)
                v (form-nth (form-nth ps 0) 1)]
            (if (if (rd-fc-plain? k) (if (rd-fc-plain? v) (rd-fc-clean? body nm) false) false)
              (let [rb (rd-fc-row-body v body ns)]
                (rd-fc-subst (rd-fc-read (rd-fc-tpl-mapv))
                             (rd-fc-ps ["M__fc" (form-nth x 2) "F__fc" (form-nth x 1) "K__fc" k "V__fc" v
                                        "ROW__fc" (form-nth rb 0) "BODY__fc" (form-nth rb 1)])))
              nil))
          nil)))))
(defn rd-fc-reduce [x ns nm]
  (let [f (form-nth x 1)
        init (form-nth x 2)
        coll (form-nth x 3)]
    (if (if (rd-fc-clean? f nm) (rd-fc-clean? init nm) false)
      (cond
        (rd-fc-vals-of? coll ns nm)
        (rd-fc-subst (rd-fc-read (rd-fc-tpl-reduce))
                     (rd-fc-ps ["F__fc" f "INIT__fc" init "M__fc" (form-nth coll 1) "V__fc" (f6-direct-sym "v__fc")
                                "ROW__fc" (rd-fc-read "(vs.core/flat-map-row-g i__fc g__fc)") "X__fc" (f6-direct-sym "v__fc")
                                "COLL__fc" (rd-fc-read "(vals c__fc)")]))
        (if (if (form-list? coll) (= (form-count coll) 3) false)
          (if (= (rd-fc-qh coll ns) "clojure.core/map") (rd-fc-vals-of? (form-nth coll 2) ns nm) false)
          false)
        (let [gp (rd-fc-fn (form-nth coll 1))]
          (if (nil? gp)
            nil
            (let [ps (form-nth gp 0)]
              (if (if (= (form-count ps) 1) (rd-fc-plain? (form-nth ps 0)) false)
                (let [ub (rd-fc-unalias (form-nth ps 0) (form-nth gp 1) ns)
                      p (form-nth ub 0)
                      gb (form-nth ub 1)]
                  (if (if (rd-fc-clean? (form-nth coll 1) nm) (rd-fc-pure? gb ns) false)
                    (let [rb (rd-fc-row-body p gb ns)]
                      (rd-fc-subst (rd-fc-read (rd-fc-tpl-reduce))
                                   (rd-fc-ps ["F__fc" f "INIT__fc" init "M__fc" (form-nth (form-nth coll 2) 1) "V__fc" p
                                              "ROW__fc" (form-nth rb 0) "X__fc" (form-nth rb 1)
                                              "COLL__fc" (rd-fc-subst (rd-fc-read "(map G__fc (vals c__fc))")
                                                                      (rd-fc-ps ["G__fc" (form-nth coll 1)]))])))
                    nil))
                nil))))
        :else nil)
      nil)))
;; the cursor form for site x over the flat def nm, else nil
(defn rd-fc-site [x ns nm]
  (let [q (rd-fc-qh x ns)
        n (form-count x)]
    (cond
      (nil? q) nil
      (= q "clojure.core/mapv") (if (= n 3) (if (f6-direct-is-sym? (form-nth x 2) nm) (rd-fc-mapv x ns nm) nil) nil)
      (= q "clojure.core/reduce") (if (= n 4) (rd-fc-reduce x ns nm) nil)
      (= q "clojure.core/count")
      (if (= n 2) (if (f6-direct-is-sym? (form-nth x 1) nm) (rd-fc-subst (rd-fc-read rd-fc-tpl-count) (rd-fc-ps ["M__fc" (form-nth x 1)])) nil) nil)
      (= q "clojure.core/get")
      (if (if (or (= n 3) (= n 4)) (f6-direct-is-sym? (form-nth x 1) nm) false)
        (let [kf (form-nth x 2)
              nf (if (= n 4) (form-nth x 3) nil)]
          (if (if (rd-fc-clean? kf nm) (if (= n 4) (rd-fc-clean? nf nm) true) false)
            (rd-fc-subst (rd-fc-read rd-fc-tpl-get) (rd-fc-ps ["M__fc" (form-nth x 1) "K__fc" kf "NF__fc" (if (= n 4) nf (rd-fc-read "nil"))]))
            nil))
        nil)
      :else nil)))
;; x with every site over nm read by cursor; cnt counts them. Quoted and other macros' forms, map and set literals are
;; not walked (a name read there stays a read, and the form is forced)
(declare rd-fc-walk)
(defn rd-fc-walk [x ns nm cnt]
  (cond
    (form-list? x)
    (if (= (form-count x) 0)
      x
      (let [s (rd-fc-site x ns nm)]
        (if (nil? s)
          (if (rd-em-opaque? x ns) x (rd-fc-map-kids x (fn [k] (rd-fc-walk k ns nm cnt))))
          (do (reset! cnt (+ (deref cnt) 1)) s))))   ;; R7.2: no core fn as a value (the builder reaches core lib members only by call: X 2 … inc)
    (form-vector? x) (rd-fc-map-kids x (fn [k] (rd-fc-walk k ns nm cnt)))
    :else x))
;; form with every read of the flat def nm a cursor site, rewritten; nil when some read is no site
(defn rd-fc-rewrite [form ns nm]
  (let [cnt (atom 0)
        r (rd-fc-walk form ns nm cnt)]
    (if (< 0 (deref cnt)) (if (= (deref cnt) (rd-count form nm)) r nil) nil)))
;; [indices form'] — the flat defs (by index in vars) this form reads only by cursor, and the form read so
(defn rd-fc-aware [form ns vars]
  (if (rd-fc-ok? ns)
    (let [nv (form-count vars)]
      (loop [i 0 f form ix (reader-accum-new)]
        (if (< i nv)
          (let [e (form-nth vars i)]
            (if (= (form-nth e 1) "flat")
              (let [r (rd-fc-rewrite f ns (form-nth e 0))]
                (if (nil? r)
                  (recur (+ i 1) f ix)
                  (do (rd-trace! (str "VSF: " (form-nth e 0) " read by cursor sites, no force"))
                      (recur (+ i 1) r (reader-accum-push ix i)))))
              (recur (+ i 1) f ix)))
          (make-vector (accumulator-2 (make-vector ix) f)))))
    (make-vector (accumulator-2 (make-vector (reader-accum-new)) form))))
(defn rd-fc-in? [ixs i]
  (loop [j 0] (if (< j (form-count ixs)) (if (= (form-nth ixs j) i) true (recur (+ j 1))) false)))
