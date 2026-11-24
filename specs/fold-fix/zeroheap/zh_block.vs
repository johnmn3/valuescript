;; ══ ZH — GOOSE OWNERSHIP: THE OWNED ACCUMULATOR UPDATED IN PLACE (zero-heap item 4, box 2026-11-24) ═══════════════════
;; Goose (github.com/aardappel/goose; spec §1.2-1.3 "every dynamic value is owned by a variable", §4.3 results built at
;; their destination) never copies a value its one owner grows: a push writes in place. VS's reading, inside THE TALLY
;; (no arena, no new mechanism): a reduce / reduce-kv whose seed is an EMPTY collection literal owns its accumulator —
;; (transient INIT) is a fresh copy nothing else can name — so when the step uses that accumulator LINEARLY the fold is
;; rewritten to its transient twin, (persistent! (reduce F! (transient INIT) C)), and every update is the kernel's
;; in-place write (hamt.vs node_assoc_mut, vec_transient.vs) instead of a path copy. LINEAR, read off the step's AST
;; (zh-lin): every path returns the accumulator, updated by assoc / conj / dissoc / disj (their one-update arities) or
;; update, through if / if-let / if-some / let / do / cond with a keyword last test, or as the seed of a nested reduce /
;; reduce-kv whose own step is linear again; any other mention only READS it — the first argument of get / count / nth —
;; and never inside a fn, a lazy or deferred body, a quote or a user macro (zh-capture-head?), and never after an update
;; of the same expression. A named step is a unit defn (agg-defs: one arity, one body, not dynamic / macro / redef'd)
;; copied once per root form as NAME__zh; its other callers keep the persistent one. No shape is matched: any step that
;; passes the analysis is rewritten, any other is left as written. Runs after F5 and before F1 (auto-walk-analyze), so
;; F1 fuses the rewritten fold like any other; ROW (rd-hook?) sees the source form first. VS_ZH=0 turns it off.
(def zh-mode (atom 0))
(defn zh-on? []
  (let [m (deref zh-mode)]
    (if (= m 0)
      (let [b (not (= (System/getenv "VS_ZH") "0"))]
        (reset! zh-mode (if b 2 1))
        b)
      (= m 2))))
(def zh-helpers (atom nil))
(def zh-n (atom 0))
(defn zh-sym [nm] (vs.reader-host/sym nm "clojure.core"))
(defn zh-l [acc] (make-list acc))
(defn zh-onto [a f from]   ;; elements [from, end) of form f pushed onto the accumulator a
  (let [n (form-count f)]
    (loop [i from a a] (if (< i n) (recur (+ i 1) (reader-accum-push a (form-nth f i))) a))))
(defn zh-is? [x a]
  (if (reader-symbol? x) (if (nil? (reader-symbol-ns x)) (= (reader-symbol-name x) a) false) false))
(defn zh-mentions? [x a]
  (if (reader-symbol? x)
    (zh-is? x a)
    (if (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)]
        (loop [i 0] (if (< i n) (if (zh-mentions? (form-nth x i) a) true (recur (+ i 1))) false)))
      false)))
(defn zh-kids-mention? [x from a]
  (let [n (form-count x)]
    (loop [i from] (if (< i n) (if (zh-mentions? (form-nth x i) a) true (recur (+ i 1))) false))))
(defn zh-core? [x nm locals ns]
  (if (form-list? x) (if (> (form-count x) 0) (f1-core-head? (form-nth x 0) nm locals ns) false) false))
(defn zh-binds? [b a] (f1-local? (vs.macros/add-binding-locals b (f1-locals0)) a))
(defn zh-empty-lit? [x] (if (or (form-map? x) (form-vector? x) (form-set? x)) (= (form-count x) 0) false))
;; a form whose body may run later or keep a name past its own evaluation
(defn zh-capture-head? [x ns]
  (if (form-list? x)
    (if (> (form-count x) 0)
      (let [h (form-nth x 0)]
        (if (reader-symbol? h)
          (let [nm (reader-symbol-name h)]
            (or (= nm "fn") (= nm "fn*") (= nm "letfn") (= nm "lazy-seq") (= nm "lazy-cat") (= nm "delay") (= nm "future")
                (= nm "for") (= nm "reify") (= nm "proxy") (= nm "quote") (= nm "syntax-quote") (= nm "binding")
                (= nm "bound-fn") (= nm "set!") (= nm "var") (= nm "deftype") (= nm "defrecord") (= nm "loop")
                (= nm "loop*") (= nm "recur") (= nm "try")
                (not (nil? (mx-macro-for-head h ns)))))
          true))
      false)
    false))
(declare zh-read-ok?)
(defn zh-kids-read-ok? [x from a locals ns]
  (let [n (form-count x)]
    (loop [i from] (if (< i n) (if (zh-read-ok? (form-nth x i) a locals ns) (recur (+ i 1)) false) true))))
;; x mentions the accumulator a only to read it: as the first argument of clojure.core's get / count / nth
(defn zh-read-ok? [x a locals ns]
  (cond
    (not (zh-mentions? x a)) true
    (reader-symbol? x) false
    (if (or (zh-core? x "get" locals ns) (zh-core? x "count" locals ns) (zh-core? x "nth" locals ns))
      (if (> (form-count x) 1) (zh-is? (form-nth x 1) a) false)
      false)
      (zh-kids-read-ok? x 2 a locals ns)
    (zh-capture-head? x ns) false
    :else (zh-kids-read-ok? x 0 a locals ns)))
(declare zh-lin zh-step)
;; the in-place twin of x's update at its one-update arity, nil when x is no such call
(defn zh-mut-of [x locals ns]
  (let [n (form-count x)]
    (cond (if (= n 4) (zh-core? x "assoc" locals ns) false) "assoc!"
          (if (= n 3) (zh-core? x "conj" locals ns) false) "conj!"
          (if (= n 3) (zh-core? x "dissoc" locals ns) false) "dissoc!"
          (if (= n 3) (zh-core? x "disj" locals ns) false) "disj!"
          :else nil)))
;; the target's rewrite when the rest of x (from index 2) may run after it: reads only when the target is a itself
;; (they run before the update), no mention at all when the target updates (they would read the updated value)
(defn zh-target [x a locals ns]
  (let [t (form-nth x 1)
        t2 (zh-lin t a locals ns)]
    (if (nil? t2)
      nil
      (if (if (zh-is? t a) (zh-kids-read-ok? x 2 a locals ns) (not (zh-kids-mention? x 2 a))) t2 nil))))
(defn zh-lin-mut [x m a locals ns]
  (let [t2 (zh-target x a locals ns)]
    (if (nil? t2) nil (zh-l (zh-onto (accumulator-2 (zh-sym m) t2) x 2)))))
;; (update T k f args…) → (let [t T! k' k] (assoc! t k' (f (get t k') args…))) — update's own order of evaluation
(defn zh-lin-update [x a locals ns]
  (let [t2 (zh-target x a locals ns)]
    (if (nil? t2)
      nil
      (let [k (+ (deref zh-n) 1)
            _ (reset! zh-n k)
            ts (vs.reader-host/sym (str "zh__t" k) nil)
            ks (vs.reader-host/sym (str "zh__k" k) nil)
            call (zh-l (zh-onto (accumulator-2 (form-nth x 3) (zh-l (accumulator-3 (zh-sym "get") ts ks))) x 4))]
        (zh-l (accumulator-3 (zh-sym "let") (make-vector (accumulator-4 ts t2 ks (form-nth x 2)))
                             (zh-l (accumulator-4 (zh-sym "assoc!") ts ks call))))))))
;; body forms [from, end) of x: every one but the last a read, the last linear — the accumulator onto acc, nil when not
(defn zh-lin-body [acc x from a locals ns]
  (let [n (form-count x)]
    (if (< from n)
      (loop [i from acc acc]
        (if (< i (- n 1))
          (if (zh-read-ok? (form-nth x i) a locals ns) (recur (+ i 1) (reader-accum-push acc (form-nth x i))) nil)
          (let [l (zh-lin (form-nth x i) a locals ns)] (if (nil? l) nil (reader-accum-push acc l)))))
      nil)))
(defn zh-lin-if [x a locals ns]
  (if (if (= (form-count x) 4) (zh-read-ok? (form-nth x 1) a locals ns) false)
    (let [b1 (zh-lin (form-nth x 2) a locals ns)
          b2 (if (nil? b1) nil (zh-lin (form-nth x 3) a locals ns))]
      (if (nil? b2) nil (zh-l (accumulator-4 (form-nth x 0) (form-nth x 1) b1 b2))))
    nil))
(defn zh-lin-iflet [x a locals ns]
  (let [bv (if (= (form-count x) 4) (form-nth x 1) nil)]
    (if (if (nil? bv) false (if (form-vector? bv) (= (form-count bv) 2) false))
      (if (if (zh-binds? (form-nth bv 0) a) false (zh-read-ok? (form-nth bv 1) a locals ns))
        (let [b1 (zh-lin (form-nth x 2) a (vs.macros/add-binding-locals (form-nth bv 0) locals) ns)
              b2 (if (nil? b1) nil (zh-lin (form-nth x 3) a locals ns))]
          (if (nil? b2) nil (zh-l (accumulator-4 (form-nth x 0) bv b1 b2))))
        nil)
      nil)))
;; let: an init binding the accumulator's own name may update it (the new value is the one owned from there on); any
;; other init only reads it and binds no name of it
(defn zh-lin-let [x a locals ns]
  (let [bv (if (> (form-count x) 2) (form-nth x 1) nil)]
    (if (if (nil? bv) false (form-vector? bv))
      (let [nb (form-count bv)]
        (loop [i 0 out (reader-accum-new) l locals]
          (if (< (+ i 1) nb)
            (let [b (form-nth bv i)
                  init (form-nth bv (+ i 1))]
              (if (zh-is? b a)
                (let [i2 (zh-lin init a l ns)]
                  (if (nil? i2) nil (recur (+ i 2) (reader-accum-push (reader-accum-push out b) i2) l)))
                (if (if (zh-binds? b a) false (zh-read-ok? init a l ns))
                  (recur (+ i 2) (reader-accum-push (reader-accum-push out b) init) (vs.macros/add-binding-locals b l))
                  nil)))
            (if (= i nb)
              (let [acc (zh-lin-body (accumulator-2 (form-nth x 0) (make-vector out)) x 2 a l ns)]
                (if (nil? acc) nil (zh-l acc)))
              nil))))
      nil)))
(defn zh-lin-cond [x a locals ns]
  (let [n (form-count x)]
    (if (if (> n 2) (if (= (rem (- n 1) 2) 0) (reader-keyword? (form-nth x (- n 2))) false) false)
      (loop [i 1 acc (accumulator-1 (form-nth x 0))]
        (if (< i n)
          (if (zh-read-ok? (form-nth x i) a locals ns)
            (let [v (zh-lin (form-nth x (+ i 1)) a locals ns)]
              (if (nil? v) nil (recur (+ i 2) (reader-accum-push (reader-accum-push acc (form-nth x i)) v))))
            nil)
          (zh-l acc)))
      nil)))
;; a nested (reduce G T C) / (reduce-kv G T C) seeded by the accumulator: G linear in its own, C never names it
(defn zh-lin-reduce [x a kv locals ns]
  (if (= (form-count x) 4)
    (let [g (form-nth x 1)
          c (form-nth x 3)
          t2 (if (or (zh-mentions? g a) (zh-mentions? c a)) nil (zh-lin (form-nth x 2) a locals ns))]
      (if (nil? t2)
        nil
        (let [g2 (zh-step g (if kv 3 2) locals ns)]
          (if (nil? g2) nil (zh-l (accumulator-4 (form-nth x 0) g2 t2 c))))))
    nil))
;; x, an expression the accumulator a flows out of, with every update in place; nil when x is not linear in a
(defn zh-lin [x a locals ns]
  (cond
    (zh-is? x a) x
    (not (form-list? x)) nil
    (< (form-count x) 2) nil
    :else
      (let [m (zh-mut-of x locals ns)]
        (cond
          (not (nil? m)) (zh-lin-mut x m a locals ns)
          (if (> (form-count x) 3) (zh-core? x "update" locals ns) false) (zh-lin-update x a locals ns)
          (zh-core? x "if" locals ns) (zh-lin-if x a locals ns)
          (or (zh-core? x "if-let" locals ns) (zh-core? x "if-some" locals ns)) (zh-lin-iflet x a locals ns)
          (or (zh-core? x "let" locals ns) (zh-core? x "let*" locals ns)) (zh-lin-let x a locals ns)
          (zh-core? x "do" locals ns) (let [acc (zh-lin-body (accumulator-1 (form-nth x 0)) x 1 a locals ns)]
                                        (if (nil? acc) nil (zh-l acc)))
          (zh-core? x "cond" locals ns) (zh-lin-cond x a locals ns)
          (zh-core? x "reduce" locals ns) (zh-lin-reduce x a false locals ns)
          (zh-core? x "reduce-kv" locals ns) (zh-lin-reduce x a true locals ns)
          :else nil))))
;; params p of arity n whose first is a plain name no other param binds: that name, else nil
(defn zh-acc-param [ps n]
  (if (if (form-vector? ps) (= (form-count ps) n) false)
    (let [p (form-nth ps 0)]
      (if (if (reader-symbol? p) (nil? (reader-symbol-ns p)) false)
        (let [nm (reader-symbol-name p)]
          (if (= nm "&")
            nil
            (if (loop [i 1] (if (< i n) (if (or (zh-is? (form-nth ps i) "&") (zh-binds? (form-nth ps i) nm)) false (recur (+ i 1))) true))
              nm
              nil)))
        nil))
    nil))
(defn zh-helper-has? [nm]
  (let [hs (deref zh-helpers)]
    (if (nil? hs)
      false
      (loop [i 0] (if (< i (form-count hs)) (if (= (str (form-nth (form-nth hs i) 1)) nm) true (recur (+ i 1))) false)))))
;; the step g of arity n (2 reduce, 3 reduce-kv) with its accumulator updated in place, nil when it is not linear: a fn
;; literal rewritten where it stands, or a bare unit defn copied as NAME__zh
(defn zh-step [g n locals ns]
  (cond
    (f1-fn-literal? g locals ns)
      (let [named (if (> (form-count g) 2) (reader-symbol? (form-nth g 1)) false)
            pi (if named 2 1)
            ps (form-nth g pi)
            a (zh-acc-param ps n)]
        (if (if (nil? a) true (if named (zh-mentions? g (reader-symbol-name (form-nth g 1))) false))
          nil
          (let [acc (zh-lin-body (f1-acc-from g 0 (+ pi 1)) g (+ pi 1) a (vs.macros/add-binding-locals ps locals) ns)]
            (if (nil? acc) nil (zh-l acc)))))
    (if (reader-symbol? g) (nil? (reader-symbol-ns g)) false)
      (let [nm (reader-symbol-name g)
            d (deref agg-defs)
            e (if (or (nil? d) (f1-local? locals nm) (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-redef/" nm)))
                nil
                (f6-direct-def-ent d (str (vs.analyzer-scope/nsc-name ns) "/" nm)))
            parts (if (nil? e)
                    nil
                    (if (or (f6-direct-flag? (form-nth e 2) :dynamic) (f6-direct-flag? (form-nth e 2) :macro)
                            (f6-direct-flag? (form-nth e 2) :twice-defined))
                      nil
                      (f6-row-defn-parts (form-nth e 1))))
            ps (if (nil? parts) nil (form-nth parts 0))
            a (if (nil? ps) nil (zh-acc-param ps n))
            body (if (nil? a) nil (zh-lin (form-nth parts 1) a (vs.macros/add-binding-locals ps (f1-locals0)) ns))]
        (if (nil? body)
          nil
          (let [hn (str nm "__zh")
                hs (vs.reader-host/sym hn nil)]
            (if (zh-helper-has? hn)
              hs
              (let [hdef (zh-l (accumulator-4 (vs.reader-host/sym "defn" nil) hs ps body))
                    cur (deref zh-helpers)]
                (reset! zh-helpers (make-vector (reader-accum-push (if (nil? cur) (reader-accum-new) (f1-acc-from cur 0 (form-count cur))) hdef)))
                (agg-note-def! hdef ns)
                (f1-note-def! hdef ns)
                hs)))))
    :else nil))
(declare zh-walk)
(defn zh-walk-kids [f locals ns]   ;; f's kids walked, as an accumulator; nil when none changed
  (let [n (form-count f)]
    (loop [i 0 a (reader-accum-new) ch false]
      (if (< i n)
        (let [x (form-nth f i)
              w (zh-walk x locals ns)]
          (recur (+ i 1) (reader-accum-push a (if (nil? w) x w)) (if (nil? w) ch true)))
        (if ch a nil)))))
;; (reduce F INIT C) / (reduce-kv F INIT C), INIT an empty collection literal and F linear in its accumulator:
;; (persistent! (reduce F! (transient INIT) C)), C walked; nil otherwise
(defn zh-site [f locals ns]
  (if (= (form-count f) 4)
    (let [h (form-nth f 0)
          kv (f1-core-head? h "reduce-kv" locals ns)]
      (if (if (or kv (f1-core-head? h "reduce" locals ns)) (zh-empty-lit? (form-nth f 2)) false)
        (let [g (zh-step (form-nth f 1) (if kv 3 2) locals ns)]
          (if (nil? g)
            nil
            (let [c (form-nth f 3)
                  cw (zh-walk c locals ns)]
              (zh-l (accumulator-2 (zh-sym "persistent!")
                                   (zh-l (accumulator-4 h g (zh-l (accumulator-2 (zh-sym "transient") (form-nth f 2)))
                                                        (if (nil? cw) c cw))))))))
        nil))
    nil))
;; f walked: the rewritten form, nil when nothing in it changed — not entered where F1 does not enter (f1-walk)
(defn zh-walk [f locals ns]
  (cond
    (form-list? f)
      (let [n (form-count f)
            h (if (> n 0) (form-nth f 0) nil)
            hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
        (if (or (= n 0)
                (if (nil? hn) false (or (auto-walk-skip-head? hn) (= hn "comment") (= hn "is") (= hn "are") (= hn "assert")))
                (if (reader-symbol? h) (not (nil? (mx-macro-for-head h ns))) false))
          nil
          (let [s (zh-site f locals ns)]
            (if (nil? s)
              (let [acc (zh-walk-kids f (f1-form-locals f locals) ns)] (if (nil? acc) nil (make-list acc)))
              s))))
    (form-vector? f)
      (let [acc (zh-walk-kids f locals ns)] (if (nil? acc) nil (make-vector acc)))
    :else nil))
(defn zh-has? [form]
  (if (form-list? form)
    (let [n (form-count form)
          h (if (> n 0) (form-nth form 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (reader-symbol-name h) nil)]
      (if (if (= n 4) (or (= hn "reduce") (= hn "reduce-kv")) false)
        true
        (if (if (nil? hn) false (if (nil? (reader-symbol-ns h)) (or (auto-walk-skip-head? hn) (= hn "comment")) false))
          false
          (loop [i 0] (if (< i n) (if (zh-has? (form-nth form i)) true (recur (+ i 1))) false)))))
    (if (form-vector? form)
      (let [n (form-count form)] (loop [i 0] (if (< i n) (if (zh-has? (form-nth form i)) true (recur (+ i 1))) false)))
      false)))
;; the root form walked (zh-helpers holds its NAME__zh defns; zh-splice puts them before what F1 makes of it)
(defn zh-walk-top [form ns]
  (reset! zh-helpers nil)
  (reset! zh-n 0)
  (let [w (zh-walk form (f1-locals0) ns)] (if (nil? w) form w)))
(defn zh-splice [hs form]
  (if (nil? hs) form (make-list (reader-accum-push (zh-onto (accumulator-1 (vs.reader-host/sym "do" nil)) hs 0) form))))
