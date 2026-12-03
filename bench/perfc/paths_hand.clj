;; paths_hand — PATHS agent (branch bench/levers-paths), 2026-12-02, Stage A's hand gate (docs/wave8-perf/RUNBOOK.md "The
;; loop" step 1: the shape a change should have, written as an ordinary program and run on the SHIPPED pair before
;; anything is built). Each h-* fn below is the DIRECT arm a core.vs entry gets in Stage A, spelled over the same kernel
;; rows core.vs calls, with the entry itself as its else-arm. Two uses:
;;   <vs> run bench/perfc/paths_hand.clj check 0 0        the differential: every h-* against the entry it will replace,
;;                                                        over a matrix of receivers and keys — answers and throws alike;
;;                                                        last line `PATHS-HAND: <n> checks · <m> mismatches`
;;   <vs> run bench/perfc/paths_hand.clj <op> <n> <secs>  one op timed, prof_rows.clj's driver: b-<x> is the entry as it
;;                                                        ships, h-<x> the hand shape of the same read
(ns perfc.paths-hand)

(defrecord R [a b])
(deftype T1 [k])

;; ── the direct arms ──
;; nth: the receiver's kind first at an INT32 index — a kernel vector, a text, a tuple — each one boolean row
(defn h-nth2 [c i]
  (let [i32 (vs.core/rt-int32? i)]
    (if (if i32 (vs.core/rt-kvec? c) false)
      (vs.core/vector-nth2 c i)
      (if (if i32 (vs.core/rt-text? c) false)
        (let [ch (vs.core/rt-str-char-at c i (vs.core/rt-nil))]
          (if (vs.core/rt-nil? ch) (vs.core/prog-h-sioobe (vs.core/rt-trunc i) (vs.core/rt-text-count c)) ch))
        (if (if i32 (vs.core/rt-tuple? c) false)
          (vs.core/tuple-nth c i)
          (nth c i))))))
(defn h-nth3 [c i d]
  (let [i32 (vs.core/rt-int32? i)]
    (if (if i32 (vs.core/rt-kvec? c) false)
      (if (if (< i 0) true (if (< i (vs.core/rt-vcount c)) false true)) d (vs.core/vector-nth2 c i))
      (if (if i32 (vs.core/rt-text? c) false)
        (vs.core/rt-str-char-at c i d)
        (nth c i d)))))
;; get: an INT32 key over a kernel hash map that is no set and no deftype's map takes the one probe
(defn h-get2 [c k]
  (if (if (vs.core/rt-int32? k) (if (vs.core/rt-map? c) (if (vs.core/rt-set? c) false (< (vs.core/rt-typed-kind c) 2)) false) false)
    (vs.core/rt-hm-get3 c k (vs.core/rt-nil))
    (get c k)))
(defn h-get3 [c k d]
  (if (if (vs.core/rt-int32? k) (if (vs.core/rt-map? c) (if (vs.core/rt-set? c) false (< (vs.core/rt-typed-kind c) 2)) false) false)
    (vs.core/rt-hm-get3 c k d)
    (get c k d)))
;; -c2-get3: a kernel hash map first; a keyword or an INT32 key is no identity key
(defn h-c2get3 [coll k nf]
  (if (if (vs.core/rt-map? coll) (if (vs.core/rt-set? coll) false true) false)
    (if (if (vs.core/rt-kw? k) false (if (vs.core/rt-int32? k) false (if (vs.core/prog-h-tuple? k) false (vs.core/prog-h-ident-key? k))))
      (if (vs.core/__vs-amContains coll k) (vs.core/__vs-amGetArm coll k) nf)
      (vs.core/rt-hm-get3 coll k nf))
    (vs.core/-c2-get3 coll k nf)))
;; first / next / rest / seq: a kernel LIST root and a kernel VEC root first
(defn h-first [c0]
  (if (if (vs.core/rt-kroot? c0) (vs.core/rt-klist? c0) false)
    (vs.core/list-peek-arm c0)
    (if (vs.core/rt-kvec? c0)
      (vs.core/vector-nth-arm c0 0 (vs.core/rt-nil))
      (first c0))))
(defn h-next [c0]
  (if (if (vs.core/rt-kroot? c0) (vs.core/rt-klist? c0) false)
    (if (< (vs.core/rt-seqn c0 2) 2) (vs.core/rt-nil) (vs.core/rt-seq-from c0 2 1))
    (next c0)))
(defn h-rest [c0]
  (if (if (vs.core/rt-kroot? c0) (vs.core/rt-klist? c0) false)
    (vs.core/rt-seq-from c0 2 1)
    (rest c0)))
(defn h-seq [c0]
  (if (if (vs.core/rt-kroot? c0) (vs.core/rt-klist? c0) false)
    (if (< 0 (vs.core/rt-seqn c0 2)) c0 (vs.core/rt-nil))
    (seq c0)))
;; reduced?: a number, nil and a kernel collection root are no Reduced
(defn h-reduced? [x]
  (if (vs.core/rt-num? x) false (if (vs.core/rt-nil? x) false (if (vs.core/rt-kroot? x) false (reduced? x)))))
;; reset!: an atom or a volatile with no aux map has no validator and no watches — the write inline under the pin
(defn h-reset! [a v]
  (if (if (vs.core/-atom-or-volatile? a) (vs.core/rt-nil? (vs.core/rt-atom-meta a)) false)
    (let [e (vs.core/rt-epoch-pin)
          old (vs.core/rt-atom-peek a)]
      (vs.core/rt-atom-write! a v)
      (vs.core/rt-atom-retire! a old v)
      (vs.core/rt-atom-mark! a v)
      (when (>= e 0) (vs.core/rt-epoch-unpin e))
      (vs.core/rt-atom-mark! a (vs.core/rt-atom-peek a))
      v)
    (reset! a v)))

;; ── the differential ──
;; a thrown value is the Throwable map the catch receives: its JDK class under :vs-type, its message (no Java interop here)
(defn ans [f] (try [:ok (f)] (catch :default e [:throw (str (get e :vs-type)) (str (ex-message e))])))
(defn same? [x y]
  (if (identical? x y) true (if (= x y) true (= (pr-str x) (pr-str y)))))
(defn same-ans? [p q]
  (if (= (nth p 0) :ok)
    (if (= (nth q 0) :ok) (same? (nth p 1) (nth q 1)) false)
    (= p q)))
(defn mk [nm f] (let [r (ans f)] (if (= (nth r 0) :ok) [nm (nth r 1)] (do (println "SKIP" nm (pr-str r)) nil))))
(defn receivers []
  (filterv some?
    [(mk "nil" (fn [] nil)) (mk "0" (fn [] 0)) (mk "70000" (fn [] (+ 69999 1))) (mk "2.5" (fn [] 2.5))
     (mk "str" (fn [] (str "ab" "c"))) (mk "str0" (fn [] (str ""))) (mk "str-u" (fn [] (str "héllo wörld 😀 z")))
     (mk "str600" (fn [] (apply str (repeat 300 "ab")))) (mk "char" (fn [] (.charAt ^String (str "a") 0)))
     (mk "kw" (fn [] (keyword "k"))) (mk "sym" (fn [] (symbol "s"))) (mk "true" (fn [] (= 1 1)))
     (mk "vec3" (fn [] (vec (range 1 4)))) (mk "vec0" (fn [] (vec (range 0)))) (mk "vec40" (fn [] (vec (range 40))))
     (mk "vec-nil" (fn [] [nil 1]))
     (mk "list3" (fn [] (apply list (range 1 4)))) (mk "list0" (fn [] (list))) (mk "list40" (fn [] (apply list (range 40))))
     (mk "list1" (fn [] (list 9))) (mk "list-nil" (fn [] (list nil 1)))
     (mk "list-big" (fn [] (list (apply str (repeat 400 "x")) 2)))
     (mk "map2" (fn [] (zipmap [:a :b] [1 2]))) (mk "map0" (fn [] (zipmap [] [])))
     (mk "map-int" (fn [] (zipmap [1 2 70000 0] [:x :y :z nil]))) (mk "map40" (fn [] (zipmap (range 40) (range 40)))) (mk "map-mixed" (fn [] (zipmap [1 :a "a" 1.5 [1] nil] [:i :k :s :d :v :n])))
     (mk "set" (fn [] (set [1 2 :a]))) (mk "set0" (fn [] (set []))) (mk "smap" (fn [] (sorted-map 1 :a 2 :b))) (mk "sset" (fn [] (sorted-set 1 2 3)))
     (mk "range5" (fn [] (range 5))) (mk "range0" (fn [] (range 0))) (mk "lazy-map" (fn [] (map inc [1 2 3])))
     (mk "lazy-done" (fn [] (doall (map inc (vec (range 40)))))) (mk "seq-vec" (fn [] (seq [1 2 3]))) (mk "cons-vec" (fn [] (cons 0 [1 2])))
     (mk "cons-nil" (fn [] (cons 0 nil))) (mk "rest-vec" (fn [] (rest [1 2 3]))) (mk "rest-list" (fn [] (rest (list 1 2 3))))
     (mk "lazy-nil" (fn [] (lazy-seq nil))) (mk "lazy-vec" (fn [] (lazy-seq [1 2]))) (mk "lazy-list" (fn [] (lazy-seq (list 1 2))))
     (mk "filter" (fn [] (filter odd? (range 10)))) (mk "seq-map" (fn [] (seq (zipmap [:a] [1])))) (mk "seq-str" (fn [] (seq (str "abc"))))
     (mk "keys" (fn [] (keys (zipmap [:a :b] [1 2])))) (mk "entry" (fn [] (first (zipmap [:a] [1]))))
     (mk "subvec" (fn [] (subvec [1 2 3 4] 1 3))) (mk "record" (fn [] (R. 1 2))) (mk "deftype" (fn [] (T1. 5)))
     (mk "atom" (fn [] (atom 1))) (mk "volatile" (fn [] (volatile! 1))) (mk "fn" (fn [] (fn [x] x))) (mk "inc" (fn [] inc))
     (mk "longs" (fn [] (long-array 3))) (mk "objs" (fn [] (object-array 2))) (mk "reduced" (fn [] (reduced 7)))
     (mk "delay" (fn [] (delay 1))) (mk "transient" (fn [] (transient [1 2]))) (mk "regex" (fn [] (re-pattern "a")))
     (mk "into-list" (fn [] (into (list) [1 2 3]))) (mk "conj-list" (fn [] (conj (list 1 2) 0))) (mk "reverse" (fn [] (reverse [1 2 3])))]))
(defn idx-keys []
  (filterv some?
    [(mk "nil" (fn [] nil)) (mk "-1" (fn [] (- 0 1))) (mk "0" (fn [] 0)) (mk "1" (fn [] 1)) (mk "2" (fn [] 2)) (mk "3" (fn [] 3))
     (mk "39" (fn [] 39)) (mk "40" (fn [] 40)) (mk "600" (fn [] 600)) (mk "70000" (fn [] (+ 69999 1))) (mk "1.0" (fn [] 1.0)) (mk "1.5" (fn [] 1.5))
     (mk "-0.5" (fn [] -0.5))
     (mk ":a" (fn [] (keyword "a"))) (mk ":b" (fn [] (keyword "b"))) (mk ":zz" (fn [] (keyword "zz"))) (mk "\"a\"" (fn [] (str "a")))
     (mk "sym" (fn [] (symbol "a"))) (mk "[1]" (fn [] [1])) (mk "char" (fn [] (.charAt ^String (str "a") 0))) (mk "true" (fn [] (= 1 1)))]))
;; an identity key is read through the map's own lookup: a map that holds one, asked for it and for others
(defn ident-rows [note!]
  (let [a (atom 1) f (fn [x] x) t (T1. 1)
        m (assoc (assoc (assoc (zipmap [1 :k] [:one :kw]) a :atom) f :fn) t :type)]
    (doseq [[kn k] [["atom" a] ["fn" f] ["type" t] ["1" 1] [":k" :k] ["2" 2] [":zz" :zz] ["other-atom" (atom 1)]]]
      (note! "get2/ident" "m" kn (ans (fn [] (get m k))) (ans (fn [] (h-get2 m k))))
      (note! "c2get3/ident" "m" kn (ans (fn [] (vs.core/-c2-get3 m k :nf))) (ans (fn [] (h-c2get3 m k :nf)))))
    (note! "get2/ident-hit" "m" "atom" [:ok :atom] (ans (fn [] (h-get2 m a))))
    (note! "c2get3/ident-hit" "m" "fn" [:ok :fn] (ans (fn [] (h-c2get3 m f :nf))))))
(defn check []
  (let [rs (receivers) ks (idx-keys)
        n (atom 0) bad (atom 0)
        note! (fn [what rn kn p q]
                (swap! n inc)
                (when (not (same-ans? p q))
                  (swap! bad inc)
                  (println "MISMATCH" what rn kn "entry" (pr-str p) "hand" (pr-str q))))]
    (println "receivers" (count rs) "keys" (count ks))
    (doseq [[rn c] rs]
      (note! "first" rn "-" (ans (fn [] (first c))) (ans (fn [] (h-first c))))
      (note! "next" rn "-" (ans (fn [] (next c))) (ans (fn [] (h-next c))))
      (note! "rest" rn "-" (ans (fn [] (rest c))) (ans (fn [] (h-rest c))))
      (note! "seq" rn "-" (ans (fn [] (seq c))) (ans (fn [] (h-seq c))))
      (note! "reduced?" rn "-" (ans (fn [] (reduced? c))) (ans (fn [] (h-reduced? c))))
      ;; the java.util / Seqable view is the identity on every value the direct arms take before it
      (when (if (vs.core/rt-lazy? c) true (if (vs.core/rt-kvec? c) true (if (vs.core/rt-kroot? c) (vs.core/rt-klist? c) false)))
        (note! "jview-id" rn "-" [:ok true] [:ok (identical? (vs.core/prog-h-jview c) c)]))
      ;; a non-empty kernel list is its own seq
      (when (if (vs.core/rt-kroot? c) (vs.core/rt-klist? c) false)
        (note! "seq-id" rn "-" [:ok (if (seq c) true false)] [:ok (identical? (seq c) c)])))
    (println "seq entries done" @n @bad)
    (doseq [[rn c] rs [kn k] ks]
      (note! "nth2" rn kn (ans (fn [] (nth c k))) (ans (fn [] (h-nth2 c k))))
      (note! "nth3" rn kn (ans (fn [] (nth c k :nf))) (ans (fn [] (h-nth3 c k :nf))))
      (note! "get2" rn kn (ans (fn [] (get c k))) (ans (fn [] (h-get2 c k))))
      (note! "get3" rn kn (ans (fn [] (get c k :nf))) (ans (fn [] (h-get3 c k :nf)))))
    (println "nth / get done" @n @bad)
    (doseq [[rn c] rs [kn k] ks]
      (when (if (map? c) true (if (set? c) true (if (vector? c) true (nil? c))))
        (note! "c2get3" rn kn (ans (fn [] (vs.core/-c2-get3 c k :nf))) (ans (fn [] (h-c2get3 c k :nf))))))
    (ident-rows note!)
    (println "c2get3 done" @n @bad)
    ;; reset!: a plain atom and a volatile take the direct write; a validator, a watch and a non-atom keep the entry's path
    (let [a1 (atom 0) a2 (atom 0) v1 (volatile! 0) v2 (volatile! 0)
          av1 (atom 0) av2 (atom 0)
          log1 (atom []) log2 (atom [])
          aw1 (atom 0) aw2 (atom 0)]
      (set-validator! av1 even?)
      (set-validator! av2 even?)
      (add-watch aw1 :w (fn [k r o nv] (swap! log1 conj [o nv])))
      (add-watch aw2 :w (fn [k r o nv] (swap! log2 conj [o nv])))
      (doseq [x [1 2 70000 nil :k "s" [1 2] 3]]
        (note! "reset!" "atom" (pr-str x) (ans (fn [] [(reset! a1 x) @a1])) (ans (fn [] [(h-reset! a2 x) @a2])))
        (note! "reset!" "volatile" (pr-str x) (ans (fn [] [(vreset! v1 x) @v1])) (ans (fn [] [(h-reset! v2 x) @v2])))
        (note! "reset!" "validator" (pr-str x) (ans (fn [] [(reset! av1 x) @av1])) (ans (fn [] [(h-reset! av2 x) @av2])))
        (note! "reset!" "watch" (pr-str x) (ans (fn [] [(reset! aw1 x) @aw1 @log1])) (ans (fn [] [(h-reset! aw2 x) @aw2 @log2]))))
      (note! "reset!" "validator-kept" "-" [:ok @av1] [:ok @av2])
      (note! "reset!" "nil" "-" (ans (fn [] (reset! nil 1))) (ans (fn [] (h-reset! nil 1))))
      (note! "reset!" "map" "-" (ans (fn [] (reset! {:a 1} 1))) (ans (fn [] (h-reset! {:a 1} 1))))
      (note! "reset!" "num" "-" (ans (fn [] (reset! 5 1))) (ans (fn [] (h-reset! 5 1)))))
    (println "PATHS-HAND:" @n "checks ·" @bad "mismatches")))

;; ── the timed pairs: b-<x> the entry as it ships, h-<x> the hand shape ──
(defn b-nth-str0 [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (nth s 0)) acc (inc acc))) acc)))
(defn h-nth-str0 [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (h-nth2 s 0)) acc (inc acc))) acc)))
(defn b-nth-str [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (nth s (rem i 1000))) acc (inc acc))) acc)))
(defn h-nth-str [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (h-nth2 s (rem i 1000))) acc (inc acc))) acc)))
(defn b-nth-vec [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn h-nth-vec [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (h-nth2 v (rem i 1000)))) acc)))
(defn b-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))
(defn h-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (h-get2 m (rem i 1000)))) acc)))
(defn b-c2get-kw [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (vs.core/-c2-get3 m :b 0))) acc)))
(defn h-c2get-kw [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (h-c2get3 m :b 0))) acc)))
(defn b-first-list [n l] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first l))) acc)))
(defn h-first-list [n l] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (h-first l))) acc)))
(defn b-first-vec [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first v))) acc)))
(defn h-first-vec [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (h-first v))) acc)))
(defn b-next-list [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (inc a)) a))) acc)))
(defn h-next-list [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (h-seq l) a acc] (if s (recur (h-next s) (inc a)) a))) acc)))
(defn b-walk-list [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn h-walk-list [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (h-seq l) a acc] (if s (recur (h-next s) (+ a (h-first s))) a))) acc)))
(defn b-reset [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (reset! a i) (recur (inc i))) @a))))
(defn h-reset [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (h-reset! a i) (recur (inc i))) @a))))
(defn b-reduced [n x] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (reduced? x) acc (inc acc))) acc)))
(defn h-reduced [n x] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (h-reduced? x) acc (inc acc))) acc)))

;; a NaN index is kept out of the matrix: the SHIPPED entries trap on it for some receiver (`invalid conversion to
;; integer`, a wasm trap no try catches). This op names the receiver: each call is announced before it is made.
(defn nan-probe []
  (let [x (/ 0.0 0.0)]
    (doseq [[rn c] (receivers)]
      (println "nth2" rn) (ans (fn [] (nth c x)))
      (println "nth3" rn) (ans (fn [] (nth c x :nf)))
      (println "get2" rn) (ans (fn [] (get c x)))
      (println "get3" rn) (ans (fn [] (get c x :nf))))
    (println "NAN-PROBE: no trap")))

(defn -main [op ns secs]
  (if (= op "nan")
    (nan-probe)
  (if (= op "check")
    (check)
    (let [n (parse-long ns)
          budget (* 1000000000 (parse-long secs))
          v (vec (range 1000))
          m (zipmap (range 1000) (range 1000))
          l (apply list (range 1000))
          s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
          m3 (zipmap [:a :b :c] (map inc (range 3)))
          big (+ 69999 (count v))
          g (case op
              "b-nth-str0" #(b-nth-str0 n s) "h-nth-str0" #(h-nth-str0 n s)
              "b-nth-str" #(b-nth-str n s) "h-nth-str" #(h-nth-str n s)
              "b-nth-vec" #(b-nth-vec n v) "h-nth-vec" #(h-nth-vec n v)
              "b-get-int" #(b-get-int n m) "h-get-int" #(h-get-int n m)
              "b-c2get-kw" #(b-c2get-kw n m3) "h-c2get-kw" #(h-c2get-kw n m3)
              "b-first-list" #(b-first-list n l) "h-first-list" #(h-first-list n l)
              "b-first-vec" #(b-first-vec n v) "h-first-vec" #(h-first-vec n v)
              "b-next-list" #(b-next-list n l) "h-next-list" #(h-next-list n l)
              "b-walk-list" #(b-walk-list n l) "h-walk-list" #(h-walk-list n l)
              "b-reset" #(b-reset n) "h-reset" #(h-reset n)
              "b-reduced" #(b-reduced n big) "h-reduced" #(h-reduced n big)
              (throw (ex-info (str "paths_hand: unknown op " op) {})))
          _ (g)
          t0 (System/nanoTime)
          [r calls] (loop [i 0 r nil]
                      (if (< (- (System/nanoTime) t0) budget) (recur (inc i) (g)) [r i]))
          t1 (System/nanoTime)]
      (println "PROF" op (pr-str r) "ns/op" (/ (double (- t1 t0)) (* (double n) (max 1 calls))) "calls" calls)))))

(when (seq *command-line-args*) (apply -main *command-line-args*))
