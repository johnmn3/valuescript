(ns vs.cljs.seq
  "ClojureScript's lazy sequence functions, for the CLJS dialect (docs/cljs-compat/design.md §10): map, filter, remove,
   keep, concat, mapcat, map-indexed, take-while and drop-while — lazy whatever they are given, as ClojureScript's are.
   The core's answer a realized seq for a realized collection (lazy only over a lazy one), and a library written for
   ClojureScript builds infinite structures on them: test.check's rose trees are map over their children all the way
   down (MEASURED: eager, building one ran the slab out of memory; lazy, its suite passes). The analyzer routes a
   ClojureScript namespace's names here (vs.analyzer/cljs-core-name) and builds its `for` from mapcat* and take-while*
   (vs.analyzer/cljs-for-expand). One argument is the transducer — the core's. Each name is one variadic arity that
   picks by count: a multi-arity fn with a variadic arity is linked wrong outside the CLJS dialect (design.md §10.1)." {:vs/lang true})

;; ── the lazy bodies: each step one item, the rest a lazy seq; a skip walks a loop inside the step, never a nest ──
(defn- map1 [f c]
  (lazy-seq (let [s (seq c)] (when s (cons (f (first s)) (map1 f (rest s)))))))

(defn- map2 [f a b]
  (lazy-seq (let [sa (seq a) sb (seq b)]
              (when (and sa sb) (cons (f (first sa) (first sb)) (map2 f (rest sa) (rest sb)))))))

(defn- mapn [f cs]
  (lazy-seq (let [ss (mapv seq cs)]
              (when (every? some? ss) (cons (apply f (mapv first ss)) (mapn f (mapv rest ss)))))))

(defn- filter1 [p c]
  (lazy-seq
    (loop [s (seq c)]
      (when s
        (let [x (first s)]
          (if (p x) (cons x (filter1 p (rest s))) (recur (seq (rest s)))))))))

(defn- keep1 [f c]
  (lazy-seq
    (loop [s (seq c)]
      (when s
        (let [y (f (first s))]
          (if (nil? y) (recur (seq (rest s))) (cons y (keep1 f (rest s)))))))))

(defn- cat-seq
  "the items of each collection of the seq css in turn, css itself read lazily"
  [css]
  (lazy-seq
    (loop [css (seq css)]
      (when css
        (let [s (seq (first css))]
          (if s
            (cons (first s) (cat-seq (cons (rest s) (rest css))))
            (recur (seq (rest css)))))))))

(defn- mapi [f i c]
  (lazy-seq (let [s (seq c)] (when s (cons (f i (first s)) (mapi f (inc i) (rest s)))))))

(defn- take-while1 [p c]
  (lazy-seq (let [s (seq c)] (when (and s (p (first s))) (cons (first s) (take-while1 p (rest s)))))))

(defn- drop-while1 [p c]
  (lazy-seq (loop [s (seq c)] (if (and s (p (first s))) (recur (seq (rest s))) s))))

;; ── the names a ClojureScript namespace calls ─────────────────────────────────────────────────────────────────────
(defn map* [f & colls]
  (let [n (count colls)]
    (cond (= n 0) (map f)
          (= n 1) (map1 f (first colls))
          (= n 2) (map2 f (first colls) (second colls))
          :else (mapn f (vec colls)))))

(defn filter* [p & colls] (if (= 0 (count colls)) (filter p) (filter1 p (first colls))))
(defn remove* [p & colls] (if (= 0 (count colls)) (remove p) (filter1 (complement p) (first colls))))
(defn keep* [f & colls] (if (= 0 (count colls)) (keep f) (keep1 f (first colls))))
(defn concat* [& colls] (cat-seq colls))
(defn mapcat* [f & colls] (if (= 0 (count colls)) (mapcat f) (cat-seq (apply map* f colls))))
(defn map-indexed* [f & colls] (if (= 0 (count colls)) (map-indexed f) (mapi f 0 (first colls))))
(defn take-while* [p & colls] (if (= 0 (count colls)) (take-while p) (take-while1 p (first colls))))
(defn drop-while* [p & colls] (if (= 0 (count colls)) (drop-while p) (drop-while1 p (first colls))))
